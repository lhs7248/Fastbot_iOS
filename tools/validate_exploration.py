"""Host-side, fail-closed staged validation of an explicitly pinned test build."""
import argparse
import hashlib
import json
import os
import subprocess
import sys
from pathlib import Path

from adaptive_exploration import atomic_json, installed_version
from exploration_admission import comparison, evaluate


def plan(seeds):
    for i, seed in enumerate(seeds):
        pair = ('shadow','adaptive') if i % 2 == 0 else ('adaptive','shadow')
        for policy in pair:
            yield policy, seed, 10
    for minutes in (30,90,600):
        yield 'adaptive', seeds[0], minutes


def validate(seeds, execute, save):
    history=[]
    controls={}
    for policy, seed, minutes in plan(seeds):
        stage=dict(policy=policy, seed=seed, minutes=minutes)
        history.append(stage)
        save(dict(state='running', stages=history))
        try:
            report=execute(policy,seed,minutes)
            if (report.get('explorationPolicy'),report.get('seed'))!=(policy,seed):
                raise ValueError('configuration_mismatch')
            result=evaluate(report,minutes*60)
            stage['admission']=result
            if minutes==10:
                pair=controls.setdefault(seed,{})
                pair[policy]=report
                if len(pair)==2:
                    stage['comparison']=comparison(pair['shadow'],pair['adaptive'])
                    passed=stage['comparison']['eligibleForEndurance']
                else:
                    # A shadow run may be inefficient, but must be complete.
                    passed=all(result['checks'][k] for k in ('duration','workload','evidence','native','tool','performance'))
            else:
                passed=result['stagePassed']
        except (OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
            stage['failure']=type(error).__name__
            save(dict(state='blocked',stages=history))
            raise
        if not passed:
            save(dict(state='not_admitted',stages=history))
            return False
        save(dict(state='verified_stage',stages=history))
    save(dict(state='duration_stages_complete',stages=history,releaseVerified=False))
    return True


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--test-bundle',required=True)
    parser.add_argument('--device',required=True)
    parser.add_argument('--expected-version',required=True)
    parser.add_argument('--seeds',type=int,nargs='+',default=[42,43,44])
    parser.add_argument('--photo-access',choices=('manual','full'),default='manual')
    parser.add_argument('--ignore-dev-grayrules-404',action='store_true')
    parser.add_argument('--camera-access',choices=('manual','allow'),default='manual')
    parser.add_argument('--memory-context')
    parser.add_argument('--execute',action='store_true')
    args=parser.parse_args()
    if len(set(args.seeds))<3 or len(set(args.seeds))!=len(args.seeds) or any(not 0<s<2**32 for s in args.seeds):
        parser.error('use at least three distinct positive uint32 seeds')
    if not args.execute:
        print(json.dumps(list(plan(args.seeds))))
        return 0
    root=Path(__file__).resolve().parents[1]
    out=root/'.fastbot'/'validation'
    out.mkdir(parents=True,exist_ok=True)
    import tempfile
    folder=Path(tempfile.mkdtemp(prefix='stages-',dir=out))
    print(folder,flush=True)
    identity=dict(device=args.device,bundle_id=args.test_bundle)
    def runner_digest():
        digest=hashlib.sha256()
        for base in ('Fastbot-iOS','tools'):
            for path in sorted((root/base).rglob('*')):
                if path.is_file() and path.suffix in ('.m','.mm','.cpp','.h','.hpp','.py','.sh','.xcscheme','.podspec','.pbxproj'):
                    digest.update(str(path.relative_to(root)).encode())
                    digest.update(path.read_bytes())
        return digest.hexdigest()
    pinned=runner_digest()

    def execute(policy,seed,minutes):
        if runner_digest()!=pinned or installed_version(identity,())!=args.expected_version:
            raise ValueError('source_or_app_changed')
        command=[sys.executable,str(root/'tools/run_fastbot.py'),'--device',args.device,
                 '--bundle-id',args.test_bundle,'--expected-version',args.expected_version,
                 '--seed',str(seed),'--exploration-policy',policy,'--minutes',str(minutes),
                 '--sample-interval','1','--photo-access',args.photo_access,'--camera-access',args.camera_access,
                 '--live-report']
        if args.ignore_dev_grayrules_404:
            command.append('--ignore-dev-grayrules-404')
        if args.memory_context and minutes>10:
            command.extend(['--memory-context',args.memory_context])
        log=folder/f'{policy}-{seed}-{minutes}.log'
        with log.open('x') as stream:
            code=subprocess.call(command,stdout=stream,stderr=subprocess.STDOUT,cwd=root)
        with log.open() as stream:
            directory=next((Path(line[9:].strip()) for line in stream if line.startswith('Results: ')),None)
        if not directory or directory.resolve().parent!=(root/'.fastbot/results').resolve():
            raise ValueError('missing_run_directory')
        report=json.loads((directory/'run-summary.json').read_text())
        if (report.get('device'),report.get('bundleId'),report.get('appVersion'))!=(
                args.device,args.test_bundle,args.expected_version):
            raise ValueError('run_identity_changed')
        if code:
            report['exitCode']=code
        return report
    return 0 if validate(args.seeds,execute,lambda data:atomic_json(folder/'validation.json',dict(data,source=pinned))) else 7


if __name__=='__main__':
    raise SystemExit(main())
