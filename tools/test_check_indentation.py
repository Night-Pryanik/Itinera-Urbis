#!/usr/bin/env python3
"""Regression tests for tools/check_indentation.py.

Run directly:

    python3 tools/test_check_indentation.py

or via unittest discovery:

    python3 -m unittest discover -s tools -p "test_*.py"
"""

from __future__ import annotations

import os
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import check_indentation


class DiffTargetTests(unittest.TestCase):
    def tearDown(self) -> None:
        os.environ.pop("GITHUB_ACTIONS", None)
        os.environ.pop("GITHUB_BASE_REF", None)

    def test_local_default_compares_against_head(self) -> None:
        self.assertEqual(check_indentation.diff_target(False), ["HEAD"])

    def test_staged_compares_against_index(self) -> None:
        self.assertEqual(check_indentation.diff_target(True), ["--cached"])

    def test_ci_fetches_base_and_diffs_against_it(self) -> None:
        os.environ["GITHUB_ACTIONS"] = "true"
        os.environ["GITHUB_BASE_REF"] = "master"
        fetched: list[tuple[str, ...]] = []
        original_git = check_indentation.git

        def fake_git(*args: str) -> str:
            fetched.append(args)
            return ""

        check_indentation.git = fake_git
        try:
            target = check_indentation.diff_target(False)
        finally:
            check_indentation.git = original_git

        self.assertIn(("fetch", "--depth=1", "origin", "master"), fetched)
        self.assertEqual(target, ["origin/master", "HEAD"])


class GitErrorTests(unittest.TestCase):
    def test_git_failure_is_fatal(self) -> None:
        class Result:
            returncode = 128
            stdout = ""
            stderr = "fatal: not a git repository"

        original_run = check_indentation.subprocess.run
        check_indentation.subprocess.run = lambda *args, **kwargs: Result()
        try:
            with self.assertRaises(SystemExit) as ctx:
                check_indentation.git("status")
        finally:
            check_indentation.subprocess.run = original_run
        self.assertEqual(ctx.exception.code, 2)


if __name__ == "__main__":
    unittest.main()
