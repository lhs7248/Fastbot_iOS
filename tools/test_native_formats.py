"""Offline Apple report fixtures. No SDK or device entrypoints are imported."""
import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch
from native_crash import assess, finish

START='2026-11-04T00:00:00+00:00'
END='2026-11-04T00:10:00+00:00'
STAMP='2026-11-04 08:05:00.000 +0800'
PIDS={123:START,456:'2026-11-04T00:04:00+00:00'}
def jetsam(processes=None,**changes):
    body=dict(date=STAMP,largestProcess='Other',pageSize=16384,memoryStatus={'compressorSize':200},processes=processes if processes is not None else [dict(name='App',id=123,states=['frontmost'],rpages=1000,reason='per-process-limit'),dict(name='Other',id=55,rpages=2000)])
    body.update(changes)
    return json.dumps({'bug_type':'298','timestamp':STAMP,'incident_id':'fixture'})+'\n'+json.dumps(body,indent=2)
def legacy(**changes):
    fields={'Incident Identifier':'fixture','Hardware Model':'iPhone14,5','Process':'App [123]','Path':'/private/var/containers/Bundle/Application/fixture/App.app/App','Identifier':'app.test','Version':'1 (1)','Code Type':'ARM-64 (Native)','Date/Time':STAMP,'OS Version':'iPhone OS 16.0 (20A362)','Report Version':'104','Exception Type':'EXC_BAD_ACCESS (SIGSEGV)','Exception Subtype':'KERN_INVALID_ADDRESS','Termination Reason':'Namespace SIGNAL, Code 11','Triggered by Thread':'0'}
    fields.update(changes)
    return '\n'.join(key+': '+value for key,value in fields.items())+'\n\nThread 0 Crashed:\n0   App  0x0000000100010000 main + 4\n\nBinary Images:\n0x100000000 - 0x10001ffff App arm64 <00000000-0000-0000-0000-000000000001> /private/App.app/App\n'
class FormatTests(unittest.TestCase):
    def evaluate(self,raw,name='Jetsam.ips',baseline=None,pids=PIDS):
        return assess({} if baseline is None else baseline,{name:raw},'app.test','App',START,END,target_pids=pids)
    def test_real_jetsam_killed_target_and_restart(self):
        for pid in (123,456):
            result=self.evaluate(jetsam([dict(name='App',id=pid,reason='per-process-limit')]))
            self.assertEqual(result['status'],'failed');self.assertEqual(result['findings'][0]['category'],'jetsam_kill')
            self.assertEqual(result['findings'][0]['pid'],pid)
    def test_current_jetsam_pid_and_conflicting_alias(self):
        event = jetsam([dict(name='kernel_task',pid=0),dict(name='App',pid=123),
                        dict(name='Other',pid=55,reason='per-process-limit')])
        self.assertEqual(self.evaluate(event)['status'],'passed')
        event = jetsam([dict(name='App',pid=123,id=456,reason='per-process-limit')])
        self.assertEqual(self.evaluate(event)['status'],'not_evaluated')
        event = jetsam([dict(name='App',pid=123,reason='per-process-limit')])
        self.assertEqual(self.evaluate(event)['findings'][0]['pid'],123)
    def test_recognized_system_analytics_is_not_crash_evidence(self):
        report = json.dumps(dict(bug_type='226',timestamp=STAMP))+'\n'+json.dumps(
            dict(postTime=1793779500000,events=[dict(eventType='networkingHealthSummary')]))
        self.assertEqual(self.evaluate(report,name='/SFA-networking.json-2026-11-04-080500.ips')['status'],'passed')
        self.assertEqual(self.evaluate(report,name='App.ips')['status'],'not_evaluated')
        self.assertEqual(self.evaluate(report+'junk',name='/SFA-networking.json-2026-11-04-080500.ips')['status'],'not_evaluated')
    def test_largest_or_listed_process_is_not_victim(self):
        raw=jetsam([dict(name='App',id=123,states=['frontmost']),dict(name='Other',id=55,reason='vm-pageshortage')],largestProcess='App')
        self.assertEqual(self.evaluate(raw)['status'],'passed')
    def test_unbound_pid_or_unproven_victim_never_pass(self):
        for raw,pids in [(jetsam(),{}),(jetsam(),{55:START}),(jetsam(),{123:END}),(jetsam([dict(name='App',id=123)]),PIDS),(jetsam([dict(name='App',id=123,reason='unknown')]),PIDS),(jetsam([dict(name='App',id=123,reason='per-process-limit',bundleID='other.app')]),PIDS),(jetsam([dict(name='App',id=123,reason='per-process-limit')]*2),PIDS)]:
            self.assertEqual(self.evaluate(raw,pids=pids)['status'],'not_evaluated')
    def test_wrong_date_naive_trailing_and_partial_jetsam_fail_closed(self):
        for raw in (jetsam(date='2026-11-04 08:06:00.000 +0800'),jetsam(date='2026-11-04T00:05:00'),jetsam()+'junk',jetsam()[:-10],jetsam(processes=[])):
            self.assertEqual(self.evaluate(raw)['status'],'not_evaluated')
    def test_jetsam_unchanged_baseline_and_old_unrelated_excluded(self):
        raw=jetsam();self.assertEqual(self.evaluate(raw,baseline={'Jetsam.ips':raw})['status'],'passed')
        self.assertEqual(self.evaluate(jetsam([dict(name='Other',id=55,reason='vm-pageshortage')]))['status'],'passed')
    def test_legacy_crash_and_watchdog(self):
        result=self.evaluate(legacy(),name='App.crash');self.assertEqual(result['status'],'failed')
        self.assertEqual(result['findings'][0]['category'],'native_crash')
        result=self.evaluate(legacy(**{'Exception Type':'EXC_CRASH (SIGKILL)','Termination Reason':'Namespace SPRINGBOARD, Code 0x8badf00d'}),name='App.crash')
        self.assertEqual(result['findings'][0]['category'],'os_termination')
    def test_legacy_wrong_identity_ambiguous_timestamp_unknown_partial(self):
        for raw in (legacy(**{'Process':'Other [123]'}),legacy(**{'Identifier':'other.app'}),legacy(**{'Date/Time':'2026-11-04 08:05:00'}),legacy()+'\nIdentifier: app.test\n',legacy().split('Binary Images:')[0],legacy(**{'Exception Type':'UNKNOWN','Termination Reason':'Namespace UNKNOWN, Code 1'})):
            self.assertEqual(self.evaluate(raw,name='App.crash')['status'],'not_evaluated')
    def test_legacy_unchanged_unrelated_old_future(self):
        raw=legacy();self.assertEqual(self.evaluate(raw,name='App.crash',baseline={'App.crash':raw})['status'],'passed')
        self.assertEqual(self.evaluate(legacy(**{'Process':'Other [55]','Identifier':'other.app','Path':'/private/Other.app/Other'}),name='Other.crash')['status'],'passed')
        self.assertEqual(self.evaluate(legacy(**{'Date/Time':'2026-11-03 08:05:00.000 +0800'}),name='App.crash')['status'],'passed')
        self.assertEqual(self.evaluate(legacy(**{'Date/Time':'2026-11-04 08:11:00.000 +0800'}),name='App.crash')['status'],'not_evaluated')

class ContextAndLifecycleTests(unittest.TestCase):
    def identity(self,root):
        folder=root/'native-crash';folder.mkdir(exist_ok=True)
        (folder/'target-identity.json').write_text(json.dumps(dict(run_id=root.name,device='fixture',bundleId='app.test',process='App',recordedAt='2026-11-04T00:00:05+00:00',pid=123,source='owned_prelaunch_result')))
    def test_finish_uses_current_run_pid_context_and_retains_classification(self):
        with tempfile.TemporaryDirectory() as d,patch('native_crash.snapshot',return_value={'Jetsam.ips':jetsam()}),patch('native_crash.time.sleep'):
            root=Path(d);self.identity(root)
            result=finish({'device':'fixture','bundle_id':'app.test','process':'App'},root,{}, {},START,END)
            self.assertEqual(result['status'],'failed');self.assertEqual(result['findings'][0]['category'],'jetsam_kill')
    def test_context_rejects_wrong_run_device_target_and_time(self):
        from native_crash import target_pid_context
        with tempfile.TemporaryDirectory() as d:
            root=Path(d);self.identity(root);path=root/'native-crash/target-identity.json';good=json.loads(path.read_text())
            config={'device':'fixture','bundle_id':'app.test','process':'App'}
            self.assertEqual(target_pid_context(config,root,START,END)[123],good['recordedAt'])
            for key,value in [('run_id','old'),('device','other'),('bundleId','other.app'),('process','Other'),('recordedAt','2026-11-03T00:05:00Z'),('pid',True)]:
                path.write_text(json.dumps(dict(good,**{key:value})))
                with self.subTest(key=key):self.assertEqual(target_pid_context(config,root,START,END),{})
    def test_name_only_restart_samples_cannot_prove_bundle_ownership(self):
        from native_crash import target_pid_context
        with tempfile.TemporaryDirectory() as d:
            root=Path(d);self.identity(root);folder=root/'performance';folder.mkdir()
            meta=dict(process='App',device='fixture',startedAt='2026-11-04T00:00:10Z',endedAt='2026-11-04T00:09:59Z')
            (folder/'collector-summary.json').write_text(json.dumps(meta))
            rows=[dict(status='ok',pid=456,timestamp='2026-11-04T00:04:00Z',metrics={'physicalFootprintBytes':123}),dict(status='ok',pid=789,timestamp='2026-11-05T00:04:00Z',metrics={'physicalFootprintBytes':123})]
            (folder/'samples.jsonl').write_text('\n'.join(json.dumps(r) for r in rows))
            pids=target_pid_context({'device':'fixture','bundle_id':'app.test','process':'App'},root,START,END)
            self.assertNotIn(456,pids);self.assertNotIn(789,pids)
            (folder/'collector-summary.json').write_text(json.dumps(dict(meta,process='Other')))
            self.assertNotIn(456,target_pid_context({'device':'fixture','bundle_id':'app.test','process':'App'},root,START,END))
    def test_jetsam_html_has_explicit_count_and_no_unsupported_claim(self):
        from performance.report import generate_report
        with tempfile.TemporaryDirectory() as d:
            root=Path(d);native=FormatTests().evaluate(jetsam())
            (root/'run-summary.json').write_text(json.dumps({'nativeCrash':native}))
            generate_report(root);html=(root/'report.html').read_text()
            self.assertIn('【发现异常】',html);self.assertIn('jetsam_kill',html)
            self.assertNotIn('Jetsam未支持',html);self.assertIn('Jetsam终止 1',html)

class AdditionalFormatRegressions(unittest.TestCase):
    def test_valid_old_jetsam_excluded_without_claiming_old_pid_ownership(self):
        raw=jetsam(date='2026-11-03 08:05:00.000 +0800');head,body=raw.split('\n',1);header=json.loads(head);header['timestamp']='2026-11-03 08:05:00.000 +0800'
        result=FormatTests().evaluate(json.dumps(header)+'\n'+body,pids={})
        self.assertEqual(result['status'],'passed')
    def test_metadata_wrapped_legacy_ips_and_crlf(self):
        raw=json.dumps({'bug_type':'109','timestamp':STAMP,'app_name':'App','bundleID':'app.test'})+'\n'+legacy().replace('\n','\r\n')
        self.assertEqual(FormatTests().evaluate(raw,name='App.ips')['status'],'failed')
    def test_jetsam_and_legacy_failure_win_in_shared_acceptance(self):
        from acceptance import ios_acceptance
        for name,raw in [('Jetsam.ips',jetsam()),('App.crash',legacy())]:
            native=FormatTests().evaluate(raw,name=name)
            native.update(run_id='fixture',rawEvidence='native-crash/',postSnapshotCount=2,settleSeconds=10)
            report=dict(run_id='fixture',bundleId='app.test',process='App',startedAt=START,endedAt=END,nativeCrashWindow={'startedAt':START,'endedAt':END},nativeCrash=native)
            self.assertEqual(ios_acceptance({'bundle_id':'app.test'},report,{}, {})['gates']['stability']['status'],'failed')
    def test_runtime_records_validated_launch_identity(self):
        from native_crash import record_target_identity
        with tempfile.TemporaryDirectory() as d:
            root=Path(d);path=root/'performance-target.json'
            path.write_text(json.dumps({'result':{'process':{'processIdentifier':123,'executable':'file:///private/App.app/App'}}}))
            record_target_identity({'device':'fixture','bundle_id':'app.test','process':'App'},root,START)
            identity=json.loads((root/'native-crash/target-identity.json').read_text())
            self.assertEqual(identity['run_id'],root.name);self.assertEqual(identity['source'],'owned_prelaunch_result')
            path.write_text(json.dumps({'result':{'process':{'processIdentifier':123,'executable':'file:///private/Other.app/Other'}}}))
            with self.assertRaises(ValueError):record_target_identity({'device':'fixture','bundle_id':'app.test','process':'App'},root,START)

class JetsamPidConflictTests(unittest.TestCase):
    def test_owned_pid_with_wrong_process_name_is_ambiguous(self):
        raw=jetsam([dict(name='Other',id=123,reason='per-process-limit')])
        self.assertEqual(FormatTests().evaluate(raw)['status'],'not_evaluated')

class JetsamUncertainBoundaryTests(unittest.TestCase):
    def test_owned_pid_name_conflict_in_clock_uncertainty_is_incomplete(self):
        stamp='2026-11-04 07:59:59.000 +0800'
        raw=jetsam([dict(name='Other',id=123,reason='per-process-limit')],date=stamp)
        header,body=raw.split('\n',1);header=json.loads(header);header['timestamp']=stamp
        self.assertEqual(FormatTests().evaluate(json.dumps(header)+'\n'+body)['status'],'not_evaluated')
