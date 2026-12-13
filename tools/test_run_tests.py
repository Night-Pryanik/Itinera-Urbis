#!/usr/bin/env python3
"""Regression tests for tools/run_tests.py.

Run directly:

    python3 tools/test_run_tests.py

or via unittest discovery:

    python3 -m unittest discover -s tools -p "test_*.py"
"""

from __future__ import annotations

import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import run_tests


class TimeoutDecodingTests(unittest.TestCase):
    def _make_case(self) -> run_tests.TestCase:
        return run_tests.TestCase(
            name="test_timeout_bytes",
            script="res://tests/none.gd",
            timeout=30.0,
        )

    def test_timeout_output_is_decoded_before_write_log(self) -> None:
        """A TimeoutExpired carrying bytes must not break run_one or write_log.

        The normal-completion path decodes captured output; the timeout path used
        to return it raw. If the child leaves bytes behind, write_log then
        concatenates them with str and raises TypeError, aborting the whole
        run's reporting. This test pins the decode in the timeout path.
        """
        exc = subprocess.TimeoutExpired(
            cmd=["godot"],
            timeout=30.0,
            output=b"partial stdout \xff",
            stderr=b"partial stderr \xff",
        )

        original_run = run_tests.subprocess.run
        run_tests.subprocess.run = lambda *args, **kwargs: (_ for _ in ()).throw(exc)
        try:
            with tempfile.TemporaryDirectory() as tmp:
                case = run_tests.run_one(
                    self._make_case(),
                    godot="godot",
                    appdata_root=Path(tmp),
                )
        finally:
            run_tests.subprocess.run = original_run

        self.assertIsInstance(case.stdout, str)
        self.assertIsInstance(case.stderr, str)
        self.assertFalse(case.passed)
        self.assertIn("timeout", case.reason)

        # The log writer must accept the decoded output without raising.
        with tempfile.TemporaryDirectory() as tmp:
            log_path = Path(tmp) / "case.log"
            run_tests.write_log(case, log_path)
            self.assertTrue(log_path.exists())


if __name__ == "__main__":
    unittest.main()
