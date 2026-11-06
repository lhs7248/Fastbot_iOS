import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import Mock
from run_fastbot import load_settings, make_performance_command

class EnduranceTests(unittest.TestCase):
    def test_configuration(self):
        base=dict(device='d',bundle_id='a.b',process='app',team='T',preserve_process=True,minutes=10,collection_minutes=360)
        config=load_settings(base)
        cmd=make_performance_command(Path('/p'),Path('/r'),config | {'pmd':'pmd'})
        self.assertEqual(cmd[cmd.index('--seconds')+1],str(360*60+180))
        for update in ({'preserve_process':False},{'collection_minutes':True},{'collection_minutes':9},{'collection_minutes':1441},{'novelty_seconds':181}):
            with self.assertRaises(ValueError):load_settings(base | update)

    def exercise(self, change=False, gap=False, dead=False, interrupt=False):
        from endurance import wait_for_collection
        with tempfile.TemporaryDirectory() as d:
            root=Path(d);(root/'performance').mkdir()
            samples=root/'performance/samples.jsonl'
            clock=[0.0]
            def write():
                with samples.open('a') as f:f.write(json.dumps({'status':'ok','pid':13 if change and clock[0]>=5 else 12,'segmentId':1,'elapsedSeconds':clock[0]})+'\n')
            write()
            def sleep(seconds):
                if interrupt:raise KeyboardInterrupt()
                clock[0]+=seconds
                if not gap:write()
            process=Mock();process.poll.side_effect=lambda: 1 if dead and clock[0]>=5 else None
            result=wait_for_collection(process,root,21600,12,clock=lambda:clock[0],sleep=sleep,max_gap=15)
            self.assertEqual(json.loads((root/'collection-status.json').read_text()),result)
            return result

    def test_six_hours_without_wall_clock_wait(self):
        result=self.exercise()
        self.assertEqual(result['status'],'duration_reached')
        self.assertEqual(result['phase'],'observation_only')
        self.assertGreaterEqual(result['observationSeconds'],21600)
    def test_pid_change_stops(self):self.assertEqual(self.exercise(change=True)['status'],'process_identity_changed')
    def test_missing_samples_stops(self):self.assertEqual(self.exercise(gap=True)['status'],'sample_gap')
    def test_collector_failure_stops(self):self.assertEqual(self.exercise(dead=True)['status'],'collector_exited')
    def test_interrupt_is_not_swallowed(self):
        with self.assertRaises(KeyboardInterrupt):self.exercise(interrupt=True)

    def test_report_separates_observation_from_exploration(self):
        from standard_report import render
        with tempfile.TemporaryDirectory() as d:
            root=Path(d)
            render(root,'ios',{'collection':{'status':'duration_reached','phase':'observation_only','observationSeconds':21000},'collectionRequestedSeconds':21600,'workloadEndedAt':'2026-11-05T12:00:00Z'}, {}, [])
            page=(root/'report.html').read_text()
            self.assertIn('observation_only',page)
            self.assertIn('21000',page)
            self.assertIn('21600',page)

    def test_host_keeps_failure_and_waits_before_cleanup(self):
        import contextlib,io
        from unittest.mock import patch
        from run_fastbot import run_measurement
        events=[]
        perf=Mock();perf.returncode=0
        monitor=Mock();monitor.wait.return_value=5
        with tempfile.TemporaryDirectory() as d:
            root=Path(d);(root/'performance').mkdir()
            settings=load_settings(dict(device='d',bundle_id='a.b',process='app',team='T',preserve_process=True,minutes=10,collection_minutes=360)) | {'pmd':'pmd'}
            def generate(root):
                (root/'performance/summary.json').write_text(json.dumps({'quality':'ok','cpu':{'quality':'ok'}}))
            def wait(*args,**kwargs):
                self.assertIs(args[0],perf);self.assertEqual(args[3],12)
                events.append('wait')
                return {'status':'duration_reached','phase':'observation_only'}
            with patch('native_crash.snapshot',return_value={}),patch('native_crash.finish',return_value={'status':'passed'}),patch('native_crash.record_target_identity'),patch('run_fastbot.prepare_memory_target',return_value='app'),patch('run_fastbot.wait_for_performance_ready',return_value={'pid':12}),patch('run_fastbot.subprocess.Popen',side_effect=[perf,monitor]),patch('endurance.wait_for_collection',side_effect=wait),patch('performance.collect.stop_child',side_effect=lambda *a,**kw:events.append('cleanup')),patch('source_evidence.export_source_evidence',return_value={'completed':False,'evidenceStatus':'complete'}),patch('performance.report.generate_report',side_effect=generate),contextlib.redirect_stdout(io.StringIO()):
                code=run_measurement(root,root,settings,['fake-test'],{},root)
            self.assertEqual(code,5)
            self.assertEqual(events[0],'wait')
            report=json.loads((root/'run-summary.json').read_text())
            self.assertEqual(report['monitorExitCode'],5)
            self.assertEqual(report['collectionRequestedSeconds'],21600)

    def test_empty_stream_at_deadline_is_not_success(self):
        from endurance import wait_for_collection
        with tempfile.TemporaryDirectory() as d:
            root=Path(d);(root/'performance').mkdir();(root/'performance/samples.jsonl').touch()
            result=wait_for_collection(Mock(),root,0,12,clock=lambda:0)
            self.assertEqual(result['status'],'insufficient_samples')

if __name__=='__main__':unittest.main()
