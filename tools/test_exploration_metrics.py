import unittest
import json
import tempfile
from pathlib import Path

from exploration_metrics import action_results, measure
from exploration_compare import compare


class ActionResultsTests(unittest.TestCase):
    def test_comparison_does_not_promote_incomplete_run(self):
        baseline = dict(effectiveSeconds=600, executed=100, coarseScenes=20, loopRatio=.4)
        candidate = dict(effectiveSeconds=320, executed=110, coarseScenes=30, loopRatio=.1)
        result = compare(baseline, candidate)
        self.assertFalse(result['equalDuration'])
        self.assertIsNone(result['delta']['coarseScenes'])
        self.assertIsNone(result['delta']['confirmedTabs'])

    def test_rejected_and_interrupted_actions_never_receive_transitions(self):
        action = dict(kind='action', act='CLICK', beforeFingerprint='a')
        events = [dict(action, executed=False, reason='target_stale_or_not_hittable'),
                  dict(kind='frontier', confirmedEntry='a/CLICK/x', scene='b'),
                  dict(action, executed=True), dict(kind='recovery'),
                  dict(kind='action_effect', effect='changed', beforeFingerprint='a', act='CLICK')]
        result = action_results(events)
        self.assertEqual(result['outcomes'], {'STALE': 1, 'INTERRUPTED': 1})
        self.assertEqual(result['confirmedTransitions'], 0)

    def test_effect_and_verified_arrival_are_distinct(self):
        action = dict(kind='action', executed=True, act='CLICK', beforeFingerprint='a')
        events = [action, dict(kind='action_effect', effect='changed', act='CLICK', beforeFingerprint='a'),
                  action, dict(kind='action_effect', effect='changed', act='CLICK', beforeFingerprint='a'),
                  dict(kind='frontier', confirmedEntry='a/CLICK/x', scene='b'), action,
                  dict(kind='action_effect', effect='no_observable_change', act='CLICK', beforeFingerprint='a')]
        result = action_results(events)
        self.assertEqual(result['outcomes'], {'SUCCESS': 1, 'TRANSITION': 1, 'NO_CHANGE': 1})
        self.assertEqual(result['confirmedTransitions'], 1)

    def test_late_feedback_must_agree_with_arrival(self):
        events=[dict(kind='action',act='CLICK',executed=True),
                dict(kind='frontier',confirmedEntry='a/CLICK/x',scene='b')]
        rejected=action_results(events+[dict(kind='forward_feedback',result='unknown',accepted=False)])
        self.assertEqual(rejected['confirmedTransitions'],0)
        confirmed=action_results(events+[dict(kind='forward_feedback',result='scene_changed',accepted=True)])
        self.assertEqual(confirmed['outcomes'],{'TRANSITION':1})
        self.assertEqual(confirmed['confirmedTransitions'],1)

    def test_legacy_logs_do_not_claim_zero_transitions(self):
        result = action_results([dict(kind='action', executed=True, act='CLICK')])
        self.assertIsNone(result['confirmedTransitions'])
        self.assertEqual(result['outcomes'], {'UNKNOWN': 1})

    def test_module_anchors_only_reported_with_graph_evidence(self):
        with tempfile.TemporaryDirectory() as tmp:
            directory = Path(tmp)
            (directory/'exploration').mkdir()
            path = directory/'exploration/exploration.jsonl'
            path.write_text(json.dumps(dict(kind='graph_summary',graph={'moduleAnchors':2})))
            self.assertEqual(measure(directory,{})['coverage']['module'],2)
            path.write_text(json.dumps(dict(kind='graph_summary',graph={})))
            self.assertIsNone(measure(directory,{})['coverage']['module'])

    def test_graph_cost_and_takeover_are_separate(self):
        with tempfile.TemporaryDirectory() as tmp:
            directory = Path(tmp)
            (directory/'exploration').mkdir()
            events = [dict(kind='frontier',plan={'step':'a'},graphObserveMs=5),
                      dict(kind='frontier',plan={},graphObserveMs=20),
                      dict(kind='action',executed=False,plannedStep='a')]
            (directory/'exploration/exploration.jsonl').write_text('\n'.join(map(json.dumps,events)))
            graph = measure(directory,{})['decisionEvidence']
            self.assertEqual(graph['recommendations'],1)
            self.assertEqual(graph['appliedSelections'],1)
            self.assertEqual(graph['executedSelections'],0)
            self.assertEqual(graph['observationP95Ms'],20)

    def test_visual_intervention_and_recovery_are_reported_separately(self):
        with tempfile.TemporaryDirectory() as tmp:
            directory=Path(tmp); (directory/'exploration').mkdir()
            events=[dict(kind='visual_sheet_dismissal',result='dispatched'),
                    dict(kind='visual_sheet_dismissal_observation',result='observed_absent'),
                    dict(kind='visual_sheet_dismissal',result='unverified'),
                    dict(kind='recovery',reason='regional_escape_exhausted')]
            (directory/'exploration/exploration.jsonl').write_text('\n'.join(map(json.dumps,events)))
            result=measure(directory,{})
            self.assertEqual(result['executed'],0)
            self.assertEqual(result['visualSheetDismissals'],{'dispatched':1,'observed_absent':1,'unverified':1})
            self.assertEqual(result['recoveryReasons'],{'regional_escape_exhausted':1})


if __name__ == '__main__':
    unittest.main()
