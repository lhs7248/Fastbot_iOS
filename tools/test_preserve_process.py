import unittest,sys,json,tempfile
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parent))
from run_fastbot import load_settings,make_commands
class PreserveTests(unittest.TestCase):
 def test_setting_and_native_flag(self):
  c=load_settings(dict(device='d',bundle_id='app.test',process='app',team='T',preserve_process=True))
  self.assertEqual(make_commands(Path('/r'),Path('/s'),Path('/o'),{**c,'pmd':'/pmd'})[2]['FASTBOT_PRESERVE_PROCESS'],'1')
 def test_resolve_exact_bundle_path(self):
  from preserve_process import resolve_existing
  a={'apps':[{'bundleIdentifier':'app.test','url':'file:///private/Apps/A.app/'}]};p={'runningProcesses':[{'executable':'file:///private/Apps/A.app/app','processIdentifier':12}]}
  self.assertEqual(resolve_existing(a,p,'app.test','app')['processIdentifier'],12)
  with self.assertRaises(ValueError):resolve_existing(a,{'runningProcesses':[]},'app.test','app')
  with self.assertRaises(ValueError):resolve_existing(a,{'runningProcesses':p['runningProcesses']*2},'app.test','app')
if __name__=='__main__':unittest.main()
