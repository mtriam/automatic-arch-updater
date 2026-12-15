#!/usr/bin/env python3
import fcntl
import runpy
import tempfile
import unittest
from datetime import datetime
from pathlib import Path


TRAY = runpy.run_path(str(Path(__file__).resolve().parents[1] / "src" / "aau-tray"))


class TrayStateTests(unittest.TestCase):
    def test_tray_actions_have_independent_hidden_desktop_entries(self):
        labels = dict((desktop, label) for label, desktop in TRAY["TRAY_ACTIONS"])
        self.assertEqual(
            labels,
            {
                "aau-tray-logs.desktop": "Logs",
                "aau-tray-notifications.desktop": "Notifications",
                "aau-tray-config.desktop": "Config",
                "aau-update.desktop": "Update now",
            },
        )
        data = Path(__file__).resolve().parents[1] / "data"
        for desktop in labels:
            contents = (data / desktop).read_text(encoding="utf-8")
            self.assertIn("NoDisplay=true", contents)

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

    def test_lock_held_sees_a_flock_of_another_open_file(self):
        if not Path("/proc/locks").exists():
            self.skipTest("no /proc/locks")
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "aau.lock"
            path.write_text("")
            self.assertFalse(TRAY["lock_held"](path))
            with open(path) as handle:
                fcntl.flock(handle, fcntl.LOCK_EX)
                self.assertTrue(TRAY["lock_held"](path))
            self.assertFalse(TRAY["lock_held"](path))
            self.assertFalse(TRAY["lock_held"](Path(directory) / "missing"))

    def test_manual_run_lock_counts_as_running_update(self):
        def reader(_unit):
            return {"LoadState": "loaded", "UnitFileState": "enabled", "ActiveState": "inactive"}, None

        with tempfile.TemporaryDirectory() as directory:
            last_run = Path(directory) / "last-run"
            snapshot, _ = TRAY["read_snapshot"](reader, last_run, lambda: True)
            self.assertTrue(snapshot.update_active)
            self.assertEqual(TRAY["icon_for"](snapshot), "aau-tray-running")
            snapshot, _ = TRAY["read_snapshot"](reader, last_run, lambda: False)
            self.assertFalse(snapshot.update_active)

    def test_service_and_update_labels_are_compact(self):
        snapshot = TRAY["Snapshot"]
        service_text = TRAY["service_text"]
        update_text = TRAY["update_text"]
        self.assertEqual(service_text(snapshot(True, True, False, None)), "Service: on")
        self.assertEqual(service_text(snapshot(False, False, False, None)), "Service: off")
        self.assertEqual(service_text(snapshot(True, False, False, None)), "Service: on · stopped")
        self.assertEqual(service_text(snapshot(None, None, None, None)), "Service: unknown")
        self.assertEqual(update_text(snapshot(True, True, True, None)), "Update: running")
        self.assertEqual(update_text(snapshot(True, True, False, None)), "Update: idle")
        self.assertEqual(update_text(snapshot(None, None, None, None)), "Update: unknown")

    def test_last_run_labels_are_compact_and_cover_all_results(self):
        format_last_run = TRAY["format_last_run"]
        epoch = 1761234567
        when = datetime.fromtimestamp(epoch).astimezone().strftime("%d %b %H:%M")
        self.assertEqual(format_last_run(None), "Last: none")
        self.assertEqual(format_last_run((None, None)), "Last: unavailable")
        self.assertEqual(format_last_run((0, epoch)), "Last: OK · " + when)
        self.assertEqual(format_last_run((1, epoch)), "Last: failed · " + when)
        self.assertEqual(format_last_run((2, epoch)), "Last: warnings · " + when)
        self.assertEqual(format_last_run((3, epoch)), "Last: needs you · " + when)
        self.assertEqual(format_last_run((75, epoch)), "Last: exit 75 · " + when)


if __name__ == "__main__":
    unittest.main()
