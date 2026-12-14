"""Bounded, evidence-driven continuation for opt-in adaptive Monkey runs."""
import base64
import bisect
import datetime as dt
import hashlib
import json
import math
import os
import re
import statistics
import subprocess
import tempfile
import time
from collections import defaultdict
from pathlib import Path

from exploration_metrics import rows
from exploration_admission import effective_duration


def atomic_json(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(mode='w', dir=path.parent, delete=False) as stream:
        json.dump(data, stream, ensure_ascii=False, allow_nan=False, indent=2)
    os.replace(stream.name, path)


def installed_version(settings, fds):
    with tempfile.TemporaryDirectory() as tmp:
        output = Path(tmp)/'app.json'
        subprocess.run(['xcrun', 'devicectl', 'device', 'info', 'apps', '--device', settings['device'],
                        '--bundle-id', settings['bundle_id'], '--json-output', str(output)],
                       stdout=subprocess.DEVNULL, timeout=20, check=True, pass_fds=fds)
        apps = json.loads(output.read_text())['result']['apps']
        matches = [a for a in apps if a.get('bundleIdentifier') == settings['bundle_id']]
        if len(matches) != 1 or not matches[0].get('bundleVersion'):
            raise ValueError('missing unique application build')
        app = matches[0]
        return str(app.get('version', '')) + '+' + str(app['bundleVersion'])


def memory_path(root, settings):
    context = settings.get('memory_context')
    if not context or not settings.get('app_version'):
        return None
    key = [settings['bundle_id'], settings['app_version'], settings['exploration_policy'], settings['device'],
           context, settings.get('photo_access', 'manual'), settings.get('camera_access','manual'), 3]
    return root/'.fastbot'/'exploration-memory'/(hashlib.sha256(json.dumps(key).encode()).hexdigest()+'.json')


def hints(path):
    if not path or not path.is_file():
        return ''
    try:
        saved = json.loads(path.read_text())
        # Only opaque, schema-checked identifiers are sent back to the runner.
        data = {k: [v for v in saved.get(k, []) if isinstance(v, str) and
                    re.fullmatch(r'[a-f0-9]{24}/[a-f0-9]{24}/(?:CLICK|SCROLL_[A-Z_]+)/[a-f0-9]{24}', v)][:96]
                for k in ('verified', 'retest')}
        return base64.b64encode(json.dumps(data).encode()).decode()
    except (ValueError, OSError, TypeError, AttributeError):
        return ''


def epoch(value):
    return dt.datetime.fromisoformat(value.replace('Z', '+00:00')).timestamp()


def anomaly_candidates(events, samples, interval):
    """Compare matched post-arrival samples to earlier visits in the same process."""
    groups = defaultdict(list)
    valid = [r for r in samples if r.get('status') == 'ok' and r.get('pid') and
             r.get('metrics', {}).get('physicalFootprintBytes') and r.get('timestamp')]
    stamps = [epoch(row['timestamp']) for row in valid]
    if any(x >= y for x,y in zip(stamps,stamps[1:])):
        return []
    used = set()
    routes = [e for e in events if e.get('kind') == 'frontier' and e.get('confirmedEntry')]
    for index, e in enumerate(routes):
        when = epoch(e['timestamp'])
        i = bisect.bisect_left(stamps, when+interval)
        if i >= len(valid) or i < 2 or i in used:
            continue
        if index+1 < len(routes) and epoch(routes[index+1]['timestamp']) <= stamps[i]:
            continue
        sample = valid[i]
        previous = valid[i-2:i+1]
        if len({(r['pid'],r.get('segmentId')) for r in previous}) != 1:
            continue
        if any(epoch(y['timestamp'])-epoch(x['timestamp']) > 1.5*interval
               for x,y in zip(previous,previous[1:])):
            continue
        if epoch(sample['timestamp']) - when > 1.5*interval:
            continue
        used.add(i)
        groups[e['scene'], e['confirmedEntry'], sample['pid'], sample.get('segmentId')].append(sample)
    findings = []
    for (scene, entry, pid, segment), visits in groups.items():
        if len(visits) < 7:
            continue
        samples = visits[1:]  # skip first loading pass
        memory = [r['metrics']['physicalFootprintBytes'] for r in samples]
        cpu = [r.get('cpu', {}).get('percentOfCore') for r in samples if r.get('cpu', {}).get('status') == 'ok']
        reasons = []
        if all(x < y for x,y in zip(memory[-5:],memory[-4:])) and memory[-1]-statistics.median(memory[:3]) > 8*1024**2:
            reasons.append('sustained_footprint_growth')
        if len(cpu) >= 6 and all(x > max(80, 2*statistics.median(cpu[:3])) for x in cpu[-3:]):
            reasons.append('repeated_cpu_peak')
        if reasons:
            findings.append(dict(entry=entry, scene=scene, reasons=reasons, samples=len(samples),
                                 first=samples[0]['timestamp'], last=samples[-1]['timestamp'], pid=pid, segment=segment))
    return findings


def save_memory(directory, path, interval):
    events = list(rows(directory/'exploration/exploration.jsonl'))
    snapshots = [x['memory'] for x in events if x.get('kind') == 'graph_summary' and 'memory' in x]
    findings = anomaly_candidates(events, list(rows(directory/'performance/samples.jsonl')), interval)
    atomic_json(directory/'retest-evidence.json', {'signals':findings, 'source':'performance/samples.jsonl'})
    if not snapshots or not path:
        return
    memory = snapshots[-1]
    # Persist bounded, normalized IDs and numeric statistics only.
    verified = sorted(set(memory.get('verified', [])))[:512]
    atomic_json(path, dict(verified=verified, retest=[x['entry'] for x in findings if x['entry'] in verified],
                           scenes=sorted(memory.get('scenes', []))[:1024], statistics=memory.get('statistics', {})))


def confirmed_crash(report, directory):
    native = report.get('nativeCrash', {})
    if native.get('status') != 'failed' or native.get('bundleId') != report.get('bundleId') or not native.get('bundleId'):
        return None
    if native.get('process') != report.get('process') or not native.get('process'):
        return None
    for finding in native.get('findings', []):
        pid = finding.get('pid')
        if finding.get('category') != 'native_crash' or not pid or not finding.get('sha256'):
            continue
        if any(r.get('pid') == pid and r.get('status') == 'ok' and
               0 <= epoch(finding['timestamp']) - epoch(r['timestamp']) <= 30
               for r in rows(directory/'performance/samples.jsonl')):
            return finding
    return None


def run_segments(root, directory, settings, env, execute):
    """execute receives a fresh results directory, remaining seconds and run-scoped hints."""
    requested = settings['minutes']*60
    ledger = dict(requestedSeconds=requested, effectiveSeconds=0, segments=[], completed=False)
    path = memory_path(root,settings) if settings.get('app_version') else None
    overall = 0
    start = time.monotonic()
    for index in range(3):
        current = directory if index == 0 else directory/'segments'/(directory.name+'-'+str(index))
        current.mkdir(parents=True, exist_ok=True)
        remaining = requested-ledger['effectiveSeconds']
        segment_env = dict(env, FASTBOT_RUN_ID=current.name, FASTBOT_SECONDS=str(remaining),
                           FASTBOT_HISTORY=hints(path))
        before = time.monotonic()
        code = execute(current, segment_env, remaining)
        overall = overall or code
        report = json.loads((current/'run-summary.json').read_text())
        source = report.get('exploration', {})
        actual = effective_duration(source) or 0
        wall = source.get('elapsedSeconds',0)
        if type(wall) not in (float,int) or not math.isfinite(wall) or wall<0:
            wall=0
        if type(actual) not in (float,int) or not math.isfinite(actual) or actual < 0:
            actual = 0
        actual = min(wall,actual)
        crash = confirmed_crash(report,current)
        if crash:
            # The app can die before the harness reports its last observation.
            timeline = list(rows(current/'exploration/exploration.jsonl'))
            times = [epoch(e['timestamp']) for e in timeline if e.get('kind') == 'page_observation']
            actual = min(actual, max(0,epoch(crash['timestamp'])-times[0])) if times else 0
            atomic_json(current/'crash-context.json', dict(finding=crash,process=report['process'],
                        lastActions=[{k:e.get(k) for k in ('timestamp','act','structureToken','executed')}
                                     for e in timeline if e.get('kind')=='action' and epoch(e['timestamp'])<=epoch(crash['timestamp'])][-20:]))
            overall = overall or 7
        ledger['effectiveSeconds'] += actual
        ledger['segments'].append(dict(run=current.name, seconds=actual, overheadSeconds=max(0,time.monotonic()-before-actual),
            crash=bool(crash), exitCode=code, reason=source.get('stopReason'), evidence=source.get('evidenceStatus'),
            native=report.get('nativeCrash',{}).get('status'), performance=report.get('acceptance',{}).get('performance'),
            coverage=report.get('explorationMetrics')))
        ledger['completed'] = ledger['effectiveSeconds'] >= requested
        ledger['hadFailure'] = bool(overall)
        ledger['passed'] = ledger['completed'] and not overall and source.get('completed') is True
        ledger['remainingSeconds'] = max(0,requested-ledger['effectiveSeconds'])
        ledger['wallSeconds'] = time.monotonic()-start
        atomic_json(directory/'segments.json',ledger)
        save_memory(current,path,settings['sample_interval'])
        if ledger['completed'] or not crash or code == 130 or source.get('stopReason') in ('validation_stop','external_js_error','interrupted'):
            break
    return overall or (0 if ledger['completed'] else 7)


def wait_with_feedback(monitor, directory, settings, fds):
    """Send only opaque, locally verified route hints. No host action dispatch."""
    directory = Path(directory)
    offset, last_sent = 0, []
    events = []
    while True:
        try:
            return monitor.wait(timeout=30)
        except subprocess.TimeoutExpired:
            pass
        try:
            with (directory/'monitor/fastbot.log').open('rb') as stream:
                if stream.seek(0, 2) < offset:
                    offset = 0
                stream.seek(offset)
                for line in stream:
                    if not line.endswith(b'\n'):
                        break
                    offset += len(line)
                    match = re.search(rb'FB_ROUTE (\S+) ([a-f0-9]{24}/[a-f0-9]{24}) ([a-f0-9_/A-Z]+)', line)
                    if match:
                        stamp, scene, entry = (x.decode('ascii') for x in match.groups())
                        events.append(dict(kind='frontier', timestamp=stamp, scene=scene, confirmedEntry=entry))
            events = events[-2048:]
            if len(events) < 7:
                continue
            samples = list(rows(directory/'performance/samples.jsonl'))
            signals = anomaly_candidates(events, samples, settings['sample_interval'])
            entries = sorted({s['entry'] for s in signals})[:96]
            if entries == last_sent or monitor.poll() is not None:
                continue
            request = directory/'retest-request.json'
            atomic_json(request, dict(runID=directory.name, entries=entries))
            subprocess.run(['xcrun','devicectl','device','copy','to','--device',settings['device'],
                '--domain-type','appDataContainer','--domain-identifier','com.fastbot.local.runner.xctrunner',
                '--source',str(request),'--destination','Documents/fastbot-evidence/'+directory.name+'/retest.json',
                '--timeout','8'], check=True, timeout=10, capture_output=True, pass_fds=fds)
            last_sent = entries
            atomic_json(directory/'retest-live.json', dict(signals=signals, delivered=True))
        except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError) as error:
            # Advisory feedback must not interrupt evidence collection or mask the monitor's exit.
            print('Retest hint unavailable:', type(error).__name__)
