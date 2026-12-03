"""Offline fixtures; no device imports or connections."""
import datetime as dt
import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

START='2026-10-28T00:00:00+00:00'
END='2026-10-28T00:10:00+00:00'
def ips(**changes):
    body=dict(procName='App',bundleInfo={'CFBundleIdentifier':'app.test'},captureTime='2026-10-28 08:05:00.000 +0800',pid=123,exception={'type':'EXC_BAD_ACCESS'},termination={'namespace':'SIGNAL','code':11})
    body.update(changes)
    return json.dumps({'app_name':body['procName'],'bug_type':'309','timestamp':'2026-10-28 08:05:00.000 +0800','bundleID':body.get('bundleInfo',{}).get('CFBundleIdentifier')})+'\n'+json.dumps(body,indent=2)

def cpu_resource(action='none'):
    return json.dumps(dict(app_name='App',bug_type='202',timestamp='2026-10-28 08:05:00.00 +0800',bundleID='app.test'))+'''\nDate/Time:        2026-10-28 08:02:22.000 +0800
End time:         2026-10-28 08:05:00.000 +0800
Command:          App
Path:             /fixture/App.app/App
Identifier:       app.test
PID:              123
Event:            cpu usage
Action taken:     '''+action+'''
CPU limit:        90s
Limit duration:   180s
CPU used:         90s
CPU duration:     158s
'''

class NativeTests(unittest.TestCase):
    def assess(self, files, baseline=None):
        from native_crash import assess
        return assess(baseline or {},files,'app.test','App',START,END)
    def test_multiline_native_crash_with_offset_and_restarted_pid(self):
        result=self.assess({'App.ips':ips(pid=999)})
        self.assertEqual(result['status'],'failed'); self.assertEqual(result['findings'][0]['category'],'native_crash')
    def test_clean_requires_explicit_complete_snapshots(self):
        self.assertEqual(self.assess({})['status'],'passed')
        from native_crash import assess
        self.assertEqual(assess(None,{},'app.test','App',START,END)['status'],'not_evaluated')
    def test_old_unrelated_baseline_excluded(self):
        self.assertEqual(self.assess({'other.ips':ips(procName='Other',bundleInfo={'CFBundleIdentifier':'other.app'})})['status'],'passed')
        raw=ips();self.assertEqual(self.assess({'a.ips':raw},{'a.ips':raw})['status'],'passed')
        raw=ips(captureTime='2026-10-27T00:00:00+00:00')
        self.assertEqual(self.assess({'a.ips':raw})['status'],'not_evaluated') # conflicting header
    def test_malformed_partial_unknown_identity_or_time_never_pass(self):
        for raw in ('{','',ips(bundleInfo={}),ips(procName='Other'),ips(captureTime='2026-10-28T00:11:00+00:00'),ips(captureTime='2026-10-28T00:05:00'),ips(exception=None,termination=None),ips()+'garbage'):
            with self.subTest(raw=raw):self.assertEqual(self.assess({'a.ips':raw})['status'],'not_evaluated')
    def test_jetsam_and_old_text_are_explicitly_unsupported(self):
        self.assertEqual(self.assess({'Jetsam.ips':json.dumps({'bug_type':'298'})})['status'],'not_evaluated')
        self.assertEqual(self.assess({'App.crash':'Process: App [123]\nException Type: EXC_BAD_ACCESS'})['status'],'not_evaluated')
    def test_failure_wins_over_incomplete(self):
        self.assertEqual(self.assess({'a.ips':ips(),'b.ips':'{'})['status'],'failed')
    def test_nonfatal_cpu_resource_warning_is_preserved_separately(self):
        result=self.assess({'App.cpu_resource.ips':cpu_resource()})
        self.assertEqual(result['status'],'passed')
        self.assertEqual(result['findings'],[])
        self.assertEqual(result['resourceWarnings'][0]['category'],'cpu_resource_warning')
        self.assertEqual(result['resourceWarnings'][0]['cpuUsedSeconds'],90)
        self.assertEqual(self.assess({'a.ips':cpu_resource('terminated')})['status'],'not_evaluated')
        self.assertEqual(self.assess({'a.ips':cpu_resource(),'b.ips':ips()})['status'],'failed')
    def test_collection_no_lock_does_not_launch(self):
        from native_crash import snapshot
        with tempfile.TemporaryDirectory() as d,patch('native_crash.subprocess.Popen') as launch:
            with self.assertRaises(OSError):snapshot({'pmd':'/missing','device':'d'},Path(d),{})
            launch.assert_not_called()
    def test_collection_timeout_is_bounded_and_cleaned(self):
        import subprocess
        from native_crash import snapshot
        with tempfile.TemporaryDirectory() as d,patch('native_crash.inherited_device_fds',return_value=(9,)),patch('native_crash.worker_python',return_value='/python'),patch('native_crash.subprocess.Popen') as launch:
            launch.return_value.wait.side_effect=subprocess.TimeoutExpired('fixture',30)
            with self.assertRaises(subprocess.TimeoutExpired):snapshot({'pmd':'p','device':'d'},Path(d),{})
            self.assertTrue(launch.return_value.wait.called)
    def test_clean_acceptance_requires_native_evidence(self):
        from acceptance import ios_acceptance
        monitor=dict(deviceStreamReady=True,targetLogLines=1,errors=[],status='no_js_error_observed',exitCode=0)
        config={'bundle_id':'app.test'}
        report=dict(run_id='fixture',bundleId='app.test',process='App',startedAt=START,endedAt=END,
                    nativeCrashWindow={'startedAt':START,'endedAt':END},exploration={'completed':True})
        def bind(native):return dict(native,run_id='fixture',rawEvidence='native-crash/',postSnapshotCount=2,settleSeconds=10)
        report['nativeCrash']=bind(self.assess({}))
        self.assertEqual(ios_acceptance(config,report,monitor,{})['gates']['stability']['status'],'passed')
        report['nativeCrash']=bind(self.assess({'a.ips':ips()}))
        self.assertEqual(ios_acceptance(config,report,{}, {})['gates']['stability']['status'],'failed')

class NativeLifecycleTests(unittest.TestCase):
    def test_nonfatal_resource_evidence_survives_partial_post_collection(self):
        from native_crash import finish
        with tempfile.TemporaryDirectory() as d,patch('native_crash.snapshot',side_effect=[{'a.ips':cpu_resource()},OSError('export failed')]),patch('native_crash.time.sleep'):
            result=finish({'bundle_id':'app.test','process':'App'},Path(d),{}, {},START,END)
            self.assertEqual(result['status'],'not_evaluated')
            self.assertEqual(result['resourceWarnings'][0]['category'],'cpu_resource_warning')
    def test_bounded_post_snapshots_do_not_hide_first_crash_on_export_failure(self):
        from native_crash import finish
        with tempfile.TemporaryDirectory() as d,patch('native_crash.snapshot',side_effect=[{'a.ips':ips()},OSError('export failed')]),patch('native_crash.time.sleep'):
            result=finish({'bundle_id':'app.test','process':'App'},Path(d),{}, {},START,END)
            self.assertEqual(result['status'],'failed');self.assertEqual(result['collection'],'incomplete')
    def test_new_report_during_settling_leaves_clean_coverage_incomplete(self):
        from native_crash import finish
        with tempfile.TemporaryDirectory() as d,patch('native_crash.snapshot',side_effect=[{}, {'unrelated.ips':ips(procName='Other',bundleInfo={'CFBundleIdentifier':'other.app'})}]),patch('native_crash.time.sleep'):
            result=finish({'bundle_id':'app.test','process':'App'},Path(d),{}, {},START,END)
            self.assertEqual(result['status'],'not_evaluated')
    def test_export_failure_does_not_pass(self):
        from native_crash import finish
        with tempfile.TemporaryDirectory() as d,patch('native_crash.snapshot',side_effect=OSError('export failed')),patch('native_crash.time.sleep'):
            self.assertEqual(finish({'bundle_id':'app.test','process':'App'},Path(d),{}, {},START,END)['status'],'not_evaluated')

class NativeHtmlTests(unittest.TestCase):
    def test_nonfatal_resource_warning_is_visible_without_crash_category(self):
        from performance.report import generate_report
        with tempfile.TemporaryDirectory() as d:
            root=Path(d); (root/'native-crash').mkdir()
            native=NativeTests().assess({'App.cpu_resource.ips':cpu_resource()})
            (root/'run-summary.json').write_text(json.dumps({'nativeCrash':native,'platform':'ios'}))
            (root/'native-crash/summary.json').write_text(json.dumps(native))
            generate_report(root)
            self.assertIn('CPU 资源告警（未终止）',(root/'report.html').read_text())
    def test_native_failure_has_banner_category_and_raw_link(self):
        from performance.report import generate_report
        with tempfile.TemporaryDirectory() as d:
            root=Path(d);(root/'native-crash').mkdir()
            native=NativeTests().assess({'a.ips':ips()})
            (root/'run-summary.json').write_text(json.dumps({'nativeCrash':native}))
            (root/'native-crash/summary.json').write_text(json.dumps(native))
            generate_report(root);page=(root/'report.html').read_text()
            self.assertIn('【发现异常】',page)
            self.assertIn('native_crash',page);self.assertIn('native-crash/summary.json',page)
            self.assertNotIn('原生崩溃、系统内存终止尚未采集',page)

class NativeRetentionTests(unittest.TestCase):
    def test_post_replacement_cannot_erase_first_native_failure(self):
        from native_crash import finish
        with tempfile.TemporaryDirectory() as d,patch('native_crash.snapshot',side_effect=[{'a.ips':ips()},{'a.ips':'{'}]),patch('native_crash.time.sleep'):
            result=finish({'bundle_id':'app.test','process':'App'},Path(d),{}, {},START,END)
            self.assertEqual(result['status'],'failed')
    def test_disappearing_baseline_is_incomplete(self):
        self.assertEqual(NativeTests().assess({}, {'a.ips':ips()})['status'],'not_evaluated')
    def test_snapshot_verifies_original_crlf_bytes(self):
        import hashlib
        from native_crash import snapshot
        raw=ips().replace('\n','\r\n').encode()
        with tempfile.TemporaryDirectory() as d,patch('native_crash.inherited_device_fds',return_value=(9,)),patch('native_crash.worker_python',return_value='/python'),patch('native_crash.subprocess.Popen') as launch:
            root=Path(d);(root/'0000.raw').write_bytes(raw)
            (root/'manifest.json').write_text(json.dumps({'complete':True,'device':'d','clockSamples':[{'hostBefore':1,'hostAfter':1,'deviceEpoch':1}]*2,'files':[{'remote':'a.ips','local':'0000.raw','bytes':len(raw),'sha256':hashlib.sha256(raw).hexdigest()}]}))
            launch.return_value.wait.return_value=0;launch.return_value.poll.return_value=0
            self.assertEqual(snapshot({'pmd':'p','device':'d'},root, {})['a.ips'],raw.decode())

class NativeClockTests(unittest.TestCase):
    def test_near_boundary_time_is_ambiguous(self):
        raw=ips(captureTime='2026-10-28T00:00:01+00:00')
        head,body=raw.split('\n',1);head=json.loads(head);head['timestamp']='2026-10-28T00:00:01+00:00'
        self.assertEqual(NativeTests().assess({'a.ips':json.dumps(head)+'\n'+body})['status'],'not_evaluated')

class WorkerApiTests(unittest.IsolatedAsyncioTestCase):
    async def test_worker_reads_actual_api_shape_without_move_or_delete(self):
        import types,sys,os,time
        from native_crash import collect_worker
        from host_device_lock import HostDeviceLock
        calls=[]
        class AFC:
            async def stat(self,path):return {'st_ifmt':'S_IFREG','st_size':len(ips().encode())}
            async def get_file_contents(self,path):calls.append(('read',path));return ips().encode()
        class Manager:
            def __init__(self,lockdown):self.afc=AFC()
            async def __aenter__(self):return self
            async def __aexit__(self,*args):pass
            async def ls(self,path,depth):calls.append(('ls',path,depth));return ['/App.ips']
        class Lockdown:
            paired=True
            async def __aenter__(self):return self
            async def __aexit__(self,*args):pass
            async def get_value(self,key):return time.time()
        async def create(**kwargs):calls.append(('connect',kwargs));return Lockdown()
        modules={'pymobiledevice3':types.ModuleType('pymobiledevice3'),'pymobiledevice3.lockdown':types.SimpleNamespace(create_using_usbmux=create),'pymobiledevice3.services':types.ModuleType('pymobiledevice3.services'),'pymobiledevice3.services.crash_reports':types.SimpleNamespace(CrashReportsManager=Manager)}
        with tempfile.TemporaryDirectory() as d:
            root=Path(d);out=root/'out';out.mkdir()
            with HostDeviceLock('ios','fixture','test',root=root/'locks') as lock,patch.dict(sys.modules,modules),patch.dict(os.environ,{'FASTBOT_DEVICE_LOCK_FD':str(lock.fd)}):
                await collect_worker('fixture',out)
            manifest=json.loads((out/'manifest.json').read_text())
            self.assertTrue(manifest['complete']);self.assertEqual(len(manifest['files']),1)
            self.assertEqual(calls[0],('connect',{'serial':'fixture','autopair':False}))
            self.assertIn(('ls','/',-1),calls)

class NativeBindingTests(unittest.TestCase):
    def test_unbound_clean_claim_never_passes(self):
        from acceptance import ios_acceptance
        monitor=dict(deviceStreamReady=True,targetLogLines=1,errors=[],status='no_js_error_observed',exitCode=0)
        for native in ({'schema_version':1,'status':'passed','collection':'complete','findings':[],'errors':[]},NativeTests().assess({})):
            self.assertEqual(ios_acceptance({},dict(exploration={'completed':True},nativeCrash=native),monitor,{})['gates']['stability']['status'],'not_evaluated')

class NativeAdditionalRegressionTests(unittest.TestCase):
    def test_native_failure_survives_missing_baseline(self):
        from native_crash import finish
        with tempfile.TemporaryDirectory() as d,patch('native_crash.snapshot',return_value={'a.ips':ips()}),patch('native_crash.time.sleep'):
            result=finish({'bundle_id':'app.test','process':'App'},Path(d),{},None,START,END)
            self.assertEqual(result['status'],'failed');self.assertEqual(result['collection'],'incomplete')
    def test_confirmed_old_report_excluded_and_future_not_accepted(self):
        for value,status in [('2026-10-27T00:05:00+00:00','passed'),('2026-10-28T00:11:00+00:00','not_evaluated')]:
            raw=ips(captureTime=value);head,body=raw.split('\n',1);head=json.loads(head);head['timestamp']=value
            self.assertEqual(NativeTests().assess({'a.ips':json.dumps(head)+'\n'+body})['status'],status)
    def test_timeout_cleanup_and_lock_forwarding(self):
        import subprocess
        from native_crash import snapshot
        with tempfile.TemporaryDirectory() as d,patch('native_crash.inherited_device_fds',return_value=(9,)),patch('native_crash.worker_python',return_value='/python'),patch('native_crash.subprocess.Popen') as launch,patch('native_crash.os.killpg') as kill:
            child=launch.return_value;child.pid=12345;child.poll.return_value=None
            child.wait.side_effect=[subprocess.TimeoutExpired('fixture',30),0]
            with self.assertRaises(subprocess.TimeoutExpired):snapshot({'pmd':'p','device':'fixture'},Path(d),{'owned':'env'})
            kill.assert_called_once();self.assertEqual(launch.call_args.kwargs['pass_fds'],(9,))
            self.assertEqual(launch.call_args.kwargs['env'],{'owned':'env'})

class NativeProvenanceRegressionTests(unittest.TestCase):
    def test_wrong_run_target_window_and_partial_collection_cannot_pass(self):
        import copy
        from acceptance import ios_acceptance
        native=dict(NativeTests().assess({}),run_id='fixture',rawEvidence='native-crash/',postSnapshotCount=2,settleSeconds=10)
        report=dict(run_id='fixture',bundleId='app.test',process='App',startedAt=START,endedAt=END,
                    nativeCrashWindow={'startedAt':START,'endedAt':END},exploration={'completed':True},nativeCrash=native)
        monitor=dict(deviceStreamReady=True,targetLogLines=1,errors=[],status='no_js_error_observed',exitCode=0)
        config={'bundle_id':'app.test'}
        self.assertEqual(ios_acceptance(config,report,monitor,{})['gates']['stability']['status'],'passed')
        for key,value in [('run_id','another'),('bundleId','other.app'),('process','Other'),('startedAt','2026-10-27T00:00:00Z'),('postSnapshotCount',1),('settleSeconds',0),('baselineCount',None),('schema_version',True),('provenance','logs'),('rawEvidence','elsewhere'),('collection','incomplete')]:
            candidate=copy.deepcopy(report);candidate['nativeCrash'][key]=value
            with self.subTest(key=key):self.assertEqual(ios_acceptance(config,candidate,monitor,{})['gates']['stability']['status'],'not_evaluated')

class NativeClassificationTests(unittest.TestCase):
    def test_watchdog_is_os_termination_even_with_exc_crash(self):
        result=NativeTests().assess({'a.ips':ips(exception={'type':'EXC_CRASH'},termination={'namespace':'FRONTBOARD','code':2343432205})})
        self.assertEqual(result['findings'][0]['category'],'os_termination')
    def test_unknown_exception_and_termination_are_not_classified(self):
        for raw in (ips(exception={'type':'UNKNOWN'},termination=None),ips(exception=None,termination={'namespace':'UNKNOWN','code':0})):
            self.assertEqual(NativeTests().assess({'a.ips':raw})['status'],'not_evaluated')

class PartialWorkerRegressionTests(unittest.IsolatedAsyncioTestCase):
    async def exercise(self, timeout=False, tamper=None):
        import hashlib,os,subprocess,sys,time,types
        from host_device_lock import HostDeviceLock
        from native_crash import collect_worker,finish
        class AFC:
            async def stat(self,path):
                if path=='/broken.ips':raise OSError('fixture AFC export failure')
                return {'st_ifmt':'S_IFREG','st_size':len(ips().encode())}
            async def get_file_contents(self,path):return ips().encode()
        class Manager:
            def __init__(self,lockdown):self.afc=AFC()
            async def __aenter__(self):return self
            async def __aexit__(self,*args):pass
            async def ls(self,path,depth):return ['/App.ips','/broken.ips']
        class Lockdown:
            paired=True
            async def __aenter__(self):return self
            async def __aexit__(self,*args):pass
            async def get_value(self,key):return time.time()
        async def create(**kwargs):return Lockdown()
        modules={'pymobiledevice3':types.ModuleType('pymobiledevice3'),'pymobiledevice3.lockdown':types.SimpleNamespace(create_using_usbmux=create),'pymobiledevice3.services':types.ModuleType('pymobiledevice3.services'),'pymobiledevice3.services.crash_reports':types.SimpleNamespace(CrashReportsManager=Manager)}
        with tempfile.TemporaryDirectory() as d:
            root=Path(d);out=root/'native-crash/post-1';out.mkdir(parents=True)
            with HostDeviceLock('ios','fixture','test',root=root/'locks') as lock,patch.dict(sys.modules,modules),patch.dict(os.environ,{'FASTBOT_DEVICE_LOCK_FD':str(lock.fd)}):
                with self.assertRaisesRegex(OSError,'fixture AFC export failure'):await collect_worker('fixture',out)
                self.assertTrue(list(out.glob('*.raw')),'valid first report was locally exported')
                if tamper:
                    manifest=json.loads((out/'manifest.json').read_text())
                    if tamper=='hash':manifest['files'][0]['sha256']='0'*64
                    elif tamper=='path':manifest['files'][0]['local']='../outside.raw'
                    elif tamper=='clock':manifest['clockSamples']=[]
                    (out/'manifest.json').write_text(json.dumps(manifest))
                with patch('native_crash.inherited_device_fds',return_value=(lock.fd,)),patch('native_crash.worker_python',return_value='/python'),patch('native_crash.subprocess.Popen') as launch,patch('native_crash.time.sleep'):
                    launch.return_value.poll.return_value=0
                    if timeout:launch.return_value.wait.side_effect=subprocess.TimeoutExpired('fixture',30)
                    else:launch.return_value.wait.return_value=1
                    result=finish({'pmd':'p','device':'fixture','bundle_id':'app.test','process':'App'},root,{}, {},START,END)
                return result
    async def test_complete_first_crash_survives_next_file_export_error(self):
        result=await self.exercise()
        self.assertEqual(result['status'],'failed');self.assertEqual(result['collection'],'incomplete')
        self.assertEqual(result['findings'][0]['category'],'native_crash')
        self.assertEqual(result['postSnapshotCount'],0)
    async def test_parent_timeout_preserves_verified_partial_native_failure(self):
        result=await self.exercise(timeout=True)
        self.assertEqual(result['status'],'failed');self.assertEqual(result['collection'],'incomplete')
    async def test_partial_manifest_never_bypasses_hash_path_or_clock_validation(self):
        for tamper in ('hash','path','clock'):
            with self.subTest(tamper=tamper):
                result=await self.exercise(tamper=tamper)
                self.assertEqual(result['status'],'not_evaluated');self.assertEqual(result['findings'],[])
