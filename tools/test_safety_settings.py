import json, unittest
from pathlib import Path
from run_fastbot import load_settings, make_commands
class SafetySettingsTests(unittest.TestCase):
 def base(self):return dict(device='device-1',bundle_id='test.app',process='Example App',team='TEAM',pmd='/tool/pmd')
 def test_types_unknown_and_invalid_identity_fail_closed(self):
  for key,value in [('minutes',True),('throttle',False),('minutes',1441),('throttle',60001),('read_only',1),('novelty_seconds',True),('novelty_seconds',29),('device',[]),('device','a b'),('bundle_id','bad/app'),('process','a\ncommand'),('team','a/b'),('misspelled_option',1),('pmd','bad\npath')]:
   with self.subTest(key=key,value=value),self.assertRaises(ValueError):load_settings({**self.base(),key:value})
 def test_readonly_and_labels_are_explicit(self):
  self.assertTrue(load_settings(self.base()).get('read_only',False))
  for key,value in [('allowed_labels','all'),('allowed_labels',['']),('allowed_labels',['发送']),('blocked_modules',[1]),('allowed_labels',['x\nOK']),('engine','legacy')]:
   with self.subTest(key=key,value=value),self.assertRaises(ValueError):load_settings({**self.base(),key:value})
  self.assertEqual(load_settings({**self.base(),'read_only':False,'engine':'legacy'})['engine'],'legacy')
 def test_runner_receives_exact_immutable_readonly_settings(self):
  c=load_settings({**self.base(),'allowed_labels':['全部','商品档案'],'blocked_modules':['经营货盘分析'],'novelty_seconds':120})
  _,_,env=make_commands(Path('/p'),Path('/s'),Path('/r'),c)
  self.assertEqual(env['FASTBOT_READ_ONLY'],'1')
  self.assertEqual(json.loads(env['FASTBOT_ALLOWED_LABELS']),c['allowed_labels'])
  self.assertEqual(json.loads(env['FASTBOT_BLOCKED_MODULES']),c['blocked_modules'])
  self.assertEqual(env['FASTBOT_NOVELTY_SECONDS'],'120')

 def test_exclusions_cannot_be_silently_ignored_outside_readonly(self):
  with self.assertRaises(ValueError):load_settings({**self.base(),'read_only':False,'blocked_modules':['旧入口']})

 def test_known_mutation_labels_are_rejected_before_runner_launch(self):
  for label in ['编辑','清空','Logout','Upload','Log Out','确定','取消订单','撤回','拨打','绑定']:
   with self.subTest(label=label),self.assertRaises(ValueError):load_settings({**self.base(),'allowed_labels':[label]})

 def test_prelaunch_process_retains_device_lock(self):
  import tempfile,json
  from unittest.mock import patch
  from host_device_lock import HostDeviceLock
  from run_fastbot import prepare_memory_target
  with tempfile.TemporaryDirectory() as d:
   root=Path(d);(root/'performance-target.json').write_text(json.dumps({'result':{'process':{'executable':'file:///Applications/Test.app/Test','processIdentifier':2}}}))
   with HostDeviceLock('ios','fake','run',root/'locks') as lock:
    with patch('run_fastbot.subprocess.run') as call:
     self.assertEqual(prepare_memory_target(self.base(),root,lock.inherited_fds),'Test')
    self.assertEqual(call.call_args.kwargs['pass_fds'],lock.inherited_fds)

 def test_label_limit_matches_native_utf16_and_rejects_unpaired_surrogates(self):
  for key in ['allowed_labels','blocked_modules']:
   for label in ['😀'*51,'\ud800']:
    with self.subTest(key=key,label=repr(label)),self.assertRaises(ValueError):load_settings({**self.base(),key:[label]})
  self.assertEqual(load_settings({**self.base(),'allowed_labels':['😀'*50]})['allowed_labels'],['😀'*50])
