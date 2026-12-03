# coding: utf-8
"""Offline standard report v1. No device access or external resources."""
import datetime as dt
import html
import json
import math
import re
from pathlib import Path
VERSION=2

def read(path,default):
    if not path.exists():return default
    return json.loads(path.read_text())
def lines(path):
    return [json.loads(s) for s in path.read_text().splitlines() if s.strip()] if path.exists() else []
def epoch(s):
    try:
        d=dt.datetime.fromisoformat(s.replace('Z','+00:00'))
        return d.timestamp() if d.tzinfo else None
    except (ValueError,TypeError,AttributeError):return None

def memory_samples(rows, platform, origin):
    points=[]
    for i,row in enumerate(rows):
        mem=row.get('memory',{}) if platform=='android' else row.get('metrics',{})
        t=mem.get('elapsedSeconds',row.get('elapsedSeconds'))
        if platform=='ios':
            instant=epoch(row.get('timestamp'))
            t=instant-origin if instant is not None and origin is not None else None
        value=mem.get('pssBytes') if platform=='android' else mem.get('physicalFootprintBytes')
        status=mem.get('status') if platform=='android' else row.get('status')
        if status=='ok' and type(t) in (int,float) and math.isfinite(t) and t>=0 and type(value) is int and value>=0:
            points.append(dict(t=t,mib=value/1048576,pid=mem.get('pid',row.get('pid')),segment=mem.get('segmentId',row.get('segmentId')),source_index=i))
    return points

def normalize(root,platform,run,summary,rows):
    quality=read(root/'system-quality.json',{}) if platform=='android' else summary
    origin=epoch(quality.get('startedAt')) if platform=='android' else epoch(run.get('startedAt'))
    points=memory_samples(rows,platform,origin)
    events=[];assets=[];warnings=[]
    if platform=='android':
        log=root/'fastbot.log'
        for number,s in enumerate(log.read_text(errors='replace').splitlines() if log.exists() else [],1):
            m=re.search(r'at_ms=(\d+)',s)
            if m and origin is not None and any(k in s for k in ('READONLY_EXECUTED ','READONLY_FAILED ','READONLY_PAGE ')):
                events.append(dict(t=int(m[1])/1000-origin,text=s.split('] ',1)[-1],source='fastbot.log',line=number))
        for p in sorted(set((root/'fastbot-output').glob('*.png')) | set((root/'page-evidence').glob('*.png'))):
            m=re.search(r'-(\d{13})\.png$',p.name)
            if m and origin is not None:assets.append(dict(t=int(m[1])/1000-origin,path=str(p.relative_to(root))))
    else:
        for number,row in enumerate(lines(root/'exploration/exploration.jsonl'),1):
            t=epoch(row.get('timestamp'))
            if t is not None and origin is not None and row.get('kind') in ('action','action_effect','page_observation'):
                events.append(dict(t=t-origin,text=json.dumps(row,ensure_ascii=False),source='exploration/exploration.jsonl',line=number))
        from ios_report_evidence import capture_assets
        assets.extend(capture_assets(root,origin,epoch))
        if not assets:warnings.append('iOS截图未提供可验证的时间清单时不猜测与采样点的对应关系。')
    if platform=='android' and origin is not None:
        for number,event in enumerate(read(root/'trigger-events.json',[]),1):
            stamp=event.get('timestamp')
            if type(stamp) in (int,float) and math.isfinite(stamp):
                events.append(dict(t=stamp-origin,text=json.dumps(event,ensure_ascii=False),source='trigger-events.json',line=number))
    if origin is None:warnings.append('缺少带时区时间基准，无法关联操作时间。')
    if not points:warnings.append('无可用内存采样，图表未评估；不能由此判定性能正常。')
    return dict(schema_version=VERSION,platform=platform,run_id=run.get('run_id',root.name),memory_metric='PSS' if platform=='android' else 'physical footprint',points=points,events=events,assets=assets,warnings=warnings,quality=quality)

def cpu_samples(rows, platform, run):
    origin=epoch(run.get('startedAt')) if platform=='ios' else None
    points=[]
    for index,row in enumerate(rows):
        cpu=row.get('cpu',{});value=cpu.get('percentOfCore')
        t=cpu.get('elapsedSeconds',row.get('elapsedSeconds'))
        if platform=='ios':
            instant=epoch(row.get('timestamp'));t=instant-origin if instant is not None and origin is not None else None
        if cpu.get('status')!='ok' or type(value) not in (int,float) or not math.isfinite(value) or value<0 or type(t) not in (int,float) or not math.isfinite(t) or t<0:continue
        points.append(dict(t=t,value=value,pid=cpu.get('pid',row.get('pid')),segment=cpu.get('segmentId',row.get('segmentId')),interval=cpu.get('intervalSeconds'),index=index))
    return points

def cpu_panel(rows, data, platform, run, *, show_chart=True):
    """Static interval CPU plot with separate, hidden-by-default evidence records."""
    esc=lambda v:html.escape(str(v),quote=True)
    points=cpu_samples(rows,platform,run)
    if not points:return ('<h2>CPU坐标与操作关联</h2><p>无有效CPU采样或时间基准，未评估；不补零。</p>' if show_chart else ''),[]
    end=max(60,math.ceil(max(p['t'] for p in points)/60)*60);high=max(100,math.ceil(max(p['value'] for p in points)/50)*50)
    x=lambda t:70+960*t/end;y=lambda v:330-270*v/high
    svg=['<h2>CPU坐标与操作关联</h2><p>单核100%口径，可超过100%。点值是计数器区间平均，不是瞬时值；点击点查看区间操作与前序截图。截图时间接近不代表因果。</p><svg id="cpu-chart" viewBox="0 0 1100 400" role="img" aria-label="CPU区间平均占用时间图">']
    for v in range(0,high+1,50):svg.append('<path d="M70 %.2fH1030" stroke="#ddd"/><text x="60" y="%.2f" text-anchor="end">%d</text>'%(y(v),y(v)+5,v))
    for t in range(0,end+1,max(60,int(end/10/60)*60)):svg.append('<text x="%.2f" y="360" text-anchor="middle">%ds</text>'%(x(t),t))
    svg.append('<path d="M70 50V330H1030" stroke="#475569" fill="none"/><text x="20" y="25">CPU (single core %)</text><text x="850" y="390">经过时间（秒）</text>')
    records=[]
    for i,p in enumerate(points):
        previous=points[i-1] if i else None
        same=previous and (p['pid'],p['segment'])==(previous['pid'],previous['segment'])
        interval=p['interval'];known=type(interval) in (int,float) and math.isfinite(interval) and interval>0
        if not known and same and p['index']==previous['index']+1:interval=p['t']-previous['t'];known=interval>0
        if show_chart and same and p['index']==previous['index']+1 and known and 0<p['t']-previous['t']<=interval*1.5:
            svg.append('<path d="M%.2f %.2fL%.2f %.2f" stroke="#7c3aed" stroke-width="2"/>'%(x(previous['t']),y(previous['value']),x(p['t']),y(p['value'])))
        if show_chart:svg.append('<a href="#cpu-sample-%d"><circle cx="%.2f" cy="%.2f" r="5" fill="#7c3aed"><title>C%d %.2fs %.2f%%</title></circle></a>'%(i,x(p['t']),y(p['value']),i+1,p['t'],p['value']))
        start=max(0,p['t']-interval) if known else None
        events=[e for e in data['events'] if start is not None and start<e['t']<=p['t']]
        text='\n'.join('[%.3fs] %s (%s:%d)'%(e['t'],e['text'],e['source'],e['line']) for e in events) or ('无已记录关联事件，不代表静置。' if known else '缺少可靠区间长度，不猜测操作范围。')
        before=[s for s in data['assets'] if s['t']<=p['t']];shot=max(before,key=lambda s:s['t']) if before else None
        picture=('<p>前序截图早于采样 %.2f秒</p><a href="%s"><img loading="lazy" src="%s" alt="前序页面"></a>'%(p['t']-shot['t'],esc(shot['path']),esc(shot['path']))) if shot else '<p>无可验证的前序截图。</p>'
        records.append('<article class="sample-record" id="cpu-sample-%d"><h3>C%d · %.2fs · CPU %.2f%%</h3><p>区间 %s；PID %s / 段 %s。iOS计数器时基为procAge；操作关联使用主机时间，缓冲延迟可能影响对齐。</p><div class="columns"><pre>%s</pre><div>%s</div></div><a href="#%s">返回CPU曲线</a></article>'%(i,i+1,p['t'],p['value'],esc('%.2f—%.2f秒'%(start,p['t']) if known else '未取得'),esc(p['pid']),esc(p['segment']),esc(text),picture,'cpu-chart' if show_chart else 'metric-timeline'))
    if not show_chart:svg=[]
    svg.append(('</svg>' if show_chart else '')+'<details><summary>展开CPU采样点索引（%d点）</summary>'%len(points))
    svg.extend('<a href="#cpu-sample-%d">C%d · %.1fs · %.1f%%</a>'%(i,i+1,p['t'],p['value']) for i,p in enumerate(points));svg.append('</details>')
    return ''.join(svg)+''.join(records),points

def crash_evidence(root, run, data):
    """Preserve candidates; merge only repeated references to the exact same source line."""
    origin=epoch(data['quality'].get('startedAt'))
    records=[];seen=set();cache={}
    for finding in run.get('findings',[]):
        source=finding.get('source','');line=finding.get('line');key=(source,line,finding.get('kind'))
        if key in seen:continue
        seen.add(key)
        path=(root/source).resolve()
        safe=bool(source) and path.is_relative_to(root.resolve()) and path.is_file()
        if safe and source not in cache:cache[source]=path.read_text(errors='replace').splitlines()
        lines_=cache.get(source,[]);valid=type(line) is int and 1<=line<=len(lines_)
        text=lines_[line-1] if valid else ''
        # Only the actual candidate line supplies time; never borrow a nearby timestamp.
        match=re.match(r'^\s*(\d{10}\.\d+)\s',text) if source=='logcat.log' else re.search(r'\bat_ms=(\d{13})\b',text)
        stamp=float(match[1])/(1000 if source!='logcat.log' else 1) if match else None
        t=stamp-origin if stamp is not None and origin is not None else None
        if t is not None and t<0:t=None
        events=[e for e in data['events'] if t is not None and t-30<=e['t']<=t]
        shots=[a for a in data['assets'] if t is not None and a['t']<=t]
        shot=max(shots,key=lambda a:a['t']) if shots else None
        records.append(dict(kind=finding.get('kind','unknown'),source=source,line=line,t=t,
            phase=finding.get('phase'),confirmed=finding.get('confirmed') is True,
            context='\n'.join('%d: %s'%(i+1,lines_[i]) for i in range(max(0,line-6),min(len(lines_),line+40))) if valid else '',
            source_available=safe,events=events,screenshot=shot))
    return records

def crash_section(records):
    esc=lambda value:html.escape(str(value),quote=True)
    out=['<h2 id="crash-evidence">异常与崩溃证据</h2>']
    if not records:return ''.join(out)+'<p>本轮未记录故障候选；结论仍以采集质量与稳定性验收为准。</p>'
    out.append('<p>共 %d 条独立日志位置。仅合并同一来源、行号和类型的重复引用；跨日志可能是同一事故，不能当作独立崩溃次数。时间关联不证明因果。</p>'%len(records))
    for i,r in enumerate(records):
        out.append('<article id="crash-%d"><h3>E%d · %s · %s</h3><p>%s · 阶段 %s · %s:%s</p>'%(i,i+1,esc(r['kind']),('已确认' if r['confirmed'] else '待确认候选'),('%.2f秒'%r['t'] if r['t'] is not None else '异常时间未取得，无法关联曲线'),esc(r['phase']),esc(r['source']),esc(r['line'])))
        if r['source_available']:out.append('<a href="%s">打开原始日志</a>'%esc(r['source']))
        out.append('<details><summary>'+esc(r.get('contextLabel','日志上下文与堆栈线索（最多前5／后40行）'))+'</summary><pre>'+esc(r['context'] or '原始日志或对应行缺失，无法提取堆栈。')+'</pre><p>这是原始上下文，可能夹杂其他进程输出，未自动确认根因。</p></details>')
        actions='\n'.join('[%.3fs] %s (%s:%s)'%(e['t'],e['text'],e['source'],e['line']) for e in r['events']) or '无可验证的前30秒操作记录。'
        out.append('<details><summary>异常前30秒操作与最近前序截图</summary><pre>'+esc(actions)+'</pre>')
        shot=r['screenshot']
        if shot:out.append('<p>截图早于异常 %.2f秒，不保证为崩溃瞬间页面。</p><a href="%s"><img loading="lazy" src="%s" alt="异常前序截图"></a>'%(r['t']-shot['t'],esc(shot['path']),esc(shot['path'])))
        else:out.append('<p>无可验证的前序截图。</p>')
        out.append('</details></article>')
    return ''.join(out)

def mark_crashes(chart,records,points):
    if not points:return chart
    end=max(60,math.ceil(max(p['t'] for p in points)/60)*60)
    markers=[]
    for i,r in enumerate(records):
        if r['t'] is None or not 0<=r['t']<=end:continue
        x=70+960*r['t']/end
        markers.append('<a href="#crash-%d"><path d="M%.2f 50V330" stroke="#dc2626" stroke-dasharray="5 4"/><text x="%.2f" y="45" fill="#b91c1c">E%d</text><title>异常候选 E%d · %.2fs；点击查看证据</title></a>'%(i,x,x,i+1,i+1,r['t']))
    return chart.replace('</svg>',''.join(markers)+'</svg>',1)

def render(root,platform,run,summary=None,rows=None):
    root=Path(root);summary=summary or {};rows=rows if rows is not None else lines(root/'system-samples.jsonl')
    d=normalize(root,platform,run,summary,rows);esc=lambda x:html.escape(str(x),quote=True)
    if platform=='ios':
        from ios_report_evidence import crash_records
        crashes=crash_records(root,run,d,epoch)
    else:crashes=crash_evidence(root,run,d)
    d['crash_evidence']=crashes
    acceptance=run.get('acceptance',read(root/'acceptance.json',{}));status=acceptance.get('tool_acceptance',{}).get('status','not_evaluated')
    cards=[];samples=d['points'];intervals=[]
    interval=d['quality'].get('intervalSeconds',summary.get('intervalSeconds',15))
    interval=interval if type(interval) in (int,float) and math.isfinite(interval) and interval>0 else 15
    for i,p in enumerate(samples):
        prev=samples[i-1] if i else None;start=prev['t'] if prev else 0
        ev=[e for e in d['events'] if start<e['t']<=p['t']]
        before=[a for a in d['assets'] if a['t']<=p['t']];shot=max(before,key=lambda a:a['t']) if before else None
        delta=p['mib']-prev['mib'] if prev and (p['pid'],p['segment'])==(prev['pid'],prev['segment']) and p['source_index']==prev['source_index']+1 and 0<p['t']-prev['t']<=interval*1.5 else None
        if delta is not None:intervals.append((delta,i,start,p['t']))
        picture=('<p>前序截图早于采样 %.2f秒</p><a href="%s"><img loading="lazy" src="%s" alt="前序页面"></a>'%(p['t']-shot['t'],esc(shot['path']),esc(shot['path']))) if shot else '<p>无可验证的前序截图。</p>'
        actions='\n'.join('[%.3fs] %s (%s:%d)'%(e['t'],e['text'],e['source'],e['line']) for e in ev) or '无可关联事件；不能据此推断设备处于静置。'
        cards.append('<article class="sample-record" id="sample-%d"><h3>P%d · %.2fs · %.2f MiB · Δ %s</h3><p>PID %s / 段 %s</p><div class="columns"><pre>%s</pre><div>%s</div></div><a href="#%s">返回曲线</a></article>'%(i,i+1,p['t'],p['mib'],esc('%.2f MiB'%delta if delta is not None else '无连续同段基线'),esc(p['pid']),esc(p['segment']),esc(actions),picture,'metric-timeline' if platform=='ios' else 'memory-chart'))
    chart='<p>没有可用数据。</p>'
    if samples and platform!='ios':
        maxt=max(60,math.ceil(max(p['t'] for p in samples)/60)*60);maxv=max(200,math.ceil(max(p['mib'] for p in samples)/200)*200);x=lambda t:70+960*t/maxt;y=lambda v:330-270*v/maxv
        svg=['<svg id="memory-chart" viewBox="0 0 1100 400" role="img" aria-label="内存时间坐标图">']
        for v in range(0,maxv+1,200):svg.append('<path d="M70 %.2fH1030" stroke="#ddd"/><text x="60" y="%.2f" text-anchor="end">%d</text>'%(y(v),y(v)+5,v))
        for t in range(0,maxt+1,max(60,int(maxt/10/60)*60)):svg.append('<text x="%.2f" y="360" text-anchor="middle">%ds</text>'%(x(t),t))
        svg.append('<path d="M70 50V330H1030" stroke="#475569" fill="none"/><text x="20" y="25">%s (MiB)</text><text x="850" y="390">经过时间（秒）</text>'%esc(d['memory_metric']))
        # Break curves across gaps, missing source rows and PID/segment changes.
        for a,b in zip(samples,samples[1:]):
            interval=d['quality'].get('intervalSeconds',summary.get('intervalSeconds',15));interval=interval if type(interval) in (int,float) and interval>0 else 15
            if b['source_index']==a['source_index']+1 and (a['pid'],a['segment'])==(b['pid'],b['segment']) and 0<b['t']-a['t']<=interval*1.5:
                svg.append('<path d="M%.2f %.2fL%.2f %.2f" stroke="#2563eb" stroke-width="2"/>'%(x(a['t']),y(a['mib']),x(b['t']),y(b['mib'])))
        for i,p in enumerate(samples):svg.append('<a href="#sample-%d"><circle cx="%.2f" cy="%.2f" r="5" fill="#2563eb"><title>P%d %.2fs %.2f MiB</title></circle></a>'%(i,x(p['t']),y(p['mib']),i+1,p['t'],p['mib']))
        svg.append('</svg>');chart=''.join(svg)
    top=''.join('<tr><td><a href="#sample-%d">%.2f—%.2fs</a></td><td>+%.2f MiB</td></tr>'%(i,start,end,delta) for delta,i,start,end in sorted(intervals,reverse=True)[:8] if delta>0)
    links=[]
    for name in ('report.json','run-summary.json','acceptance.json','system-quality.json','performance/summary.json','exploration-quality.json','exploration/summary.json','recovery.json','native-crash/summary.json','performance-detail.html','sampling-continuity.json','trigger-events.json','logcat.log','runtime-inputs.json','system-samples.jsonl','performance/samples.jsonl','fastbot.log','exploration/exploration.jsonl','issues.json'):
        if (root/name).exists():links.append('<a href="%s">%s</a>'%(name,name))
    payload=json.dumps(d,ensure_ascii=False,indent=2);(root/'standard-report.json').write_text(payload,encoding='utf-8')
    page='''<!doctype html><html lang="zh-CN"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>标准测试报告V1.1</title><style>body{font:16px/1.7 system-ui;background:#f3f5f8;color:#243047}main{max-width:1200px;margin:20px auto;background:white;padding:25px}svg{width:100%;background:#f8fafc}article.sample-record{display:none}article.sample-record:target{display:block}article{border:1px solid #ddd;padding:15px;margin:14px 0}pre{white-space:pre-wrap;overflow-wrap:anywhere}.columns{display:grid;grid-template-columns:1fr 1fr;gap:16px}img{max-width:100%;max-height:600px}table{border-collapse:collapse;width:100%}details{margin:12px 0}summary{cursor:pointer;font-weight:600}pre{max-height:420px;overflow:auto}td,th{padding:8px;border:1px solid #ddd}a{color:#2563eb;margin:4px;display:inline-block}.note{background:#fff3d7;padding:14px}@media(max-width:700px){.columns{display:block}}.metric-grid{display:grid;grid-template-columns:repeat(4,minmax(0,1fr));gap:12px;margin:20px 0}.metric-card{background:#f6f8fb;border-radius:12px;padding:20px 12px;min-width:0;text-align:center}.metric-card strong{display:block;font-size:27px;overflow-wrap:anywhere}.metric-card span{display:block;color:#64748b;font-size:14px;margin-top:8px}.verdict{padding:18px;border-radius:10px}.verdict.passed{background:#e8f6ec}.verdict.warning{background:#fff3d7}.verdict p{margin-bottom:0}@media(max-width:700px){.metric-grid{grid-template-columns:repeat(2,minmax(0,1fr))}} </style><main>'''
    page+='<h1>标准测试报告 V1.1 · '+esc(platform)+'</h1><p>运行 '+esc(d['run_id'])+' · 统一验收 '+esc(status)+'</p><div class="note">采集质量通过不等于性能正常；覆盖达标不等于业务正确。坐标点关联操作只表示时间相关性，不证明因果。PSS与physical footprint口径不同，禁止直接比较绝对值。</div>'
    environment={k:run.get(k) for k in ('serial','device','package','bundleId','started_at','startedAt','fastbot_runtime','cleanup','guard_build','acceptance','exitCode','monitorExitCode','collectionRequestedSeconds','workloadEndedAt','observationStartedAt','collection') if k in run}
    environment['frozen_inputs']=read(root/'runtime-inputs.json',{})
    device=run.get('serial',run.get('device','未记录'));app=run.get('package',run.get('bundleId','未记录'))
    runtime=run.get('fastbot_runtime') or {};seconds=runtime.get('actual_seconds',run.get('exploration',{}).get('elapsedSeconds','未记录'))
    values=[p['mib'] for p in samples]
    cpu_values=[row.get('cpu',{}).get('percentOfCore') for row in rows if row.get('cpu',{}).get('status')=='ok']
    cpu_values=[v for v in cpu_values if type(v) in (int,float) and math.isfinite(v) and v>=0]
    memory_quality=(summary or d['quality']).get('memory',summary if platform=='ios' else {})
    coverage=memory_quality.get('coverage') if isinstance(memory_quality,dict) else None
    duration=run.get('fastbot_runtime',{}).get('actual_seconds') if platform=='android' else run.get('exploration',{}).get('elapsedSeconds')
    business=run.get('exploration_quality',run.get('exploration',{})) or {}
    if isinstance(business.get('exploration_quality'),dict):business=business['exploration_quality']
    bp=business.get('business_pages');bp=len(bp) if isinstance(bp,list) else bp if type(bp) is int else None
    details=business.get('distinct_detail_states')
    fault_gate=acceptance.get('gates',{}).get('stability',{}).get('status')
    findings=run.get('findings') if platform=='android' else run.get('nativeCrash',{}).get('findings')
    fault_text=str(len(findings)) if isinstance(findings,list) and (findings or fault_gate=='passed') else '未评估'
    baseline=[]
    if samples:
        first=samples[0]
        baseline=[p['mib'] for p in samples if (p['pid'],p['segment'])==(first['pid'],first['segment'])][:5]
    baseline_value=sum(baseline)/len(baseline) if baseline else None
    def formatted(value,unit='',digits=0):
        return (('%.*f'%(digits,value))+unit) if type(value) in (int,float) and math.isfinite(value) else '未评估'
    overview_cards=[('实际原生时长',formatted(duration/60 if type(duration) in (int,float) else None,' min',2)),('业务页',str(bp) if bp is not None else '未评估'),('不同详情',str(details) if type(details) is int else '未评估'),('系统故障候选记录（未去重事故）',fault_text),('CPU区间均值最大值·单核100%',formatted(max(cpu_values) if cpu_values else None,'%',1)),('内存采样覆盖',formatted(coverage*100 if type(coverage) in (int,float) else None,'%',1)),('首段前5点均值',formatted(baseline_value,' MiB',1)),('内存峰值',formatted(max(values) if values else None,' MiB',1))]
    if platform=='ios':
        native=run.get('nativeCrash',{})
        warnings=native.get('resourceWarnings') if isinstance(native,dict) else None
        warning_count=str(len(warnings)) if isinstance(warnings,list) and (warnings or native.get('collection')=='complete') else '未评估'
        overview_cards.append(('CPU 资源告警（未终止）',warning_count))
    verdict={'passed':'本轮工具验收通过','failed':'本轮工具验收未通过','not_evaluated':'本轮证据不足，尚未评估'}.get(status,'本轮尚未评估')
    failed=acceptance.get('tool_acceptance',{}).get('failed_gates',[])
    missing=acceptance.get('tool_acceptance',{}).get('incomplete_gates',[])
    reason='；'.join(filter(None,['未通过门槛：'+', '.join(failed) if failed else '', '缺失门槛：'+', '.join(missing) if missing else '',str(run.get('error',''))]))
    overview='<section aria-label="测试总览"><div class="verdict '+('passed' if status=='passed' else 'warning')+'"><strong>'+esc(verdict)+'</strong><p>'+esc(reason or '仅代表本轮配置和可观测证据范围；不等于全部业务正确或性能基准通过。')+'</p></div><div class="metric-grid">'+''.join('<div class="metric-card"><strong>'+esc(value)+'</strong><span>'+esc(label)+'</span></div>' for label,value in overview_cards)+'</div><p>系统故障0只表示本轮支持范围内未发现候选；缺失证据显示未评估。内存基线为首个进程段前最多5个有效点的均值，峰值非瞬时峰值。CPU数值不代表性能达标。采样窗口可能包含准备与收尾，区别于实际原生探索时长。</p></section>'
    page+=overview
    if platform=='ios' and run.get('explorationMetrics'):
        metrics=run['explorationMetrics']
        graph=metrics.get('graph') or {}
        ledger=read(root/'segments.json',{})
        page+='<h2>探索收益与分段验收</h2>'
        if ledger:
            page+='<p>累计有效 '+formatted(ledger.get('effectiveSeconds'),' 秒',2)+' / '+formatted(ledger.get('requestedSeconds'),' 秒')+' · 故障段 '+str(sum(bool(x.get('crash')) for x in ledger.get('segments',[])))+'。续跑保留原有故障，以下覆盖仅对应当前段。</p>'
        page+='<p>确认 Tab '+formatted(metrics.get('confirmedTabs'))+' · 可比粗粒度场景 '+formatted(metrics.get('coarseScenes'))+' · 已确认模块锚点 '+formatted(graph.get('moduleAnchors'))+' · 已达入口 '+formatted(graph.get('reached'))+' / '+formatted(graph.get('entries'))+' · 循环动作 '+formatted(metrics.get('loops'))+' / '+formatted(metrics.get('executed'))+'</p>'
        page+='<p class="note">模块锚点仅计入从确认选中的 Tab 根页点击、确认进入不同稳定标题页面的记录；该口径无法代表全部业务模块。</p>'
        if graph.get('entryFamilies') is not None:
            page+='<p>归一化入口族 '+formatted(graph.get('reachedFamilies'))+' / '+formatted(graph.get('entryFamilies'))+' · 推断记录族 '+formatted(graph.get('recordFamilies'))+'（对应 '+formatted(graph.get('recordOperations'))+' 个精确操作）</p><p class="note">记录族仅用于结构化覆盖和收益估计，精确操作和真实到达证据独立保留。</p>'
        decision=metrics.get('decisionEvidence')
        if decision:
            page+='<p>全局建议 '+formatted(decision.get('recommendations'))+' · 介入动作 '+formatted(decision.get('appliedSelections'))+' · 实际执行 '+formatted(decision.get('executedSelections'))+' · 观测耗时 P95 '+formatted(decision.get('observationP95Ms'),' ms',2)+'</p>'
        details={'metrics':metrics,'segments':ledger,'retest':read(root/'retest-evidence.json',{})}
        page+='<details><summary>覆盖曲线、退出、分段证据与复测</summary><pre>'+esc(json.dumps(details,ensure_ascii=False,indent=2))+'</pre></details>'
    if platform=='ios' and run.get('collection'):
        page+='<p class="note">探索结束后的 observation_only 仅为系统采样，不计为业务长压通过；JS 监控随探索结束。</p>'
    page+='<h2>环境、配置与验收</h2><p>设备 '+esc(device)+' · 应用 '+esc(app)+' · 实际时长 '+esc(seconds)+' 秒 · 验收 '+esc(status)+'</p><details><summary>查看完整环境、配置与验收详情</summary><pre>'+esc(json.dumps(environment,ensure_ascii=False,indent=2))+'</pre></details>'
    business=run.get('exploration_quality',run.get('exploration',{})) or {}
    if isinstance(business.get('exploration_quality'),dict):business=business['exploration_quality']
    pages=business.get('business_pages');page_count=len(pages) if isinstance(pages,list) else pages if type(pages) is int else '未记录'
    business_text='业务页 '+str(page_count)+' · 切换 '+str(business.get('business_transitions','未记录'))+' · 详情到达 '+str(business.get('verified_detail_arrivals','未记录'))+' · 不同详情 '+str(business.get('distinct_detail_states','未记录'))+' · 深度 '+('通过' if business.get('passed') is True else '未通过或证据不足')
    page+='<h2>业务覆盖与边界</h2><p>'+esc(business_text)+'</p><p>页面覆盖不代表业务正确或全部入口已遍历。</p><details><summary>查看覆盖清单、排除项与完整证据</summary><pre>'+esc(json.dumps(business,ensure_ascii=False,indent=2))+'</pre></details>'
    continuity=read(root/'sampling-continuity.json',{})
    if continuity:
        page+='<h2>采集连续性</h2><p>采集尝试 '+esc(continuity.get('status'))+' · 共 '+esc(continuity.get('attempts'))+' 次 · 最大尝试间隔 '+esc(continuity.get('maxAttemptGapSeconds'))+' 秒</p><details><summary>查看断档与不可采样原因</summary><pre>'+esc(json.dumps(continuity,ensure_ascii=False,indent=2))+'</pre></details>'
    measurement=summary or d['quality']
    def metric_brief(label,value):
        if not isinstance(value,dict):return label+'：未记录'
        state=value.get('status',value.get('quality','未记录'))
        coverage=value.get('coverage');coverage=('%.1f%%'%(coverage*100)) if type(coverage) in (int,float) and math.isfinite(coverage) else '未记录'
        return label+'：'+str(state)+' · 有效 '+str(value.get('validSampleCount',value.get('validSamples','未记录')))+' · 覆盖 '+coverage+' · 最长间隔 '+str(value.get('maxGapSeconds','未记录'))+' 秒'
    memory=measurement.get('memory',measurement) if platform=='ios' else measurement.get('memory',{})
    brief=metric_brief('内存',memory)+'；'+metric_brief('CPU',measurement.get('cpu',{}))
    cpu_html,cpu_points=cpu_panel(rows,d,platform,run,show_chart=platform!='ios')
    d['cpu_points']=cpu_points
    if platform=='ios':
        from ios_metric_timeline import metric_timeline
        chart=('<h2>内存和 CPU 时间对照</h2><p>上下折线共用时间轴。悬浮或用方向键查看采样和前序截图；'
               '使用缩放按钮或 Ctrl/⌘ + 滚轮缩放，滑块平移。CPU 是区间均值，单核为 100%。缺测与进程切换处断线。</p>'
               +metric_timeline(samples,cpu_points,d['assets'],crashes,interval))
    else:
        chart=('<h2>内存坐标与操作关联</h2><p>点击蓝点查看固定记录；不依赖JavaScript。缺测、进程分段和过大间隔不连线。</p>'
               +mark_crashes(chart,crashes,samples))
    page+='<h2>系统采样质量</h2><p>'+esc(brief)+'</p><p>采集质量不等于性能达标；缺失指标不补零。</p><details><summary>查看缺测、进程分段与完整质量数据</summary><pre>'+esc(json.dumps(measurement,ensure_ascii=False,indent=2))+'</pre></details>'+chart
    page+='<h2>最大内存增量区间</h2><table><tr><th>区间</th><th>增量</th></tr>'+(top or '<tr><td colspan="2">无可比较的连续同段增量</td></tr>')+'</table><h2>专项诊断</h2><p>重复路径／静置回落／内存分项：未评估。</p><details><summary>查看诊断范围与缺失证据说明</summary><p>本标准不从随机事件推断受控复测。没有专门固定路径、静置窗口及分项证据时均为未评估；不得从日志静默推断静置。需要单独安排诊断并保留原模型探索结果。</p></details>'
    (root/'standard-report.json').write_text(json.dumps(d,ensure_ascii=False,indent=2),encoding='utf-8')
    cpu_table='<table><tr><th>经过秒</th><th>CPU 单核%</th></tr>'+''.join('<tr><td>%.2f</td><td>%.2f</td></tr>'%(p['t'],p['value']) for p in cpu_points)+'</table>' if cpu_points else '<p>无有效CPU采样，未评估。</p>'
    page+=cpu_html if platform=='ios' else mark_crashes(cpu_html,crashes,cpu_points)
    if platform=='ios' and crashes:
        page+='<p class="note">【发现异常】 · Jetsam终止 '+str(sum(c['kind']=='jetsam_kill' for c in crashes))+'</p>'
    page+=crash_section(crashes)
    page+='<details><summary>查看CPU逐点数据</summary>'+cpu_table+'</details><h2>CPU测量</h2><p>单核100%口径，可超过100%；质量以系统采样报告为准。CPU未采集不能补零。</p>'
    if platform=='ios' and isinstance(summary,dict) and (summary.get('cpu') or {}).get('segmentEvidence'):
        cpu_evidence=summary['cpu']
        page+='<p>进程边界基线重建 '+esc(cpu_evidence.get('processBoundaryWarmups'))+' 次。分段证据可独立核查，完整采样窗口的验收门槛仍保持不变。</p><details><summary>查看 CPU 进程分段证据</summary><pre>'+esc(json.dumps(cpu_evidence['segmentEvidence'],ensure_ascii=False,indent=2))+'</pre></details>'
    page+='<h2>故障与恢复</h2><details><summary>查看故障、采集错误与恢复证据</summary><pre>'+esc(json.dumps({'findings':run.get('findings',run.get('nativeCrash',{})),'cleanup':run.get('cleanup'),'errors':run.get('collection_errors',[])},ensure_ascii=False,indent=2))+'</pre></details>'
    sample_index=' '.join('<a href="#sample-%d">P%d · %.1fs · %.1f MiB</a>'%(i,i+1,p['t'],p['mib']) for i,p in enumerate(samples))
    page+='<h2>采样点与操作记录</h2><p>共 '+str(len(samples))+' 个采样点。展开索引选择，仅显示当前记录。</p><details><summary>展开全部采样点索引</summary>'+sample_index+'</details>'+''.join(cards)+'<h2>证据与缺失项</h2><p>'+esc('；'.join(d['warnings']))+'</p>'+''.join(links)+'<a href="standard-report.json">标准化关联数据</a></main></html>'
    (root/'report.html').write_text(page,encoding='utf-8');return root/'report.html'
