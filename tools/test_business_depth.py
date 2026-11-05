import copy,json,unittest
from pathlib import Path
from run_fastbot import load_settings,make_commands
from source_evidence import summarize_events

PROFILE={'version':1,'min_business_pages':3,'min_distinct_details':2,'require_catalogue':True,'pages':[
 {'id':'home','kind':'business','scope_identifier':'scene','header':'Home','required_labels':['Reviewed']},
 {'id':'inventory','kind':'business','scope_identifier':'scene','header':'Inventory','required_labels':['Reviewed']},
 {'id':'supplier','kind':'business','scope_identifier':'scene','header':'Supplier','required_labels':['Reviewed']},
 {'id':'catalogue','kind':'catalogue','scope_identifier':'scene','header':'Catalogue','required_labels':['Reviewed'],'entry_labels':['Catalogue']},
 {'id':'detail','kind':'detail','scope_identifier':'scene','header':'Detail','required_labels':['Reviewed'],'record':{'label_prefix':'SKU:','identifier':'code'}}]}
class BusinessSettingsTests(unittest.TestCase):
 def base(self):return dict(device='d',bundle_id='app.test',process='app',team='TEAM',pmd='/pmd')
 def test_explicit_bounded_profile_forwarded_exactly(self):
  settings=load_settings({**self.base(),'business_profile':PROFILE})
  self.assertEqual(json.loads(make_commands(Path('/p'),Path('/s'),Path('/r'),settings)[2]['FASTBOT_BUSINESS_PROFILE']),PROFILE)
 def test_profile_rejects_unknowns_types_bounds_and_missing_identity(self):
  bads=[[],{},True]
  for key,val in [('version',True),('min_business_pages',0),('min_business_pages',17),('min_distinct_details',True),('min_distinct_details',101),('require_catalogue',1),('regex','.*'),('pages',[])]:
   p=copy.deepcopy(PROFILE);p[key]=val;bads.append(p)
  for key,val in [('regex','.*'),('scope_identifier',''),('required_labels',[]),('kind','unknown')]:
   p=copy.deepcopy(PROFILE);p['pages'][0][key]=val;bads.append(p)
  p=copy.deepcopy(PROFILE);p['pages'][-1]['record']['regex']='.*';bads.append(p)
  p=copy.deepcopy(PROFILE);p['pages'][1]['header']='Home';bads.append(p)
  p=copy.deepcopy(PROFILE);p['pages']=[p['pages'][0],*p['pages'][-2:]];bads.append(p)
  for profile in bads:
   with self.subTest(profile=profile),self.assertRaises(ValueError):load_settings({**self.base(),'business_profile':profile})
 def test_profile_requires_source_readonly_and_fixed_180_second_gate(self):
  for config in [{'read_only':False},{'novelty_seconds':181},{'engine':'legacy','read_only':False}]:
   with self.subTest(config=config),self.assertRaises(ValueError):load_settings({**self.base(),'business_profile':PROFILE,**config})
 def test_scheme_forwards_profile(self):
  import xml.etree.ElementTree as ET
  p=Path(__file__).resolve().parents[1]/'Fastbot-iOS/Fastbot-iOS.xcodeproj/xcshareddata/xcschemes/FastbotRunner.xcscheme'
  variables={e.get('key'):e.get('value') for e in ET.parse(p).iter('EnvironmentVariable')}
  for key in ['FASTBOT_BUSINESS_PROFILE','FASTBOT_READ_ONLY','FASTBOT_ALLOWED_LABELS','FASTBOT_BLOCKED_MODULES','FASTBOT_NOVELTY_SECONDS']:
   self.assertEqual(variables.get(key),'${'+key+'}')
 def test_failed_or_missing_native_quality_fails_host_depth_gate(self):
  from source_evidence import exploration_quality
  for summary in [{},{'completed':True},{'completed':True,'exploration_quality':{'passed':False,'reasons':['business_idle_timeout']}},{'completed':True,'exploration_quality':{'passed':True},'finalOutcomePending':True}]:
   self.assertFalse(exploration_quality(summary,True)['passed'])
 def test_requested_quality_requires_actual_exported_final_snapshot(self):
  from source_evidence import exploration_quality
  quality={'status':'passed','measurement':'business_profile','businessCoverageClaimed':True,'passed':True,'reasons':[]}
  result=exploration_quality({'completed':True,'exploration_quality':quality},True)
  self.assertFalse(result['passed']);self.assertIn('final_snapshot_missing',result['reasons'])
 def test_generic_evidence_is_honest_not_configured(self):
  from source_evidence import exploration_quality
  value=exploration_quality({'completed':True},False)
  self.assertEqual(value['status'],'not_configured');self.assertFalse(value['businessCoverageClaimed'])
 def test_generic_environment_cannot_inherit_an_ambient_business_profile(self):
  settings=load_settings(self.base())
  self.assertEqual(make_commands(Path('/p'),Path('/s'),Path('/r'),settings)[2]['FASTBOT_BUSINESS_PROFILE'],'')
 def test_raw_quality_is_preserved(self):
  raw={'passed':False,'reasons':['insufficient_details'],'measurement':'business_profile','businessCoverageClaimed':True,'status':'failed'}
  rows=[{'kind':'summary','completed':False,'executed':0,'rejected':0,'exploration_quality':raw}]
  result=summarize_events(rows);self.assertEqual(result['exploration_quality'],raw)

class BusinessRunExitTests(unittest.TestCase):
 def exercise(self, native):
  import tempfile,contextlib,io
  from unittest.mock import patch
  from run_fastbot import run_measurement
  class Process:
   returncode=0
   def poll(self):return self.returncode
   def wait(self):return 0
  with tempfile.TemporaryDirectory() as tmp:
   root=Path(tmp);(root/'exploration').mkdir();(root/'performance').mkdir()
   settings=dict(cpu_required=False,device='d',bundle_id='app',process='app',engine='source',minutes=1,pmd='/pmd',sample_interval=5,business_profile=PROFILE)
   def report(path):
    (path/'performance/summary.json').write_text(json.dumps({'quality':{'status':'ok'}}))
   with patch('run_fastbot.prepare_memory_target',return_value='app'),patch('run_fastbot.wait_for_performance_ready',return_value={'pid':2,'startedAt':'ready'}),patch('run_fastbot.subprocess.Popen',side_effect=[Process(),Process()]),patch('performance.collect.stop_child'),patch('performance.report.generate_report',side_effect=report),patch('source_evidence.export_source_evidence',return_value=native),contextlib.redirect_stdout(io.StringIO()):
    code=run_measurement(root,root,settings,['fake'],{},root)
   return code,json.loads((root/'run-summary.json').read_text()),json.loads((root/'exploration/summary.json').read_text())
 def test_failed_depth_changes_host_exit_and_preserves_raw_quality(self):
  native={'evidenceStatus':'complete','completed':False,'snapshotAvailable':True,'exploration_quality':{'status':'failed','measurement':'business_profile','businessCoverageClaimed':True,'passed':False,'reasons':['business_idle_timeout'],'raw_platform_metric':42}}
  code,summary,exploration=self.exercise(native)
  self.assertEqual(code,7);self.assertEqual(summary['monitorExitCode'],0)
  self.assertFalse(summary['exploration_quality']['passed']);self.assertEqual(exploration['exploration_quality']['raw_platform_metric'],42)
  self.assertEqual(summary['cleanup'],{'scope':'owned_host_processes','monitor_stopped':True,'performance_collector_stopped':True})
 def test_missing_native_quality_is_not_success(self):
  code,summary,_=self.exercise({'evidenceStatus':'complete','completed':True})
  self.assertEqual(code,7);self.assertIn('native_business_quality_missing',summary['exploration_quality']['reasons'])
 def test_verified_business_quality_still_requires_native_crash_collection(self):
  native={'evidenceStatus':'complete','completed':True,'snapshotAvailable':True,'finalOutcomePending':False,'exploration_quality':{'status':'passed','measurement':'business_profile','businessCoverageClaimed':True,'passed':True,'reasons':[]}}
  code,summary,_=self.exercise(native);self.assertEqual(code,7);self.assertTrue(summary['exploration_quality']['passed'])
