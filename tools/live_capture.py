"""Copy bounded, already-captured Runner evidence for the live report."""
import json
from pathlib import Path
import re
import subprocess
from tempfile import TemporaryDirectory

from standard_report import epoch

RUNNER = 'com.fastbot.local.runner.xctrunner'
MAX_CAPTURES = 16
MAX_PNG_BYTES = 2 * 1024 * 1024
MAX_JSON_BYTES = 512 * 1024
MAX_PAIRS_PER_POLL = 2
EVIDENCE = re.compile(r'^(observed-[A-Za-z0-9_-]+)\.(json|png)$')


def device_command(command, device, *args):
    return subprocess.run(
        ['xcrun', 'devicectl', '--timeout', '5', 'device', *command, '--device', device,
         '--domain-type', 'appDataContainer', '--domain-identifier', RUNNER, *args],
        check=True, capture_output=True, timeout=8,
    ).stdout


def list_files(device, directory):
    payload = json.loads(device_command(('info', 'files'), device,
                         '--subdirectory', directory, '--no-recurse',
                         '--search', 'observed-', '--json-output', '-'))
    rows = payload.get('result', {}).get('files', [])
    result = {}
    for row in rows:
        name = row.get('name') or row.get('relativePath') or row.get('path')
        size = row.get('size', row.get('fileSize', row.get('sizeInBytes')))
        if isinstance(name, str) and type(size) is int:
            result[Path(name).name] = size
    return result


def copy_file(device, source, target):
    device_command(('copy', 'from'), device, '--source', source, '--destination', str(target))


def sync_captures(root, device):
    local = root / 'exploration/live'
    existing = set(p.stem for p in local.glob('observed-*.png'))
    budget = min(MAX_PAIRS_PER_POLL, MAX_CAPTURES - len(existing))
    if budget <= 0:
        return 0
    remote = 'Documents/fastbot-evidence/' + root.name
    files = list_files(device, remote)
    pending = []
    for name, size in files.items():
        match = EVIDENCE.fullmatch(name)
        if match and match[2] == 'png' and match[1] not in existing and 0 < size <= MAX_PNG_BYTES:
            stem = match[1]
            if 0 < files.get(stem + '.json', 0) <= MAX_JSON_BYTES:
                pending.append(stem)
    if not pending:
        return 0
    local.mkdir(parents=True, exist_ok=True)
    published = 0
    for stem in sorted(pending)[:budget]:
        with TemporaryDirectory(dir=local) as directory:
            metadata = Path(directory) / (stem + '.json')
            image = metadata.with_suffix('.png')
            copy_file(device, remote + '/' + metadata.name, metadata)
            if metadata.stat().st_size > MAX_JSON_BYTES:
                continue
            info = json.loads(metadata.read_bytes())
            if not isinstance(info, dict) or epoch(info.get('timestamp')) is None:
                continue
            copy_file(device, remote + '/' + image.name, image)
            if image.stat().st_size > MAX_PNG_BYTES:
                continue
            with image.open('rb') as stream:
                if stream.read(8) != b'\x89PNG\r\n\x1a\n':
                    continue
            metadata.replace(local / metadata.name)
            image.replace(local / image.name)
            published += 1
    return published
