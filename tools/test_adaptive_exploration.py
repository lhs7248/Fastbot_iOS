import json
import tempfile
import unittest
from pathlib import Path
from adaptive_exploration import anomaly_candidates, run_segments, hints, memory_path
from exploration_metrics import loop_indices, measure


class SchedulingTests(unittest.TestCase):
    def test_opaque_inventory_preserves_real_crash(self):
        from test_native_crash import NativeTests, ips
        assess = NativeTests().assess
        before = {'old.ips':bytes([255])}
        after = {'old.ips':bytes([254])}
        self.assertEqual(assess(before,before)['status'],'passed')
        self.assertEqual(assess(after,before)['status'],'not_evaluated')
        result = assess({**after,'App.ips':ips()},before)
        self.assertEqual(result['status'],'failed')
        self.assertEqual(result['collection'],'incomplete')
        self.assertEqual(len(result['findings']),1)

    def test_unique_loop_actions_and_unknowns(self):
        self.assertEqual(loop_indices(list('ABABABAB')), set(range(8)))
        self.assertFalse(loop_indices(['A',None]*3))
        with tempfile.TemporaryDirectory() as tmp:
            self.assertIsNone(measure(tmp,{})['missingStructureRatio'])

    def test_anomaly_requires_repeated_process_matched_evidence(self):
        def stamp(i):
            return '2026-12-03T00:00:%02dZ' % i
        events = [dict(kind='frontier',scene='s',confirmedEntry='e',timestamp=stamp(i)) for i in range(2,19,2)]
        samples = [dict(status='ok',pid=7,timestamp=stamp(i),segmentId=1,
                        metrics={'physicalFootprintBytes':i*1024**2*2}) for i in range(21)]
        self.assertEqual(len(anomaly_candidates(events,samples,1)),1)
        for i,s in enumerate(samples):
            s['pid'] = i
        self.assertEqual(anomaly_candidates(events,samples,1),[])

    def test_live_feedback_is_only_an_advisory_hint(self):
        from adaptive_exploration import wait_with_feedback
        from unittest.mock import Mock, patch
        import subprocess
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root/'monitor').mkdir()
            scene = 'a'*24+'/'+ 'b'*24
            entry = scene+'/CLICK/'+'c'*24
            (root/'monitor/fastbot.log').write_text(('FB_ROUTE 2026-12-03T00:00:00Z '+scene+' '+entry+'\n')*8)
            child = Mock()
            child.wait.side_effect = [subprocess.TimeoutExpired('monitor',30),5]
            child.poll.return_value = None
            with patch('adaptive_exploration.anomaly_candidates', return_value=[dict(entry=entry)]), patch('adaptive_exploration.subprocess.run') as send:
                self.assertEqual(wait_with_feedback(child,root,dict(device='d',sample_interval=5),()),5)
                send.assert_called_once()
                self.assertEqual(json.loads((root/'retest-request.json').read_text()),dict(runID=root.name,entries=[entry]))

    def test_memory_isolation(self):
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            config = dict(bundle_id='x',device='a',app_version='2',exploration_policy='adaptive',
                          memory_context='test-account-permissions-a',photo_access='manual')
            path = memory_path(base,config)
            self.assertIsNone(memory_path(base,{**config,'memory_context':None}))
            for field in config:
                self.assertNotEqual(path,memory_path(base,{**config,field:'other'}))
            path.parent.mkdir(parents=True)
            path.write_text('{"verified":["account name"],"retest":[]}')
            import base64
            self.assertEqual(json.loads(base64.b64decode(hints(path)))['verified'],[])

    def test_resume_only_proven_crash_and_preserve_failure(self):
        for pid, count in [(123,2),(999,1)]:
            with tempfile.TemporaryDirectory() as tmp:
                root = Path(tmp)
                budgets = []
                def execute(path, env, remaining):
                    budgets.append(remaining)
                    (path/'exploration').mkdir()
                    (path/'performance').mkdir()
                    (path/'performance/samples.jsonl').write_text('{"status":"ok","pid":123,"timestamp":"2026-12-03T00:00:09Z"}')
                    (path/'exploration/exploration.jsonl').write_text('{"kind":"page_observation","timestamp":"2026-12-03T00:00:00Z"}')
                    crash = dict(category='native_crash',pid=pid,sha256='abc',timestamp='2026-12-03T00:00:10Z')
                    report = dict(bundleId='x', process='app',exploration=dict(elapsedSeconds=12 if len(budgets)==1 else remaining),
                                  nativeCrash=dict(status='failed',bundleId='x',process='app',findings=[crash] if len(budgets)==1 else []))
                    (path/'run-summary.json').write_text(json.dumps(report))
                    return 5 if len(budgets)==1 else 0
                self.assertEqual(run_segments(root,root/'results',dict(minutes=1,sample_interval=5),{},execute),5)
                self.assertEqual(budgets,[60,50][:count])
                ledger=json.loads((root/'results/segments.json').read_text())
                self.assertEqual(ledger['completed'],count==2)
