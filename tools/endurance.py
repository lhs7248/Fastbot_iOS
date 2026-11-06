"""Keep system sampling alive after exploration, without issuing device actions."""
import json
import math
import time


def wait_for_collection(process, results, deadline, expected_pid, *,
                        clock=time.monotonic, sleep=time.sleep, max_gap=30):
    started = clock()
    last_sample = started
    last_elapsed = -1
    segment = None
    pending = b''
    status = {'phase': 'observation_only', 'status': 'running',
              'expectedPid': expected_pid, 'observationSeconds': 0,
              'explorationPassClaimed': False}
    path = results/'collection-status.json'

    def save(reason):
        status.update(status=reason, observationSeconds=max(0, clock()-started))
        temporary = path.with_suffix('.tmp')
        temporary.write_text(json.dumps(status, indent=2))
        temporary.replace(path)
        return dict(status)

    # The collector writes append-only JSONL; keep a cursor rather than reloading
    # hours of samples on every heartbeat. Incomplete last lines wait for append.
    with (results/'performance/samples.jsonl').open('rb') as stream:
        while True:
            data = stream.read(65536)
            pending += data
            lines = pending.split(b'\n')
            pending = lines.pop()
            if len(pending)>1048576:
                return save('invalid_sample_stream')
            for line in lines:
                try:
                    row = json.loads(line)
                    if not isinstance(row, dict):continue
                    if row.get('status') != 'ok':continue
                    if row.get('pid') != expected_pid:
                        return save('process_identity_changed')
                    row_segment = row.get('segmentId')
                    if type(row_segment) is not int or row_segment < 1:continue
                    if segment is not None and segment != row_segment:
                        return save('process_identity_changed')
                    segment = row_segment
                    elapsed = row.get('elapsedSeconds')
                    if type(elapsed) not in (int,float) or not math.isfinite(elapsed):continue
                    if elapsed > last_elapsed:
                        last_elapsed = elapsed
                        last_sample = clock()
                except (ValueError, TypeError):
                    continue
            if data:continue  # Drain the current buffer before testing completion.
            if clock()-last_sample >= max_gap:return save('sample_gap')
            if clock() >= deadline:return save('duration_reached' if last_elapsed >= 0 else 'insufficient_samples')
            if process.poll() is not None:return save('collector_exited')
            save('running')
            sleep(min(1, deadline-clock()))
