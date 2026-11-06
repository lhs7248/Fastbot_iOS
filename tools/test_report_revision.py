import json,tempfile,unittest
from pathlib import Path
from standard_report import render
class RevisionTests(unittest.TestCase):
 def test_gap_not_ranked_and_inputs_linked(self):
  with tempfile.TemporaryDirectory() as t:
   root=Path(t)
   (root/'runtime-inputs.json').write_text('{"seed": 7}')
   rows=[{'elapsedSeconds':t,'memory':{'status':'ok','pssBytes':v*1048576,'pid':1,'segmentId':1}} for t,v in [(0,100),(90,300)]]
   render(root,'android',{},rows=rows)
   page=(root/'report.html').read_text()
   self.assertNotIn('+200.00 MiB',page)
   self.assertIn('href="runtime-inputs.json"',page)
   self.assertIn('&quot;seed&quot;: 7',page)
 def test_ios_cpu_table_uses_same_clock_as_chart(self):
  with tempfile.TemporaryDirectory() as t:
   root=Path(t)
   rows=[{'timestamp':'2026-11-05T00:00:15Z','elapsedSeconds':999,'cpu':{'status':'ok','percentOfCore':12,'intervalSeconds':15}}]
   render(root,'ios',{'startedAt':'2026-11-05T00:00:00Z'},rows=rows)
   page=(root/'report.html').read_text()
   self.assertIn('<td>15.00</td><td>12.00</td>',page)
   self.assertNotIn('<td>999.00</td>',page)
if __name__=='__main__':unittest.main()
