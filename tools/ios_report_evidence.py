"""Offline iOS evidence adapter for the Android standard report template."""
import hashlib
import json
from pathlib import Path

def local_file(root, relative):
    if not isinstance(relative,str) or not relative:return None
    path=(root/relative).resolve()
    return path if path.is_relative_to(root.resolve()) and path.is_file() else None

def capture_assets(root, origin, epoch, *, folder="device"):
    if origin is None:return []
    assets=[]
    # These checkpoints were written alongside the first screenshot. A later
    # observation of the same page does not create a new screenshot timestamp.
    evidence = root/'exploration'/folder
    files = evidence.glob('observed-*.json') if folder == 'live' else evidence.rglob('observed-*.json')
    for file in sorted(files):
        if local_file(root,str(file.relative_to(root))) is None:continue
        shot=file.with_suffix('.png')
        if local_file(root,str(shot.relative_to(root))) is None:continue
        try:
            checkpoint=json.loads(file.read_text())
            stamp=epoch(checkpoint.get('timestamp'))
            if stamp is not None and stamp>=origin:
                assets.append({'t':stamp-origin,'path':str(shot.relative_to(root))})
        except (ValueError,OSError,AttributeError):continue
    return assets

def crash_records(root,run,data,epoch):
    origin=epoch(run.get('startedAt'));records=[];seen=set()
    native=run.get('nativeCrash',{})
    if not isinstance(native,dict):return []
    manifests=[]
    for path in sorted((root/'native-crash').glob('post*/manifest.json')):
        if local_file(root,str(path.relative_to(root))) is None:continue
        try:
            manifest=json.loads(path.read_text())
            for entry in manifest.get('files',[]):manifests.append((path.parent,entry))
        except (OSError,ValueError,AttributeError):continue
    for event in native.get('findings',[]):
        key=(event.get('path'),event.get('sha256'),event.get('category'),event.get('pid'))
        if key in seen:continue
        seen.add(key)
        source=event.get('path','');raw=None
        for directory,entry in manifests:
            if entry.get('remote')!=event.get('path') or not event.get('sha256') or entry.get('sha256')!=event['sha256']:continue
            relative=entry.get('local')
            if not isinstance(relative,str):continue
            path=local_file(root,str((directory/relative).relative_to(root)))
            if path is None:continue
            content=path.read_bytes()
            if hashlib.sha256(content).hexdigest()!=event['sha256']:continue
            source=str(path.relative_to(root.resolve()));raw=content.decode('utf-8',errors='replace');break
        stamp=epoch(event.get('timestamp'))
        t=stamp-origin if origin is not None and stamp is not None and stamp>=origin else None
        events=[e for e in data['events'] if t is not None and t-30<=e['t']<=t]
        shots=[a for a in data['assets'] if t is not None and a['t']<=t]
        metadata=json.dumps(event,ensure_ascii=False,indent=2)
        context=metadata+'\n\n'+(raw[:24000] if raw is not None else '原始报告未保留或校验不匹配；仅展示已有归属结果。')
        records.append({'kind':event.get('category','unknown'),'source':source,'line':None,'t':t,
                        'phase':'OS report','confirmed':True,'context':context,
                        'source_available':raw is not None,'events':events,
                        'screenshot':max(shots,key=lambda a:a['t']) if shots else None,
                        'contextLabel':'系统报告归属与原文摘录（最多24000字符）'})
    return records
