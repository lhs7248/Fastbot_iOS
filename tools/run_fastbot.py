#!/usr/bin/env python3
"""Default Fastbot iOS entry: signed build, target logs, JS failure detection."""
import argparse, datetime, json, math, os, re, shutil, signal, subprocess, sys, time, uuid
from pathlib import Path
from urllib.parse import urlparse, unquote

MUTATION_WORDS = ('取消订单',
 '撤回',
 '作废',
 '拒绝',
 '付款',
 '转账',
 '结账',
 '一键',
 '执行',
 '分享',
 '拨打',
 '电话',
 '扫码',
 '扫一扫',
 '拍照',
 '录音',
 '切换账号',
 '切换组织',
 '切换门店',
 '导出',
 '下载',
 '安装',
 '升级',
 '解绑',
 '绑定',
 '新增',
 '同意',
 '允许',
 'allow',
 'ok',
 'send',
 'submit',
 'delete',
 'remove',
 'create',
 'publish',
 'post',
 'pay',
 'buy',
 'purchase',
 'order',
 'confirm',
 'save',
 'upload',
 'invite',
 'logout',
 'log out',
 'sign out',
 'reset',
 'clear',
 'edit',
 '发送',
 '提交',
 '删除',
 '移除',
 '创建',
 '新建',
 '发布',
 '支付',
 '购买',
 '下单',
 '确认',
 '确定',
 '保存',
 '上传',
 '邀请',
 '退出',
 '注销',
 '重置',
 '清空',
 '编辑')

def load_settings(values):
    if not isinstance(values,dict):raise ValueError('configuration must be an object')
    allowed={'seed','expected_version','memory_context','exploration_policy','collection_minutes','preserve_process','cpu_required','device','bundle_id','process','team','pmd','minutes','throttle','sample_interval','memory_growth_rate','memory_growth_ratio','engine','read_only','allowed_labels','blocked_modules','novelty_seconds','business_profile','monkey'}
    if set(values)-allowed:raise ValueError('unknown configuration keys: '+', '.join(sorted(set(values)-allowed)))
    result={'preserve_process':False,'cpu_required':True,'read_only':True,'allowed_labels':[],'blocked_modules':[],'novelty_seconds':180,'minutes':10,'throttle':300,'sample_interval':5,'memory_growth_rate':None,'memory_growth_ratio':None,**values}
    result.setdefault('engine','source')
    if 'seed' in result and (type(result['seed']) is not int or not 0 < result['seed'] < 2**32):
        raise ValueError('seed must be a positive uint32')
    if 'expected_version' in result and (not isinstance(result['expected_version'], str) or
            not re.fullmatch(r'[A-Za-z0-9._-]+[+][A-Za-z0-9._-]+',result['expected_version'])):
        raise ValueError('expected version must be version+build')
    policy = result.setdefault('exploration_policy', 'baseline')
    if policy not in ('baseline', 'region', 'shadow', 'frontier', 'adaptive'):
        raise ValueError('invalid exploration policy')
    if policy != 'baseline' and not result.get('monkey'):
        raise ValueError('exploration policy requires generic source Monkey')
    context = result.get('memory_context')
    if context is not None and (policy != 'adaptive' or not isinstance(context,str) or
                               not re.fullmatch(r'[A-Za-z0-9_-]{1,64}',context)):
        raise ValueError('memory context requires adaptive and a non-sensitive opaque identifier')
    if result['engine'] not in ('source','legacy'):raise ValueError('engine must be source or legacy')
    if type(result.get('monkey', False)) is not bool:
        raise ValueError('monkey must be boolean')
    if result.get('monkey') and (
        result['engine'] != 'source' or result['read_only'] is not False
        or result['allowed_labels'] or result['blocked_modules']
        or 'business_profile' in result
    ):
        raise ValueError('monkey requires source mode without business or read-only rules')

    for key in ('device','bundle_id','process','team'):
        value=result.get(key)
        if not isinstance(value,str) or not value or value!=value.strip() or len(value)>255 or any(ord(ch)<32 or ord(ch)==127 for ch in value):raise ValueError('invalid '+key)
    for key,pattern in [('device',r'[A-Za-z0-9._:-]+'),('bundle_id',r'[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*'),('team',r'[A-Za-z0-9]+')]:
        if not re.fullmatch(pattern,result[key]):raise ValueError('invalid '+key)
    if '/' in result['process']:raise ValueError('process must be an executable name')
    if type(result['preserve_process']) is not bool:raise ValueError('preserve_process must be boolean')
    if result['preserve_process'] and (result['engine']!='source' or not result['read_only']):raise ValueError('preserve_process requires source read_only')
    if type(result['cpu_required']) is not bool:raise ValueError('cpu_required must be boolean')
    if type(result['read_only']) is not bool:raise ValueError('read_only must be boolean')
    if result['read_only'] and result['engine']=='legacy':raise ValueError('legacy engine does not enforce read_only')
    if type(result['novelty_seconds']) is not int or not 30<=result['novelty_seconds']<=3600:raise ValueError('novelty_seconds must be integer in [30,3600]')
    for key in ('allowed_labels','blocked_modules'):
        labels=result[key]
        if not isinstance(labels,list) or len(labels)>100 or any(not isinstance(v,str) or not v.strip() or v!=v.strip() or len(v.encode("utf-16-le",errors="surrogatepass"))>200 or any(ord(ch)<32 or ord(ch)==127 or 0xD800<=ord(ch)<=0xDFFF for ch in v) for v in labels):raise ValueError('invalid '+key)
    if any(word in value.lower() for value in result['allowed_labels'] for word in MUTATION_WORDS):raise ValueError('unsafe allowed_labels')
    if not result['read_only'] and result['blocked_modules']:raise ValueError('blocked_modules requires read_only')
    if 'pmd' in result and (not isinstance(result['pmd'],str) or not result['pmd'] or any(ord(ch)<32 or ord(ch)==127 for ch in result['pmd'])):raise ValueError('invalid pmd')
    if type(result['minutes']) is not int or not 1<=result['minutes']<=1440:raise ValueError('minutes must be a positive integer')
    if 'collection_minutes' in result:
        duration=result['collection_minutes']
        if type(duration) is not int or not result['minutes']<=duration<=1440:
            raise ValueError('collection_minutes must be integer between minutes and 1440')
        if not result['preserve_process'] or result['novelty_seconds'] != 180:
            raise ValueError('collection_minutes requires preserve_process and novelty_seconds=180')
    if type(result['throttle']) is not int or not 0<=result['throttle']<=60000:raise ValueError('throttle must be a nonnegative integer')
    interval=result['sample_interval']
    if type(interval) not in (int,float) or not math.isfinite(interval) or interval < 0.5:raise ValueError('sample_interval must be finite and >= 0.5 seconds')
    rate, ratio = result['memory_growth_rate'], result['memory_growth_ratio']
    if (rate is None) != (ratio is None):raise ValueError('memory growth rate and ratio must be set together')
    if rate is not None:
        if type(rate) not in (int,float) or not math.isfinite(rate) or rate < 0:raise ValueError('memory_growth_rate must be finite and nonnegative')
        if type(ratio) not in (int,float) or not math.isfinite(ratio) or ratio <= 1:raise ValueError('memory_growth_ratio must be finite and > 1')
    if 'business_profile' in result:
        from business_profile import validate_business_profile
        validate_business_profile(result['business_profile'])
        if not result['read_only'] or result['engine'] != 'source' or result['novelty_seconds'] != 180:
            raise ValueError('business_profile requires source read_only and novelty_seconds=180')
    return result

def resolve_cli_settings(root, args):
    config = args.config or root/'fastbot.local.json'
    values = json.loads(config.read_text()) if args.config is not None or config.exists() else {}
    if not isinstance(values, dict):
        raise ValueError('configuration must be an object')
    overrides = {key: value for key, value in vars(args).items()
                 if value is not None and key not in ('dry_run', 'config', 'live_report', 'photo_access', 'camera_access', 'ignore_dev_grayrules_404')}
    if args.bundle_id is not None and args.config is None and args.read_only is not True and args.engine != 'legacy':
        # Reuse only host setup. A different app must not inherit the previous
        # app's executable, business profile or safety policy.
        values = {key: values[key] for key in ('device', 'team', 'pmd') if key in values}
        # prepare_memory_target resolves the real executable before collectors start.
        values.update(monkey=True, read_only=False, process=args.bundle_id)
    return load_settings({**values, **overrides})


def engine_state(state, engine):
    return state / ('source' if engine == 'source' else 'legacy')


def workspace_podfile(engine):
    subspec = 'source' if engine == 'source' else 'fastbot'
    return "platform :ios, '15.0'\nproject 'Fastbot-iOS.xcodeproj'\ntarget 'FastbotRunner' do\n  pod 'fastbot', :path => './', :subspecs => ['%s']\nend\n" % subspec


def monitor_slack(settings):
    if settings.get('monkey') and settings.get('exploration_policy') in ('adaptive','shadow'):
        return 180+min(600,settings['minutes']*30)
    return 180


def make_commands(root,state,results,settings):
    common=['-workspace','Fastbot-iOS.xcworkspace','-scheme','FastbotRunner','-configuration','Release','-destination','platform=iOS,id='+settings['device'],'-derivedDataPath',str(state/'DerivedData')]
    build=['xcodebuild','build-for-testing',*common,'DEVELOPMENT_TEAM='+settings['team'],'PRODUCT_BUNDLE_IDENTIFIER=com.fastbot.local.runner','IPHONEOS_DEPLOYMENT_TARGET=15.0','CODE_SIGN_STYLE=Automatic','CODE_SIGN_IDENTITY=Apple Development']
    test=['xcodebuild','test-without-building',*common,'-resultBundlePath',str(results/'test.xcresult'),'-only-testing:FastbotRunner/FastbotRunner/testFastbot']
    if settings.get('monkey'):
        test.extend(['-test-timeouts-enabled', 'NO'])
    run=[sys.executable,str(root/'tools/js-monitor/monitor.py'),'--pmd',settings['pmd'],'--udid',settings['device'],'--process',settings['process'],'--seconds',str(settings['minutes']*60+monitor_slack(settings)),'--out',str(results/'monitor'),'--run',*test]
    if settings.get('engine', 'source') == 'source':
        at = run.index('--run')
        run[at:at] = ['--source-run-id', results.name, '--source-runner-bundle', 'com.fastbot.local.runner.xctrunner']
    if settings.get('monkey'):
        at = run.index('--run')
        run[at:at] = ['--log-max-mib', '16']
    if settings.get('monkey'):
        run.insert(run.index('--run'), '--allow-quiet-target')
    env={'BUNDLEID':settings['bundle_id'],'duration':str(settings['minutes']),'throttle':str(settings['throttle']), 'FASTBOT_RUN_ID':results.name}
    env.update(FASTBOT_READ_ONLY='1' if settings.get('read_only',True) else '0', FASTBOT_ALLOWED_LABELS=json.dumps(settings.get('allowed_labels',[]),ensure_ascii=False), FASTBOT_BLOCKED_MODULES=json.dumps(settings.get('blocked_modules',[]),ensure_ascii=False), FASTBOT_NOVELTY_SECONDS=str(settings.get('novelty_seconds',180)))
    env.update(FASTBOT_HISTORY='', FASTBOT_SECONDS=str(settings.get('segment_seconds', settings['minutes']*60)))
    env['FASTBOT_EXPLORATION_POLICY'] = settings.get('exploration_policy', 'baseline')
    env['FASTBOT_SEED'] = str(settings.get('seed',42))
    env['FASTBOT_DEV_404'] = '1' if settings.get('ignore_dev_grayrules_404') else '0'
    env['FASTBOT_MICROPHONE_ACCESS'] = 'allow' if __import__('os').environ.get('FASTBOT_ALLOW_MICROPHONE_FOR') == settings['bundle_id'] else 'manual'
    env['FASTBOT_CAMERA_ACCESS'] = settings.get('camera_access','manual')
    env['FASTBOT_PHOTO_ACCESS'] = settings.get('photo_access', 'manual')
    env['FASTBOT_PRESERVE_PROCESS']='1' if settings.get('preserve_process') else '0'
    env['FASTBOT_USE_HOST_PRELAUNCH']='1' if settings.get('monkey') and not settings.get('preserve_process') else '0'
    env["FASTBOT_BUSINESS_PROFILE"]=json.dumps(settings["business_profile"],ensure_ascii=False) if "business_profile" in settings else ""
    return build,run,env

def make_performance_command(root, results, settings):
    return [sys.executable, str(root/'tools/performance/collect.py'), '--pmd', settings['pmd'],
            '--udid', settings['device'], '--process', settings['process'],
            '--interval', str(settings.get('sample_interval', 5)),
            '--seconds', str(settings.get('collection_minutes', settings['minutes']) * 60 + monitor_slack(settings)),
            '--out', str(results/'performance'),
            '--ready-file', str(results/'performance/ready.json')]


def prepare_memory_target(settings, results, lock_fds=()):
    if settings.get('preserve_process'):
        from preserve_process import attach
        return attach(settings,results,lock_fds)
    # Make the target available for DVT warmup before the measured XCTest launch.
    with (results/'performance-prelaunch.log').open('w') as log:
        subprocess.run(['xcrun', 'devicectl', 'device', 'process', 'launch',
                        '--device', settings['device'], '--terminate-existing',
                        '--json-output', str(results/'performance-target.json'), settings['bundle_id']],
                       stdout=log, stderr=subprocess.STDOUT, check=True, timeout=30, pass_fds=lock_fds)

    process = json.loads((results/'performance-target.json').read_text())['result']['process']
    executable = urlparse(process.get('executable', ''))
    name = Path(unquote(executable.path)).name
    if executable.scheme != 'file' or not name or type(process.get('processIdentifier')) is not int:
        raise ValueError('Cannot resolve launched application executable')
    return name


def wait_for_performance_ready(process, path, timeout=45):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if path.exists():
            ready = json.loads(path.read_text())
            if (not ready.get('startedAt') or type(ready.get('pid')) is not int or ready['pid'] <= 0):
                raise OSError('Invalid memory readiness acknowledgement')
            return ready
        if process.poll() is not None:
            raise OSError('Memory collector exited before producing a valid target sample')
        time.sleep(.1)
    raise OSError('Memory collector did not become ready within %s seconds' % timeout)


def live_report_state(results, **fields):
    state = results/'live-run.json'
    try:
        old = json.loads(state.read_text()) if state.exists() else {}
        temporary = state.with_suffix('.tmp')
        temporary.write_text(json.dumps({**old, **fields}))
        temporary.replace(state)
    except (OSError, ValueError):
        # Live presentation must never affect the workload's exit code.
        return False
    return True


def start_live_report(root, results, settings):
    import select
    if not live_report_state(results, phase='preparing', engine=settings['engine'],
                             sampleIntervalSeconds=settings['sample_interval'],
                             startedAt=datetime.datetime.now(datetime.timezone.utc).isoformat()):
        print('Live report unavailable: could not write run metadata', file=sys.stderr)
        return
    command = [sys.executable, '-B', str(root/'tools/live_report.py'), str(results)]
    if settings['engine'] == 'source':
        command.extend(['--device', settings['device']])
    try:
        viewer = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                                  start_new_session=True, close_fds=True, text=True)
        with viewer.stdout:
            ready, _, _ = select.select([viewer.stdout], [], [], 5)
            url = viewer.stdout.readline().strip() if ready else ''
        if url.startswith('http://127.0.0.1:'):
            print('Live report: '+url, flush=True)
            return
        if viewer.poll() is None:
            viewer.terminate()
            viewer.wait(timeout=2)
    except (OSError, subprocess.SubprocessError):
        pass
    print('Live report unavailable: local preview did not start', file=sys.stderr)


def run_measurement(root, results, settings, run, env, cwd):
    from performance.collect import stop_child, wait_for_cpu_tail
    from host_device_lock import inherited_device_fds
    from performance.report import generate_report
    perf = monitor = None
    now = lambda: datetime.datetime.now(datetime.timezone.utc).isoformat()
    summary = {'startedAt': now(), 'platform': 'ios', 'run_id': results.name, 'device': settings['device'],
               'bundleId': settings['bundle_id'], 'process': settings['process'],
               'preserveProcess':settings.get('preserve_process',False), 'engine': settings.get('engine','source'), 'treeSource': 'xctest-accessibility' if settings.get('engine','source') == 'source' else 'legacy-visual',
               'cpuRequired':settings.get('cpu_required',True),'sampleIntervalSeconds': settings['sample_interval'],
               'memoryGrowthThresholds': ({'slopeMiBPerMin':settings['memory_growth_rate'], 'peakOverBaselineRatio':settings['memory_growth_ratio']} if settings.get('memory_growth_rate') is not None else None),
               'monitorReport': str(results/'monitor/report.json'), 'results': str(results)}
    if settings.get('monkey'):
        summary['mode'] = 'monkey'
        summary['explorationPolicy'] = settings.get('exploration_policy','baseline')
        summary['appVersion'] = settings.get('app_version')
        summary['seed'] = settings.get('seed',42)
    code = 1
    from native_crash import snapshot as native_snapshot, finish as finish_native
    native_baseline = None
    native_started = summary['startedAt']
    has_live_report = (results/'live-run.json').is_file()
    if has_live_report:
        live_report_state(results, phase='starting', startedAt=summary['startedAt'])
    try:
        try:
            native_baseline = native_snapshot(settings, results/'native-crash/baseline', env)
        except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError) as exc:
            summary['nativeBaselineError'] = str(exc)
        # Boundary includes prelaunch/restarts, not merely the final process PID.
        native_started = now()
        actual_process = prepare_memory_target(settings, results, inherited_device_fds(env))
        if actual_process:
            summary['configuredProcess'] = settings['process']
            settings = {**settings, 'process': actual_process}
            summary['process'] = actual_process
            run = list(run)
            if '--process' in run:
                run[run.index('--process') + 1] = actual_process
        from native_crash import record_target_identity
        try:record_target_identity(settings,results,now())
        except (OSError,ValueError,KeyError,TypeError) as exc:summary['nativeTargetIdentityError']=str(exc)
        with (results/'performance-launch.log').open('w') as perf_log:
            perf = subprocess.Popen(make_performance_command(root, results, settings),
                                    stdout=perf_log, stderr=subprocess.STDOUT, start_new_session=True,env=env,pass_fds=inherited_device_fds(env))
            summary['memoryReady'] = wait_for_performance_ready(perf, results/'performance/ready.json')
            collection_deadline=time.monotonic()+settings.get('collection_minutes',settings['minutes'])*60
            monitor = subprocess.Popen(run, cwd=cwd, env=env, start_new_session=True, pass_fds=inherited_device_fds(env))
            if has_live_report:
                live_report_state(results, phase='running')
            if settings.get('exploration_policy') == 'adaptive':
                from adaptive_exploration import wait_with_feedback
                code = wait_with_feedback(monitor, results, settings, inherited_device_fds(env))
            else:
                code = monitor.wait()
            summary['workloadEndedAt']=now()
            if has_live_report:
                phase = 'observation_only' if 'collection_minutes' in settings and code != 130 else 'finalizing'
                live_report_state(results, phase=phase)
            if 'collection_minutes' in settings and code != 130:
                from endurance import wait_for_collection
                summary['collectionRequestedSeconds']=settings['collection_minutes']*60
                summary['observationStartedAt']=now()
                summary['collection']={'status':'running','phase':'observation_only'}
                summary['collection']=wait_for_collection(perf,results,collection_deadline,
                    summary['memoryReady']['pid'],max_gap=max(30,settings['sample_interval']*3))
                if summary['collection']['status']!='duration_reached' and code==0:code=6
            require_memory_tail = settings.get('monkey', False)
            if (code == 0 or require_memory_tail) and settings.get('cpu_required', True):
                expected_pid = summary['memoryReady']['pid'] if settings.get('preserve_process') else None
                tail = wait_for_cpu_tail(perf, results/'performance/samples.jsonl',
                                         summary['workloadEndedAt'], expected_pid,
                                         timeout=max(5, 2 * settings['sample_interval']),
                                         require_memory=require_memory_tail)
                summary['cpuTail'] = {'status': 'covered' if tail else 'missing', 'sampleAt': tail}
                if require_memory_tail:
                    summary['memoryTail'] = dict(summary['cpuTail'])

    except KeyboardInterrupt:
        code = 130
        summary['reason'] = 'interrupted'
        if summary.get('collection',{}).get('status')=='running':summary['collection']['status']='interrupted'
    except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError) as exc:
        summary['error'] = str(exc)
        if code==0:code=1
        if summary.get('collection',{}).get('status')=='running':summary['collection'].update(status='failed',error=str(exc))
    finally:
        # Every launched collector is owned by this run and cleaned up before reporting.
        stop_child(monitor, timeout=30)
        stop_child(perf, timeout=10)
        native_ended = now()
        summary['nativeCrashWindow']={'startedAt':native_started,'endedAt':native_ended}
        try:
            summary['nativeCrash'] = finish_native(settings, results, env, native_baseline, native_started, native_ended,
                                                   settle_seconds=10 if native_baseline is not None else 0)
        except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError) as exc:
            summary['nativeCrash']={'status':'not_evaluated','collection':'incomplete','errors':[{'reason':str(exc)}]}
        except KeyboardInterrupt:
            code=130
            summary['nativeCrash']={'status':'not_evaluated','collection':'incomplete','interrupted':True}
        if summary['nativeCrash'].get('interrupted'):code=130
        summary['nativeCrashReport'] = str(results/'native-crash/summary.json')
        summary['cleanup']={'scope':'owned_host_processes','monitor_stopped':monitor is None or monitor.poll() is not None,'performance_collector_stopped':perf is None or perf.poll() is not None}
        summary.update(endedAt=now(), monitorExitCode=code,
                       performanceCollectorExitCode=perf.returncode if perf else None, workloadExitCode=code, exitCode=code)
        if settings.get('engine') == 'source':
            from source_evidence import export_source_evidence
            try:
                summary['exploration'] = export_source_evidence(results, settings['device'])
                from source_evidence import exploration_quality
                quality=exploration_quality(summary['exploration'], 'business_profile' in settings)
                summary['exploration_quality']=quality
                summary['exploration']['exploration_quality']=quality
                (results/'exploration/summary.json').write_text(json.dumps(summary['exploration'],ensure_ascii=False,indent=2))
                if code == 0 and (summary['exploration'].get('evidenceStatus') != 'complete' or summary['exploration'].get('completed') is not True or ('business_profile' in settings and quality.get('passed') is not True)): code = 7
                summary['exitCode']=code
                summary['explorationReport'] = str(results/'exploration/summary.json')
                if settings.get('monkey'):
                    from exploration_metrics import measure
                    summary['explorationMetrics'] = measure(results, summary['exploration'])
                    (results/'exploration/metrics.json').write_text(json.dumps(summary['explorationMetrics'],indent=2))
            except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError) as exc:
                summary['explorationEvidenceError'] = str(exc)
                if code == 0: code = 7
                summary['exitCode'] = code
        (results/'run-summary.json').write_text(json.dumps(summary, indent=2))
        try:
            generate_report(results)
            performance = json.loads((results/'performance/summary.json').read_text())
            # A successful test with insufficient memory data is not a successful measurement.
            quality = performance.get('quality', {})
            state = quality.get('status') if isinstance(quality, dict) else quality
            cpu_ok = (performance.get('cpu', {}).get('quality') == 'ok' and
                      summary.get('cpuTail', {}).get('status') == 'covered')
            if code == 0 and (state != 'ok' or (settings.get('cpu_required', True) and not cpu_ok)):
                code = 6
            summary.update(exitCode=code, performanceReport=str(results/'performance/summary.json'),
                           htmlReport=str(results/'report.html'))
            (results/'run-summary.json').write_text(json.dumps(summary, indent=2))
            generate_report(results)
        except (OSError, ValueError, TypeError) as exc:
            if code == 0:
                code = 7
            summary.update(exitCode=code, reportError=str(exc))
        if code == 0 and summary['nativeCrash'].get('status') != 'passed':
            code=7
            summary['exitCode']=code
        from acceptance import ios_acceptance
        def evidence_file(path):
            try:
                value=json.loads(path.read_text())
                return value if isinstance(value,dict) else {}
            except (OSError,ValueError):
                return {}
        monitor_evidence=evidence_file(results/'monitor/report.json')
        performance_evidence=evidence_file(results/'performance/summary.json')
        summary['acceptance']=ios_acceptance(settings,summary,monitor_evidence,performance_evidence)
        if settings.get('read_only') is True and code == 0:
            result=summary['acceptance']
            required=result['gates'] if 'business_profile' in settings else {k:v for k,v in result['gates'].items() if k!='exploration'}
            if any(v['status']!='passed' for v in required.values()):
                code=7
                summary['exitCode']=code
                summary['acceptance']=ios_acceptance(settings,summary,monitor_evidence,performance_evidence)
        if settings.get('monkey') and code == 0 and not summary['acceptance']['tool_acceptance']['passed']:
            code = 7
            summary['exitCode'] = code
            summary['acceptance'] = ios_acceptance(settings, summary, monitor_evidence, performance_evidence)
        if settings.get('monkey') and settings.get('exploration_policy') in ('adaptive','frontier','shadow'):
            from exploration_admission import evaluate as evaluate_stage
            summary['explorationAdmission']=evaluate_stage(summary, settings.get('segment_seconds',settings['minutes']*60))
            (results/'exploration-admission.json').write_text(json.dumps(summary['explorationAdmission'],indent=2))
        (results/'acceptance.json').write_text(json.dumps(summary['acceptance'],ensure_ascii=False,indent=2))
        (results/'run-summary.json').write_text(json.dumps(summary, indent=2))
        try:
            generate_report(results)
        except (OSError, ValueError, TypeError) as exc:
            if code == 0: code=7
            summary.update(exitCode=code,reportError=str(exc))
            summary['acceptance']=ios_acceptance(settings,summary,monitor_evidence,{})
            if 'explorationAdmission' in summary:
                summary['explorationAdmission']=evaluate_stage(summary, settings.get('segment_seconds',settings['minutes']*60))
                (results/'exploration-admission.json').write_text(json.dumps(summary['explorationAdmission'],indent=2))
            (results/'acceptance.json').write_text(json.dumps(summary['acceptance'],ensure_ascii=False,indent=2))
            (results/'run-summary.json').write_text(json.dumps(summary,indent=2))
            (results/'report.html').write_text('<!doctype html><meta charset="utf-8"><title>报告生成未完成</title><p>报告生成未完成，请查看<a href="acceptance.json">统一验收结果</a>和<a href="run-summary.json">运行记录</a>。</p>')
    print(json.dumps(summary, ensure_ascii=False), flush=True)
    return code


def main():
    root=Path(__file__).resolve().parent.parent
    p=argparse.ArgumentParser(description=__doc__)
    for opt in ('device','bundle-id','process','team','pmd'):p.add_argument('--'+opt)
    p.add_argument('--minutes',type=int);p.add_argument('--throttle',type=int)
    p.add_argument('--sample-interval',type=float)
    p.add_argument('--memory-growth-rate',type=float)
    p.add_argument('--memory-growth-ratio',type=float)
    p.add_argument('--engine',choices=['source','legacy'])
    p.add_argument('--cpu-required',action=argparse.BooleanOptionalAction,default=None)
    p.add_argument('--read-only',action=argparse.BooleanOptionalAction,default=None)
    p.add_argument('--novelty-seconds',type=int)
    p.add_argument('--config',type=Path)
    p.add_argument('--exploration-policy', choices=['baseline', 'region', 'shadow', 'frontier', 'adaptive'])
    p.add_argument('--seed',type=int,help='Native Reuse random seed, default 42')
    p.add_argument('--expected-version',help='Require exact installed version+build before launching')
    p.add_argument('--memory-context', help='Opaque account/permission test-environment identifier; omitted means no cross-run memory')
    p.add_argument('--ignore-dev-grayrules-404',action='store_true')
    p.add_argument('--camera-access', choices=['manual','allow'], default='manual')
    p.add_argument('--photo-access', choices=['manual', 'full'], default='manual',
                   help='Grant full library access only on the target app’s system photo prompt')
    p.add_argument('--live-report',action='store_true',help='Print a loopback link for this run’s live and final reports')
    p.add_argument('--dry-run',action='store_true',help='Print resolved commands without changing files or devices')
    a=p.parse_args()
    try:
        settings=resolve_cli_settings(root,a)
        if a.photo_access == 'full' and (settings.get('read_only', True) or settings['engine'] != 'source'):
            p.error('--photo-access full requires a non-read-only source run')
        if a.camera_access=='allow' and not settings.get('monkey'):
            p.error('--camera-access allow requires source Monkey')
        if a.ignore_dev_grayrules_404 and (not settings.get('monkey') or
                settings.get('bundle_id')!='org.reactjs.native.example.xlb.test' or not settings.get('expected_version')):
            p.error('known development overlay requires pinned xlb test Monkey')
        settings['ignore_dev_grayrules_404']=a.ignore_dev_grayrules_404
        settings['camera_access']=a.camera_access
        settings['photo_access'] = a.photo_access
    except (ValueError,OSError) as e:p.error(str(e))
    state=root/'.fastbot';build_state=engine_state(state,settings['engine']);workspace=build_state/'workspace'
    stamp=datetime.datetime.now().strftime('%Y%m%d-%H%M%S')+'-'+uuid.uuid4().hex[:6]
    results=state/'results'/stamp
    configured_pmd=settings.get('pmd')
    settings['pmd']=configured_pmd or shutil.which('pymobiledevice3') or str(state/'venv/bin/pymobiledevice3')
    build,run,extra_env=make_commands(root,build_state,results,settings)
    if a.dry_run:
        print(json.dumps({'cwd':str(workspace),'build':build,'run':run,'environment':extra_env,'performance':make_performance_command(root,results,settings)},indent=2));return 0
    results.mkdir(parents=True)
    from run_provenance import pin_inputs, verify_media_policy
    pin_inputs(root,results,settings)
    print('Results: '+str(results),flush=True)
    if a.live_report:
        start_live_report(root, results, settings)
    def execute(command,log,**kwargs):
        print('Stage: '+log.name,flush=True)
        with log.open('w') as f:
            code=subprocess.call(command,stdout=f,stderr=subprocess.STDOUT,pass_fds=device_lock.inherited_fds if device_lock is not None else (),**kwargs)
        if code:raise RuntimeError(str(log)+' (exit '+str(code)+')')
    device_lock=None
    old_term=signal.getsignal(signal.SIGTERM)
    def terminate(signum,frame):raise KeyboardInterrupt()
    signal.signal(signal.SIGTERM,terminate)
    try:
        from host_device_lock import HostDeviceLock
        device_lock=HostDeviceLock('ios',settings['device'],stamp).acquire()
        # Serialize builds and device use by this entry point.
        import fcntl
        lock=(state/'run.lock').open('w')
        fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
        if not Path(settings['pmd']).is_file():
            if configured_pmd:raise RuntimeError('Configured pymobiledevice3 executable does not exist')
            execute([sys.executable,'-m','venv',str(state/'venv')],results/'setup-venv.log')
            execute([str(state/'venv/bin/pip'),'install','pymobiledevice3==11.40.2'],results/'setup-dependencies.log')
        # A local-only workspace excludes the optional injected stub and its remote dependencies.
        # Replace the source tree so removed native files cannot linger in the
        # reusable Xcode workspace and be picked up by the pod source glob.
        staged_source = workspace/'SourceEngine'
        if staged_source.exists():
            shutil.rmtree(staged_source)
        shutil.copytree(root/'Fastbot-iOS',workspace,dirs_exist_ok=True,ignore=shutil.ignore_patterns('Pods','build','*.xcworkspace','*.xcuserdatad','xcuserdata'))
        (workspace/'Podfile').write_text(workspace_podfile(settings['engine']))
        shutil.copy2(root/'LICENSE',build_state/'LICENSE')
        execute(['pod','install','--no-repo-update'],results/'pods.log',cwd=workspace)
        env={**os.environ,**extra_env,'FASTBOT_DEVICE_LOCK_FD':str(device_lock.fd)}
        execute(build,results/'build.log',cwd=workspace,env=env)
        if settings.get('monkey'):
            verify_media_policy(build_state/'DerivedData/Build/Products',results)
        # Collect performance before the log monitor starts Fastbot and launches the target.
        if settings.get('expected_version') or settings.get('monkey'):
            from adaptive_exploration import installed_version
            try:
                settings['app_version'] = installed_version(settings, device_lock.inherited_fds)
            except (OSError, ValueError, KeyError, subprocess.SubprocessError):
                settings['app_version'] = None
            if settings.get('expected_version') and settings['app_version'] != settings['expected_version']:
                raise RuntimeError('Installed application identity or version does not match the pinned test build')
        if settings.get('exploration_policy') == 'adaptive':
            from adaptive_exploration import run_segments
            def execute_segment(current, segment_env, remaining):
                if current != results and installed_version(settings, device_lock.inherited_fds) != settings['app_version']:
                    raise RuntimeError('Test build changed during recovery')
                segment = dict(settings, segment_seconds=remaining)
                pin_inputs(root, current, segment)
                if current != results:
                    shutil.copy2(results/'media-policy.json', current/'media-policy.json')
                _, workload, _ = make_commands(root, build_state, current, segment)
                return run_measurement(root, current, segment, workload, segment_env, workspace)
            result = run_segments(root, results, settings, env, execute_segment)
            from performance.report import generate_report
            try:
                generate_report(results)
            except Exception as error:
                print('Segment report refresh failed: '+str(error), file=sys.stderr)
                return result or 7
            return result
        return run_measurement(root, results, settings, run, env, workspace)
    except (OSError,RuntimeError,ValueError) as e:
        write_startup_failure(results,settings,1,str(e))
        print('Fastbot failed: '+str(e),file=sys.stderr);return 1
    except KeyboardInterrupt:
        write_startup_failure(results,settings,130,'interrupted before measurement completed')
        print('Fastbot interrupted; check device state.',file=sys.stderr);return 130
    finally:
        signal.signal(signal.SIGTERM,old_term)
        if device_lock is not None:device_lock.release()
def write_startup_failure(results, settings, code, error):
    from acceptance import ios_acceptance
    summary=dict(run_id=results.name,platform='ios',exitCode=code,error=error,
                 cleanup={'scope':'startup failure; device restoration not established'})
    summary['acceptance']=ios_acceptance(settings,summary,{}, {})
    (results/'acceptance.json').write_text(json.dumps(summary['acceptance'],ensure_ascii=False,indent=2))
    (results/'run-summary.json').write_text(json.dumps(summary,ensure_ascii=False,indent=2))


if __name__=='__main__':raise SystemExit(main())
