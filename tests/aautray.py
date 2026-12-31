#!/usr/bin/env python3
import fcntl
import os
import runpy
import tempfile
import types
import unittest
from datetime import datetime
from pathlib import Path


for _name in ("AAU_LANG", "LANGUAGE"):
    os.environ.pop(_name, None)
os.environ["LC_ALL"] = "C"
TRAY = runpy.run_path(str(Path(__file__).resolve().parents[1] / "src" / "aau-tray"))


class TrayStateTests(unittest.TestCase):
    def test_tray_actions_have_independent_hidden_desktop_entries(self):
        labels = dict((desktop, label) for label, desktop in TRAY["TRAY_ACTIONS"])
        self.assertEqual(
            labels,
            {
                "aau-tray-status.desktop": "Status",
                "aau-tray-config.desktop": "Config",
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
            path.write_text("1761234567890 4 1761234567 low battery (10%, limit 30%)\n", encoding="ascii")
            result = TRAY["read_last_run"](path)
            self.assertEqual(result, (4, 1761234567, "low battery (10%, limit 30%)"))
            self.assertIn("postponed · low battery (10%, limit 30%)", TRAY["format_last_run"](result))
            path.write_text("bad 3 1761234567\n", encoding="ascii")
            self.assertEqual(TRAY["read_last_run"](path), (None, None))
            path.unlink()
            self.assertIsNone(TRAY["read_last_run"](path))

    def test_last_update_uses_completed_package_changing_transaction(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "pacman.log"
            path.write_text(
                "\n".join(
                    [
                        "[2026-01-01T10:00:00+0100] [PACMAN] Running 'pacman -Syu'",
                        "[2026-01-01T10:00:01+0100] [ALPM] transaction started",
                        "[2026-01-01T10:00:02+0100] [ALPM] synchronizing package lists",
                        "[2026-01-01T10:00:03+0100] [ALPM] transaction completed",
                        "[2026-01-02T10:00:00+0100] [PACMAN] Running 'pacman -Syu'",
                        "[2026-01-02T10:00:01+0100] [ALPM] transaction started",
                        "[2026-01-02T10:00:02+0100] [ALPM] upgraded foo (1.0-1 -> 1.1-1)",
                        "[2026-01-02T10:00:03+0100] [ALPM] transaction interrupted",
                        "[2026-01-03T10:00:00+0100] [PACMAN] Running 'pacman -Syu'",
                        "[2026-01-03T10:00:01+0100] [ALPM] transaction started",
                        "[2026-01-03T10:00:02+0100] [ALPM] installed bar (1.0-1)",
                        "[2026-01-03T10:00:02+0100] [ALPM] upgraded foo (1.0-1 -> 2.0-1)",
                        "[2026-01-03T10:00:02+0100] [ALPM] downgraded baz (2.0-1 -> 1.0-1)",
                        "[2026-01-03T10:00:02+0100] [ALPM] reinstalled core (1.0-1)",
                        "[2026-01-03T10:00:02+0100] [ALPM] removed old (1.0-1)",
                        "[2026-01-03T10:00:03+0100] [ALPM] transaction completed",
                        "[2026-01-04T10:00:00+0100] [PACMAN] Running '/usr/bin/pacman --noprogressbar -S --asdeps libayatana-appindicator'",
                        "[2026-01-04T10:00:01+0100] [ALPM] transaction started",
                        "[2026-01-04T10:00:02+0100] [ALPM] installed libayatana-appindicator (1.0-1)",
                        "[2026-01-04T10:00:03+0100] [ALPM] transaction completed",
                        "[2026-01-05T10:00:00+0100] [PACMAN] Running 'pacman -U --noconfirm /tmp/aau-local.test/aau.pkg.tar.zst'",
                        "[2026-01-05T10:00:01+0100] [ALPM] transaction started",
                        "[2026-01-05T10:00:02+0100] [ALPM] upgraded aau (1.0-1 -> 1.1-1)",
                        "[2026-01-05T10:00:03+0100] [ALPM] transaction completed",
                        "[2026-01-06T10:00:00+0100] [PACMAN] Running 'pacman -U -- /var/lib/aau/pkgs/mangowm-git.pkg.tar.zst'",
                        "[2026-01-06T10:00:01+0100] [ALPM] transaction started",
                        "[2026-01-06T10:00:02+0100] [ALPM] upgraded mangowm-git (1.0-1 -> 2.0-1)",
                        "[2026-01-06T10:00:03+0100] [ALPM] transaction completed",
                    ]
                )
                + "\n",
                encoding="utf-8",
            )
            expected = int(datetime.fromisoformat("2026-01-06T10:00:03+0100").timestamp())
            self.assertEqual(
                TRAY["read_last_update"](path),
                (expected, (("upgraded", "mangowm-git"),)),
            )

            path.write_text(
                "[2026-01-04T10:00:01+0100] [ALPM] transaction started\n"
                "[2026-01-04T10:00:02+0100] [ALPM] transaction completed\n",
                encoding="utf-8",
            )
            self.assertIsNone(TRAY["read_last_update"](path))

    def test_format_last_update(self):
        epoch = 1761234567
        when = datetime.fromtimestamp(epoch).astimezone().strftime("%d %b %Y %H:%M")
        self.assertEqual(
            TRAY["format_last_update"](None),
            "Unavailable\nNo completed package-changing transaction found",
        )
        self.assertEqual(
            TRAY["format_last_update"](
                (epoch, (("installed", "newpkg"), ("upgraded", "corepkg"), ("removed", "oldpkg")))
            ),
            "{}\nInstalled: newpkg\nUpgraded: corepkg\nRemoved: oldpkg".format(when),
        )

    def test_update_command_filters_local_install_and_dependency_transactions(self):
        is_update_command = TRAY["is_update_command"]
        self.assertTrue(is_update_command("[PACMAN] Running 'pacman -Syu'"))
        self.assertTrue(
            is_update_command(
                "[PACMAN] Running 'pacman -U -- /var/lib/aau/pkgs/mangowm-git.pkg.tar.zst'"
            )
        )
        self.assertFalse(
            is_update_command(
                "[PACMAN] Running '/usr/bin/pacman --noprogressbar -S --asdeps libayatana-appindicator'"
            )
        )
        self.assertFalse(
            is_update_command(
                "[PACMAN] Running 'pacman -U --noconfirm /tmp/aau-local.test/aau.pkg.tar.zst'"
            )
        )

    def test_icon_prioritizes_intervention_and_active_update(self):
        snapshot = TRAY["Snapshot"]
        icon = TRAY["icon_for"]
        self.assertEqual(
            icon(snapshot(True, True, True, (3, 1761234567), unread=1, unread_level="stop")),
            "aau-tray-failed",
        )
        self.assertEqual(
            icon(snapshot(True, True, True, (0, 1761234567))),
            "aau-tray-running",
        )
        self.assertEqual(
            icon(snapshot(False, False, False, (1, 1761234567), unread=1, unread_level="stop")),
            "aau-tray-failed",
        )
        self.assertEqual(
            icon(snapshot(True, False, False, (1, 1761234567))),
            "aau-tray-unknown",
        )
        self.assertEqual(
            icon(snapshot(True, False, False, None, agent_failed=True)),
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

    def test_labels_and_controls(self):
        snapshot = TRAY["Snapshot"]
        text = TRAY["auto_text"]
        controls = TRAY["menu_controls"]
        activity = TRAY["activity_text"]
        self.assertEqual(text(snapshot(True, True, False, None)), "Auto updates: on")
        self.assertEqual(text(snapshot(False, False, False, None)), "Auto updates: off")
        self.assertEqual(text(snapshot(True, False, False, None)), "Auto updates: on · agent stopped")
        self.assertEqual(text(snapshot(False, False, False, None, False)), "Auto updates: not set up")
        paused = snapshot(True, True, False, None, True, 4102444800)
        self.assertTrue(text(paused).startswith("Auto updates: paused until "))
        self.assertEqual(TRAY["icon_for"](paused), "aau-tray-paused")
        self.assertEqual(controls(paused), ("resume", "stop"))
        self.assertEqual(controls(snapshot(True, True, False, None)), ("pause", "stop"))
        self.assertEqual(controls(snapshot(False, False, False, None, False)), ("start",))
        self.assertEqual(activity(snapshot(True, True, True, None), None), "Update running…")
        self.assertEqual(activity(snapshot(True, True, False, None), None), "")
        running = snapshot(True, True, False, (0, 1000))
        self.assertEqual(TRAY["next_check"](running, 3600, now=2000), 4600)
        self.assertIsNone(TRAY["next_check"](running, 3600, now=5000))

    def test_pause_file_round_trip_and_limit(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "state" / "pause-until"
            self.assertIsNone(TRAY["read_pause"](path))
            TRAY["write_pause"](3600, path, now=1000)
            self.assertEqual(TRAY["read_pause"](path, now=1000), 4600)
            TRAY["write_pause"](10 ** 9, path, now=1000)
            self.assertEqual(TRAY["read_pause"](path, now=1000), 1000 + TRAY["PAUSE_MAX"])
            TRAY["write_pause"](0, path, now=1000)
            self.assertIsNone(TRAY["read_pause"](path, now=1000))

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
        self.assertEqual(format_last_run((4, epoch)), "Last: postponed · " + when)
        self.assertEqual(format_last_run((75, epoch)), "Last: exit 75 · " + when)

    def test_start_and_stop_use_a_graphical_polkit_prompt(self):
        build = TRAY["privileged_command"]
        which = lambda name: "/usr/bin/pkexec" if name == "pkexec" else None
        stop = ["/usr/bin/pkexec", "/usr/bin/systemctl", "disable", "--now", "aau-agent.service"]
        start = ["/usr/bin/pkexec", "/usr/bin/systemctl", "enable", "--now", "aau-agent.service"]
        self.assertEqual(build("stop", True, "ann", which), stop)
        self.assertEqual(build("start", True, "ann", which), start)
        self.assertEqual(build("start", None, "ann", which), start)
        self.assertEqual(
            build("start", False, "ann", which),
            ["/usr/bin/pkexec", "/usr/bin/env", "AAU_AUR_USER=ann", "/usr/bin/aau", "--install"],
        )
        self.assertIsNone(build("stop", True, "ann", lambda _name: None))
        with self.assertRaises(ValueError):
            build("update", True, "ann", which)

    def test_terminal_is_only_a_fallback_for_a_missing_authentication_agent(self):
        fallback = TRAY["needs_terminal_fallback"]
        self.assertTrue(
            fallback(127, "Error executing command as another user: No authentication agent found.")
        )
        self.assertFalse(fallback(127, "Error executing command as another user: Not authorized"))
        self.assertFalse(fallback(126, "No authentication agent found"))
        self.assertFalse(fallback(1, "Failed to disable unit"))
        self.assertEqual(TRAY["tail_text"]("a\n  b  c"), "a b c")
        self.assertEqual(len(TRAY["tail_text"]("x" * 900)), 501)

    def test_cancelled_polkit_prompt_does_not_open_terminal_or_show_error(self):
        app = TRAY["TrayApp"].__new__(TRAY["TrayApp"])
        fallbacks = []
        errors = []
        app._terminal = lambda _item, action: fallbacks.append(action)
        app._show_error = errors.append

        app._privileged_done("start", 126, "")

        self.assertEqual(fallbacks, [])
        self.assertEqual(errors, [])

    def test_missing_authentication_agent_uses_terminal_fallback(self):
        app = TRAY["TrayApp"].__new__(TRAY["TrayApp"])
        fallbacks = []
        errors = []
        app._terminal = lambda _item, action: fallbacks.append(action)
        app._show_error = errors.append

        app._privileged_done(
            "stop", 127, "Error executing command as another user: No authentication agent found."
        )
        self.assertEqual(fallbacks, ["stop"])
        self.assertEqual(errors, [])

        app._privileged_done("stop", 127, "Not authorized")
        self.assertEqual(fallbacks, ["stop"])
        self.assertEqual(errors, ["Cannot stop auto updates: Not authorized"])

    def test_menu_icons_have_a_name_that_exists(self):
        icons = Path(__file__).resolve().parents[1] / "data" / "icons"

        def usable(names):
            return any(not name.startswith("aau-") or (icons / (name + ".svg")).exists() for name in names)

        self.assertEqual(
            set(TRAY["ACTION_ICONS"]), {desktop for _label, desktop in TRAY["TRAY_ACTIONS"]}
        )
        self.assertEqual(set(TRAY["CONTROL_ICONS"]), {"start", "resume", "pause", "stop"})
        for names in list(TRAY["ACTION_ICONS"].values()) + list(TRAY["CONTROL_ICONS"].values()):
            self.assertTrue(usable(names), names)
        for last_run in (None, (None, None), (0, 1), (1, 1), (2, 1), (3, 1), (75, 1)):
            self.assertTrue(usable(TRAY["last_run_icon"](last_run)), last_run)

    def test_last_update_reads_the_tail_first_and_the_whole_log_as_a_fallback(self):
        def transaction(day, name):
            stamp = "[2026-01-%02dT10:00:%02d+0100]"
            return [
                stamp % (day, 0) + " [PACMAN] Running 'pacman -Syu'",
                stamp % (day, 1) + " [ALPM] transaction started",
                stamp % (day, 2) + " [ALPM] upgraded %s (1.0-1 -> 1.1-1)" % name,
                stamp % (day, 3) + " [ALPM] transaction completed",
            ]

        filler = ["[2026-01-05T10:00:00+0100] [ALPM] synchronizing package lists"] * 400
        with tempfile.TemporaryDirectory() as directory:
            both = Path(directory) / "both.log"
            both.write_text(
                "\n".join(transaction(1, "old") + filler + transaction(2, "new")) + "\n", encoding="utf-8"
            )
            newest = int(datetime.fromisoformat("2026-01-02T10:00:03+0100").timestamp())
            self.assertEqual(
                TRAY["read_last_update"](both, tail_bytes=2000), (newest, (("upgraded", "new"),))
            )

            only_old = Path(directory) / "only-old.log"
            only_old.write_text("\n".join(transaction(1, "old") + filler) + "\n", encoding="utf-8")
            oldest = int(datetime.fromisoformat("2026-01-01T10:00:03+0100").timestamp())
            self.assertEqual(
                TRAY["read_last_update"](only_old, tail_bytes=2000), (oldest, (("upgraded", "old"),))
            )

    def test_autostart_follows_the_config(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "aau.conf"
            self.assertTrue(TRAY["autostart_enabled"](path))
            path.write_text("# c\nyes\tdesk.tray\nno\tdesk.aau\n", encoding="utf-8")
            self.assertTrue(TRAY["autostart_enabled"](path))
            path.write_text("yes\tdesk.tray\nno\tdesk.tray\n", encoding="utf-8")
            self.assertFalse(TRAY["autostart_enabled"](path))
        desktop = (Path(__file__).resolve().parents[1] / "data" / "aau-tray.desktop").read_text(encoding="utf-8")
        self.assertIn("Exec=aau-tray --autostart\n", desktop)

    def test_tooltip_counts_what_does_not_fit(self):
        packages = tuple(("upgraded", "p%d" % i) for i in range(12))
        line = TRAY["format_last_update"]((0, packages)).splitlines()[1]
        self.assertEqual(line, "Upgraded: " + ", ".join("p%d" % i for i in range(10)) + " +2")

    def test_config_and_status_report_terminal_errors(self):
        app = TRAY["TrayApp"].__new__(TRAY["TrayApp"])
        actions = []
        app._terminal = lambda _item, action: actions.append(action)
        for _label, desktop in TRAY["TRAY_ACTIONS"]:
            app._launch(None, desktop)
        self.assertEqual(actions, ["status", "config"])

    def test_tray_can_leave_out_what_is_only_waiting(self):
        items = [("stop",), ("aur", "a", "why"), ("aur_pending", 1, "b"), ("pacnew", 2), ("rebuild", ["c"]),
                 ("orphans", 1), ("libs", ["d"])]
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "aau.conf"
            self.assertEqual(TRAY["counted_todo"](items, path), items)
            path.write_text("no\tdesk.traywaiting\n", encoding="utf-8")
            self.assertEqual([i[0] for i in TRAY["counted_todo"](items, path)], ["stop", "aur", "libs"])

    def test_refresh_reads_in_a_worker_and_applies_in_the_main_loop(self):
        app = TRAY["TrayApp"].__new__(TRAY["TrayApp"])
        queued = []
        app.GLib = types.SimpleNamespace(idle_add=lambda function, *args: queued.append((function, args)))
        app._refreshing = False
        app._collect()
        self.assertEqual(len(queued), 1)
        self.assertEqual(queued[0][0], app._apply)
        app._refreshing = True
        self.assertTrue(app.refresh())  # a read is already running: no second worker
        self.assertFalse(app._apply(None))
        self.assertFalse(app._refreshing)

    def test_current_user_comes_from_the_password_database(self):
        import os
        import pwd

        self.assertEqual(TRAY["current_user"](), pwd.getpwuid(os.getuid()).pw_name)

    def test_building_package_is_shown_while_the_update_runs(self):
        snapshot = TRAY["Snapshot"]
        running = snapshot(True, True, True, None, building="foo-git")
        self.assertEqual(TRAY["activity_text"](running, None), "Building foo-git…")
        self.assertEqual(
            TRAY["tooltip_text"](running, "when\nwhat"),
            ("Building foo-git…", "when\nwhat"),
        )
        self.assertEqual(TRAY["indicator_title"](running), "Building foo-git…")
        self.assertEqual(
            TRAY["tooltip_text"](snapshot(True, True, True, None), "x"),
            ("Update running…", "x"),
        )
        idle = snapshot(True, True, False, None, building="foo-git")
        self.assertEqual(TRAY["activity_text"](idle, None), "")
        held = snapshot(True, True, False, None, waiting=True)
        self.assertEqual(TRAY["activity_text"](held, None), "Next check: waiting (hours or metered connection)")
        stopped = snapshot(True, False, False, None, waiting=True)
        self.assertEqual(TRAY["activity_text"](stopped, None), "")
        self.assertEqual(TRAY["tooltip_text"](idle, "x"), ("Last update", "x"))
        self.assertEqual(TRAY["indicator_title"](idle), "aau")

    def test_read_building_accepts_only_a_package_name(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "building"
            self.assertIsNone(TRAY["read_building"](path))
            path.write_text("foo-git\n", encoding="utf-8")
            self.assertEqual(TRAY["read_building"](path), "foo-git")
            for junk in ("../x\n", "a b\n", "", "x" * 101):
                path.write_text(junk, encoding="utf-8")
                self.assertIsNone(TRAY["read_building"](path), junk)

    def test_building_is_read_only_while_an_update_runs(self):
        def reader(_unit):
            return {"LoadState": "loaded", "UnitFileState": "enabled", "ActiveState": "inactive"}, None

        with tempfile.TemporaryDirectory() as directory:
            last_run = Path(directory) / "last-run"
            snapshot, _ = TRAY["read_snapshot"](reader, last_run, lambda: True, lambda: None, lambda: "foo")
            self.assertEqual(snapshot.building, "foo")
            snapshot, _ = TRAY["read_snapshot"](reader, last_run, lambda: False, lambda: None, lambda: "foo")
            self.assertIsNone(snapshot.building)

    def test_to_do_lists_only_what_can_be_acted_on(self):
        todo = TRAY["aau_warnings"].todo
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            args = dict(user_state=str(root / "user"), svc_state=directory, modules=str(root / "mod"), release="1")
            self.assertEqual(todo(**args), [])
            (root / "last-run").write_text("1761234567890 3 1761234567\n")
            (root / "ab-status.tsv").write_text("foo\tfoo\t1\t1-1\trefused\tnew source host\nbar\tbar\t1\t1-1\tok\t\n")
            (root / "mod").mkdir()
            self.assertEqual(todo(**args), [("stop",), ("aur", "foo", "new source host"), ("restart", "1")])
            (root / "ab-status.tsv").write_text("foo\tfoo\t1\t1-1\tnote\tbuild failed, not installed: x\n"
                                                "bar\tbar\t1\t1-1\tnote\tcooling down\n")
            self.assertEqual(todo(**args), [("stop",), ("aur_failed", "foo", "build failed, not installed: x"),
                                            ("restart", "1")])

    def test_to_do_follows_the_last_round_and_a_newer_check(self):
        warnings = TRAY["aau_warnings"]
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            args = dict(user_state=str(root / "user"), svc_state=directory, modules=str(root / "mod"), release="1")
            (root / "user").mkdir()
            (root / "last.status").write_text("pacnew=2\nstale=a.service b.service\n")
            (root / "user" / "run.status").write_text("aur_pending=1\naur_pending_names=foo\n")
            found = warnings.todo(**args)
            self.assertEqual(found, [("aur_pending", 1, "foo"), ("pacnew", 2), ("stale", ["a.service", "b.service"])])
            self.assertEqual(warnings.todo_count(found), 4)
            warnings.write_checked(str(root / "user"), {"stale-state": [["noroot"]]})
            self.assertEqual(warnings.todo(**args), [("aur_pending", 1, "foo"), ("stale", ["a.service", "b.service"])])

    def test_to_do_line_and_stopped_icon(self):
        snapshot = TRAY["Snapshot"]
        self.assertEqual(TRAY["todo_label"](snapshot(True, True, False, (0, 1))), "")
        self.assertEqual(TRAY["todo_label"](snapshot(True, True, False, (0, 1), todo=2)), "To do (2)")
        stop = snapshot(True, True, False, (3, 1), todo=1)
        self.assertEqual(TRAY["todo_label"](stop), "Update stopped: needs you")
        self.assertEqual(TRAY["icon_for"](stop), "aau-tray-failed")
        self.assertEqual(TRAY["icon_for"](snapshot(True, True, False, (0, 1), todo=1)), "aau-tray-warning")

    def test_update_now_leaves_a_request_that_expires(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "state" / "run-now"
            self.assertFalse(TRAY["read_requested"](path))
            TRAY["request_run"](path)
            self.assertEqual(path.read_text(encoding="ascii"), "tray\n")
            self.assertTrue(TRAY["read_requested"](path))
            self.assertFalse(TRAY["read_requested"](path, now=path.stat().st_mtime + 600))


if __name__ == "__main__":
    unittest.main()
