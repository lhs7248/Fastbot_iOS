#!/usr/bin/env python3
"""Offline Fastbot report. Memory bytes are physical footprint, never RSS fallback."""
import argparse
import csv
from datetime import datetime, timedelta, timezone
import html
import json
import math
from pathlib import Path
import re

MIB = 1048576


def number(value):
    return isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value)


def valid(row):
    value = row.get('metrics', {}).get('physicalFootprintBytes')
    return (row.get('status') == 'ok' and isinstance(value, int) and
            not isinstance(value, bool) and value >= 0 and
            number(row.get('elapsedSeconds')) and row['elapsedSeconds'] >= 0 and
            type(row.get('pid')) is int and row['pid'] > 0 and
            type(row.get('segmentId')) is int and row['segmentId'] >= 0)


def summarize_samples(samples, interval_seconds=5, duration_seconds=None, growth_thresholds=None):
    if growth_thresholds is not None:
        if (not isinstance(growth_thresholds,dict) or
                not number(growth_thresholds.get('slopeMiBPerMin')) or growth_thresholds['slopeMiBPerMin']<0 or
                not number(growth_thresholds.get('peakOverBaselineRatio')) or growth_thresholds['peakOverBaselineRatio']<=1):
            raise ValueError('growth thresholds require finite slopeMiBPerMin >= 0 and peakOverBaselineRatio > 1')
    if not number(interval_seconds) or interval_seconds <= 0:
        raise ValueError('interval_seconds must be positive')
    rows = list(samples)
    if any(not isinstance(r, dict) or not isinstance(r.get('metrics', {}), dict) for r in rows):
        raise ValueError('sample rows and metrics must be objects')
    good = sorted((r for r in rows if valid(r)), key=lambda r: r['elapsedSeconds'])
    observed = max([r['elapsedSeconds'] for r in rows if number(r.get('elapsedSeconds'))] or [0])
    duration = observed if duration_seconds is None else duration_seconds
    if not number(duration) or duration < observed or duration < 0:
        raise ValueError('duration_seconds must cover all samples')
    gaps = [b-a for a,b in zip([0]+[r['elapsedSeconds'] for r in good], [r['elapsedSeconds'] for r in good]+[duration])]
    segments = []
    for row in good:
        identity = (row.get('segmentId'), row.get('pid'))
        if not segments or segments[-1]['identity'] != identity:
            segments.append({'identity': identity, 'rows': []})
        segments[-1]['rows'].append(row)
    out = []
    for segment in segments:
        points = segment['rows']; values = [r['metrics']['physicalFootprintBytes'] for r in points]
        baseline = sum(values[:5])/len(values[:5]); span = points[-1]['elapsedSeconds']-points[0]['elapsedSeconds']
        slope = None
        has_gap = any(b['elapsedSeconds']-a['elapsedSeconds']>interval_seconds*1.5 for a,b in zip(points,points[1:]))
        has_invalid = any(not valid(r) and (not number(r.get('elapsedSeconds')) or points[0]['elapsedSeconds'] <= r['elapsedSeconds'] <= points[-1]['elapsedSeconds']) for r in rows)
        if len(points) >= 3 and span >= max(10, interval_seconds*2) and not has_gap and not has_invalid:
            xs = [r['elapsedSeconds']/60 for r in points]; ys = [v/MIB for v in values]
            xm=sum(xs)/len(xs); ym=sum(ys)/len(ys)
            slope=sum((x-xm)*(y-ym) for x,y in zip(xs,ys))/sum((x-xm)**2 for x in xs)
        out.append(dict(segmentId=segment['identity'][0],pid=segment['identity'][1],sampleCount=len(points),
                        startedElapsedSeconds=points[0]['elapsedSeconds'],endedElapsedSeconds=points[-1]['elapsedSeconds'],
                        baselineBytes=baseline,peakBytes=max(values),endBytes=values[-1],deltaBytes=values[-1]-baseline,
                        slopeMiBPerMin=slope))
    # The initial t=0 attempt is optional; a partial final interval is not due.
    expected = max(1, math.floor(duration/interval_seconds))
    covered = len({int(r['elapsedSeconds'] // interval_seconds) for r in good
                   if int(r['elapsedSeconds'] // interval_seconds) < expected})
    max_gap=max(gaps or [duration]); failures=len(rows)-len(good)
    quality='failed' if not good else ('incomplete' if len(good)<3 or failures or max_gap>interval_seconds*1.5 or covered<expected else 'ok')
    sufficient=len(good)>=3 and any(s['slopeMiBPerMin'] is not None for s in out)
    growth=growth_thresholds is not None and any(s['slopeMiBPerMin'] is not None and s['slopeMiBPerMin']>growth_thresholds['slopeMiBPerMin'] and s['peakBytes']>s['baselineBytes']*growth_thresholds['peakOverBaselineRatio'] for s in out)
    risk='inconclusive' if not sufficient else ('not_configured' if growth_thresholds is None else ('suspicious_growth' if growth else 'no_growth_signal'))
    return dict(metric='physicalFootprintBytes',displayUnit='MiB',intervalSeconds=interval_seconds,durationSeconds=duration,
                expectedSampleConvention='Excludes optional t=0 sample and partial final interval; minimum one attempt.',
                expectedSampleCount=expected,sampledAttemptCount=len(rows),validSampleCount=len(good),failedSampleCount=failures,
                coverage=covered/expected,maxGapSeconds=max_gap,quality=quality,risk=risk,
                riskExplanation=('Growth thresholds are not configured; no memory health verdict is made.' if growth_thresholds is None else 'Configured growth thresholds are advisory, not proof of a leak; sparse data cannot establish healthy memory.'),
                growthThresholds=growth_thresholds,segments=out)


def summarize_cpu(rows,interval,duration):
    try:
        from .collect import CpuTracker
    except ImportError:
        from collect import CpuTracker
    tracker=CpuTracker();good=[];bad=False;unsupported=missing=0;previous_time=None;segments=[]
    evidence=[]; boundary_warmups=0; current=None
    anchor=None; device_span=0; jitter=0
    for row in rows:
        elapsed=row.get('elapsedSeconds');counters=row.get('cpuCounters')
        if isinstance(counters,dict):cpu=tracker.observe(counters);row['cpu']=cpu
        else:cpu=row.get('cpu',{});missing+=not bool(cpu)
        status=cpu.get('status')
        identity=(row.get('pid'),row.get('segmentId'))
        valid_identity=all(type(value) is int and value>=0 for value in identity) and identity[0]>0
        time_valid=number(elapsed) and 0<=elapsed<=duration and (previous_time is None or elapsed>previous_time)
        new_segment = False
        if valid_identity and time_valid and row.get('status')=='ok':
            if current is None or identity!=(current['pid'],current['segmentId']):
                new_segment = True
                if current is not None and status=='warmup': boundary_warmups+=1
                current=dict(pid=identity[0],segmentId=identity[1],firstElapsedSeconds=elapsed,
                             lastElapsedSeconds=elapsed,baselineSeen=status=='warmup',validTimes=[],invalidSamples=0)
                evidence.append(current)
            current['lastElapsedSeconds']=elapsed
        elif current is not None:
            current['invalidSamples']+=1
        if status=='unsupported':unsupported+=1
        if not number(elapsed) or elapsed<0 or elapsed>duration or (previous_time is not None and elapsed<=previous_time):bad=True
        if new_segment and time_valid:
            anchor=elapsed
            device_span=0
        if status=='ok':
            rate,span=cpu.get('percentOfCore'),cpu.get('intervalSeconds')
            aligned=False
            if number(span) and span>0 and anchor is not None and time_valid and previous_time is not None:
                device_span+=span
                # Only accept bounded transport jitter within a single process.
                # Require both clocks to progress, never move samples across slots.
                if (isinstance(counters,dict) and interval==1 and 0.2<=span<=1 and
                    0.15<=elapsed-previous_time<=1.2 and abs(elapsed-anchor-device_span)<=.5 and
                    abs(span-(elapsed-previous_time))<=.55):
                    aligned=True
                    jitter+=int(abs(span-(elapsed-previous_time))>.2)
            # procAge is the device clock. Host serialization timestamps cannot
            # manufacture coverage for a buffered sample outside this window.
            if (not number(rate) or rate<0 or not number(span) or span<=0 or previous_time is None
                    or (not aligned and abs(span-(elapsed-previous_time))>max(.1,interval*.2))):
                bad=True
                if current is not None: current['invalidSamples']+=1
            else:
                good.append((elapsed,rate))
                if valid_identity and time_valid and current and row.get('status')=='ok': current['validTimes'].append(elapsed)
                identity=(row.get('pid'),row.get('segmentId'))
                if not segments or identity!=(segments[-1]['pid'],segments[-1]['segmentId']):segments.append({'pid':identity[0],'segmentId':identity[1]})
        elif not (status == 'warmup' and new_segment and
                  (previous_time is None or cpu.get('reason') == 'new_process_cpu_baseline')):
            bad=True
            if current is not None and (status!='warmup' or elapsed!=current['firstElapsedSeconds']):current['invalidSamples']+=1
        previous_time=elapsed if number(elapsed) else previous_time
    expected=max(1,math.floor(duration/interval))
    slots={int(round(t/interval)) for t,_ in good if 1<=round(t/interval)<=math.floor(duration/interval)}
    gap=max([b-a for a,b in zip([0]+[t for t,_ in good],[t for t,_ in good]+[duration])] or [duration])
    for segment in evidence:
        times=segment.pop('validTimes')
        start,end=segment['firstElapsedSeconds'],segment['lastElapsedSeconds']
        maximum=max((b-a for a,b in zip([start]+times,times+[end])),default=0)
        segment.update(validIntervals=len(times),firstValidDelaySeconds=times[0]-start if times else None,
                       maxGapSeconds=maximum,quality=('complete' if segment['baselineSeen'] and times and not segment['invalidSamples'] and maximum<=interval*1.5
                       else 'baseline_only' if segment['baselineSeen'] and not times and not segment['invalidSamples'] and start==end else 'incomplete'))
    status=('ok' if not bad and all(segment['quality']=='complete' for segment in evidence)
            and len(good)>=2 and len(slots)>=expected and gap<=interval*1.5
            else 'unsupported' if rows and unsupported==len(rows) else 'missing' if not rows or missing==len(rows)
            else 'incomplete' if good else 'unavailable')
    return dict(quality=status,boundedJitterIntervals=jitter,definition='one_core_100_percent',source='delta(cpuTotalUser+cpuTotalSystem)/delta(procAge), all nanoseconds',
                expectedSampleCount=expected,validSampleCount=len(good),coverage=min(1,len(slots)/expected),maxGapSeconds=gap,
                segments=segments,segmentEvidence=evidence,processBoundaryWarmups=boundary_warmups,
                peakPercentOfCore=max([rate for _,rate in good],default=None),durationSeconds=duration)

def read_json(path, default):
    if not path.exists(): return default
    try: return json.loads(path.read_text(encoding='utf-8'))
    except (ValueError, UnicodeError) as exc: raise ValueError('%s: %s' % (path,exc)) from exc


def curves(rows, interval):
    groups=[]; previous=None
    for row in sorted(rows,key=lambda r:r.get('elapsedSeconds') if number(r.get('elapsedSeconds')) else float('inf')):
        if not valid(row): previous=None; continue
        if previous is None or (row.get('pid'),row.get('segmentId')) != (previous.get('pid'),previous.get('segmentId')) or row['elapsedSeconds']-previous['elapsedSeconds']>interval*1.5:
            groups.append([])
        groups[-1].append(row); previous=row
    all_rows=[r for g in groups for r in g]
    xmax=max([r['elapsedSeconds'] for r in all_rows] or [1]) or 1
    ymax=max([r['metrics']['physicalFootprintBytes']/MIB for r in all_rows] or [1]) or 1
    lines=[]
    for group in groups:
        points=' '.join('%.2f,%.2f' % (40+r['elapsedSeconds']/xmax*900,220-r['metrics']['physicalFootprintBytes']/MIB/ymax*190) for r in group)
        lines.append('<polyline points="%s" fill="none" stroke="#167566" stroke-width="2" />' % points)
        for r in group:
            lines.append('<circle cx="%.2f" cy="%.2f" r="3" fill="#167566"><title>%.2f s: %.2f MiB</title></circle>' % (40+r['elapsedSeconds']/xmax*900,220-r['metrics']['physicalFootprintBytes']/MIB/ymax*190,r['elapsedSeconds'],r['metrics']['physicalFootprintBytes']/MIB))
    return '<svg viewBox="0 0 980 260" role="img" aria-label="Physical footprint in MiB over elapsed seconds; gaps are disconnected"><text x="5" y="15">MiB (max %.2f)</text><text x="800" y="250">Elapsed seconds (%.1f)</text>%s</svg>' % (ymax,xmax,''.join(lines))


def generate_report(results_dir):
    root=Path(results_dir); source=root/'performance/samples.jsonl'; rows=[]
    truncated_tail = False
    if source.exists():
        lines = source.read_bytes().splitlines(keepends=True)
        for i, line in enumerate(lines, 1):
            if not line.strip(): continue
            try:
                row = json.loads(line)
            except (ValueError, UnicodeError) as exc:
                if rows and i == len(lines) and not line.endswith(b'\n'):
                    truncated_tail = True
                    break
                raise ValueError('%s line %d: %s' % (source,i,exc)) from exc
            if not isinstance(row,dict): raise ValueError('%s line %d: expected object' % (source,i))
            rows.append(row)
    run=read_json(root/'run-summary.json',{}); monitor=read_json(root/'monitor/report.json',{})
    if not isinstance(run,dict) or not isinstance(monitor,dict): raise ValueError('run summary and monitor report must be objects')
    collector=read_json(root/'performance/collector-summary.json',{})
    if not isinstance(collector,dict): raise ValueError('collector summary must be an object')
    collector_exit = run.get('performanceCollectorExitCode')
    failed_collector = type(collector_exit) is int and collector_exit != 0
    missing_summary = not collector and (failed_collector or truncated_tail)
    if missing_summary:
        recorded = [row['elapsedSeconds'] for row in rows
                    if number(row.get('elapsedSeconds')) and row['elapsedSeconds'] >= 0]
        collector = dict(failure='collector_summary_missing')
        if recorded:
            collector.update(durationSeconds=max(recorded), durationSource='last_recorded_sample')
    if truncated_tail:
        collector.update(truncatedSampleTail=True)
    if failed_collector:
        collector['exitCode'] = collector_exit
    incomplete_capture = failed_collector or truncated_tail or bool(collector.get('failure'))
    duration=collector.get('durationSeconds',run.get('durationSeconds'))
    capture=collector if collector.get('startedAt') and collector.get('endedAt') else run
    if duration is None and capture.get('startedAt') and capture.get('endedAt'):
        try: duration=(datetime.fromisoformat(capture['endedAt'].replace('Z','+00:00'))-datetime.fromisoformat(capture['startedAt'].replace('Z','+00:00'))).total_seconds()
        except (ValueError,TypeError) as exc: raise ValueError('Invalid run start/end timestamp') from exc
    summary=summarize_samples(rows,collector.get('intervalSeconds',run.get('sampleIntervalSeconds',run.get('memoryIntervalSeconds',5))),duration,run.get('memoryGrowthThresholds'))
    summary.update(run_id=run.get('run_id'),bundleId=run.get('bundleId'),process=run.get('process'))
    summary['collector']=collector
    summary['cpu']=summarize_cpu(rows,summary['intervalSeconds'],summary['durationSeconds'])
    summary['cpuRequired']=run.get('cpuRequired',True)
    summary['measurementScope']='memory_and_cpu' if summary['cpuRequired'] else 'memory_only'
    if incomplete_capture:
        if summary['quality'] == 'ok': summary['quality'] = 'incomplete'
        if summary['cpu']['quality'] == 'ok': summary['cpu']['quality'] = 'incomplete'
    summary['fullMetricsPassed']=summary['cpuRequired'] and summary['quality']=='ok' and summary['cpu']['quality']=='ok'
    errors=monitor.get('errors',[])
    if not isinstance(errors,list) or any(not isinstance(e,dict) for e in errors): raise ValueError('monitor errors must be an array of objects')
    actions=[]; log=root/'monitor/fastbot.log'
    if log.exists():
        for line in log.read_text(encoding='utf-8').splitlines():
            match=re.search(r'^(\d{4}-\d\d-\d\d[ T]\d\d:\d\d:\d\d(?:\.\d+)?[+-]\d{4}).*?\bstate\s+(\S+)\s+action\s+(.*)',line)
            if match: actions.append(dict(timestamp=datetime.strptime(match[1].replace('T',' '), '%Y-%m-%d %H:%M:%S.%f%z' if '.' in match[1] else '%Y-%m-%d %H:%M:%S%z').isoformat(),state=match[2],action=match[3]))
    monitor_exit=monitor.get('exitCode',run.get('monitorExitCode',run.get('exitCode')))
    log_quality='unavailable' if not monitor or not number(monitor.get('targetLogLines')) or monitor.get('targetLogLines',0)<=0 else ('ok' if monitor.get('deviceStreamReady') is True and ((monitor.get('status') in ('passed','ok','completed','no_js_error_observed') and monitor_exit==0) or (monitor.get('status')=='js_error' and monitor_exit==2)) else 'incomplete')
    monitor_outcome = 'unknown' if monitor_exit is None else ('passed' if monitor_exit == 0 else 'failed')
    verdict = (run.get('acceptance') or {}).get('tool_acceptance', {}).get('status')
    exit_code = run.get('exitCode')
    outcome = verdict or ('unknown' if exit_code is None else 'passed' if exit_code == 0 else 'failed')
    native=run.get('nativeCrash') if isinstance(run.get('nativeCrash'),dict) else {}
    native_findings=native.get('findings') if isinstance(native.get('findings'),list) else []
    issues={'testOutcome':outcome,'monitorOutcome':monitor_outcome,'logQuality':log_quality,
            'cpuQuality':summary['cpu']['quality'],'memoryQuality':summary['quality'],'memoryRisk':summary['risk'],'nativeCrashStatus':native.get('status','not_evaluated'),'nativeFindings':native_findings,
            'errors':errors,'actions':actions,'pidRestarts':[s for i,s in enumerate(summary['segments']) if i and (s['pid'],s['segmentId'])!=(summary['segments'][i-1]['pid'],summary['segments'][i-1]['segmentId'])]}
    esc=lambda v:html.escape(str(v),quote=True)
    timeline=[]
    def add_event(stamp, kind, payload):
        instant=None
        if stamp:
            try:
                instant=datetime.fromisoformat(str(stamp).replace('Z','+00:00'))
                if instant.tzinfo is None: instant=None
            except (ValueError,TypeError): pass
        timeline.append({'timestamp':instant.astimezone(timezone.utc).isoformat().replace('+00:00','Z') if instant else None,
                         'sortTime':instant.timestamp() if instant else None,'kind':kind,'details':payload})
    for e in native_findings:add_event(e.get('timestamp'),'Native OS report',e)
    for e in errors: add_event(e.get('observedAt'), 'JavaScript / monitor error',e)
    for a in actions: add_event(a['timestamp'],'Action',a)
    for segment in issues['pidRestarts']:
        stamp=None
        if collector.get('startedAt'):
            try:
                start=datetime.fromisoformat(collector['startedAt'].replace('Z','+00:00'))
                stamp=(start+timedelta(seconds=segment['startedElapsedSeconds'])).isoformat()
            except (ValueError,TypeError): pass
        add_event(stamp,'PID restart',segment)
    timeline.sort(key=lambda event:event['sortTime'] if event['sortTime'] is not None else float('inf'))
    issues['timeline']=timeline
    try:
        from .view import render_report
    except ImportError:
        from view import render_report
    (root/'performance').mkdir(parents=True,exist_ok=True)
    (root/'performance/summary.json').write_text(json.dumps(summary,indent=2)+'\n',encoding='utf-8')
    (root/'issues.json').write_text(json.dumps(issues,indent=2,ensure_ascii=False)+'\n',encoding='utf-8')
    with (root/'performance/memory.csv').open('w',newline='',encoding='utf-8') as stream:
        fields=['timestamp','elapsedSeconds','pid','segmentId','status','physicalFootprintBytes','residentBytes','reason']; writer=csv.DictWriter(stream,fieldnames=fields); writer.writeheader()
        for r in rows: writer.writerow({k:(r.get('metrics',{}).get(k,'') if k in ('physicalFootprintBytes','residentBytes') else r.get(k,'')) for k in fields})
    with (root/'performance/cpu.csv').open('w',newline='',encoding='utf-8') as stream:
        writer=csv.writer(stream);writer.writerow(['timestamp','elapsedSeconds','pid','segmentId','status','percentOfCore'])
        for row in rows:writer.writerow([row.get('timestamp'),row.get('elapsedSeconds'),row.get('pid'),row.get('segmentId'),row.get('cpu',{}).get('status','missing'),row.get('cpu',{}).get('percentOfCore')])
    page=render_report(run,monitor,collector,summary,issues,rows,root)
    (root/'performance-detail.html').write_text(page,encoding='utf-8')
    from standard_report import render
    render(root, 'ios', run, summary, rows)
    standard=(root/'report.html').read_text(encoding='utf-8')
    (root/'standard-report.html').write_text(standard,encoding='utf-8')
    return {'summary':summary,'issues':issues,'reportPath':str(root/'report.html')}


def main():
    parser=argparse.ArgumentParser(description=__doc__); parser.add_argument('results',type=Path); args=parser.parse_args()
    try: result=generate_report(args.results)
    except (ValueError,OSError) as exc: parser.exit(1,'Report generation failed: %s\n'%exc)
    print(result['reportPath'])

if __name__=='__main__': main()
