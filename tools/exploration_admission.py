"""Offline stage admission. Never infer business coverage from discovery alone."""
import argparse
import json
import math
from pathlib import Path


def finite(value):
    return type(value) in (int, float) and math.isfinite(value) and value >= 0


def effective_duration(source):
    elapsed=source.get('effectiveSeconds',source.get('elapsedSeconds'))
    if not finite(elapsed):
        return None
    wall=source.get('elapsedSeconds')
    costs=[source.get(k,0) for k in ('startupSeconds','relaunchSeconds','interactionStallSeconds','observationTailSeconds')]
    if not finite(wall) or not all(map(finite,costs)):
        return None
    return max(0,min(elapsed,wall-sum(costs)))


def evaluate(report, seconds):
    source = report.get('exploration') or {}
    metrics = report.get('explorationMetrics') or {}
    audit = metrics.get('interaction') or {}
    graph = metrics.get('graph') or {}
    acceptance = report.get('acceptance') or {}
    elapsed = effective_duration(source)
    valid_tabs = finite(graph.get('tabs')) and graph['tabs'] > 0
    checks = {
        'duration': finite(elapsed) and elapsed >= seconds and source.get('completed') is True
                    and source.get('stopReason') == 'time_budget',
        'workload': finite(metrics.get('executed')) and metrics['executed'] > 0,
        'evidence': source.get('evidenceStatus') == 'complete' and source.get('finalSnapshotAvailable') is True,
        'native': (report.get('nativeCrash') or {}).get('status') == 'passed',
        'performance': (acceptance.get('performance') or {}).get('full_metrics_passed') is True,
        'tool': report.get('exitCode') == 0 and (acceptance.get('tool_acceptance') or {}).get('passed') is True,
        'loop': finite(metrics.get('loopRatio')) and metrics['loopRatio'] <= .15,
        'invalid': finite(metrics.get('invalidRatio')) and metrics['invalidRatio'] <= .10,
        'naturalEscape': audit.get('naturalExitGate') is True and metrics.get('restarts') == 0
                         and finite(metrics.get('longestRegion')) and metrics['longestRegion'] <= 90,
        'tabArrival': valid_tabs and finite(graph.get('reachedTabs')) and
                      .8 <= graph['reachedTabs']/graph['tabs'] <= 1,
        'evidenceOfDepth': finite(graph.get('moduleAnchors')) and graph['moduleAnchors'] > 0,
    }
    failures = [k for k, ok in checks.items() if not ok]
    return dict(run=report.get('run_id'), requestedSeconds=seconds, effectiveSeconds=elapsed,
                checks=checks, failed=failures, stagePassed=not failures,
                discoveredFamilies=graph.get('entryFamilies'), reachedFamilies=graph.get('reachedFamilies'),
                reachableEntryRate=None, releaseVerified=False)


def comparison(before, after):
    keys=('device','bundleId','appVersion','sampleIntervalSeconds','seed')
    equivalent=all(before.get(k) is not None and before.get(k)==after.get(k) for k in keys)
    equivalent=equivalent and before.get('explorationPolicy')=='shadow' and after.get('explorationPolicy')=='adaptive'
    left,right=(evaluate(r,600) for r in (before,after))
    comparable=equivalent and all(r['checks'][k] for r in (left,right)
                                  for k in ('duration','workload','evidence','native','tool','performance'))
    comparable=comparable and abs(left['effectiveSeconds']-right['effectiveSeconds'])<=1
    changes={}
    for k in ('region','module','scene','transition'):
        a,b=((r.get('explorationMetrics') or {}).get('coverage',{}).get(k) for r in (before,after))
        changes[k]=b-a if comparable and finite(a) and finite(b) else None
    gains=all(v is not None and v >= (0 if k=='region' else 1) for k,v in changes.items())
    return dict(comparable=comparable, delta=changes, baseline=left, candidate=right,
                eligibleForEndurance=bool(comparable and right['stagePassed'] and gains),releaseVerified=False)


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('candidate',type=Path)
    parser.add_argument('--shadow',type=Path)
    parser.add_argument('--minutes',type=int,choices=(10,30,90,600),default=10)
    args=parser.parse_args()
    load=lambda d: json.loads((d/'run-summary.json').read_text())
    result=(comparison(load(args.shadow),load(args.candidate)) if args.shadow
            else evaluate(load(args.candidate),args.minutes*60))
    print(json.dumps(result,ensure_ascii=False,indent=2))
    raise SystemExit(0 if result.get('eligibleForEndurance',result.get('stagePassed')) else 1)
