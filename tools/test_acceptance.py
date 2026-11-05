"""The shared acceptance result must not infer success from missing evidence."""
import copy
import sys
import unittest
from pathlib import Path

TOOL = Path(__file__).resolve().parent
if TOOL.name == 'tests':
    TOOL = TOOL.parent
sys.path.insert(0, str(TOOL))
from acceptance import evaluate, android_acceptance, native_runtime, ios_acceptance


def fixture():
    quality = dict(passed=True, reasons=[], business_pages=['a', 'b', 'c'],
                   verified_detail_arrivals=4, distinct_detail_states=2,
                   native_catalogue_reentries=1, max_business_idle_seconds=100,
                   max_novelty_idle_seconds=120, idle_limit_seconds=180,
                   novelty_limit_seconds=180, exclusion_runtime_verified=True,
                   executed_excluded_modules=[], excluded_modules=['blocked'])
    return dict(platform='android', run_id='fixture', profile='business_readonly',
                configured=dict(seconds=600, idle_seconds=180, minimum_pages=3,
                                minimum_details=2, require_catalogue=True,
                                blocked_modules=['blocked'], read_only=True),
                execution=True, duration_seconds=600, read_only=True,
                exploration=quality, cleanup=True, evidence=True, stability=True,
                supplemental_stress=dict(status='passed', required=True),
                apm=dict(sentry=dict(client_status='failed', server_receipt='not_verified')))


class AcceptanceTests(unittest.TestCase):
    def test_ios_adapter_validates_native_profile_and_collection(self):
        quality=fixture()['exploration']
        quality['business_page_ids']=quality['business_pages']
        quality['business_pages']=3
        settings=dict(cpu_required=False,read_only=True,minutes=10,novelty_seconds=180,blocked_modules=['blocked'],
                      business_profile=dict(min_business_pages=3,min_distinct_details=2,require_catalogue=True))
        summary=dict(run_id='fixture',exitCode=0,monitorExitCode=0,
                     cleanup=dict(scope='owned_host_processes',monitor_stopped=True,performance_collector_stopped=True),
                     exploration=dict(completed=True,readOnly=True,executed=5,elapsedSeconds=600,
                         evidenceStatus='complete',finalOutcomePending=False,finalSnapshotAvailable=True,
                         business_profile_configured=True,exploration_quality=quality,
                         excluded_modules=['blocked'],exclusion_runtime_verified=True,executed_excluded_modules=[]))
        monitor=dict(status='no_js_error_observed',exitCode=0,deviceStreamReady=True,targetLogLines=50,errors=[])
        performance=dict(quality={'status':'ok'})
        result=ios_acceptance(settings,summary,monitor,performance)
        self.assertFalse(result['tool_acceptance']['passed'],result)
        self.assertEqual(result['tool_acceptance']['incomplete_gates'],['stability'])
        self.assertEqual(result['gates']['exploration']['status'],'passed')
        self.assertEqual(result['supplemental_stress']['status'],'not_supported')
        self.assertEqual(result['gates']['stability']['native_crash_status'],'not_evaluated')
        summary['exploration']['elapsedSeconds']=599
        self.assertFalse(ios_acceptance(settings,summary,monitor,performance)['tool_acceptance']['passed'])
        summary['exploration']['elapsedSeconds']=600
        quality['business_pages']=4
        self.assertFalse(ios_acceptance(settings,summary,monitor,performance)['tool_acceptance']['passed'])
        quality['business_pages']=3
        monitor['deviceStreamReady']=None
        self.assertNotEqual(ios_acceptance(settings,summary,monitor,performance)['gates']['evidence']['status'],'passed')

    def test_android_adapter_requires_real_completed_monkey_and_guard(self):
        normalized = fixture()
        config = dict(fastbot_minutes=10, business_idle_seconds=180,
                      minimum_business_pages=3, minimum_detail_visits=2,
                      require_catalogue_reentry=True, blocked_modules=['blocked'],
                      read_only=True, monkey_profile='navigation',package='app.test',serial='fixture',sample_interval_seconds=5)
        report = dict(run_id='fixture', execution='completed', exit_code=0,
                      fastbot_runtime={'actual_seconds': 600},
                      fastbot_readonly=dict(guard_started=True, only_safe_fuzz_keys=True,
                          business_exploration_observed=True, native_model_proposals=10),
                      exploration_quality=normalized['exploration'], cleanup='restored',
                      cleanup_errors=[], collection='collected', collection_errors=[],
                      findings=[], stages=[{'name':'fastbot','status':'completed'},
                                           {'name':'monkey','status':'completed'}])
        report.update(started_at='2026-11-04T00:00:00Z',ended_at='2026-11-04T00:10:00Z')
        for stage in report['stages']:stage.update(started_at=report['started_at'],ended_at=report['ended_at'])
        def metric(cpu):return dict(status='ok',expectedSampleCount=120 if cpu else 121,validSampleCount=120 if cpu else 121,coverage=1,maxGapSeconds=5,durationSeconds=600,chronological=True,startedAt=report['started_at'],endedAt=report['ended_at'],segments=[{'pid':42,'segmentId':1}])
        report['systemPerformance']=dict(schema_version=1,run_id='fixture',device='fixture',package='app.test',startedAt=report['started_at'],endedAt=report['ended_at'],intervalSeconds=5,durationSeconds=600,memory=metric(False),cpu=metric(True))
        self.assertTrue(android_acceptance(config, report)['tool_acceptance']['passed'])
        missing=copy.deepcopy(report);missing['systemPerformance'].pop('cpu')
        self.assertNotEqual(android_acceptance(config,missing)['gates']['evidence']['status'],'passed')
        memory_only={**config,'cpu_required':False}
        self.assertEqual(android_acceptance(memory_only,missing)['gates']['evidence']['status'],'passed')
        self.assertFalse(android_acceptance(memory_only,missing)['performance']['full_metrics_passed'])
        report['exploration_quality']['executed_excluded_modules'] = ['blocked']
        self.assertEqual(android_acceptance(config, report)['gates']['read_only']['status'], 'failed')
        report['exploration_quality']['executed_excluded_modules'] = []
        report['stages'].pop()
        self.assertFalse(android_acceptance(config, report)['tool_acceptance']['passed'])
        report['fastbot_readonly']['guard_started'] = None
        self.assertEqual(android_acceptance(config, report)['gates']['read_only']['status'], 'not_evaluated')
        report['collection'] = 'partial'
        self.assertNotEqual(android_acceptance(config, report)['gates']['stability']['status'], 'passed')

    def test_duration_uses_paired_monotonic_device_markers(self):
        text = 'READONLY_PROGRESS_START at_ms=90000 uptime_ms=1000\nREADONLY_PROGRESS_END at_ms=10000 uptime_ms=61000\n'
        self.assertEqual(native_runtime(text), 60)
        for bad in ('', text + text, text.splitlines()[1], text.replace('61000', '999'),
                    text.replace('61000', '61000.5'), text + 'READONLY_PROGRESS_START malformed\n',
                    text.replace('61000', '9999999999999999999')):
            self.assertIsNone(native_runtime(bad))

    def test_complete_evidence_and_sentry_are_independent(self):
        result = evaluate(fixture())
        self.assertTrue(result['tool_acceptance']['passed'])
        self.assertEqual(result['apm']['sentry']['client_status'], 'failed')
        self.assertEqual(result['business_correctness'], 'not_verified')

    def test_optional_apm_missing_failed_or_malformed_never_changes_core_gates(self):
        for platform in ('android','ios'):
            baseline=fixture();baseline['platform']=platform
            if platform=='ios':baseline['supplemental_stress']={'status':'not_supported','required':False}
            expected=evaluate(baseline)
            for apm in (None,{},'broken',{'qingniao':{'client_status':'failed'},'sentry':{'client_status':'failed','server_receipt':'not_verified'}},{'collection_status':'unavailable'}):
                candidate=copy.deepcopy(baseline);candidate['apm']=apm
                actual=evaluate(candidate)
                self.assertEqual(actual['gates'],expected['gates'])
                self.assertEqual(actual['tool_acceptance'],expected['tool_acceptance'])
                self.assertTrue(actual['tool_acceptance']['passed'])

    def test_missing_and_malformed_hard_gate_never_pass(self):
        for key in ('execution', 'read_only', 'cleanup', 'evidence', 'stability'):
            for value in (None, 'passed', 1, [], {}):
                with self.subTest(key=key, value=value):
                    evidence = fixture(); evidence[key] = value
                    result = evaluate(evidence)
                    self.assertFalse(result['tool_acceptance']['passed'])
                    self.assertEqual(result['gates'][key]['status'], 'not_evaluated')

    def test_failed_gate_is_not_unknown(self):
        evidence = fixture(); evidence['cleanup'] = False
        result = evaluate(evidence)
        self.assertIn('cleanup', result['tool_acceptance']['failed_gates'])

    def test_configured_duration_controls_acceptance(self):
        for elapsed in (599.99, True, '600', float('nan'), float('inf'), None):
            evidence = fixture(); evidence['duration_seconds'] = elapsed
            self.assertFalse(evaluate(evidence)['tool_acceptance']['passed'])

    def test_repeated_details_are_not_distinct(self):
        evidence = fixture(); evidence['exploration']['distinct_detail_states'] = 1
        evidence['exploration']['verified_detail_arrivals'] = 200
        self.assertFalse(evaluate(evidence)['tool_acceptance']['passed'])

    def test_malformed_quality_and_config_fail_closed(self):
        for key, value in [('passed', 1), ('business_pages', ['a', 'a', 'b']),
                           ('distinct_detail_states', True), ('reasons', ['failure']),
                           ('exclusion_runtime_verified', None),
                           ('executed_excluded_modules', ['blocked']),
                           ('excluded_modules', []), ('max_novelty_idle_seconds', 180)]:
            evidence = fixture(); evidence['exploration'][key] = value
            self.assertFalse(evaluate(evidence)['tool_acceptance']['passed'], (key, value))
        for key in fixture()['configured']:
            evidence = fixture(); del evidence['configured'][key]
            self.assertFalse(evaluate(evidence)['tool_acceptance']['passed'], key)

    def test_runtime_cannot_claim_a_larger_watchdog_limit(self):
        evidence = fixture(); evidence['exploration']['novelty_limit_seconds'] = 360
        self.assertFalse(evaluate(evidence)['tool_acceptance']['passed'])

    def test_generic_mode_is_not_business_acceptance(self):
        evidence = fixture(); evidence['profile'] = 'context_only'
        result = evaluate(evidence)
        self.assertFalse(result['tool_acceptance']['passed'])
        self.assertEqual(result['gates']['exploration']['status'], 'not_configured')

    def test_platform_equivalent_business_evidence(self):
        android = fixture(); ios = copy.deepcopy(android); ios['platform'] = 'ios'
        ios['supplemental_stress'] = dict(status='not_supported', required=False)
        self.assertEqual(evaluate(android)['gates'], evaluate(ios)['gates'])
        self.assertTrue(evaluate(ios)['tool_acceptance']['passed'])

    def test_required_monkey_cannot_be_skipped(self):
        evidence = fixture(); evidence['supplemental_stress']['status'] = 'not_evaluated'
        self.assertFalse(evaluate(evidence)['tool_acceptance']['passed'])

    def test_missing_supplemental_requirement_never_implies_optional(self):
        evidence = fixture(); del evidence['supplemental_stress']['required']
        self.assertFalse(evaluate(evidence)['tool_acceptance']['passed'])
        evidence['supplemental_stress'] = dict(status=[], required=True)
        self.assertFalse(evaluate(evidence)['tool_acceptance']['passed'])


if __name__ == '__main__':
    unittest.main()
