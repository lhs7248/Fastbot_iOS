"""Attach to an existing bundle-owned executable without launch/termination."""
import json,subprocess
from pathlib import Path
from urllib.parse import urlparse,unquote

def resolve_existing(apps,processes,bundle,name):
    targets=[a for a in apps.get('apps',[]) if a.get('bundleIdentifier')==bundle]
    if len(targets)!=1:raise ValueError('Installed bundle identity missing or ambiguous')
    url=urlparse(targets[0].get('url',''))
    if url.scheme!='file':raise ValueError('Installed bundle path unavailable')
    expected=str(Path(unquote(url.path))/name)
    found=[p for p in processes.get('runningProcesses',[]) if unquote(urlparse(p.get('executable','')).path)==expected]
    if len(found)!=1 or type(found[0].get('processIdentifier')) is not int or found[0]['processIdentifier']<=0:raise ValueError('Existing target process missing or ambiguous; manual launch required')
    return found[0]

def attach(settings,results,lock_fds=()):
    data={}
    for kind in ('apps','processes'):
        path=results/('attach-'+kind+'.json')
        with (results/('attach-'+kind+'.log')).open('w') as log:
            subprocess.run(['xcrun','devicectl','device','info',kind,'--device',settings['device'],'--json-output',str(path)],stdout=log,stderr=subprocess.STDOUT,check=True,timeout=30,pass_fds=lock_fds)
        data[kind]=json.loads(path.read_text())['result']
    process=resolve_existing(data['apps'],data['processes'],settings['bundle_id'],settings['process'])
    (results/'performance-target.json').write_text(json.dumps({'result':{'process':process}}))
    return settings['process']
