"""Read-only OS crash report evidence. Never equates report absence with all terminations.

Supports modern crash 309, Jetsam 298 with run-owned victim PID identity, and
structured legacy textual crashes. Unknown or ambiguous reports remain incomplete.
"""
import datetime as dt
import hashlib
import json
import os
import plistlib
from xml.parsers.expat import ExpatError
import re
from pathlib import Path
import signal
import subprocess
import time

from host_device_lock import inherited_device_fds

SCOPE='OS reports visible through crashreportcopymobile; delayed/unreported terminations and unsupported report variants are not excluded'

def timestamp(value):
    if not isinstance(value,str):raise ValueError('missing timestamp')
    value=value.strip().replace('Z','+00:00')
    try: result=dt.datetime.fromisoformat(value)
    except ValueError: result=dt.datetime.strptime(value,'%Y-%m-%d %H:%M:%S.%f %z')
    if result.utcoffset() is None:raise ValueError('timezone missing')
    return result.astimezone(dt.timezone.utc)

def classification(exception,termination):
    namespace=termination.get('namespace') if isinstance(termination,dict) else None
    kind=exception.get('type') if isinstance(exception,dict) else None
    native_types={'EXC_BAD_ACCESS','EXC_BAD_INSTRUCTION','EXC_ARITHMETIC','EXC_EMULATION',
                  'EXC_SOFTWARE','EXC_BREAKPOINT','EXC_CRASH','EXC_GUARD'}
    termination_types={'FRONTBOARD','SPRINGBOARD','RUNNINGBOARD','WATCHDOG','CODESIGNING',
                       'DYLD','TCC','LIBSYSTEM','WEBKIT','ENDPOINTSECURITY','PORT_SPACE'}
    if namespace in termination_types or kind=='EXC_RESOURCE':return 'os_termination'
    if kind in native_types:return 'native_crash'
    if kind is None and namespace=='SIGNAL' and type(termination.get('code')) is int:return 'os_termination'
    raise ValueError('unclassified target report')

def parse_legacy(raw,bundle,process,header=None):
    fields={}
    for key,value in re.findall(r'^([A-Za-z][A-Za-z /]*):[ \t]*(.*)$',raw,re.M):
        if key in fields:raise ValueError('duplicate legacy field: '+key)
        fields[key]=value.strip()
    match=re.fullmatch(r'(.+) \[([0-9]+)\]',fields.get('Process',''))
    if not match or int(match[2])<=0 or not fields.get('Identifier'):raise ValueError('legacy identity incomplete')
    name,b=match[1],fields['Identifier']
    if (name==process)!=(b==bundle):raise ValueError('legacy bundle/process conflict')
    if fields.get('Path','').rsplit('/',1)[-1]!=name:raise ValueError('legacy executable path conflict')
    when=timestamp(fields.get('Date/Time'))
    if header:
        if (header.get('bundleID',b)!=b or header.get('app_name',name)!=name
                or abs((timestamp(header.get('timestamp'))-when).total_seconds())>2):
            raise ValueError('legacy header identity/time conflict')
    # Require a report version and the final image section, not an isolated error excerpt.
    if (fields.get('Report Version') not in ('104','105','12') or not fields.get('Incident Identifier')
            or not re.search(r'^Binary Images:\s*\n0x[0-9a-fA-F]+ - 0x[0-9a-fA-F]+ .+',raw,re.M)):
        raise ValueError('legacy report incomplete or unsupported version')
    if b!=bundle:return None
    kind=fields.get('Exception Type','').split(' ',1)[0]
    exception={'type':kind} if kind else None
    termination=None
    if 'Termination Reason' in fields:
        reason=re.fullmatch(r'Namespace ([A-Z_]+), (?:Code |)[ ]*(0x[0-9a-fA-F]+|[0-9]+)(?: .*)?',fields['Termination Reason'])
        if not reason:raise ValueError('unsupported legacy termination reason')
        termination={'namespace':reason[1],'code':int(reason[2],16 if reason[2].startswith('0x') else 10)}
    return dict(category=classification(exception,termination),timestamp=when.isoformat(),pid=int(match[2]),
                exception=exception,termination=termination,format='legacy_text')

def parse_jetsam(header,body,bundle,process,target_pids,window_started=None):
    when=timestamp(body.get('date'))
    if abs((timestamp(header.get('timestamp'))-when).total_seconds())>2:raise ValueError('Jetsam timestamp conflict')
    processes=body.get('processes')
    if not isinstance(processes,list) or not processes:raise ValueError('Jetsam process inventory missing')
    known_reasons={'per-process-limit','highwater','vm-pageshortage','vnode-limit','fc-thrashing',
                   'proc-thrashing','compressor-thrashing','zone-map-exhaustion','low-swap',
                   'jettisoned','idle-exit','sustained-pressure','memory-pressure','page-shortage'}
    seen=set();victims=[];findings=[];candidates=[]
    for entry in processes:
        if not isinstance(entry,dict):raise ValueError('malformed Jetsam process')
        name,pid=entry.get('name'),entry.get('pid',entry.get('id'))
        if 'id' in entry and 'pid' in entry and entry['id']!=entry['pid']:
            raise ValueError('Jetsam PID aliases disagree')
        if (type(pid) is int and pid == 0 and name == 'kernel_task'
                and 'reason' not in entry and not {'bundleID','bundleIdentifier'} & entry.keys()):
            continue
        if not isinstance(name,str) or not name or type(pid) is not int or pid<=0 or pid in seen:
            raise ValueError('ambiguous Jetsam identity')
        seen.add(pid)
        reason=entry.get('reason')
        if 'reason' in entry:
            if not isinstance(reason,str) or reason not in known_reasons:raise ValueError('unknown Jetsam kill reason')
            victims.append(entry)
        explicit_bundle=entry.get('bundleID',entry.get('bundleIdentifier'))
        if explicit_bundle is not None and not isinstance(explicit_bundle,str):raise ValueError('invalid Jetsam bundle identity')
        if explicit_bundle==bundle and name!=process:raise ValueError('Jetsam bundle/process conflict')
        if name!=process:
            if pid in target_pids and (window_started is None or when>=window_started-dt.timedelta(seconds=2)):raise ValueError('Jetsam owned PID/process conflict')
            continue
        if explicit_bundle is not None and explicit_bundle!=bundle:raise ValueError('Jetsam bundle/process conflict')
        candidates.append(entry)
    if not victims:raise ValueError('Jetsam report has no explicit killed process')
    # A structurally valid report predating the workload cannot be a current victim.
    if window_started is not None and when<window_started-dt.timedelta(seconds=2):return []
    for entry in candidates:
        pid,reason=entry.get('pid',entry.get('id')),entry.get('reason')
        # largestProcess and states never imply a kill; ownership comes from this run.
        if pid not in target_pids or timestamp(target_pids[pid])>when:raise ValueError('Jetsam target PID not bound to this run/time')
        if reason:
            findings.append(dict(category='jetsam_kill',timestamp=when.isoformat(),pid=pid,
                                 termination={'namespace':'JETSAM','reason':reason},exception=None,
                                 format='ips_298',identity='run_owned_pid_and_executable'))
    return findings

def parse_cpu_resource(header,raw,bundle,process):
    # OS Microstackshots 202 reports a resource observation, not a crash,
    # only when the report explicitly states no action was taken.
    names=('Date/Time','End time','Command','Path','Identifier','PID','Event','Action taken','CPU limit','Limit duration','CPU used','CPU duration')
    fields={}
    for key,value in re.findall(r'^([A-Za-z][A-Za-z /]*):[ \t]*(.*)$','\n'.join(raw.splitlines()[:60]),re.M):
        if key not in names:continue
        if key in fields:raise ValueError('duplicate CPU resource field: '+key)
        fields[key]=value.strip()
    if any(key not in fields for key in names):raise ValueError('incomplete CPU resource evidence')
    name,b=fields['Command'],fields['Identifier']
    if ((name==process)!=(b==bundle) or header.get('app_name')!=name or header.get('bundleID')!=b
            or fields['Path'].rsplit('/',1)[-1]!=name):raise ValueError('CPU resource identity conflict')
    if b!=bundle:return None
    when=timestamp(fields['End time']);begin=timestamp(fields['Date/Time'])
    if begin>=when or abs((timestamp(header.get('timestamp'))-when).total_seconds())>2:raise ValueError('CPU resource timestamp conflict')
    if fields['Event']!='cpu usage' or fields['Action taken']!='none':raise ValueError('unsupported CPU resource disposition')
    if not fields['PID'].isdigit() or int(fields['PID'])<=0:raise ValueError('CPU resource PID missing')
    def seconds(key):
        value=fields[key]
        if not re.fullmatch(r'[0-9]+(?:\.[0-9]+)?s',value) or float(value[:-1])<=0:raise ValueError('invalid CPU resource '+key)
        return float(value[:-1])
    return dict(category='cpu_resource_warning',timestamp=when.isoformat(),startedAt=begin.isoformat(),pid=int(fields['PID']),
                actionTaken='none',cpuUsedSeconds=seconds('CPU used'),cpuLimitSeconds=seconds('CPU limit'),
                limitDurationSeconds=seconds('Limit duration'),cpuDurationSeconds=seconds('CPU duration'),format='ips_202_microstackshots')

def parse(raw,bundle,process,target_pids=None,window_started=None):
    if not raw.lstrip().startswith('{'):return parse_legacy(raw,bundle,process)
    decoder=json.JSONDecoder(); first,pos=decoder.raw_decode(raw.lstrip()); tail=raw.lstrip()[pos:].strip()
    if not isinstance(first,dict):raise ValueError('unsupported report header')
    bug=str(first.get('bug_type'))
    if bug=='202' and not tail.startswith('{'):return parse_cpu_resource(first,tail,bundle,process)
    if bug in ('109','309') and not tail.startswith('{'):return parse_legacy(tail,bundle,process,first)
    if bug not in ('309','298'):raise ValueError('unsupported report type')
    body,pos=decoder.raw_decode(tail)
    if tail[pos:].strip() or not isinstance(body,dict):raise ValueError('partial or trailing report data')
    if bug=='298':return parse_jetsam(first,body,bundle,process,target_pids or {},window_started)
    b=body.get('bundleInfo',{}).get('CFBundleIdentifier')
    p=body.get('procName')
    if not isinstance(b,str) or not isinstance(p,str):raise ValueError('identity incomplete')
    if (b==bundle)!=(p==process):raise ValueError('bundle/process identity conflict')
    if first.get('bundleID',b)!=b or first.get('app_name',p)!=p:raise ValueError('header identity conflict')
    if b!=bundle:return None
    when=timestamp(body.get('captureTime'))
    if abs((timestamp(first.get('timestamp'))-when).total_seconds())>2:raise ValueError('header timestamp conflict')
    exception,termination=body.get('exception'),body.get('termination')
    return dict(category=classification(exception,termination),timestamp=when.isoformat(),pid=body.get('pid'),
                exception=exception,termination=termination,format='ips_309')

def recognized_system_analytics(name, raw):
    if name == '/DiagnosticLogs/Search/spotlight_heartbeat_last.log':
        try:
            heartbeat=plistlib.loads(raw.encode())
        except (plistlib.InvalidFileException, ExpatError):
            return False
        return (isinstance(heartbeat,dict) and heartbeat.get('_reportProcessName')=='searchd'
                and type(heartbeat.get('_reportPID')) is int and heartbeat['_reportPID']>0
                and isinstance(heartbeat.get('_reportTime'),str)
                and type(heartbeat.get('age_heartbeat')) is int)
    filename=Path(name).name
    sfa=re.fullmatch(r'SFA-(networking|CloudServices|local|pcs|swtransparency|sos|ckks)\.json-\d{4}-\d{2}-\d{2}-\d{6}(?:\.\d+)?\.ips',filename)
    trial=re.fullmatch(r'proactive_event_tracker-com_apple_Trial-com_apple_triald-\d{4}-\d{2}-\d{2}-\d{6}\.ips',filename)
    if not sfa and not trial:
        return False
    data=raw.lstrip()
    header,offset=json.JSONDecoder().raw_decode(data)
    if not isinstance(header,dict) or set(header)-{'bug_type','timestamp','os_version','roots_installed','incident_id'}:
        return False
    timestamp(header.get('timestamp'))
    tail=data[offset:].strip()
    if sfa and str(header.get('bug_type'))=='226':
        body=json.loads(tail)
        return (isinstance(body,dict) and set(body)=={'postTime','events'}
                and type(body['postTime']) is int and isinstance(body['events'],list)
                and all(isinstance(event,dict) and isinstance(event.get('eventType'),str)
                        for event in body['events']))
    if trial and str(header.get('bug_type'))=='303':
        return tail.startswith('Message Group: com.apple.Trial-com.apple.triald\nMessage Name: TRILogEvent\n')
    return False

def assess(baseline, post, bundle, process, started, ended,target_pids=None):
    result=dict(schema_version=1,status='not_evaluated',collection='incomplete',scope=SCOPE,
                bundleId=bundle,process=process,startedAt=started,endedAt=ended,findings=[],resourceWarnings=[],errors=[],
                baselineCount=len(baseline) if isinstance(baseline,dict) else None,
                postCount=len(post) if isinstance(post,dict) else None,excludedCount=0,
                provenance='pymobiledevice3 CrashReportsManager.afc read-only snapshot')
    try:
        begin,end=timestamp(started),timestamp(ended)
        if begin>end:raise ValueError('invalid observation interval')
        if not isinstance(baseline,dict) or not isinstance(post,dict):raise ValueError('missing complete snapshot')
        if set(baseline)-set(post):result['errors'].append({'reason':'baseline reports disappeared from post inventory'})
        for name,raw in post.items():
            if baseline.get(name)==raw:result['excludedCount']+=1;continue
            try:
                if isinstance(raw,bytes):raise ValueError('new or changed non-UTF-8 report')
                if recognized_system_analytics(name,raw):
                    result['excludedCount']+=1
                    continue
                if not name.endswith(('.ips','.crash')):raise ValueError('unsupported report format')
                event=parse(raw,bundle,process,target_pids,begin)
                if event is None:result['excludedCount']+=1;continue
                for event in event if isinstance(event,list) else [event]:
                    when=timestamp(event['timestamp'])
                    if min(abs((when-begin).total_seconds()),abs((when-end).total_seconds()))<=2:raise ValueError('report near uncertain clock boundary')
                    if when<begin:result['excludedCount']+=1;continue
                    if when>end:raise ValueError('report timestamp beyond workload boundary')
                    key='resourceWarnings' if event.get('category')=='cpu_resource_warning' else 'findings'
                    result[key].append(dict(path=name,sha256=hashlib.sha256(raw.encode()).hexdigest(),**event))
            except (ValueError,TypeError,AttributeError) as exc:result['errors'].append(dict(path=name,reason=str(exc)))
        result['collection']='complete' if not result['errors'] else 'incomplete'
    except (ValueError,TypeError) as exc:result['errors'].append(dict(reason=str(exc)))
    result['status']='failed' if result['findings'] else ('passed' if result['collection']=='complete' else 'not_evaluated')
    return result

def worker_python(pmd):
    first=Path(pmd).read_text().splitlines()[0]
    if not first.startswith('#!/') or ' ' in first[2:]:raise OSError('pmd interpreter must be explicit absolute shebang')
    interpreter=first[2:]
    if not Path(interpreter).is_file():raise OSError('pmd interpreter unavailable')
    return interpreter

def exported_files(directory, device, require_complete=True):
    """Read only atomically published entries; partial exports can prove failures only."""
    manifest_path=directory/'manifest.json'
    if manifest_path.is_symlink():raise OSError('native manifest must not be a symlink')
    manifest=json.loads(manifest_path.read_text())
    if manifest.get('device')!=device:raise OSError('native manifest device mismatch')
    if require_complete and manifest.get('complete') is not True:raise OSError('native snapshot incomplete')
    clocks=manifest.get('clockSamples')
    if not isinstance(clocks,list) or len(clocks)<(2 if require_complete else 1):raise OSError('native snapshot clock evidence missing')
    for clock in clocks:
        before,after,device_time=(clock.get(key) for key in ('hostBefore','hostAfter','deviceEpoch'))
        if (any(type(value) not in (int,float) for value in (before,after,device_time))
                or not before<=after<=before+1 or not before-1<=device_time<=after+1):
            raise OSError('native snapshot clock evidence invalid')
    entries=manifest.get('files')
    if not isinstance(entries,list) or len(entries)>2000:raise OSError('native manifest inventory invalid')
    files={};locals_seen=set()
    for entry in entries:
        local,remote,digest=entry.get('local'),entry.get('remote'),entry.get('sha256')
        if (not isinstance(local,str) or not re.fullmatch(r'[0-9]{4}\.raw',local)
                or local in locals_seen or not isinstance(remote,str) or not remote or remote in files
                or not isinstance(digest,str) or not re.fullmatch(r'[0-9a-f]{64}',digest)):
            raise OSError('native manifest path/hash invalid')
        path=directory/local
        if path.is_symlink() or path.resolve().parent!=directory.resolve():raise OSError('native export path escaped snapshot')
        payload=path.read_bytes()
        if (type(entry.get('bytes')) is not int or entry['bytes']!=len(payload)
                or len(payload)>10*1024*1024 or hashlib.sha256(payload).hexdigest()!=digest):
            raise OSError('native export size/hash mismatch')
        # Equality on raw bytes can exclude an unchanged pre-run artifact.
        # A changed opaque report is never treated as a clean observation.
        try:files[remote]=payload.decode('utf-8')
        except UnicodeDecodeError:files[remote]=payload
        locals_seen.add(local)
    return files

def snapshot(settings, directory, environment, timeout=30):
    """Bounded child owns inherited lock until all read-only collection ends."""
    fds=inherited_device_fds(environment)
    if not fds:raise OSError('native collection requires owned device lock')
    directory.mkdir(parents=True,exist_ok=True)
    command=[worker_python(settings['pmd']),str(Path(__file__).resolve()),'--snapshot',settings['device'],str(directory)]
    child=None
    try:
        try:
            with (directory/'worker.log').open('w') as log:
                child=subprocess.Popen(command,env=environment,stdout=log,stderr=subprocess.STDOUT,
                                       start_new_session=True,pass_fds=fds)
                code=child.wait(timeout=timeout)
            if code:raise OSError('native snapshot export failed; see worker.log')
        finally:
            # Stop before reading a partial manifest, so the writer cannot race validation.
            if child is not None and child.poll() is None:
                try:os.killpg(child.pid,signal.SIGTERM)
                except ProcessLookupError:pass
                try:child.wait(timeout=2)
                except subprocess.TimeoutExpired:
                    try:os.killpg(child.pid,signal.SIGKILL)
                    except ProcessLookupError:pass
                    child.wait(timeout=2)
        return exported_files(directory,settings['device'])
    except (OSError,ValueError,KeyError,TypeError,AttributeError,subprocess.SubprocessError,KeyboardInterrupt) as exc:
        try:exc.native_files=exported_files(directory,settings['device'],require_complete=False)
        except (OSError,ValueError,KeyError,TypeError,AttributeError):exc.native_files={}
        raise

def record_target_identity(settings,results,recorded):
    """Persist the identity returned by this run's owned prelaunch command."""
    from urllib.parse import urlparse,unquote
    process=json.loads((results/'performance-target.json').read_text())['result']['process']
    executable=urlparse(process.get('executable',''))
    pid=process.get('processIdentifier')
    if executable.scheme!='file' or Path(unquote(executable.path)).name!=settings['process'] or type(pid) is not int or pid<=0:
        raise ValueError('invalid launched target identity')
    directory=results/'native-crash';directory.mkdir(parents=True,exist_ok=True)
    identity=dict(run_id=results.name,device=settings['device'],bundleId=settings['bundle_id'],
                  process=settings['process'],pid=pid,recordedAt=recorded,source='owned_prelaunch_result')
    (directory/'target-identity.json').write_text(json.dumps(identity,indent=2))

def target_pid_context(settings,results,started,ended):
    """Only a bundle-bound owned prelaunch PID; name-only restart samples are insufficient."""
    pids={}
    try:
        begin,end=timestamp(started),timestamp(ended)
        identity=json.loads((results/'native-crash/target-identity.json').read_text())
        if (identity.get('source')!='owned_prelaunch_result' or identity.get('run_id')!=results.name or identity.get('device')!=settings.get('device')
                or identity.get('bundleId')!=settings['bundle_id'] or identity.get('process')!=settings['process']
                or type(identity.get('pid')) is not int or identity['pid']<=0
                or not begin<=timestamp(identity.get('recordedAt'))<=end):return {}
        pids[identity['pid']]=identity['recordedAt']
        return pids
    except (OSError,ValueError,KeyError,TypeError,AttributeError):return {}

def finish(settings, results, environment, baseline, started, ended, settle_seconds=10):
    """Two post snapshots with a bounded settling interval; no mover/flush."""
    snapshots=[];partial_snapshots=[];error=None
    target_pids=target_pid_context(settings,results,started,ended)
    try:
        snapshots.append(snapshot(settings,results/'native-crash/post-1',environment))
        time.sleep(settle_seconds)
        snapshots.append(snapshot(settings,results/'native-crash/post-2',environment))
    except (OSError,ValueError,KeyError,TypeError,subprocess.SubprocessError,KeyboardInterrupt) as exc:
        error=type(exc).__name__+': '+str(exc)
        if getattr(exc,'native_files',None):partial_snapshots.append(exc.native_files)
    merged={}
    for files in snapshots:merged.update(files)
    result=assess(baseline,merged if len(snapshots)==2 else None,settings['bundle_id'],settings['process'],started,ended,target_pids=target_pids)
    # An event seen in the first snapshot must survive even if the second fails.
    findings={};resource_warnings={}
    for files in snapshots+partial_snapshots:
        partial=assess(baseline if isinstance(baseline,dict) else {},files,settings['bundle_id'],settings['process'],started,ended,target_pids=target_pids)
        for event in partial['findings']:findings[(event['path'],event['sha256'])]=event
        for event in partial['resourceWarnings']:resource_warnings[(event['path'],event['sha256'])]=event
    if findings:result['findings']=list(findings.values());result['status']='failed'
    if resource_warnings:result['resourceWarnings']=list(resource_warnings.values())
    if error and error.startswith('KeyboardInterrupt'):result['interrupted']=True
    if error:result['errors'].append({'reason':error});result['collection']='incomplete'
    if len(snapshots)==2 and snapshots[0]!=snapshots[1]:
        result['errors'].append({'reason':'post snapshots changed during settling interval'})
        result['collection']='incomplete'
        if not result['findings']:result['status']='not_evaluated'
    result.update(targetPidPolicy='owned_bundle_prelaunch_only; name-only restart samples excluded',targetPidEvidence={str(pid):stamp for pid,stamp in target_pids.items()},run_id=results.name,settleSeconds=settle_seconds,postSnapshotCount=len(snapshots),partialSnapshotCount=len(partial_snapshots),rawEvidence='native-crash/',observationLimitation=SCOPE)
    directory=results/'native-crash';directory.mkdir(parents=True,exist_ok=True)
    (directory/'summary.json').write_text(json.dumps(result,indent=2))
    return result

async def collect_worker(udid, directory):
    # Imported only inside the explicit runtime child, never during offline parsing.
    from pymobiledevice3.lockdown import create_using_usbmux
    from pymobiledevice3.services.crash_reports import CrashReportsManager
    fds=inherited_device_fds(os.environ)
    if not fds or not udid:raise OSError('owned lock and explicit device required')
    owner=json.loads(os.pread(fds[0],4096,0))
    if owner.get('platform')!='ios' or owner.get('device')!=udid:raise OSError('device lock identity mismatch')
    files=[];clock_samples=[]
    def publish(complete=False):
        # Atomic replacement leaves the last verified prefix readable after error/timeout.
        temporary=directory/'manifest.tmp'
        temporary.write_text(json.dumps(dict(complete=complete,device=udid,files=files,
                                             clockSamples=clock_samples,clockBoundaryUncertaintySeconds=2),indent=2))
        temporary.replace(directory/'manifest.json')
    async with await create_using_usbmux(serial=udid,autopair=False) as lockdown:
        # validate_pairing starts an existing paired session; never pair a device.
        if not lockdown.paired:raise OSError('existing pairing required')
        async def check_clock():
            before=time.time()
            device_time=await lockdown.get_value(key='TimeIntervalSince1970')
            after=time.time()
            if type(device_time) not in (float,int) or not before-1<=device_time<=after+1 or after-before>1:
                raise OSError('device/host clock alignment uncertain')
            clock_samples.append(dict(hostBefore=before,hostAfter=after,deviceEpoch=device_time))
        await check_clock()
        publish()
        async with CrashReportsManager(lockdown) as manager:
            paths=await manager.ls('/',depth=-1)
            if len(paths)>2000:raise OSError('native report enumeration exceeds bound')
            for remote in paths:
                info=await manager.afc.stat(remote)
                if info.get('st_ifmt')=='S_IFDIR':continue
                if info.get('st_ifmt')!='S_IFREG':raise OSError('unsupported crash entry type')
                if int(info['st_size'])>10*1024*1024:raise OSError('native report exceeds size bound')
                raw=await manager.afc.get_file_contents(remote)
                after=await manager.afc.stat(remote)
                if info!=after or len(raw)!=int(info['st_size']):raise OSError('native report changed while reading')
                local='%04d.raw'%len(files);(directory/local).write_bytes(raw)
                files.append(dict(remote=remote,local=local,sha256=hashlib.sha256(raw).hexdigest(),bytes=len(raw)))
                publish()
            if sorted(paths)!=sorted(await manager.ls('/',depth=-1)):raise OSError('native report inventory changed while exporting')
        await check_clock()
    publish(complete=True)

if __name__=='__main__':
    import asyncio,sys
    if len(sys.argv)!=4 or sys.argv[1]!='--snapshot':raise SystemExit('explicit snapshot arguments required')
    asyncio.run(collect_worker(sys.argv[2],Path(sys.argv[3])))
