#!/usr/bin/env python3
import runpy
import unittest
from pathlib import Path


TERMINAL = runpy.run_path(str(Path(__file__).resolve().parents[1] / "src" / "aau-terminal"))


class TerminalCommandTests(unittest.TestCase):
    def test_selects_first_available_terminal(self):
        def which(name):
            return "/usr/bin/" + name if name in {"foot", "alacritty"} else None

        self.assertEqual(
            TERMINAL["build_command"]("update", which=which),
            ["/usr/bin/foot", "-e", "aau"],
        )

    def test_honors_terminal_preference_with_arguments(self):
        def which(name):
            return "/usr/bin/foot" if name == "foot" else None

        self.assertEqual(
            TERMINAL["build_command"]("logs", "foot --server", which),
            ["/usr/bin/foot", "--server", "-e", "aau-logs"],
        )

    def test_missing_terminal_is_reported(self):
        with self.assertRaisesRegex(RuntimeError, "no supported terminal"):
            TERMINAL["build_command"]("config", which=lambda _name: None)

    def test_only_known_actions_are_allowed(self):
        with self.assertRaisesRegex(ValueError, "config, logs, update"):
            TERMINAL["build_command"]("shell", which=lambda name: "/usr/bin/" + name)


if __name__ == "__main__":
    unittest.main()
