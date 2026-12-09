"""Run-local exploration measurements. Legacy inputs never infer missing controls."""
import collections
import datetime
import json
import math
import re
from pathlib import Path


def rows(path):
    if not path.exists():
        return
    with path.open() as stream:
        for line in stream:
            if not line.strip():
                continue
            try:
                event = json.loads(line)
            except ValueError:
                continue
            if isinstance(event, dict):
                yield event


def coarse_scene(event):
    if not all(k in event for k in ('activityKey', 'candidateCount', 'nodeCount')):
        return None
    activity = event['activityKey']
    name = 'layout' if activity.startswith('ios-source-') else re.sub('[0-9]+', '#', activity)
    count = event['candidateCount']
    bucket = max(x for x in (0, 1, 2, 3, 4, 5, 6, 12, 25) if x <= count)
    return name, bucket, min(10, event['nodeCount'] // 20)


def loop_indices(sequence):
    marked = set()
    for end in range(6, len(sequence)+1):
        for period in range(1, 5):
            start = end - (6 if period == 1 else 3*period)
            if start < 0:
                continue
            block = sequence[start:end]
            if None not in block and block[period:] == block[:-period]:
                marked.update(range(start, end))
                break
    return marked


def action_results(events):
    """Attribute outcomes once, without inferring a transition from a fingerprint change."""
    outcomes = collections.Counter()
    pending = None
    transitions = set()
    frontier_observed = False
    def finish():
        nonlocal pending
        if pending is not None:
            outcomes[pending['result']] += 1
            pending = None
    for event in events:
        kind = event.get('kind')
        if kind == 'frontier':
            frontier_observed = True
        if kind == 'action':
            finish()
            reason = event.get('reason', '')
            if event.get('executed') is True:
                pending = dict(event, result='UNKNOWN')
            else:
                status = ('STALE' if reason in ('target_stale_or_not_hittable', 'no_hittable_target') else
                          'BLOCKED' if 'obstruction' in reason or 'modal' in reason else
                          'REJECTED' if 'policy' in reason or 'reject' in reason else 'FAILED')
                outcomes[status] += 1
        elif kind in ('recovery', 'snapshot_rejected', 'modal_observation', 'stop_requested', 'app_error'):
            if pending:
                pending['result'] = 'INTERRUPTED' if kind != 'snapshot_rejected' else 'UNKNOWN'
                finish()
        elif kind == 'action_effect' and pending:
            if (event.get('beforeFingerprint') and event.get('beforeFingerprint') == pending.get('beforeFingerprint')
                    and event.get('act') == pending.get('act') and pending['result'] == 'UNKNOWN'):
                pending['result'] = ('NO_CHANGE' if event.get('effect') == 'no_observable_change' else
                                     'SUCCESS' if event.get('effect') == 'changed' else 'UNKNOWN')
        elif kind == 'frontier' and pending and pending['result'] != 'TRANSITION':
            entry, scene = event.get('confirmedEntry'), event.get('scene')
            if entry and scene and pending['result'] != 'NO_CHANGE':
                parts = entry.rsplit('/', 2)
                if len(parts) == 3 and parts[1] == pending.get('act') and parts[0] != scene:
                    token = pending.get('structureToken')
                    if not token or parts[0].rsplit('/', 1)[-1] == token:
                        pending['result'] = 'TRANSITION'
                        transitions.add((entry, scene))
    finish()
    return dict(outcomes=dict(outcomes), confirmedTransitions=len(transitions) if frontier_observed else None)


def measure(directory, summary):
    events = rows(Path(directory)/'exploration/exploration.jsonl')
    scenes, instances, tabs, entries = set(), set(), set(), set()
    structures = set()
    curve, sequences, stays, escapes = [], [[]], [], []
    observed = executed = rejected = unchanged = effects = unknown = missing = 0
    initial_tab = first_entry = None
    start = anchor_time = exit_time = area = first_switch = first_exit = None
    elapsed = float(summary.get('elapsedSeconds') or 0)
    graph = None
    graph_samples = []
    graph_observations = recommendations = applied = applied_executed = 0
    decision_counts = collections.Counter()
    visual_dismissals, recovery_reasons = collections.Counter(), collections.Counter()
    exit_outcomes = collections.Counter()
    seconds = 0
    for event in events:
        kind = event.get('kind')
        if kind == 'page_observation' and isinstance(event.get('monotonicSeconds'), (int, float)):
            stamp = event['monotonicSeconds']
            if start is None:
                start = stamp
            seconds = stamp - start
            while len(curve) < 10 and seconds >= 60*(len(curve)+1):
                curve.append(dict(seconds=60*(len(curve)+1), scenes=len(scenes), tabs=len(tabs), entries=len(entries)))
            tab = event.get('selectedNavigationTab')
            if tab and tab != area:
                if initial_tab is None:
                    initial_tab, first_entry = tab, seconds
                if tab != initial_tab and first_switch is None:
                    first_switch = seconds
                if area is not None:
                    stays.append(seconds-anchor_time)
                    if exit_time is not None:
                        escapes.append(seconds-exit_time)
                exit_time = None
                area, anchor_time = tab, seconds
                tabs.add(tab)
        elif kind == 'recovery':
            recovery_reasons[event.get('reason') or 'unknown'] += 1
            exit_time = None
            if area is not None:
                stays.append(seconds-anchor_time)
            area = anchor_time = None
            sequences.append([])
        elif kind in ('visual_sheet_dismissal', 'visual_sheet_dismissal_observation'):
            visual_dismissals[event.get('result') or 'unknown'] += 1
        elif kind == 'exit_postcondition':
            exit_outcomes[event.get('result') or 'unknown'] += 1
        elif kind == 'frontier':
            entries.update(event.get('entries', []))
            graph_observations += 1
            recommendations += bool((event.get('plan') or {}).get('step'))
            cost = event.get('graphObserveMs')
            if type(cost) in (int, float) and math.isfinite(cost) and cost >= 0:
                graph_samples.append(cost)
        elif kind == 'graph_summary':
            graph = event['graph']
        elif kind == 'region_decision':
            decision_counts[event['reason']] += 1
            if event['reason'] in ('cycle', 'region_budget'):
                exit_time = seconds
                if first_exit is None:
                    first_exit = seconds
            elif event['reason'] in ('exit_loop','exit_limit','exit_unavailable'):
                exit_time = None
        elif kind == 'action':
            observed += 1
            if event.get('plannedStep'):
                applied += 1
                applied_executed += event.get('executed') is True
            if not event.get('structureToken'):
                missing += 1
            if not event.get('executed'):
                rejected += 1
                continue
            executed += 1
            scene = coarse_scene(event)
            sequences[-1].append(scene)
            if scene is not None:
                scenes.add(scene)
            if event.get('instanceToken'):
                instances.add(event['instanceToken'])
            if event.get('structureToken'):
                structures.add(event['structureToken'])
        elif kind == 'action_effect':
            if event.get('exitOutcome'):
                exit_outcomes[event['exitOutcome']] += 1
            effects += 1
            unchanged += event.get('effect') == 'no_observable_change'
    if anchor_time is not None:
        stays.append(max(seconds, elapsed)-anchor_time)
    if elapsed:
        curve.append(dict(seconds=round(elapsed, 2), scenes=len(scenes), tabs=len(tabs), entries=len(entries)))
    unknown = max(0, executed-effects)
    loops = sum(len(loop_indices(seq)) for seq in sequences)
    results = action_results(rows(Path(directory)/'exploration/exploration.jsonl'))
    coverage = dict(region=len(tabs) if tabs else None, module=(graph or {}).get('moduleAnchors'),
                    scene=len(structures) if structures else None,
                    transition=results['confirmedTransitions'], instance=len(instances) if instances else None)
    decision_evidence = None
    if graph_observations:
        graph_samples.sort()
        decision_evidence = dict(observations=graph_observations, recommendations=recommendations,
                                 appliedSelections=applied, executedSelections=applied_executed,
                                 observationSampleCount=len(graph_samples),
                                 observationP95Ms=graph_samples[math.ceil(.95*len(graph_samples))-1] if graph_samples else None)
    return dict(effectiveSeconds=elapsed, executed=executed, rejected=rejected, noEffect=unchanged,
                unresolved=unknown, loops=loops, loopRatio=loops/executed if executed else None,
                invalidRatio=(rejected+unchanged)/(rejected+effects) if rejected+effects else None,
                actionsPerMinute=60*executed/elapsed if elapsed else None, restarts=summary.get('recoveries'),
                coarseScenes=len(scenes), instances=len(instances) if instances else None,
                missingStructureRatio=missing/observed if observed else None, confirmedTabs=len(tabs),
                firstEntry=first_entry, firstSwitch=first_switch, firstExit=first_exit, exitToArrival=escapes, decisions=dict(decision_counts),
                visualSheetDismissals=dict(visual_dismissals), recoveryReasons=dict(recovery_reasons),
                exitPostconditions=dict(exit_outcomes),
                longestRegion=max(stays, default=None), curve=curve, graph=graph,
                finalSnapshot=summary.get('finalSnapshotAvailable'), actionResults=results, coverage=coverage,
                decisionEvidence=decision_evidence)


if __name__ == '__main__':
    import sys
    for arg in sys.argv[1:]:
        root = Path(arg)
        print(json.dumps(measure(root, json.loads((root/'exploration/summary.json').read_text()))))
