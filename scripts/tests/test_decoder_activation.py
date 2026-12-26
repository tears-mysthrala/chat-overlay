"""An archive or a green candidate is not a new operator approval."""
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

SCRIPTS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(SCRIPTS))
from media_sandbox import ARCHIVE_ID


class DecoderActivationTest(unittest.TestCase):
    def test_unapproved_images_fail_before_creating_storage_or_listening(self):
        for image, reason in [
            (ARCHIVE_ID, "Decoder evidence expired"),
            ("sha256:" + "f" * 64, "Decoder release has no approval"),
            ("latest", "immutable_decoder_required"),
        ]:
            with self.subTest(image=image), tempfile.TemporaryDirectory() as directory:
                root = Path(directory) / "unused"
                for script in ("local_media_coordinator.py", "media_coordinator.py"):
                    with self.subTest(script=script):
                        result = subprocess.run(
                            [sys.executable, "-O", str(SCRIPTS / script)],
                            env={**os.environ, "MEDIA_VALIDATOR_IMAGE": image, "MEDIA_LOCAL_ROOT": str(root),
                                 "MEDIA_COORDINATOR_JOURNAL": str(root / "journal.sqlite")},
                            capture_output=True, text=True, timeout=10,
                        )
                        self.assertNotEqual(result.returncode, 0)
                        self.assertIn("ValueError: " + reason, result.stderr)
                        self.assertFalse(root.exists())
