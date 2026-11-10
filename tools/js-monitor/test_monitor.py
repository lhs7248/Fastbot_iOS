import unittest
from monitor import detect_js_error
class DetectionTests(unittest.TestCase):
 def test_js_engine_error(self):
  self.assertEqual(detect_js_error('ReferenceError: Property foo does not exist, js engine: hermes'), 'js_engine_error')
 def test_fatal_rn(self):
  self.assertEqual(detect_js_error('Unhandled JS Exception: TypeError: undefined is not a function'), 'unhandled_js_exception')
 def test_ordinary_native_error_is_not_js(self):
  self.assertIsNone(detect_js_error('Error Domain=NSURLErrorDomain Code=-1009'))
 def test_ordinary_hermes_info_is_not_error(self):
  self.assertIsNone(detect_js_error('Hermes runtime initialized successfully'))
 def test_structured_marker(self):
  self.assertEqual(detect_js_error('FASTBOT_JS_ERROR {"message":"boom"}'), 'structured_js_exception')

class RetentionTests(unittest.TestCase):
 def test_large_stream_keeps_two_bounded_segments(self):
  from pathlib import Path
  from tempfile import TemporaryDirectory
  from monitor import RetainedLog
  with TemporaryDirectory() as tmp:
   path = Path(tmp)/'device.log'
   with RetainedLog(path, 4) as log:
    log.write(b'123456789')
    log.write('ab')
    self.assertEqual(log.rotations, 2)
   self.assertEqual(path.read_bytes(), b'9ab')
   self.assertEqual(path.with_name('device.log.1').read_bytes(), b'5678')

class MonitorProcessTests(unittest.TestCase):
 def run_monitor(self, body, extra=None):
  import pathlib,tempfile,subprocess,sys,json
  with tempfile.TemporaryDirectory() as tmp:
   root=pathlib.Path(tmp);fake=root/'collector'
   fake.write_text('#!'+sys.executable+'\nimport builtins,json\n_rawprint=builtins.print\ndef print(*items, **kwargs):\n _rawprint(json.dumps({"filename":"/App/fixture-app","message":" ".join(str(x) for x in items)}),flush=True)\n'+body);fake.chmod(0o755)
   command=[sys.executable,str(pathlib.Path(__file__).with_name('monitor.py')),'--pmd',str(fake),'--udid','test-device','--process','fixture-app','--seconds','0.8','--out',str(root/'out')]+(extra or [])
   r=subprocess.run(command,capture_output=True,text=True,timeout=15)
   return r.returncode,json.loads((root/'out/report.json').read_text())
 def test_error_fails_and_preserves_context(self):
  code,report=self.run_monitor("import time\nprint('screen opened',flush=True)\nprint('Unhandled JS Exception: TypeError: broken',flush=True)\ntime.sleep(5)\n")
  self.assertEqual(code,2);self.assertEqual(len(report['errors']),1)
  self.assertIn('screen opened',report['errors'][0]['precedingLogContext'])
 def test_rotation_preserves_live_js_error_detection(self):
  code,report=self.run_monitor("import time\nprint('x' * 1200000)\nprint('y' * 1200000)\nprint('FASTBOT_JS_ERROR boom')\ntime.sleep(5)\n", ['--log-max-mib','1'])
  self.assertEqual(code,2)
  self.assertEqual(report['logRetention']['rotations']['device.log'],2)
  self.assertEqual(report['errors'][0]['category'],'structured_js_exception')
 def test_silent_stream_is_inconclusive(self):
  code,report=self.run_monitor('import time\ntime.sleep(5)\n')
  self.assertEqual(code,4);self.assertEqual(report['status'],'inconclusive')
 def test_collector_failure_cannot_pass(self):
  code,report=self.run_monitor('raise SystemExit(1)\n')
  self.assertEqual(code,3);self.assertEqual(report['status'],'inconclusive')

 def test_js_error_stops_running_test(self):
  import sys, time
  start=time.monotonic()
  code,report=self.run_monitor("import time\nprint('target ready',flush=True)\ntime.sleep(0.2)\nprint('Unhandled JS Exception: Error: boom',flush=True)\ntime.sleep(10)\n", ['--run',sys.executable,'-c','import time;time.sleep(10)'])
  self.assertEqual(code,2)
  self.assertLess(time.monotonic()-start,5)

 def test_following_stack_saved(self):
  code,report=self.run_monitor("import time\nprint('Unhandled JS Exception: TypeError: boom')\ntime.sleep(0.1)\nprint('    at checkout (app.js:42)')\ntime.sleep(5)\n")
  self.assertEqual(code,2)
  self.assertIn('checkout',str(report['errors'][0].get('followingLogContext',[])))
 def test_other_process_error_is_not_target_error(self):
  code,report=self.run_monitor("import time\n_rawprint(json.dumps({'filename':'/App/other','message':'Unhandled JS Exception: Error: unrelated'}),flush=True)\nprint('target healthy')\ntime.sleep(5)\n")
  self.assertEqual(code,0)
  self.assertEqual(report['targetLogLines'],1)
 def test_device_stream_readiness_starts_test_without_target_logs(self):
  import sys
  code,report=self.run_monitor("import time\n_rawprint(json.dumps({'filename':'/System/SpringBoard','message':'ready'}),flush=True)\ntime.sleep(5)\n", ['--run',sys.executable,'-c','raise SystemExit(0)'])
  self.assertEqual(report['testExitCode'],0)
  self.assertEqual(code,4)

 def test_monkey_can_finish_with_a_live_stream_and_no_target_logs(self):
  import sys
  body="import time\n_rawprint(json.dumps({'filename':'/System/SpringBoard','message':'ready'}),flush=True)\ntime.sleep(5)\n"
  flags=['--allow-quiet-target','--run',sys.executable,'-c']
  code,report=self.run_monitor(body, flags+['raise SystemExit(0)'])
  self.assertEqual(code,0)
  self.assertEqual(report['status'],'no_target_logs_observed')
  self.assertTrue(report['deviceStreamReady'])
  code,report=self.run_monitor(body, flags+['raise SystemExit(3)'])
  self.assertEqual(code,5)
  self.assertEqual(report['status'],'inconclusive')

if __name__ == '__main__': unittest.main()

class CooperativeStopTests(unittest.TestCase):
 def test_waits_for_runner_finalization_instead_of_killing_it(self):
  import pathlib,tempfile,subprocess,sys,json,contextlib,io,time
  from unittest.mock import patch
  import monitor
  with tempfile.TemporaryDirectory() as d:
   p=pathlib.Path(d);stop=p/'stop';final=p/'final';fake=p/'collector'
   fake.write_text('#!'+sys.executable+'\nimport json,time\nprint(json.dumps({"filename":"/System/SpringBoard","message":"ready"}),flush=True)\ntime.sleep(.4)\nprint(json.dumps({"filename":"/App/app","message":"Unhandled JS Exception: Error: test"}),flush=True)\ntime.sleep(15)\n');fake.chmod(0o755)
   runner="import pathlib,time; p=pathlib.Path(%r); end=time.monotonic()+10\nwhile not p.exists() and time.monotonic()<end: time.sleep(.05)\ntime.sleep(1)\npathlib.Path(%r).write_text('finalized')\nraise SystemExit(65)" % (str(stop),str(final))
   def deliver(*args):stop.write_text('stop');return {'delivered':True,'method':'test_control_file'}
   argv=['monitor','--pmd',str(fake),'--udid','fake','--process','app','--out',str(p/'out'),'--seconds','10','--source-run-id','run-1','--source-stop-grace','5','--run',sys.executable,'-c',runner]
   with patch.object(sys,'argv',argv),patch('monitor.request_runner_stop',side_effect=deliver),contextlib.redirect_stdout(io.StringIO()):code=monitor.main()
   report=json.loads((p/'out/report.json').read_text())
   self.assertEqual(code,2);self.assertTrue(final.exists());self.assertEqual(report['testExitCode'],65)
   self.assertFalse(report['stopRequest'].get('forcedTermination',False))
 def test_control_path_rejects_traversal(self):
  import tempfile,argparse,pathlib
  from unittest.mock import patch
  from monitor import request_runner_stop
  with tempfile.TemporaryDirectory() as d,patch('monitor.subprocess.run') as copy:
   result=request_runner_stop(argparse.Namespace(source_run_id='../bad'),pathlib.Path(d))
   self.assertFalse(result['delivered']);copy.assert_not_called()

class ForcedStopTests(unittest.TestCase):
 def test_unresponsive_runner_is_stopped_after_bounded_grace(self):
  import pathlib,tempfile,sys,json,contextlib,io
  from unittest.mock import patch
  import monitor
  with tempfile.TemporaryDirectory() as d:
   p=pathlib.Path(d);fake=p/'collector'
   fake.write_text('#!'+sys.executable+'\nimport json,time\nprint(json.dumps({"filename":"/System/SpringBoard","message":"ready"}),flush=True)\ntime.sleep(.3)\nprint(json.dumps({"filename":"/App/app","message":"Unhandled JS Exception: Error: test"}),flush=True)\ntime.sleep(15)\n');fake.chmod(0o755)
   argv=['monitor','--pmd',str(fake),'--udid','fake','--process','app','--out',str(p/'out'),'--seconds','10','--source-run-id','run-1','--source-stop-grace','.3','--run',sys.executable,'-c','import time;time.sleep(15)']
   with patch.object(sys,'argv',argv),patch('monitor.request_runner_stop',return_value={'delivered':True}),contextlib.redirect_stdout(io.StringIO()):code=monitor.main()
   r=json.loads((p/'out/report.json').read_text())
   self.assertEqual(code,2);self.assertTrue(r['stopRequest']['forcedTermination']);self.assertNotEqual(r['testExitCode'],0)
