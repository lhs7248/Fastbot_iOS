"""Documented local sysmon nanosecond counters, entirely offline."""
import unittest
from collect import SegmentTracker,normalize_frame

def frame(stamp='2026-11-04T00:00:00Z',user=0,system=0,pid=42,start=100,age=1_000_000_000):
    return dict(procAge=age,timestamp=stamp,cpuTotalUser=user,cpuTotalSystem=system,pid=pid,startAbsTime=start,physFootprint=123)
class CpuTests(unittest.TestCase):
    def test_distinguishes_real_pid_boundaries_from_missing_cpu_intervals(self):
        from report import summarize_cpu
        tracker=SegmentTracker();rows=[]
        for t,pid,age in ((0,1,1),(1,2,1),(2,2,2),(5,2,5),(10,2,10)):
            rows.append(normalize_frame(frame('2026-11-04T00:00:%02dZ'%t,pid=pid,start=pid*100,age=age*1_000_000_000),t,tracker))
        result=summarize_cpu(rows,5,10)
        self.assertEqual(result['quality'],'incomplete')
        self.assertEqual(result['processBoundaryWarmups'],1)
        self.assertEqual([s['quality'] for s in result['segmentEvidence']],['baseline_only','complete'])
        self.assertEqual(result['segmentEvidence'][1]['firstValidDelaySeconds'],1)
    def test_nanosecond_delta_one_core_scale_multicore_and_idle(self):
        tracker=SegmentTracker();self.assertEqual(normalize_frame(frame(),0,tracker)['cpu']['status'],'warmup')
        row=normalize_frame(frame('2026-11-04T00:00:05Z',10_000_000_000,age=6_000_000_000),5,tracker)
        self.assertEqual(row['cpu']['percentOfCore'],200)
        self.assertEqual(normalize_frame(frame('2026-11-04T00:00:10Z',10_000_000_000,age=11_000_000_000),10,tracker)['cpu']['percentOfCore'],0)
    def test_restart_rollback_zero_time_missing_are_independent(self):
        for other in (frame(user=10),frame('2026-11-04T00:00:05Z',user=-1),frame('2026-11-04T00:00:05Z',user=10,pid=55),dict(timestamp='2026-11-04T00:00:05Z',pid=42,startAbsTime=100,physFootprint=123)):
            tracker=SegmentTracker();normalize_frame(frame(user=100),0,tracker)
            row=normalize_frame(other,5,tracker)
            self.assertNotEqual(row['cpu']['status'],'ok');self.assertEqual(row['status'],'ok')
    def test_no_documented_counters_is_unsupported_not_zero(self):
        row=normalize_frame({'pid':42,'physFootprint':123,'cpuUsage':99},0,SegmentTracker())
        self.assertEqual(row['cpu']['status'],'unsupported');self.assertNotIn('percentOfCore',row['cpu'])

    def test_buffered_host_timestamps_do_not_set_cpu_denominator(self):
        tracker=SegmentTracker();normalize_frame(frame(),0,tracker)
        row=normalize_frame(frame('2026-11-04T00:00:00.001Z',10_000_000_000,age=6_000_000_000),.001,tracker)
        self.assertEqual(row['cpu']['percentOfCore'],200)

    def test_cpu_quality_and_html_are_independent_of_memory(self):
        import tempfile,json
        from pathlib import Path
        from report import generate_report,summarize_cpu
        rows=[];tracker=SegmentTracker()
        for t in (0,5,10,15):
            stamp='2026-11-04T00:00:%02dZ'%t
            rows.append(normalize_frame(frame(stamp,t*2_000_000_000,age=(t+1)*1_000_000_000),t,tracker))
        quality=summarize_cpu(rows,5,15)
        self.assertEqual(quality['quality'],'ok');self.assertEqual(quality['peakPercentOfCore'],200)
        with tempfile.TemporaryDirectory() as d:
            root=Path(d);(root/'performance').mkdir()
            (root/'performance/samples.jsonl').write_text('\n'.join(json.dumps(row) for row in rows))
            (root/'performance/collector-summary.json').write_text(json.dumps({'durationSeconds':15,'intervalSeconds':5}))
            result=generate_report(root)
            self.assertEqual(result['summary']['quality'],'ok');self.assertEqual(result['summary']['cpu']['quality'],'ok')
            self.assertTrue((root/'performance/cpu.csv').exists());self.assertIn('单核100%',(root/'report.html').read_text())
            (root/'run-summary.json').write_text(json.dumps({'cpuRequired':False}))
            self.assertFalse(generate_report(root)['summary']['fullMetricsPassed'])
            (root/'run-summary.json').write_text(json.dumps({'cpuRequired':True}))
            (root/'performance/collector-summary.json').write_text(json.dumps({'durationSeconds':15,'intervalSeconds':5,'failure':'fixture transport failure'}))
            failed=generate_report(root)['summary']
            self.assertEqual(failed['quality'],'incomplete');self.assertFalse(failed['fullMetricsPassed'])
        rows[2]['cpuCounters'].pop('cpuTotalUser')
        self.assertNotEqual(summarize_cpu(rows,5,15)['quality'],'ok')
