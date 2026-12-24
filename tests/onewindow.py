#!/usr/bin/env python3
"""tests/onewindow.py - one window for the logs: a new instance takes the place of the open one."""
import importlib.machinery
import importlib.util
import os
import sys
import tempfile
import threading
import time
from pathlib import Path
from unittest.mock import Mock, patch

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "src"))
loader = importlib.machinery.SourceFileLoader("aaulogs", str(ROOT / "src" / "aau-logs"))
logs = importlib.util.module_from_spec(importlib.util.spec_from_loader("aaulogs", loader))
loader.exec_module(logs)
fails = 0


def eq(name, want, got):
    global fails
    if want != got:
        fails += 1
        print("FAIL: %s\n  expected: %r\n  actual:   %r" % (name, want, got))


def scope(**env):
    with patch.dict(os.environ, env, clear=True):
        return logs.one_scope()


eq("graphical session", "gui", scope(WAYLAND_DISPLAY="wayland-0", XDG_SESSION_ID="2"))
eq("text console", "tty-5", scope(XDG_SESSION_ID="5"))
eq("ssh with a forwarded display", "tty-7", scope(DISPLAY="localhost:10", SSH_CONNECTION="x", XDG_SESSION_ID="7"))

with tempfile.TemporaryDirectory() as tmp, patch.dict(os.environ, {"XDG_RUNTIME_DIR": tmp, "WAYLAND_DISPLAY": "w"}):
    logs.TAKE_WAIT = 0.6
    eq("first instance", None, logs.one_claim())
    old = dict(logs.ONE)
    eq("nothing asked yet", False, logs.one_asked())
    screen = Mock()
    screen.getch.return_value = -1
    eq("a timeout still comes back", -1, logs.read_key(screen, 10))

    eq("busy old instance: the new one is told", True, bool(logs.one_claim()))
    eq("and leaves no request behind", False, os.path.exists(old["request"]))

    def leave():   # the old instance, waiting for a key in a main view
        try:
            logs.read_key(screen)
        except logs.TakenOver:
            old["lock"].close()

    thread = threading.Thread(target=leave, daemon=True)
    thread.start()
    time.sleep(0.05)
    logs.TAKE_WAIT = 3.0
    eq("the new one takes over", None, logs.one_claim())
    thread.join(2)
    eq("the old one left", False, thread.is_alive())
    eq("request removed", False, os.path.exists(old["request"]))

    open(logs.ONE["request"], "w").close()
    os.utime(logs.ONE["request"], (time.time() - 60,) * 2)
    eq("an old request is ignored", False, logs.one_asked())

with patch.dict(os.environ, {"AAU_ONE_WINDOW": "0"}):
    eq("AAU_ONE_WINDOW=0 switches it off", False, logs.one_window_enabled())
with patch.dict(os.environ, {"AAU_ONE_WINDOW": ""}), patch.object(logs, "config_value", return_value="no"):
    eq("opt.onelogs=no switches it off", False, logs.one_window_enabled())

raise SystemExit(1 if fails else 0)
