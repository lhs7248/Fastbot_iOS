"""Serve the live and final reports for one Fastbot iOS run on loopback."""
import argparse
from datetime import datetime, timezone
from functools import partial
import html
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
import json
import math
from pathlib import Path
from secrets import token_urlsafe
from statistics import median
import subprocess
from threading import Event, Thread
import time
from urllib.parse import quote, unquote, urlsplit

from ios_metric_timeline import metric_timeline
from ios_report_evidence import capture_assets
from live_capture import sync_captures
from standard_report import cpu_samples, epoch, memory_samples


def object_json(path):
    try:
        value = json.loads(path.read_bytes())
    except (OSError, ValueError):
        return {}
    return value if isinstance(value, dict) else {}


def sample_rows(path):
    rows = []
    try:
        with path.open('rb') as stream:
            for line in stream:
                if not line.endswith(b'\n'):
                    break
                try:
                    row = json.loads(line)
                except ValueError:
                    row = {}
                # Keep the row index to break curves across invalid samples.
                rows.append(row if isinstance(row, dict) else {})
    except FileNotFoundError:
        pass
    return rows


def sample_interval(run, rows):
    configured = run.get('sampleIntervalSeconds')
    if type(configured) in (int, float) and math.isfinite(configured) and configured > 0:
        return configured
    times = [row.get('elapsedSeconds') for row in rows]
    gaps = [b - a for a, b in zip(times, times[1:])
            if type(a) in (int, float) and type(b) in (int, float)
            and math.isfinite(a) and math.isfinite(b) and b > a]
    return median(gaps) if gaps else 5


def render_live(root, now=None):
    now = time.time() if now is None else now
    run = object_json(root / 'run-summary.json')
    performance = root / 'performance'
    ready = object_json(performance / 'ready.json')
    live = object_json(root / 'live-run.json')
    rows = sample_rows(performance / 'samples.jsonl')
    clock = {'startedAt': run.get('startedAt') or live.get('startedAt') or ready.get('startedAt')}
    origin = epoch(clock['startedAt'])
    interval = sample_interval({**live, **run}, rows)
    memory = memory_samples(rows, 'ios', origin)
    cpu = cpu_samples(rows, 'ios', clock)
    local = capture_assets(root, origin, epoch, folder='live')
    exported = capture_assets(root, origin, epoch)
    captures = list({(item['t'], Path(item['path']).stem): item for item in local + exported}.values())
    chart = metric_timeline(memory, cpu, captures, [], interval)
    last_sample = max((stamp for row in rows
                       if (stamp := epoch(row.get('timestamp'))) is not None), default=None)
    ended = epoch(run.get('endedAt'))
    startup_failed = bool(ended is None and run.get('error') and 'exitCode' in run)
    if startup_failed:
        status = '启动失败 · ' + str(run['error'])
    elif ended is not None or live.get('phase') == 'finalizing':
        status = '收尾中 · 等待最终报告'
    elif live.get('phase') in ('preparing', 'starting'):
        status = '准备中 · 等待工作负载启动'
    elif live.get('phase') == 'observation_only':
        status = '工作负载已结束 · 继续采集性能数据'
    elif last_sample is None:
        status = '等待采样'
    elif now - last_sample > max(60, 3 * interval):
        status = '采样已超过预期时间未更新 · 运行状态待确认'
    else:
        status = '运行中 · 采样更新中'
    elapsed = '待记录'
    if origin is not None:
        seconds = max(0, int((ended if ended is not None else now) - origin))
        elapsed = f'{seconds // 60} 分 {seconds % 60} 秒'
    stamp = datetime.fromtimestamp(now, timezone.utc).isoformat(timespec='seconds')
    sample_stamp = datetime.fromtimestamp(last_sample, timezone.utc).isoformat(
        timespec='seconds') if last_sample is not None else ''
    verdict = ('<a href="acceptance.json">查看验收结果</a>' if startup_failed
               else '尚未产生最终验收结论')
    capture_note = ('悬浮可查看已导出的前序截图与时间差。' if captures
                    else '等待真机已捕获的截图同步；缺失时只显示 CPU 和内存。')
    if live.get('engine') == 'legacy':
        capture_note = '旧版探索模式未提供运行中截图证据。'
    return f"""<!doctype html><html lang="zh-CN"><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Fastbot iOS 长压实时报告</title>
<style>
body{{font:16px/1.65 system-ui;margin:0;background:#f3f5f8;color:#243047}}
main{{max-width:1200px;margin:20px auto;padding:24px;background:white}}
svg{{width:100%;background:#f8fafc}}.note{{background:#edf4ff;padding:12px 16px;border-radius:8px}}
small{{color:#475569}}button,input{{font:inherit}}
</style><main><h1>Fastbot iOS 长压实时报告</h1>
<p class="note"><strong>{html.escape(status)}</strong> · 已运行 {elapsed} · {verdict}</p>
<p>运行 {html.escape(root.name)} · 已读到 {len(rows)} 次采样 · 内存 {len(memory)} 点 · CPU {len(cpu)} 点 · 已同步截图 {len(captures)} 张</p>
<p><small>刷新时间 <time datetime="{stamp}">{stamp}</time> · 最近采样
<time datetime="{sample_stamp}">{sample_stamp or '待记录'}</time></small>
<button type="button" onclick="location.reload()">刷新</button></p>
{chart}
<p><small>约每 15 秒刷新。悬浮或缩放期间保留视图，恢复全程后继续更新。收尾后同一地址显示最终报告。{capture_note}</small></p>
</main><script>
for (const stamp of document.querySelectorAll('time[datetime]')) {{
  if (stamp.dateTime) stamp.textContent = new Date(stamp.dateTime).toLocaleString('zh-CN', {{timeZone:'Asia/Shanghai'}});
}}
setInterval(() => {{
  const plot = document.getElementById('metric-timeline');
  const zoomed = document.getElementById('metric-pan')?.disabled === false;
  if (!plot?.matches(':hover') && document.getElementById('metric-tooltip')?.hidden !== false && !zoomed) location.reload();
}}, 15000);
</script></html>"""


def final_page(root):
    report = root / 'report.html'
    summary = root / 'run-summary.json'
    acceptance = root / 'acceptance.json'
    if not object_json(acceptance) or 'exitCode' not in object_json(summary):
        return None
    try:
        # The controller also renders intermediate reports before final acceptance.
        # Read an intact page and verify the same version is still current.
        before = report.stat()
        if before.st_mtime_ns < max(summary.stat().st_mtime_ns, acceptance.stat().st_mtime_ns):
            return None
        page = report.read_bytes()
        after = report.stat()
        if (before.st_ino, before.st_mtime_ns, before.st_size) != (after.st_ino, after.st_mtime_ns, after.st_size):
            return None
        fallback_title = '<title>报告生成未完成</title>'.encode('utf-8')
        if page.rstrip().endswith(b'</html>') or fallback_title in page:
            return page
    except OSError:
        pass
    return None


class Handler(SimpleHTTPRequestHandler):
    def __init__(self, *args, root, token, **kwargs):
        self.root = root
        self.prefix = '/' + token + '/'
        super().__init__(*args, directory=str(root), **kwargs)

    def log_message(self, format, *args):
        pass  # The URL token is a local capability.

    def end_headers(self):
        self.send_header('Cache-Control', 'no-store')
        self.send_header('Referrer-Policy', 'no-referrer')
        super().end_headers()

    def do_GET(self):
        self.serve_report(head=False)

    def do_HEAD(self):
        self.serve_report(head=True)

    def serve_report(self, head):
        path = unquote(urlsplit(self.path).path)
        if not path.startswith(self.prefix):
            self.send_error(404)
            return
        name = path[len(self.prefix):]
        if not name or name == 'report.html':
            page = final_page(self.root)
            if page is None:
                page = render_live(self.root).encode('utf-8')
            self.send_response(200)
            self.send_header('Content-Type', 'text/html; charset=utf-8')
            self.send_header('Content-Length', str(len(page)))
            self.end_headers()
            if not head:
                self.wfile.write(page)
            return
        candidate = (self.root / name).resolve()
        if not candidate.is_relative_to(self.root) or not candidate.is_file():
            self.send_error(404)
            return
        self.path = '/' + quote(candidate.relative_to(self.root).as_posix())
        if head:
            super().do_HEAD()
        else:
            super().do_GET()


def capture_worker(root, device, stop):
    while not stop.wait(30):
        live = object_json(root / 'live-run.json')
        if (root / 'acceptance.json').exists() or live.get('phase') in ('observation_only', 'finalizing'):
            return
        if not (root / 'performance/ready.json').is_file():
            continue
        try:
            sync_captures(root, device)
        except (OSError, ValueError, subprocess.SubprocessError):
            # Evidence transfer is independent of both the workload and the viewer.
            continue


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('run_dir', type=Path, help='Run directory printed as Results by run-fastbot')
    parser.add_argument('--port', type=int, default=0)
    parser.add_argument('--device', help='Synchronize bounded evidence already captured by the iOS Runner')
    args = parser.parse_args()
    root = args.run_dir.resolve()
    if not root.is_dir():
        parser.error('run directory does not exist')
    token = token_urlsafe(18)
    handler = partial(Handler, root=root, token=token)
    with ThreadingHTTPServer(('127.0.0.1', args.port), handler) as server:
        print(f'http://127.0.0.1:{server.server_port}/{token}/', flush=True)
        stop = Event()
        if args.device:
            Thread(target=capture_worker, args=(root, args.device, stop), daemon=True).start()
        try:
            server.serve_forever()
        except KeyboardInterrupt:
            pass
        finally:
            stop.set()


if __name__ == '__main__':
    main()
