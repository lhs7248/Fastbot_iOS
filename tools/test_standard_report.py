import unittest,tempfile,json,sys
from pathlib import Path
sys.path.insert(0,str(Path(__file__).parent))
from standard_report import render,normalize
class Tests(unittest.TestCase):
 def test_android_static_safe_links_and_gap(self):
  with tempfile.TemporaryDirectory() as t:
   p=Path(t);(p/'system-quality.json').write_text(json.dumps({'startedAt':'2026-11-05T00:00:00+00:00','intervalSeconds':15}));(p/'fastbot.log').write_text('READONLY_EXECUTED kind=tab label=<script>x</script> at_ms=1793836801000\n');rows=[{'elapsedSeconds':i*15,'memory':{'status':'ok','pssBytes':1000000,'pid':1,'segmentId':1}} for i in range(2)]
   render(p,'android',{'run_id':'x'},rows=rows);s=(p/'report.html').read_text();self.assertIn('<svg',s);self.assertIn('href="#sample-1"',s);self.assertNotIn('<script>',s);self.assertIn('&lt;script&gt;',s);self.assertTrue((p/'standard-report.json').exists())
 def test_missing_is_not_pass(self):
  with tempfile.TemporaryDirectory() as t:
   p=Path(t);render(p,'android',{});s=(p/'report.html').read_text();self.assertIn('not_evaluated',s);self.assertIn('无可用内存采样',s)
 def test_ios_metric_and_missing_time(self):
  with tempfile.TemporaryDirectory() as t:
   p=Path(t);d=normalize(p,'ios',{}, {},[{'status':'ok','elapsedSeconds':1,'metrics':{'physicalFootprintBytes':100}}]);self.assertEqual(d['points'],[]);self.assertEqual(d['memory_metric'],'physical footprint')
 def test_segment_break(self):
  with tempfile.TemporaryDirectory() as t:
   p=Path(t);rows=[{'elapsedSeconds':i*15,'memory':{'status':'ok','pssBytes':100,'pid':i,'segmentId':i}} for i in (1,2)];render(p,'android',{},rows=rows);s=(p/'report.html').read_text();self.assertNotIn('stroke-width="2"',s)
if __name__=='__main__':unittest.main()
