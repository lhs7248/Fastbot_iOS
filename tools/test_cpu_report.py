import unittest,sys
from pathlib import Path
sys.path.insert(0,str(Path(__file__).parent))
from standard_report import cpu_panel
class CPUReportTests(unittest.TestCase):
 def test_static_points_events_and_segment_break(self):
  rows=[{'elapsedSeconds':t,'pid':pid,'segmentId':pid,'cpu':{'status':'ok','percentOfCore':v,'intervalSeconds':15}} for t,pid,v in [(15,1,0),(30,1,150),(45,2,25)]]
  d={'events':[{'t':20,'text':'CLICK <tag>','source':'log','line':1}], 'assets':[{'t':29,'path':'a.png'}]}
  s,p=cpu_panel(rows,d,'android',{});self.assertEqual(len(p),3);self.assertIn('CPU (single core %)',s);self.assertIn('CLICK &lt;tag&gt;',s);self.assertIn('src="a.png"',s);self.assertEqual(s.count('stroke-width="2"'),1);self.assertIn('href="#cpu-sample-1"',s);self.assertNotIn('<script>',s)
 def test_missing_and_warmup_are_not_zero(self):
  s,p=cpu_panel([{'elapsedSeconds':1,'cpu':{'status':'warmup','percentOfCore':0}}],{'events':[],'assets':[]},'android',{});self.assertEqual(p,[]);self.assertIn('未评估',s)
 def test_ios_missing_time_does_not_guess(self):
  s,p=cpu_panel([{'elapsedSeconds':15,'cpu':{'status':'ok','percentOfCore':10}}],{'events':[],'assets':[]},'ios',{});self.assertEqual(p,[])
if __name__=='__main__':unittest.main()
