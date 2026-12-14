import json
from argparse import Namespace
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from acceptance import evaluate, ios_acceptance
from run_fastbot import make_commands, resolve_cli_settings


class MonkeyModeTests(unittest.TestCase):
    def test_bundle_id_uses_host_settings_without_importing_a_business_profile(self):
        with TemporaryDirectory() as directory:
            root = Path(directory)
            (root / 'fastbot.local.json').write_text(json.dumps(dict(
                device='phone', team='TEAM', pmd='/pmd', bundle_id='old.target',
                process='old-process', business_endurance=True,
                allowed_labels=['库存查询'], blocked_modules=['old-module'],
            )))
            settings = resolve_cli_settings(root, Namespace(
                bundle_id='different.app', config=None, read_only=None, engine=None,
                dry_run=True, live_report=False,
            ))
            self.assertTrue(settings['monkey'])
            self.assertFalse(settings['read_only'])
            self.assertEqual(settings['process'], 'different.app')
            self.assertEqual(settings['allowed_labels'], [])
            self.assertEqual(settings['blocked_modules'], [])
            self.assertNotIn('business_endurance', settings)
            _, command, env = make_commands(root, root, root, settings)
            self.assertIn('--allow-quiet-target', command)
            self.assertEqual(env['BUNDLEID'], 'different.app')
            self.assertEqual(env['FASTBOT_USE_HOST_PRELAUNCH'], '1')
            self.assertNotIn('FASTBOT_BUSINESS_ENDURANCE', env)
            self.assertNotIn('FASTBOT_DISCOVERY_PROFILE', env)

    def test_monkey_acceptance_uses_operational_gates_and_still_fails_on_fault(self):
        evidence = dict(platform='ios', profile='monkey', configured={'seconds': 600},
                        duration_seconds=600, execution=True, read_only=None,
                        cleanup=True, evidence=True, stability=True,
                        supplemental_stress={'status':'not_supported','required':False})
        report = evaluate(evidence)
        self.assertTrue(report['tool_acceptance']['passed'])
        self.assertEqual(report['gates']['read_only']['status'], 'not_configured')
        self.assertEqual(report['gates']['exploration']['status'], 'not_configured')
        self.assertFalse(evaluate({**evidence, 'stability':False})['tool_acceptance']['passed'])
        self.assertFalse(evaluate({**evidence, 'evidence':None})['tool_acceptance']['passed'])

    def test_quiet_app_is_valid_but_unavailable_log_stream_is_not(self):
        run = dict(exitCode=0, monitorExitCode=0,
                   cleanup=dict(scope='owned_host_processes', monitor_stopped=True,
                                performance_collector_stopped=True),
                   exploration=dict(completed=True, elapsedSeconds=60, evidenceStatus='complete',
                                    finalOutcomePending=False, finalSnapshotAvailable=True))
        monitor = dict(status='no_target_logs_observed', exitCode=0, targetLogLines=0,
                       deviceStreamReady=True, errors=[])
        config = dict(monkey=True, read_only=False, minutes=1, cpu_required=False)
        result = ios_acceptance(config, run, monitor, {'quality':'ok'})
        self.assertEqual(result['profile'], 'monkey')
        self.assertEqual(result['gates']['evidence']['status'], 'passed')
        result = ios_acceptance(config, run, {**monitor, 'deviceStreamReady':False}, {'quality':'ok'})
        self.assertNotEqual(result['gates']['evidence']['status'], 'passed')

    def test_evidence_failure_does_not_rewrite_workload_execution(self):
        run = dict(exitCode=7, workloadExitCode=0, monitorExitCode=0,
                   exploration=dict(completed=True, evidenceStatus='complete',
                                    finalOutcomePending=True, finalSnapshotAvailable=True))
        result = ios_acceptance(dict(monkey=True), run, {}, {})
        self.assertEqual(result['gates']['execution']['status'], 'passed')
        self.assertEqual(result['gates']['evidence']['status'], 'failed')

    def test_removed_project_mode_is_rejected(self):
        from run_fastbot import load_settings
        base = dict(device='phone', team='TEAM', bundle_id='different.app', process='different')
        for key, value in (('business_endurance', True), ('discovery_profile', {}), ('coverage_contract', {})):
            with self.subTest(key=key), self.assertRaisesRegex(ValueError, 'unknown configuration keys'):
                load_settings({**base, key: value})
