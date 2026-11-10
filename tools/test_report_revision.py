import json,re,tempfile,unittest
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
 def test_ios_uses_one_zoomable_markerless_timeline_and_exact_hover_data(self):
  with tempfile.TemporaryDirectory() as t:
   root=Path(t); evidence=root/'exploration/device'; evidence.mkdir(parents=True)
   (evidence/'observed-a.json').write_text('{"timestamp":"2026-11-05T00:00:10Z"}')
   (evidence/'observed-a.png').write_bytes(b'fixture')
   def sample(second, status, cpu_status):
    return {'timestamp':f'2026-11-05T00:00:{second:02d}Z','pid':1,'segmentId':1,
      'status':status,'metrics':{'physicalFootprintBytes':100*1048576},
      'cpu':{'status':cpu_status,'percentOfCore':20,'intervalSeconds':5}}
   rows=[sample(5,'ok','warmup'),sample(10,'ok','ok'),sample(15,'missing','ok')]
   render(root,'ios',{'startedAt':'2026-11-05T00:00:00Z'},summary={'intervalSeconds':5},rows=rows)
   page=(root/'report.html').read_text()
   self.assertEqual(page.count('<svg'),1)
   self.assertNotIn('<circle',page)
   self.assertIn('id="metric-zoom-in"',page)
   self.assertIn('id="metric-pan"',page)
   data=json.loads(re.search(r'id="metric-timeline-data">(.*?)</script>',page)[1])
   self.assertEqual(data['samples'],[[5.0,100.0,None],[10.0,100.0,20],[15.0,None,20]])
   self.assertEqual(data['captures'],[[10.0,'exploration/device/observed-a.png']])
if __name__=='__main__':unittest.main()
