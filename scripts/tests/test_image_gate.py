"""Scanner regressions use synthetic findings and never fetch a database."""
from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from image_gate import findings
from decoder_vex import verify_archive


def report():
    return {"matches": [], "descriptor": {
        "db": {"status": {"valid": True}},
        "configuration": {"vex-documents": [], "only-fixed": False, "ignore-wontfix": ""},
    }}


class ImageGateTest(unittest.TestCase):
    def test_only_empty_scan_passes(self):
        self.assertEqual(findings(report()), [])
        for severity in ("Negligible", "Unknown", "Critical"):
            scan = report()
            scan["matches"].append({"vulnerability": {"severity": severity}})
            self.assertTrue(findings(scan))

    def test_invalid_missing_or_suppressed_evidence_is_an_error(self):
        for changes in ({"matches": None}, {"ignoredMatches": [{}]}, {"descriptor": {}}):
            with self.assertRaises((ValueError, KeyError)):
                findings({**report(), **changes})
        scan = report()
        scan["descriptor"]["db"]["status"]["valid"] = False
        with self.assertRaises(ValueError):
            findings(scan)

    def test_external_filters_and_vex_are_rejected(self):
        for key in ("vex-documents", "only-fixed", "ignore-wontfix"):
            scan = report()
            scan["descriptor"]["configuration"][key] = True
            with self.assertRaises(ValueError):
                findings(scan)

    def test_other_images_cannot_use_archive_mode(self):
        with self.assertRaisesRegex(ValueError, "Only the archived decoder"):
            verify_archive(Path(__file__).resolve().parents[2], {"Id": "sha256:" + "0" * 64})
