"""Bounded command output, timeout cleanup and decoder exit races."""
from concurrent.futures import ThreadPoolExecutor
import subprocess
import sys
import time
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from media_sandbox import _run_bounded, normalize_isolated


class BoundedCommandTests(unittest.TestCase):
    def run_child(self, code, timeout=5):
        with ThreadPoolExecutor(2) as readers:
            return _run_bounded([sys.executable, "-I", "-c", code], maximum=131072,
                                deadline=time.monotonic() + timeout, readers=readers)

    def test_exact_limits_on_both_pipes_and_nonzero_exit(self):
        result = self.run_child(
            "import sys; sys.stderr.buffer.write(b'e' * 65536); sys.stderr.flush(); "
            "sys.stdout.buffer.write(b'a' * 131072); sys.exit(7)")
        self.assertEqual(result.returncode, 7)
        self.assertEqual(result.stderr, b"e" * 65536)
        self.assertEqual(result.stdout, b"a" * 131072)

    def test_each_overrun_is_rejected_before_eof(self):
        for stream, size in (("stdout", 131073), ("stderr", 65537)):
            with self.subTest(stream=stream):
                start = time.monotonic()
                with self.assertRaisesRegex(ValueError, "sandbox_command_failed"):
                    self.run_child(
                        f"import sys,time; s=sys.{stream}.buffer; s.write(b'x' * {size}); "
                        "s.flush(); time.sleep(30)")
                # Include pipe closure and worker shutdown. Waiting for the
                # child's natural exit must fail even if the exception matches.
                self.assertLess(time.monotonic() - start, 15)

    def test_blocked_pipe_respects_the_shared_deadline(self):
        start = time.monotonic()
        with self.assertRaisesRegex(TimeoutError, "validator_timeout"):
            self.run_child("import time; time.sleep(30)", timeout=0.25)
        self.assertLess(time.monotonic() - start, 15)


class DecoderExitTests(unittest.TestCase):
    def exercise(self, final_log, expected):
        replies = iter([b"container", b"", b"false\n", final_log, b""])
        commands = []

        def command(args, **kwargs):
            commands.append(args[1])
            return subprocess.CompletedProcess(args, 0, next(replies), b"")

        with patch("media_sandbox._run_bounded", side_effect=command), \
                patch("media_sandbox.subprocess.run", side_effect=command):
            with self.assertRaisesRegex(ValueError, expected):
                normalize_isolated(b"synthetic", "image", "sha256:" + "a" * 64)
        self.assertEqual(commands, ["run", "logs", "inspect", "logs", "rm"])

    def test_rejection_published_between_logs_and_exit_check(self):
        self.exercise(b'{"ok":false,"error":"animated_or_invalid_image"}',
                      "decoder_rejected: animated_or_invalid_image")

    def test_exit_without_report_remains_failure(self):
        self.exercise(b"", "validator_exited")

    def test_malformed_final_report_remains_failure(self):
        self.exercise(b"malformed", "Expecting value")
