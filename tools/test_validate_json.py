#!/usr/bin/env python3
"""Regression tests for tools/validate_json.py.

Run directly:

    python3 tools/test_validate_json.py

or via unittest discovery:

    python3 -m unittest discover -s tools -p "test_*.py"
"""

from __future__ import annotations

import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import validate_json


class ValidateJsonTests(unittest.TestCase):
    def test_missing_root_fails(self) -> None:
        missing = Path(tempfile.mkdtemp()) / "does-not-exist"
        self.assertNotEqual(validate_json.main(str(missing)), 0)

    def test_no_json_files_fails(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            (Path(tmp) / "readme.txt").write_text("not json", encoding="utf-8")
            self.assertNotEqual(validate_json.main(tmp), 0)

    def test_valid_json_passes(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            (Path(tmp) / "good.json").write_text('{"a": 1}', encoding="utf-8")
            self.assertEqual(validate_json.main(tmp), 0)


if __name__ == "__main__":
    unittest.main()
