import contextlib
import io
import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from run_fastbot import load_settings, run_measurement
from test_acceptance import fixture
from test_business_depth import PROFILE


class AcceptanceHostTests(unittest.TestCase):
    def run_fixture(self, seconds, native=None,cpu_required=False):
        settings=load_settings(dict(cpu_required=cpu_required,device='fixture',bundle_id='app.test',process='app',team='TEAM',
                                    pmd='/pmd',business_profile=PROFILE,blocked_modules=['blocked']))
        quality=fixture()['exploration']
        quality.update(business_page_ids=quality['business_pages'],business_pages=3,
                       status='passed',measurement='business_profile',businessCoverageClaimed=True)
        source=dict(completed=True,readOnly=True,executed=5,elapsedSeconds=seconds,
                    evidenceStatus='complete',finalOutcomePending=False,finalSnapshotAvailable=True,
                    snapshotAvailable=True,business_profile_configured=True,exploration_quality=quality,
                    excluded_modules=['blocked'],exclusion_runtime_verified=True,executed_excluded_modules=[])
        monitor=dict(status='no_js_error_observed',exitCode=0,deviceStreamReady=True,targetLogLines=50,errors=[])
        class Process:
            returncode=0
            def poll(self): return self.returncode
            def wait(self): return 0
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp)
            for name in ('monitor','performance','exploration'): (root/name).mkdir()
            (root/'monitor/report.json').write_text(json.dumps(monitor))
            rendered=[]
            def generate(path):
                rendered.append(json.loads((path/'run-summary.json').read_text()))
                (path/'performance/summary.json').write_text(json.dumps({'quality':{'status':'ok'}}))
            with contextlib.ExitStack() as stack:
                if native is not None:
                    stack.enter_context(patch('native_crash.snapshot',return_value={}))
                    def finish_fixture(settings,results,env,baseline,started,ended,**kwargs):
                        return dict(native,run_id=results.name,bundleId=settings['bundle_id'],process=settings['process'],
                                    startedAt=started,endedAt=ended,postSnapshotCount=2,settleSeconds=10,
                                    rawEvidence='native-crash/',provenance='pymobiledevice3 CrashReportsManager.afc read-only snapshot')
                    stack.enter_context(patch('native_crash.finish',side_effect=finish_fixture))
                with patch('run_fastbot.prepare_memory_target',return_value='app'), \
                 patch('run_fastbot.wait_for_performance_ready',return_value={'pid':2,'startedAt':'ready'}), \
                 patch('run_fastbot.subprocess.Popen',side_effect=[Process(),Process()]), \
                 patch('performance.collect.stop_child'), \
                 patch('performance.report.generate_report',side_effect=generate), \
                 patch('source_evidence.export_source_evidence',return_value=source), \
                 contextlib.redirect_stdout(io.StringIO()):
                    code=run_measurement(root,root,settings,['fixture'],{},root)
            summary=json.loads((root/'run-summary.json').read_text())
            acceptance=json.loads((root/'acceptance.json').read_text())
            self.assertEqual(summary['acceptance'],acceptance)
            self.assertEqual(rendered[-1]['exitCode'],code)
            self.assertEqual(rendered[-1]['acceptance'],acceptance)
            return code,acceptance

    def test_clean_native_evidence_completes_stability_gate(self):
        from native_crash import assess
        native=assess({}, {},'app.test','app','2026-10-28T00:00:00+00:00','2026-10-28T00:10:00+00:00')
        code,result=self.run_fixture(600,native)
        self.assertEqual(code,0,result)
        self.assertTrue(result['tool_acceptance']['passed'])

    def test_native_failure_changes_final_host_exit(self):
        native=dict(schema_version=1,status='failed',collection='complete',findings=[{'category':'native_crash'}],errors=[])
        code,result=self.run_fixture(600,native)
        self.assertEqual(code,7,result)
        self.assertEqual(result['gates']['stability']['status'],'failed')

    def test_required_cpu_missing_changes_host_exit(self):
        from native_crash import assess
        native=assess({}, {},'app.test','app','2026-10-28T00:00:00+00:00','2026-10-28T00:10:00+00:00')
        code,result=self.run_fixture(600,native,cpu_required=True)
        self.assertNotEqual(code,0);self.assertNotEqual(result['gates']['evidence']['status'],'passed')

    def test_startup_failure_retains_incomplete_acceptance(self):
        from run_fastbot import write_startup_failure
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp)
            write_startup_failure(root,dict(read_only=True,minutes=10),1,'build failed')
            summary=json.loads((root/'run-summary.json').read_text())
            acceptance=json.loads((root/'acceptance.json').read_text())
            self.assertEqual(summary['acceptance'],acceptance)
            self.assertFalse(acceptance['tool_acceptance']['passed'])
            self.assertEqual(acceptance['gates']['duration']['status'],'not_evaluated')
            self.assertEqual(acceptance['gates']['cleanup']['status'],'not_evaluated')

    def test_depth_pass_does_not_hide_missing_native_crash_evidence(self):
        code,result=self.run_fixture(600)
        self.assertEqual(code,7,result)
        self.assertFalse(result['tool_acceptance']['passed'])
        self.assertEqual(result['gates']['exploration']['status'],'passed')
        self.assertIn('stability',result['tool_acceptance']['incomplete_gates'])

    def test_short_native_duration_changes_host_exit(self):
        code,result=self.run_fixture(599)
        self.assertEqual(code,7,result)
        self.assertIn('duration',result['tool_acceptance']['failed_gates'])


if __name__ == '__main__':
    unittest.main()
