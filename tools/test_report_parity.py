import json,re,tempfile,unittest,hashlib
from pathlib import Path
from standard_report import render,normalize

class ReportParityTests(unittest.TestCase):
 def test_android_visual_contract(self):
  contract=json.loads((Path(__file__).parent/'report_template_contract.json').read_text())
  with tempfile.TemporaryDirectory() as t:
   root=Path(t);render(root,'android',{})
   page=(root/'report.html').read_text()
   self.assertEqual(re.search(r'<style>(.*?)</style>',page,re.S)[1],contract['style'])
   self.assertEqual(re.findall(r'<h2[^>]*>(.*?)</h2>',page),contract['headings'])
   self.assertEqual(re.findall(r'<div class="metric-card"><strong>.*?</strong><span>(.*?)</span>',page),contract['cards'])

 def test_native_crash_card_and_marker(self):
  with tempfile.TemporaryDirectory() as t:
   root=Path(t);raw=root/'native-crash/post';raw.mkdir(parents=True)
   content='native stack <unsafe>';digest=hashlib.sha256(content.encode()).hexdigest()
   (raw/'0000.raw').write_text(content)
   (raw/'manifest.json').write_text(json.dumps({'files':[{'remote':'App.ips','local':'0000.raw','sha256':digest}]}))
   run={'startedAt':'2026-11-05T00:00:00Z','nativeCrash':{'status':'failed','findings':[{'path':'App.ips','sha256':digest,'timestamp':'2026-11-05T00:00:10Z','category':'native_crash','pid':12}]}}
   rows=[{'timestamp':'2026-11-05T00:00:15Z','pid':12,'segmentId':1,'status':'ok','metrics':{'physicalFootprintBytes':100},'cpu':{'status':'ok','percentOfCore':10,'intervalSeconds':15}}]
   render(root,'ios',run,rows=rows)
   page=(root/'report.html').read_text()
   self.assertIn('href="#crash-0"',page)
   self.assertIn('href="native-crash/post/0000.raw"',page)
   self.assertIn('native stack &lt;unsafe&gt;',page)
   data=json.loads((root/'standard-report.json').read_text());self.assertEqual(data['crash_evidence'][0]['t'],10)
   (raw/'0000.raw').write_text('different evidence')
   render(root,'ios',run,rows=rows)
   self.assertNotIn('href="native-crash/post/0000.raw"',(root/'report.html').read_text())

 def test_capture_time_not_revisit_time(self):
  with tempfile.TemporaryDirectory() as t:
   root=Path(t);d=root/'exploration/device';d.mkdir(parents=True)
   (d/'observed-page.json').write_text(json.dumps({'timestamp':'2026-11-05T00:00:05Z','pageKey':'page'}))
   (d/'observed-page.png').write_bytes(b'fixture')
   (root/'exploration/exploration.jsonl').write_text(json.dumps({'kind':'page_observation','timestamp':'2026-11-05T00:00:55Z','pageKey':'page'})+'\n')
   data=normalize(root,'ios',{'startedAt':'2026-11-05T00:00:00Z'}, {}, [])
   self.assertEqual([a['t'] for a in data['assets']],[5])
   self.assertEqual(data['events'][0]['t'],55)

if __name__=='__main__':unittest.main()
