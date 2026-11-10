import plistlib
import tempfile
import unittest
from pathlib import Path
from run_provenance import verify_media_policy


class MediaPolicyTests(unittest.TestCase):
    def test_generated_target_must_disable_system_media_and_keep_explicit_evidence(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            target = dict(BlueprintName='FastbotRunner', TestBundlePath='runner.xctest',
                          SystemAttachmentLifetime='deleteOnSuccess', UserAttachmentLifetime='keepAlways')
            p = root/'run.xctestrun'
            p.write_bytes(plistlib.dumps(dict(FastbotRunner=target)))
            with self.assertRaises(ValueError): verify_media_policy(root, root)
            target['SystemAttachmentLifetime'] = 'keepNever'
            p.write_bytes(plistlib.dumps(dict(FastbotRunner=target)))
            self.assertEqual(verify_media_policy(root, root)['systemAttachmentLifetime'], 'keepNever')
            target['UserAttachmentLifetime'] = 'keepNever'
            p.write_bytes(plistlib.dumps(dict(FastbotRunner=target)))
            with self.assertRaises(ValueError): verify_media_policy(root, root)
