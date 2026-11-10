import json
import tempfile
import threading
import unittest
from functools import partial
from http.server import ThreadingHTTPServer
from pathlib import Path
from urllib.error import HTTPError
from urllib.request import urlopen

from live_report import Handler, render_live


class LiveReportTests(unittest.TestCase):
    def test_preview_uses_complete_samples_and_verified_screenshot(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            performance = root / 'performance'
            performance.mkdir()
            (performance / 'ready.json').write_text('{"startedAt":"2026-11-10T00:00:00Z"}')
            evidence = root / 'exploration/device'
            evidence.mkdir(parents=True)
            (evidence / 'observed-a.json').write_text('{"timestamp":"2026-11-10T00:00:03Z"}')
            (evidence / 'observed-a.png').write_bytes(b'image')
            row = dict(timestamp='2026-11-10T00:00:05Z', status='ok',
                       metrics={'physicalFootprintBytes': 104857600},
                       cpu={'status': 'ok', 'percentOfCore': 17})
            samples = performance / 'samples.jsonl'
            samples.write_text(json.dumps(row) + '\n' + json.dumps(row))
            page = render_live(root, now=1794268810)
            self.assertIn('1 次采样', page)
            self.assertIn('"samples":[[5.0,100.0,17]]', page)
            self.assertIn('"captures":[[3.0,"exploration/device/observed-a.png"]]', page)
            self.assertIn('尚未产生最终验收结论', page)
            row['timestamp'] = '2026-11-10T00:00:10Z'
            samples.write_text(samples.read_text().splitlines()[0] + '\n' + json.dumps(row) + '\n')
            self.assertIn('2 次采样', render_live(root, now=1794268810))

    def test_same_url_switches_only_after_report_and_acceptance_are_ready(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            try:
                server = ThreadingHTTPServer(('127.0.0.1', 0), partial(Handler, root=root, token='token'))
            except PermissionError:
                self.skipTest('loopback bind not permitted by the environment')
            worker = threading.Thread(target=server.serve_forever)
            worker.start()
            try:
                base = f'http://127.0.0.1:{server.server_port}'
                def get(path):
                    with urlopen(base + path, timeout=3) as response:
                        self.assertEqual(response.headers['Cache-Control'], 'no-store')
                        return response.read().decode()
                self.assertIn('等待采样', get('/token/'))
                report = root / 'report.html'
                report.write_text('<html>intermediate</html>')
                self.assertIn('实时报告', get('/token/'))
                (root / 'acceptance.json').write_text('{"tool_acceptance":{"status":"passed"}}')
                (root / 'run-summary.json').write_text('{"endedAt":"2026-11-10T00:01:00Z","exitCode":0}')
                self.assertIn('实时报告', get('/token/'))
                report.write_text('<html>final report</html>')
                self.assertEqual(get('/token/'), '<html>final report</html>')
                for path in ('/report.html', '/token/%2e%2e/report.html', '/token/exploration/'):
                    with self.assertRaises(HTTPError) as error:
                        get(path)
                    self.assertEqual(error.exception.code, 404)
            finally:
                server.shutdown()
                server.server_close()
                worker.join()

class LiveCaptureTests(unittest.TestCase):
    def test_sync_copies_only_new_timestamped_pairs_with_a_bounded_budget(self):
        from unittest.mock import patch
        from live_capture import sync_captures
        stems = [f'observed-ios-source-{i:016x}' for i in range(5)]
        sizes = {stem+ext: 40 for stem in stems for ext in ('.json', '.png')}
        sizes[stems[0]+'.png'] = 20 * 1024 * 1024
        sizes['checkpoint.json'] = 40
        sizes['observed-not-a-pair.png'] = 40

        def copy(device, source, target):
            self.assertEqual(device, 'phone')
            if target.suffix == '.json':
                target.write_text('{"timestamp":"2026-11-10T00:00:03Z"}')
            else:
                target.write_bytes(b'\x89PNG\r\n\x1a\nimage')

        with tempfile.TemporaryDirectory() as directory, \
             patch('live_capture.list_files', return_value=sizes), \
             patch('live_capture.copy_file', side_effect=copy) as transfers:
            root = Path(directory)
            sync_captures(root, 'phone')
            self.assertEqual(transfers.call_count, 4)
            sync_captures(root, 'phone')
            self.assertEqual(transfers.call_count, 8)
            sync_captures(root, 'phone')
            self.assertEqual(transfers.call_count, 8)
            self.assertEqual(len(list((root/'exploration/live').glob('*.png'))), 4)

    def test_start_publishes_link_and_preserves_workload_clock(self):
        import contextlib
        import io
        from run_fastbot import live_report_state, start_live_report
        from unittest.mock import MagicMock, patch

        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            viewer = MagicMock()
            viewer.stdout = io.StringIO('http://127.0.0.1:49259/token/\n')
            with patch('run_fastbot.subprocess.Popen', return_value=viewer) as launch, \
                 patch('select.select', return_value=([viewer.stdout], [], [])), \
                 contextlib.redirect_stdout(io.StringIO()) as output:
                start_live_report(root, root, {'engine': 'source', 'sample_interval': 5, 'device': 'phone'})
            self.assertIn('Live report: http://127.0.0.1:49259/token/', output.getvalue())
            self.assertEqual(launch.call_args.args[0][-2:], ['--device', 'phone'])
            self.assertTrue(launch.call_args.kwargs['close_fds'])
            live_report_state(root, phase='running', startedAt='2026-11-10T00:00:01Z')
            state = json.loads((root / 'live-run.json').read_text())
            self.assertEqual(state['phase'], 'running')
            self.assertEqual(state['sampleIntervalSeconds'], 5)
