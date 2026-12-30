#!/usr/bin/env python3
import re
import runpy
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
TERMINAL = runpy.run_path(str(ROOT / "src" / "aau-terminal"))


class TerminalCommandTests(unittest.TestCase):
    def test_selects_first_available_terminal(self):
        def which(name):
            return "/usr/bin/" + name if name in {"foot", "alacritty"} else None

        self.assertEqual(
            TERMINAL["build_command"]("update", which=which),
            ["/usr/bin/foot", "-e"] + TERMINAL["COMMANDS"]["update"],
        )

    def test_honors_terminal_preference_with_arguments(self):
        def which(name):
            return "/usr/bin/foot" if name == "foot" else None

        self.assertEqual(
            TERMINAL["build_command"]("logs", "foot --server", which),
            ["/usr/bin/foot", "--server", "-e", "aau-logs"],
        )

    def test_separator_in_the_preference_is_not_repeated(self):
        for preference, expected in (
            ("foot -e", ["-e"]),
            ("kitty --", ["--"]),
            ("wezterm start --class aau", ["start", "--class", "aau", "--"]),
        ):
            command = TERMINAL["build_command"]("logs", preference, lambda name: "/usr/bin/" + name)
            self.assertEqual(command[1:], expected + ["aau-logs"])

    def test_xdg_terminal_exec_comes_before_the_list(self):
        def which(name):
            return "/usr/bin/" + name

        build = TERMINAL["build_command"]
        self.assertEqual(build("config", which=which, usable=lambda _p: True),
                         ["/usr/bin/xdg-terminal-exec", "aau-config"])
        self.assertEqual(build("config", which=which, usable=lambda _p: False),
                         ["/usr/bin/foot", "-e", "aau-config"])
        self.assertEqual(build("logs", "kitty", which, lambda _p: True), ["/usr/bin/kitty", "--", "aau-logs"])
        self.assertEqual(build("logs", "xdg-terminal-exec", which), ["/usr/bin/xdg-terminal-exec", "aau-logs"])

    def test_missing_terminal_is_reported(self):
        with self.assertRaisesRegex(RuntimeError, "no supported terminal"):
            TERMINAL["build_command"]("config", which=lambda _name: None)

    def test_update_waits_for_enter_before_closing(self):
        command = TERMINAL["COMMANDS"]["update"]
        self.assertEqual(command[:2], ["bash", "-c"])
        self.assertIn("aau;", command[2])
        self.assertIn("read -r", command[2])
        self.assertEqual(TERMINAL["COMMANDS"]["logs"], ["aau-logs"])
        self.assertEqual(TERMINAL["COMMANDS"]["notifications"], ["aau-logs", "--notifications"])
        self.assertEqual(
            TERMINAL["build_command"]("notifications", "foot", lambda name: "/usr/bin/" + name),
            ["/usr/bin/foot", "-e", "aau-logs", "--notifications"],
        )
        self.assertEqual(TERMINAL["COMMANDS"]["config"], ["aau-config"])

    def test_start_and_stop_run_in_a_terminal(self):
        self.assertIn("aau --install", TERMINAL["COMMANDS"]["start"][2])
        self.assertIn("disable --now aau-agent.service", TERMINAL["COMMANDS"]["stop"][2])

    def test_only_known_actions_are_allowed(self):
        with self.assertRaisesRegex(ValueError, "config, logs, notifications, update"):
            TERMINAL["build_command"]("shell", which=lambda name: "/usr/bin/" + name)

    def test_xfce4_terminal_separator(self):
        self.assertEqual(
            TERMINAL["build_command"]("logs", "xfce4-terminal", lambda name: "/usr/bin/" + name),
            ["/usr/bin/xfce4-terminal", "--disable-server", "--execute", "aau-logs"],
        )

    def test_terminal_list_matches_notification_buttons(self):
        text = (ROOT / "src" / "engine.sh").read_text(encoding="utf-8")
        found = re.search(r"for t in (foot [^;]*); do", text)
        self.assertIsNotNone(found, "find_terminal() list not found in src/engine.sh")
        self.assertEqual(found.group(1).split(), [name for name, _ in TERMINAL["TERMINALS"]])


if __name__ == "__main__":
    unittest.main()
