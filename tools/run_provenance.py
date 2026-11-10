"""Pin repeatable run inputs and verify XCTest media retention before load starts."""
import hashlib
import json
import plistlib
from pathlib import Path


def pin_inputs(root, results, settings):
    sources = {}
    for directory in ('Fastbot-iOS/SourceEngine', 'tools'):
        for path in sorted((root / directory).rglob('*')):
            if path.is_file() and path.suffix in ('.m', '.mm', '.h', '.cpp', '.py', '.sh'):
                sources[str(path.relative_to(root))] = hashlib.sha256(path.read_bytes()).hexdigest()
    scheme = Path('Fastbot-iOS/Fastbot-iOS.xcodeproj/xcshareddata/xcschemes/FastbotRunner.xcscheme')
    sources[str(scheme)] = hashlib.sha256((root / scheme).read_bytes()).hexdigest()
    payload = json.dumps(settings, ensure_ascii=False, sort_keys=True, indent=2) + '\n'
    (results / 'resolved-config.json').write_text(payload)
    (results / 'input-manifest.json').write_text(json.dumps(dict(
        schema_version=1, config_sha256=hashlib.sha256(payload.encode()).hexdigest(),
        source_sha256=sources), ensure_ascii=False, indent=2) + '\n')


def verify_media_policy(products, results):
    files = list(products.glob('*.xctestrun'))
    if len(files) != 1:
        raise ValueError('Cannot uniquely verify XCTest media policy')
    data = plistlib.loads(files[0].read_bytes())
    targets = []
    def walk(value):
        if isinstance(value, dict):
            if value.get('BlueprintName') == 'FastbotRunner' and 'TestBundlePath' in value:
                targets.append(value)
            for child in value.values():
                walk(child)
        elif isinstance(value, list):
            for child in value:
                walk(child)
    walk(data)
    if len(targets) != 1 or targets[0].get('SystemAttachmentLifetime') != 'keepNever':
        raise ValueError('Automatic XCTest media is not disabled; endurance storage gate failed')
    if targets[0].get('UserAttachmentLifetime') != 'keepAlways':
        raise ValueError('Explicit bounded evidence attachments must be retained')
    evidence = dict(systemAttachmentLifetime='keepNever', userAttachmentLifetime='keepAlways',
                    xctestrun_sha256=hashlib.sha256(files[0].read_bytes()).hexdigest())
    (results / 'media-policy.json').write_text(json.dumps(evidence, indent=2) + '\n')
    return evidence
