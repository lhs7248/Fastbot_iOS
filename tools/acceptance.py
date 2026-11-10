"""Versioned cross-platform acceptance. Observes evidence; never drives a device.

This file is kept identical in both repositories. Platform collectors normalize
their evidence before evaluation. A missing observation is never a passed gate.
"""
import math
import datetime
import re

STATUSES = {'passed', 'failed', 'not_evaluated', 'not_configured', 'not_supported'}


def number(value):
    return type(value) in (int, float) and math.isfinite(value) and value >= 0


def count(value):
    return type(value) is int and value >= 0


def labels(value):
    return (isinstance(value, list) and all(isinstance(v, str) and v for v in value)
            and len(value) == len(set(value)))


def gate(status, reason='', **evidence):
    return dict(status=status, required=True, reason=reason, **evidence)


def observed(value):
    if type(value) is not bool:
        return gate('not_evaluated', 'missing_or_invalid_observation')
    return gate('passed' if value else 'failed')


def conjunction(*values):
    if any(value is False for value in values):
        return False
    return True if all(value is True for value in values) else None


def empty_list(value):
    return not value if isinstance(value, list) else None


def state(value, passed, failed):
    return True if value == passed else (False if value in failed else None)


def native_runtime(text):
    """Android device monotonic lifecycle interval, excluding adb startup/teardown."""
    if text.count('READONLY_PROGRESS_START') != 1 or text.count('READONLY_PROGRESS_END') != 1:
        return None
    starts = list(re.finditer(r'READONLY_PROGRESS_START at_ms=[0-9]+ uptime_ms=([0-9]{1,19})[ \t\r]*$', text, re.M))
    ends = list(re.finditer(r'READONLY_PROGRESS_END at_ms=[0-9]+ uptime_ms=([0-9]{1,19})[ \t\r]*$', text, re.M))
    if len(starts) != 1 or len(ends) != 1 or ends[0].start() <= starts[0].start():
        return None
    begin, end = int(starts[0][1]), int(ends[0][1])
    if max(begin, end) > 9223372036854775807:
        return None
    elapsed = end - begin
    return elapsed / 1000 if elapsed >= 0 else None


def exploration_gate(profile, configured, quality):
    if profile != 'business_readonly':
        return gate('not_configured', 'business_readonly_profile_not_configured')
    c, q = configured, quality
    valid_config = (isinstance(c, dict) and c.get('read_only') is True
                    and number(c.get('seconds')) and c['seconds'] > 0
                    and number(c.get('idle_seconds')) and c['idle_seconds'] > 0
                    and count(c.get('minimum_pages')) and c['minimum_pages'] > 0
                    and count(c.get('minimum_details')) and c['minimum_details'] > 0
                    and type(c.get('require_catalogue')) is bool
                    and labels(c.get('blocked_modules')))
    if not valid_config or not isinstance(q, dict):
        return gate('not_evaluated', 'missing_or_invalid_configuration_or_quality')
    valid_quality = (type(q.get('passed')) is bool and isinstance(q.get('reasons'), list)
                     and labels(q.get('business_pages'))
                     and all(count(q.get(k)) for k in ('verified_detail_arrivals',
                             'distinct_detail_states', 'native_catalogue_reentries'))
                     and all(number(q.get(k)) for k in ('max_business_idle_seconds',
                             'max_novelty_idle_seconds', 'idle_limit_seconds', 'novelty_limit_seconds'))
                     and type(q.get('exclusion_runtime_verified')) is bool
                     and labels(q.get('executed_excluded_modules'))
                     and labels(q.get('excluded_modules')))
    if not valid_quality:
        return gate('not_evaluated', 'missing_or_invalid_quality_evidence')
    passed = (q['passed'] and not q['reasons']
              and len(q['business_pages']) >= c['minimum_pages']
              and q['verified_detail_arrivals'] >= q['distinct_detail_states'] >= c['minimum_details']
              and (not c['require_catalogue'] or q['native_catalogue_reentries'] > 0)
              and q['idle_limit_seconds'] == q['novelty_limit_seconds'] == c['idle_seconds']
              and q['max_business_idle_seconds'] < c['idle_seconds']
              and q['max_novelty_idle_seconds'] < c['idle_seconds']
              and q['exclusion_runtime_verified']
              and set(q['excluded_modules']) == set(c['blocked_modules'])
              and not q['executed_excluded_modules'])
    return gate('passed' if passed else 'failed', '' if passed else 'business_depth_or_continuity_failed',
                measured=q, configured=c)


def evaluate(evidence):
    """Return honest gate states from normalized, run-scoped observations."""
    e = evidence if isinstance(evidence, dict) else {}
    c = e.get('configured') if isinstance(e.get('configured'), dict) else {}
    gates = {key: observed(e.get(key)) for key in
             ('execution', 'read_only', 'cleanup', 'evidence', 'stability')}
    actual, required = e.get('duration_seconds'), c.get('seconds')
    if not number(actual) or not number(required) or required <= 0:
        gates['duration'] = gate('not_evaluated', 'missing_or_invalid_duration')
    else:
        gates['duration'] = gate('passed' if actual >= required else 'failed',
                                 actual_seconds=actual, required_seconds=required)
    gates['exploration'] = exploration_gate(e.get('profile'), c, e.get('exploration'))
    supplemental = e.get('supplemental_stress')
    if (not isinstance(supplemental, dict) or not isinstance(supplemental.get('status'), str)
            or supplemental['status'] not in STATUSES
            or type(supplemental.get('required')) is not bool):
        supplemental = dict(status='not_evaluated', required=True,
                            reason='missing_or_invalid_supplemental_stress_evidence')
    else:
        supplemental = dict(supplemental)
    required_gates = dict(gates)
    if e.get('platform') == 'ios' and e.get('profile') == 'monkey':
        gates['read_only'] = gate('not_configured', 'interactive_monkey')
        required_gates.pop('read_only')
        required_gates.pop('exploration')
    if supplemental['required']:
        required_gates['supplemental_stress'] = supplemental
    failed = sorted(k for k, v in required_gates.items() if v['status'] == 'failed')
    incomplete = sorted(k for k, v in required_gates.items() if v['status'] not in ('passed', 'failed'))
    passed = not failed and not incomplete
    apm = e.get('apm') if isinstance(e.get('apm'), dict) else {}
    return dict(schema_version=1, platform=e.get('platform'), run_id=e.get('run_id'),
                profile=e.get('profile'), gates=gates,
                tool_acceptance=dict(status='passed' if passed else ('failed' if failed else 'not_evaluated'),
                                     passed=passed, failed_gates=failed, incomplete_gates=incomplete),
                supplemental_stress=supplemental,
                fixed_business_checks=e.get('fixed_business_checks', {'status': 'not_configured'}),
                performance=e.get('performance', {'status': 'not_evaluated'}),
                apm={name: apm.get(name, dict(client_status='not_observed', server_receipt='not_verified'))
                     for name in ('qingniao', 'sentry')},
                business_correctness='not_verified')


def metric_observation(metric,interval,duration,cpu=False):
    if not isinstance(metric,dict):return None
    status=metric.get('status',metric.get('quality'))
    if status in ('failed','incomplete','unavailable'):return False
    if status!='ok':return None
    expected=max(1,math.floor(duration/interval)+(0 if cpu else 1))
    valid=(count(metric.get('expectedSampleCount')) and metric['expectedSampleCount']==expected
           and count(metric.get('validSampleCount')) and metric['validSampleCount']>=max(2 if cpu else 3,expected)
           and metric.get('coverage')==1 and number(metric.get('maxGapSeconds')) and metric['maxGapSeconds']<=interval*1.5
           and isinstance(metric.get('segments'),list) and bool(metric['segments'])
           and number(metric.get('durationSeconds')) and abs(metric['durationSeconds']-duration)<.1)
    return True if valid else None

def android_system_observations(c,r):
    q=r.get('systemPerformance')
    if not isinstance(q,dict):return None,None
    try:
        instant=lambda value:datetime.datetime.fromisoformat(value.replace('Z','+00:00'))
        begin,end=instant(q['startedAt']),instant(q['endedAt'])
        interval,duration=q['intervalSeconds'],q['durationSeconds']
        if (type(q.get('schema_version')) is not int or q['schema_version']!=1 or q.get('run_id')!=r.get('run_id')
                or q.get('package')!=c.get('package') or not c.get('package') or q.get('device')!=c.get('serial')
                or not number(interval) or interval<=0 or interval!=c.get('sample_interval_seconds',5)
                or not number(duration) or duration<=0 or begin.utcoffset() is None or end.utcoffset() is None
                or abs((end-begin).total_seconds()-duration)>.1
                or not instant(r['started_at'])<=begin<=end<=instant(r['ended_at'])):return None,None
        stages=[item for item in r['stages'] if item.get('name') in ('fastbot','monkey')]
        if not stages or any(not begin<=instant(item['started_at'])<=instant(item['ended_at'])<=end for item in stages):return None,None
        def metric(kind,is_cpu):
            try:
                evidence=q.get(kind,{})
                own_begin,own_end=instant(evidence['startedAt']),instant(evidence['endedAt'])
                own_duration=evidence['durationSeconds']
                if (not begin<=own_begin<=own_end<=end or not number(own_duration) or own_duration<=0
                        or abs((own_end-own_begin).total_seconds()-own_duration)>.1
                        or any(not own_begin<=instant(item['started_at'])<=instant(item['ended_at'])<=own_end for item in stages)):return None
                return metric_observation(evidence,interval,own_duration,is_cpu)
            except (KeyError,ValueError,TypeError,AttributeError,OverflowError):return None
        memory=metric('memory',False)
        cpu=metric('cpu',True)
        if q.get('memory',{}).get('chronological') is not True:memory=None
        if q.get('cpu',{}).get('chronological') is not True:cpu=None
        return memory,cpu
    except (KeyError,ValueError,TypeError,AttributeError,OverflowError):return None,None

def ios_cpu_observation(c,r,p):
    cpu=p.get('cpu')
    if not isinstance(cpu,dict):return None
    if cpu.get('quality')!='ok':return state(cpu.get('quality'),'ok',['failed','incomplete','unavailable'])
    try:
        instant=lambda value:datetime.datetime.fromisoformat(value.replace('Z','+00:00'))
        collector=p['collector'];interval=p['intervalSeconds'];duration=p['durationSeconds']
        if (p.get('run_id')!=r.get('run_id') or p.get('process')!=r.get('process') or p.get('bundleId')!=c.get('bundle_id')
                or not c.get('bundle_id') or collector.get('device')!=c.get('device') or not c.get('device')
                or collector.get('process')!=r.get('process') or not number(interval) or interval<=0
                or not number(duration) or duration<=0
                or not instant(collector['startedAt'])<=instant(r['memoryReady']['startedAt'])<=instant(r['workloadEndedAt'])<=instant(collector['endedAt'])
                or cpu.get('definition')!='one_core_100_percent'):return None
        return metric_observation(cpu,interval,duration,True)
    except (KeyError,ValueError,TypeError,AttributeError,OverflowError):return None


def android_acceptance(config, report):
    """Normalize the Android host's run-scoped report, not historical totals."""
    c, r = config, report
    readonly = r.get('fastbot_readonly', {})
    readonly = readonly if isinstance(readonly, dict) else {}
    runtime = r.get('fastbot_runtime', {})
    runtime = runtime if isinstance(runtime, dict) else {}
    stages = r.get('stages')
    monkey = [s for s in stages if isinstance(s, dict) and s.get('name') == 'monkey'] if isinstance(stages, list) else []
    monkey_result = (state(monkey[0].get('status'), 'completed', ['failed'])
                     if len(monkey) == 1 else None)
    code = r.get('exit_code')
    proposals = readonly.get('native_model_proposals')
    quality = r.get('exploration_quality')
    quality = quality if isinstance(quality, dict) else {}
    excluded, expected = quality.get('excluded_modules'), c.get('blocked_modules')
    exclusions = conjunction(quality.get('exclusion_runtime_verified'),
        set(excluded) == set(expected) if labels(excluded) and labels(expected) else None,
        empty_list(quality.get('executed_excluded_modules')))
    memory_observation,cpu_observation=android_system_observations(c,r)
    cpu_required=c.get('cpu_required',True) is not False
    measurement=conjunction(memory_observation,cpu_observation if cpu_required else True)
    normalized = dict(platform='android', run_id=r.get('run_id'),
        profile='business_readonly' if c.get('read_only') is True else 'unrestricted',
        configured=dict(seconds=c.get('fastbot_minutes') * 60 if count(c.get('fastbot_minutes')) else None,
                        idle_seconds=c.get('business_idle_seconds'), minimum_pages=c.get('minimum_business_pages'),
                        minimum_details=c.get('minimum_detail_visits'), require_catalogue=c.get('require_catalogue_reentry'),
                        blocked_modules=sorted(set(c['blocked_modules'])) if labels(c.get('blocked_modules')) else c.get('blocked_modules'),
                        read_only=c.get('read_only')),
        execution=conjunction(state(r.get('execution'), 'completed', ['failed', 'cancelled']),
                              code == 0 if type(code) is int else None),
        duration_seconds=runtime.get('actual_seconds'),
        read_only=conjunction(c.get('read_only'), c.get('monkey_profile') == 'navigation',
                              readonly.get('guard_started'), readonly.get('only_safe_fuzz_keys'),
                              readonly.get('business_exploration_observed'),
                              proposals > 0 if count(proposals) else None, exclusions),
        exploration=r.get('exploration_quality'),
        cleanup=conjunction(state(r.get('cleanup'), 'restored', ['failed']), empty_list(r.get('cleanup_errors'))),
        evidence=conjunction(state(r.get('collection'), 'collected', ['partial']), empty_list(r.get('collection_errors')),measurement),
        stability=conjunction(empty_list(r.get('findings')),
                              state(r.get('collection'), 'collected', ['partial']),
                              empty_list(r.get('collection_errors'))),
        supplemental_stress=dict(status=observed(monkey_result)['status'], required=True,
                                 mode=c.get('monkey_profile'), scope='sequential Android navigation Monkey'),
        apm=r.get('apm'),
        fixed_business_checks=dict(status={'passed':'passed','failed':'failed'}.get(r.get('business_checks'), 'not_configured'),
                                   scope='configured verify hook only'),
        performance=dict(status=observed(measurement)['status'],memory=observed(memory_observation),cpu=observed(cpu_observation),
                         cpu_required=cpu_required,full_metrics_passed=cpu_required and memory_observation is True and cpu_observation is True,
                         scope='memory_and_cpu' if cpu_required else 'explicit_memory_only; CPU not established'))
    return evaluate(normalized)


def ios_native_observation(config, report, native):
    """Bind collector provenance to this target/run before considering a verdict."""
    c,r,n=config,report,native
    window=r.get('nativeCrashWindow')
    if not isinstance(window,dict):return None
    try:
        def instant(value):
            parsed=datetime.datetime.fromisoformat(value.replace('Z','+00:00'))
            if parsed.utcoffset() is None:raise ValueError('timezone missing')
            return parsed
        if not (isinstance(r.get('run_id'),str) and r['run_id'] and n.get('run_id')==r['run_id']
                and isinstance(c.get('bundle_id'),str) and n.get('bundleId')==c['bundle_id']==r.get('bundleId')
                and isinstance(r.get('process'),str) and r['process'] and n.get('process')==r['process']
                and n.get('startedAt')==window.get('startedAt') and n.get('endedAt')==window.get('endedAt')
                and instant(r['startedAt'])<=instant(n['startedAt'])<=instant(n['endedAt'])<=instant(r['endedAt'])
                and type(n.get('schema_version')) is int and n['schema_version']==1
                and n.get('provenance')=='pymobiledevice3 CrashReportsManager.afc read-only snapshot'
                and n.get('rawEvidence')=='native-crash/'
                and isinstance(n.get('findings'),list) and isinstance(n.get('errors'),list)):
            return None
    except (ValueError,TypeError,KeyError,AttributeError,OverflowError):return None
    if n.get('status')=='failed' and n['findings']:return False
    if (n.get('status')=='passed' and n.get('collection')=='complete' and not n['findings'] and not n['errors']
            and count(n.get('baselineCount')) and count(n.get('postCount'))
            and n.get('postSnapshotCount')==2 and type(n.get('postSnapshotCount')) is int
            and number(n.get('settleSeconds')) and n['settleSeconds']>=10):return True
    return None


def ios_acceptance(config, report, monitor, performance):
    """Normalize iOS observations while retaining its narrower stability scope."""
    c, r = config, report
    monkey = c.get('monkey') is True
    source = r.get('exploration') if isinstance(r.get('exploration'), dict) else {}
    profile = c.get('business_profile') if isinstance(c.get('business_profile'), dict) else {}
    quality = source.get('exploration_quality')
    quality = dict(quality) if isinstance(quality, dict) else {}
    pages, ids = quality.get('business_pages'), quality.get('business_page_ids')
    quality['business_pages'] = ids if count(pages) and labels(ids) and pages == len(ids) else None
    if source.get('business_profile_configured') is not True:
        quality['passed'] = False
    cleanup = r.get('cleanup') if isinstance(r.get('cleanup'), dict) else {}
    monitor = monitor if isinstance(monitor, dict) else {}
    performance = performance if isinstance(performance, dict) else {}
    memory = performance.get('quality')
    memory = memory.get('status') if isinstance(memory, dict) else memory
    source_complete = conjunction(state(source.get('evidenceStatus'), 'complete', ['partial', 'incomplete']),
                                  source.get('finalOutcomePending') is False if type(source.get('finalOutcomePending')) is bool else None,
                                  source.get('finalSnapshotAvailable'))
    target_lines = monitor.get('targetLogLines')
    quiet = monkey and type(target_lines) is int and target_lines == 0 and monitor.get('status') == 'no_target_logs_observed'
    logs = conjunction(monitor.get('deviceStreamReady'),
                       (target_lines > 0 or quiet) if count(target_lines) else None)
    excluded, expected = source.get('excluded_modules'), c.get('blocked_modules')
    if monkey and c.get('cpu_required', True):
        memory_tail = r.get('memoryTail')
        memory = ('ok' if isinstance(memory_tail, dict) and memory_tail.get('status') == 'covered'
                  else 'incomplete') if memory == 'ok' else memory
    exclusions = conjunction(source.get('exclusion_runtime_verified'),
        set(excluded) == set(expected) if labels(excluded) and labels(expected) else None,
        empty_list(source.get('executed_excluded_modules')))
    code, monitor_code = r.get('exitCode'), r.get('monitorExitCode')
    js_observation=conjunction(logs, empty_list(monitor.get('errors')),
                              True if quiet else state(monitor.get('status'), 'no_js_error_observed', ['js_error']),
                              monitor.get('exitCode') == 0 if type(monitor.get('exitCode')) is int else None,
                              source.get('completed'))
    cpu_observation=ios_cpu_observation(c,r,performance)
    cpu_required=c.get('cpu_required',True) is not False
    native = r.get('nativeCrash') if isinstance(r.get('nativeCrash'), dict) else {}
    native_observation = ios_native_observation(c,r,native)
    result = evaluate(dict(platform='ios', run_id=r.get('run_id'),
        profile=('monkey' if monkey else
                 'business_readonly' if profile and c.get('read_only') is True else 'context_only'),
        configured=dict(seconds=c.get('minutes') * 60 if count(c.get('minutes')) else None,
                        idle_seconds=c.get('novelty_seconds'), minimum_pages=profile.get('min_business_pages'),
                        minimum_details=profile.get('min_distinct_details'), require_catalogue=profile.get('require_catalogue'),
                        blocked_modules=c.get('blocked_modules'), read_only=c.get('read_only')),
        execution=conjunction(source.get('completed'), code == 0 if type(code) is int else None,
                              monitor_code == 0 if type(monitor_code) is int else None),
        duration_seconds=source.get('elapsedSeconds'),
        read_only=conjunction(c.get('read_only'), source.get('readOnly'), exclusions),
        exploration=quality,
        cleanup=conjunction(cleanup.get('monitor_stopped'), cleanup.get('performance_collector_stopped'),
                             True if cleanup.get('scope') == 'owned_host_processes' else None),
        evidence=conjunction(source_complete, logs, state(memory, 'ok', ['failed', 'incomplete', 'unavailable']),cpu_observation if cpu_required else True),
        stability=conjunction(js_observation, native_observation),
        supplemental_stress=dict(status='not_supported', required=False, scope='Android system Monkey unavailable on iOS'),
        performance=dict(status=observed(conjunction(state(memory,'ok',['failed','incomplete','unavailable']),cpu_observation if cpu_required else True))['status'],
                         memory=observed(state(memory,'ok',['failed','incomplete','unavailable'])),cpu=observed(cpu_observation),cpu_required=cpu_required,
                         full_metrics_passed=cpu_required and memory=='ok' and cpu_observation is True,
                         scope='memory_and_cpu' if cpu_required else 'explicit_memory_only; CPU not established'),
        apm=r.get('apm')))
    result['gates']['cleanup']['scope'] = 'owned host processes only; not device environment restoration'
    result['gates']['stability'].update(scope='JS/XCTest and observed OS reports; absence does not exclude delayed/unreported terminations or Jetsam',
                                       native_crash_status=observed(native_observation)['status'], native_evidence=native)
    result['runtime_observations']=dict(javascript_and_xctest=observed(js_observation), native_crash=observed(native_observation))
    if monkey:
        result['gates']['stability']['target_log_observation'] = ('no_target_logs_observed' if quiet else monitor.get('status', 'unavailable'))
    return result
