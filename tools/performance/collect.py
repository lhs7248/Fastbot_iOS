#!/usr/bin/env python3
"""Collect iOS process footprint samples without modifying the tested app."""
import argparse
import datetime as dt
import json
import math
import os
from pathlib import Path
import signal
import subprocess
import threading
import time
import sys
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from host_device_lock import inherited_device_fds


def utc_now():
    return dt.datetime.now(dt.timezone.utc).isoformat()


class CpuTracker:
    """Local SDK documents cumulative user/system nanoseconds, percent-of-core."""
    def __init__(self):self.previous=None;self.advertised=False
    def observe(self,frame):
        advertised='cpuTotalUser' in frame or 'cpuTotalSystem' in frame
        self.advertised=self.advertised or advertised
        if not advertised:
            self.previous=None
            return {'status':'unavailable' if self.advertised else 'unsupported','reason':'documented_cpu_counters_absent'}
        try:
            user,system=frame.get('cpuTotalUser'),frame.get('cpuTotalSystem')
            pid,start=frame.get('pid'),frame.get('startAbsTime')
            age=frame.get('procAge')
            if any(type(value) is not int or value<0 for value in (user,system,pid,start,age)) or pid<=0 or start<=0 or age<=0:raise ValueError('invalid_cpu_counters_or_identity')
            stamp=dt.datetime.fromisoformat(frame['timestamp'].replace('Z','+00:00'))
            if stamp.utcoffset() is None:raise ValueError('CPU timestamp requires timezone')
            current=(pid,start,age,user,system)
            previous=self.previous;self.previous=current
            if previous is None or previous[:2]!=current[:2]:return {'status':'warmup','reason':'new_process_cpu_baseline'}
            elapsed=(age-previous[2])/1_000_000_000;counter=user+system-previous[3]-previous[4]
            if elapsed<=0 or user<previous[3] or system<previous[4]:raise ValueError('nonprogressing_cpu_time_or_counter')
            return {'status':'ok','percentOfCore':counter/1_000_000_000/elapsed*100,
                    'intervalSeconds':elapsed,'definition':'one_core_100_percent','source':'delta(cpuTotalUser+cpuTotalSystem)_ns/delta(procAge)_ns'}
        except (KeyError,ValueError,TypeError,AttributeError,OverflowError) as exc:
            self.previous=None
            return {'status':'unavailable','reason':str(exc)}

class SegmentTracker:
    def __init__(self):
        self.identity = None
        self.segment = 0
        self.cpu = CpuTracker()

    def identify(self, frame):
        identity = (frame['pid'], frame.get('startAbsTime'))
        if identity != self.identity:
            self.identity = identity
            self.segment += 1
        return self.segment


def byte_value(value):
    # Instruments fields are byte counts. Missing/invalid values never become zero.
    return value if type(value) is int and value >= 0 else None


def normalize_frame(frame, elapsed, tracker):
    row = {'timestamp': frame.get('timestamp') or utc_now(), 'elapsedSeconds': elapsed,
           'pid': frame.get('pid'), 'segmentId': None, 'status': 'ok', 'metrics': {},'cpu':tracker.cpu.observe(frame),
           'cpuCounters':{key:frame[key] for key in ('cpuTotalUser','cpuTotalSystem','procAge','pid','startAbsTime','timestamp') if key in frame}}
    if type(row['pid']) is not int or row['pid'] <= 0:
        row.update(pid=None, status='error', reason='invalid_pid')
        return row
    row['segmentId'] = tracker.identify(frame)
    for source, target in [('physFootprint', 'physicalFootprintBytes'),
                           ('memResidentSize', 'residentBytes')]:
        value = byte_value(frame.get(source))
        if value is not None:
            row['metrics'][target] = value
    if 'physicalFootprintBytes' not in row['metrics']:
        row.update(status='unavailable', reason='physical_footprint_unavailable')
    return row


def source_timing(frame, start_wall, received_elapsed, interval):
    try:
        instant = dt.datetime.fromisoformat(frame['timestamp'].replace('Z', '+00:00'))
        if instant.tzinfo is None:
            raise ValueError('timezone missing')
        elapsed = (instant - start_wall).total_seconds()
    except (KeyError, ValueError, TypeError, AttributeError):
        return received_elapsed, 0, 'invalid_source_timestamp'
    age = received_elapsed - elapsed
    if elapsed < 0:
        return 0, age, 'source_sample_before_capture'
    # Wall and monotonic clocks can drift by milliseconds. Keep raw timestamp,
    # clamp only a bounded lead to receipt; never extend the capture into future.
    if -.050000001 <= age < 0:
        return received_elapsed, age, None
    if age < 0:
        return received_elapsed, age, 'future_source_sample'
    if age > max(10, interval * 3):
        return elapsed, age, 'stale_source_sample'
    return elapsed, max(0, age), None


class SampleCadence:
    """Select real frames at the requested cadence, retaining process boundaries."""
    def __init__(self, interval):
        self.interval = interval
        self.next_due = 0
        self.segment = None
        self.awaiting_boundary_cpu = False

    def select(self, row):
        elapsed = row['elapsedSeconds']
        # DVT often alternates 330 and 670 ms. Discarding the frame at
        # t=0.94 then marking t=1 missing before 1.61 loses real evidence.
        # Keep the raw short-cadence stream. The report independently checks
        # whole memory slots and centered CPU slots, without interpolation.
        if self.interval <= 1:
            self.next_due = (math.floor(elapsed / self.interval + .5) + 1) * self.interval
            return True
        due = elapsed >= self.next_due
        boundary = row['segmentId'] != self.segment
        cpu_status = row.get('cpu',{}).get('status')
        if boundary:
            self.segment = row['segmentId']
            self.awaiting_boundary_cpu = cpu_status == 'warmup'
        first_cpu = self.awaiting_boundary_cpu and cpu_status == 'ok'
        if first_cpu:
            self.awaiting_boundary_cpu = False
        if due:
            self.next_due = (math.floor(elapsed / self.interval) + 1) * self.interval
        if due or boundary or first_cpu:
            return True
        return False

    def missing(self, elapsed):
        missed = []
        while elapsed > self.next_due + self.interval * .5:
            missed.append(self.next_due)
            self.next_due += self.interval
        return missed


def source_interval(interval):
    # Keep the DVT timer aligned with the observed ~500 ms process updates.
    return interval / 2 if interval <= 1 else min(1, interval / 3)


def build_command(pmd, udid, process, interval, raw_path):
    return [pmd, 'developer', 'dvt', 'sysmon', 'process', 'monitor', 'process',
            '--userspace', '--udid', udid, '--filter', 'name=' + process,
            '--choose', 'last', '--keep-monitoring', '--interval', str(round(source_interval(interval) * 1000)),
            '--output', str(raw_path)]


def wait_for_cpu_tail(process, path, workload_ended_at, expected_pid, *, timeout,
                      require_memory=False, clock=time.monotonic, sleep=time.sleep):
    """Wait for a recorded CPU interval reaching the workload's end."""
    cutoff = dt.datetime.fromisoformat(workload_ended_at.replace('Z', '+00:00'))
    deadline = clock() + timeout
    try:
        stream = path.open('rb')
    except FileNotFoundError:
        return None
    with stream:
        while True:
            offset = stream.tell()
            line = stream.readline()
            if line.endswith(b'\n'):
                try:
                    row = json.loads(line)
                    if (row['status'] != 'ok' or row['cpu']['status'] != 'ok'
                            or (expected_pid is not None and row['pid'] != expected_pid)
                            or (require_memory and not any(byte_value(row['metrics'].get(key)) is not None
                                  for key in ('physicalFootprintBytes','residentBytes')))):
                        continue
                    timestamp = row['timestamp']
                    instant = dt.datetime.fromisoformat(timestamp.replace('Z', '+00:00'))
                    if instant.utcoffset() is not None and instant >= cutoff:
                        return timestamp
                except (AttributeError, KeyError, TypeError, ValueError):
                    pass
                continue
            stream.seek(offset)
            remaining = deadline - clock()
            if process.poll() is not None or remaining <= 0:
                return None
            sleep(min(.2, remaining))


def stop_child(child, timeout=4):
    if child is None or child.poll() is not None:
        return
    try:
        os.killpg(child.pid, signal.SIGINT)
        child.wait(timeout=timeout)
    except subprocess.TimeoutExpired:
        try:
            os.killpg(child.pid, signal.SIGTERM)
            child.wait(timeout=2)
        except subprocess.TimeoutExpired:
            os.killpg(child.pid, signal.SIGKILL)
            child.wait()
        except ProcessLookupError:
            pass
    except ProcessLookupError:
        pass


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--pmd', required=True)
    parser.add_argument('--udid', required=True)
    parser.add_argument('--process', required=True)
    parser.add_argument('--interval', type=float, default=5)
    parser.add_argument('--seconds', type=float, default=900)
    parser.add_argument('--out', type=Path, required=True)
    parser.add_argument('--ready-file', type=Path)
    args = parser.parse_args()
    if not math.isfinite(args.interval) or args.interval < .5:
        parser.error('--interval must be finite and >= 0.5 seconds')
    if not math.isfinite(args.seconds) or args.seconds <= 0:
        parser.error('--seconds must be finite and positive')
    lock_fds=inherited_device_fds(os.environ)
    if not lock_fds:parser.error('performance collector requires owned device lock')
    owner=json.loads(os.pread(lock_fds[0],4096,0))
    if owner.get('platform')!='ios' or owner.get('device')!=args.udid:parser.error('performance collector device lock mismatch')
    # Only the supervised collector retains the ownership descriptor.
    # Its detached sysmon subprocess may outlive a forced collector shutdown.
    sysmon_env = dict(os.environ)
    sysmon_env.pop('FASTBOT_DEVICE_LOCK_FD', None)
    args.out.mkdir(parents=True, exist_ok=True)
    raw_path = args.out/'raw-metrics.jsonl'
    raw_path.touch(exist_ok=False)
    stopped = threading.Event()
    for sig in (signal.SIGINT, signal.SIGTERM):
        signal.signal(sig, lambda *_: stopped.set())
    tracker = SegmentTracker()
    cadence = SampleCadence(args.interval)
    warmup_started_at = utc_now()
    start_wall = dt.datetime.fromisoformat(warmup_started_at)
    start = time.monotonic()
    capture_offset = None
    started_at = None
    last_event_elapsed = -1
    last_source = None
    last_valid = None
    last_saved_elapsed = -1
    last_recorded_elapsed = 0
    child = None
    clock_corrections = 0
    max_clock_correction = 0.0
    accepted = raw_valid = attempts = offset = 0
    terminal_failure = None
    with (args.out/'samples.jsonl').open('w') as sink, (args.out/'warmup.jsonl').open('w') as warmup, (args.out/'collector.log').open('w') as log:
        def elapsed_now():
            return max(0, time.monotonic() - start - (capture_offset or 0))

        def save(row):
            nonlocal accepted, last_saved_elapsed, last_recorded_elapsed
            sink.write(json.dumps(row, ensure_ascii=False, allow_nan=False) + '\n')
            sink.flush()
            last_recorded_elapsed = max(last_recorded_elapsed, row['elapsedSeconds'])
            accepted += row['status'] == 'ok'
            if row['status'] == 'ok':
                last_saved_elapsed = row['elapsedSeconds']

        def save_missing(elapsed):
            for due in cadence.missing(elapsed):
                stamp = (start_wall + dt.timedelta(seconds=capture_offset + due)).isoformat()
                save({'timestamp': stamp, 'elapsedSeconds': due, 'pid': None,
                      'segmentId': None, 'status': 'missing', 'metrics': {},
                      'reason': 'no_fresh_target_sample'})

        def consume():
            nonlocal offset, last_source, capture_offset, started_at, last_event_elapsed
            nonlocal last_valid, raw_valid, clock_corrections, max_clock_correction
            with raw_path.open() as raw:
                raw.seek(offset)
                while True:
                    before = raw.tell()
                    line = raw.readline()
                    if not line or not line.endswith('\n'):
                        offset = before
                        break
                    offset = raw.tell()
                    received = time.monotonic() - start
                    try:
                        frame = json.loads(line)
                        if not isinstance(frame, dict):
                            raise ValueError('expected a JSON object')
                        if frame.get('name') != args.process:
                            continue
                        source = (frame.get('timestamp'), frame.get('pid'), frame.get('startAbsTime'))
                        if source == last_source and frame.get('timestamp'):
                            continue
                        last_source = source
                        source_elapsed, age, error = source_timing(frame, start_wall, received, args.interval)
                        if error is None and source_elapsed <= last_event_elapsed:
                            error = 'nonprogressing_source_sample'
                        if error is None:
                            last_event_elapsed = source_elapsed
                            row = normalize_frame(frame, source_elapsed, tracker)
                            if age < 0:
                                row['clockCorrectionSeconds'] = -age
                                row['timingAdjustment'] = 'bounded_clock_lead_clamped_to_receipt'
                                clock_corrections += 1
                                max_clock_correction = max(max_clock_correction, -age)
                        else:
                            row = {'timestamp': frame.get('timestamp') or utc_now(),
                                   'elapsedSeconds': source_elapsed, 'pid': frame.get('pid'),
                                   'segmentId': None, 'status': 'error', 'metrics': {}, 'reason': error}
                    except (ValueError, TypeError) as exc:
                        row = {'timestamp': utc_now(), 'elapsedSeconds': received, 'pid': None,
                               'segmentId': None, 'status': 'error', 'metrics': {},
                               'reason': 'malformed_sample: ' + str(exc)}
                    if capture_offset is None:
                        if row['status'] != 'ok':
                            warmup.write(json.dumps(row, ensure_ascii=False) + '\n'); warmup.flush()
                            continue
                        capture_offset = row['elapsedSeconds']
                        started_at = row['timestamp']
                    row['elapsedSeconds'] = max(0, row['elapsedSeconds'] - capture_offset)
                    row['receivedElapsedSeconds'] = max(0, received - capture_offset)
                    if row['status'] == 'ok':
                        raw_valid += 1
                        save_missing(row['elapsedSeconds'])
                        last_valid = row
                        if cadence.select(row):
                            save(row)
                        if args.ready_file and not args.ready_file.exists():
                            temp = args.ready_file.with_suffix('.tmp')
                            temp.write_text(json.dumps({'startedAt': started_at,
                                'warmupSeconds': capture_offset, 'pid': row['pid']}))
                            temp.replace(args.ready_file)
                    else:
                        save(row)

        try:
            child = subprocess.Popen(build_command(args.pmd, args.udid, args.process,
                                                    args.interval, raw_path),
                                     stdout=log, stderr=subprocess.STDOUT, start_new_session=True, env=sysmon_env)
            while not stopped.is_set() and time.monotonic() - start < args.seconds:
                consume()
                if capture_offset is not None:
                    # A source frame may be waiting for the next file poll.
                    save_missing(elapsed_now() - max(1.0,args.interval))
                if child.poll() is not None:
                    if capture_offset is not None:
                        save({'timestamp': utc_now(), 'elapsedSeconds': elapsed_now(),
                              'pid': None, 'segmentId': None, 'status': 'error', 'metrics': {},
                              'reason': 'collector_exited_' + str(child.returncode)})
                    attempts += 1
                    if attempts >= 3:
                        terminal_failure = 'collector_failed_after_retries'
                        break
                    if stopped.wait(min(2 * attempts, 6)):
                        break
                    raw_path = args.out / ('raw-metrics-retry-' + str(attempts) + '.jsonl')
                    raw_path.touch(exist_ok=False)
                    offset = 0
                    child = subprocess.Popen(build_command(args.pmd, args.udid, args.process,
                                                            args.interval, raw_path),
                                             stdout=log, stderr=subprocess.STDOUT, start_new_session=True, env=sysmon_env)
                stopped.wait(min(.2, args.interval / 4))
        except (OSError, ValueError) as exc:
            terminal_failure = str(exc)
        finally:
            # Stop and drain the writer before closing the sampling window. Tail
            # points are actual source frames, never copies used to fill a gap.
            capture_stop_absolute = time.monotonic() - start
            shutdown_started = time.monotonic()
            stop_child(child)
            consume()
            capture_stop = max(0, capture_stop_absolute - (capture_offset or 0))
            if capture_offset is not None:
                save_missing(capture_stop)
                if last_valid and last_valid['elapsedSeconds'] > last_saved_elapsed:
                    save(last_valid)
            else:
                terminal_failure = terminal_failure or 'target_sample_not_ready'
                save({'timestamp': utc_now(), 'elapsedSeconds': 0, 'pid': None,
                      'segmentId': None, 'status': 'missing', 'metrics': {},
                      'reason': terminal_failure})
            capture_duration = max(capture_stop, last_recorded_elapsed) if capture_offset is not None else 0
            capture_end = (start_wall + dt.timedelta(seconds=(capture_offset or 0) + capture_duration)).isoformat()
            metadata = {'platform': 'ios', 'metric': 'physicalFootprintBytes', 'unit': 'bytes',
                        'process': args.process, 'device': args.udid,
                        'warmupStartedAt': warmup_started_at, 'warmupSeconds': capture_offset,
                        'startedAt': started_at, 'endedAt': capture_end if capture_offset is not None else utc_now(), 'durationSeconds': capture_duration,
                        'shutdownSeconds': time.monotonic() - shutdown_started,
                        'intervalSeconds': args.interval, 'sourceIntervalSeconds': source_interval(args.interval),
                        'validSamples': accepted, 'rawValidSamples': raw_valid,
                        'clockCorrections': clock_corrections, 'maxClockCorrectionSeconds': max_clock_correction,
                        'clockLeadToleranceSeconds': .050,
                        'collectorRetries': attempts, 'failure': terminal_failure,
                        'stopReason': 'stopped' if stopped.is_set() else 'failed' if terminal_failure else 'budget_elapsed'}
            summary_path = args.out/'collector-summary.json'
            pending_summary = summary_path.with_suffix('.json.tmp')
            pending_summary.write_text(json.dumps(metadata, indent=2))
            pending_summary.replace(summary_path)
    return 0 if accepted and terminal_failure is None else 1


if __name__ == '__main__':
    raise SystemExit(main())
