#!/usr/bin/env python3
import runpy
import tempfile
import unittest
from pathlib import Path


TRAY = runpy.run_path(str(Path(__file__).resolve().parents[1] / "src" / "aau-tray"))


class TrayStateTests(unittest.TestCase):
    def test_last_run_requires_three_numeric_fields(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "last-run"
            path.write_text("1761234567890 3 1761234567\n", encoding="ascii")
            self.assertEqual(TRAY["read_last_run"](path), (3, 1761234567))
            path.write_text("bad 3 1761234567\n", encoding="ascii")
            self.assertEqual(TRAY["read_last_run"](path), (None, None))
            path.unlink()
            self.assertIsNone(TRAY["read_last_run"](path))

    def test_icon_prioritizes_intervention_and_active_update(self):
        snapshot = TRAY["Snapshot"]
        icon = TRAY["icon_for"]
        self.assertEqual(
            icon(snapshot(True, True, True, (3, 1761234567))),
            "aau-tray-attention",
        )
        self.assertEqual(
            icon(snapshot(True, True, True, (0, 1761234567))),
            "aau-tray-running",
        )
        self.assertEqual(
            icon(snapshot(False, False, False, (1, 1761234567))),
            "aau-tray-failed",
        )
        self.assertEqual(
            icon(snapshot(True, False, False, (0, 1761234567))),
            "aau-tray-failed",
        )
        self.assertEqual(
            icon(snapshot(True, True, False, (0, 1761234567))),
            "aau-tray-enabled",
        )

    def test_unit_properties_distinguish_missing_and_enabled(self):
        enabled = {"LoadState": "loaded", "UnitFileState": "enabled", "ActiveState": "active"}
        missing = {"LoadState": "not-found", "UnitFileState": "", "ActiveState": ""}
        self.assertTrue(TRAY["unit_enabled"](enabled))
        self.assertTrue(TRAY["unit_active"](enabled))
        self.assertFalse(TRAY["unit_enabled"](missing))
        self.assertFalse(TRAY["unit_active"](missing))


if __name__ == "__main__":
    unittest.main()
