#!/usr/bin/env python3
"""Unread warnings: the shared module, aau --warnings, the aau-logs view and the tray."""
import curses
import importlib.machinery
import importlib.util
import os
import pty
import runpy
import subprocess
import sys
import tempfile
import time
from pathlib import Path
from unittest.mock import Mock, patch

ROOT = Path(__file__).resolve().parents[1]
os.environ.pop("NO_COLOR", None)   # the colors are tested: the NO_COLOR of whoever runs the tests must not matter
sys.dont_write_bytecode = True
sys.path.insert(0, str(ROOT / "src"))
import aau_warnings as w  # noqa: E402

fails = 0


def eq(name, want, got):
    global fails
    if want != got:
        fails += 1
        print("FAIL: %s\n  want: %r\n  got:  %r" % (name, want, got))


def line(minute, log, text, rc=2, mode="service"):
    return "2026-03-01 10:%02d:00\t%s\t%s\taau-%s.log\t%s\n" % (minute, mode, rc, log, text)


def put(directory, *lines):
    os.makedirs(directory, exist_ok=True)
    with open(os.path.join(directory, "warnings.log"), "a") as f:
        f.write("".join(lines))


OLD = line(0, "a", "warning: old")
with tempfile.TemporaryDirectory() as tmp:
    user, svc = os.path.join(tmp, "user"), os.path.join(tmp, "svc")
    put(svc, OLD)
    counter = w.Counter(user, svc)
    eq("start from zero: nothing old is unread", (0, None), counter.read())
    eq("start from zero: mark = newest line", "2026-03-01 10:00:00", w.read_mark(user))
    put(svc, line(1, "b", "warning: x"), line(1, "b", "warning: y"))
    put(user, line(2, "c", "warning: x", mode="manual"))
    eq("runs are counted, not lines; both dirs", (2, "warn"), counter.read())
    with patch.object(w, "parse", side_effect=AssertionError("parsed again")):
        eq("unchanged files are not parsed again", (2, "warn"), counter.read())
    put(svc, line(3, "d", "exit code 1 (see the log)", rc=1))
    eq("a run with only an exit code counts and is a stop", (3, "stop"), counter.read())
    eq("severity", ["stop", "stop", "error", "error", "warn"],
       [w.classify(t) for t in ("STOP: x", "exit code 5 (see the log)", "error: x", "==> ERROR: x", "warning: x")])
    entries = w.parse(Path(svc, "warnings.log").read_text() + Path(user, "warnings.log").read_text() + "junk\n")
    merged = w.rows(entries, "2026-03-01 10:00:00")
    eq("repeats merge by mode and text", 5, len(merged))
    put(svc, line(4, "e", "warning: x"))
    merged = w.rows(w.parse(Path(svc, "warnings.log").read_text()), "2026-03-01 10:01:00")
    eq("×N keeps the first date", (2, "2026-03-01 10:01:00", True),
       next((r["count"], r["first"], r["new"]) for r in merged if r["text"] == "warning: x"))
    w.write_mark(user, "2026-03-01 10:04:00")
    w.write_mark(user, "2026-03-01 09:00:00")
    eq("the mark never goes back", "2026-03-01 10:04:00", w.read_mark(user))
    eq("no temporary files left", ["warnings.log", "warnings.seen"], sorted(os.listdir(user)))
    eq("read again after the mark moved", (0, None), counter.read())
    # trimmed log: every kept line is newer than the mark
    Path(svc, "warnings.log").write_text(line(30, "f", "STOP: s", rc=3) + line(31, "g", "warning: z"))
    eq("trimmed log: all kept lines unread", (2, "stop"), counter.read())
    os.chmod(svc, 0)
    try:
        eq("unreadable service dir: user dir only, no error", (0, None), w.Counter(user, svc).read())
    finally:
        os.chmod(svc, 0o755)

with tempfile.TemporaryDirectory() as tmp:
    w.load_mark(tmp, [])
    eq("empty log: the mark is now", True, (w.read_mark(tmp) or "") > "2026-01-01")

# ---- aau --warnings: the real shell function, on a terminal and into a pipe
SCRIPT = r'''set -u
source src/common.sh; source src/conflib.sh
eval "$(sed -n -e '/^read_state_file() {/,/^}/p' -e '/^show_warnings() {/,/^}/p' src/client.sh)"
USER_STATE=$1 SVC_STATE=$2 BIN=$PWD/src/aau; shift 2
show_warnings "$@"'''


def cli(user, svc, *args, tty=False):
    cmd = ["bash", "-c", SCRIPT, "x", user, svc, *args]
    if not tty:
        return subprocess.run(cmd, cwd=ROOT, capture_output=True, text=True, check=True).stdout
    master, slave = pty.openpty()
    proc = subprocess.Popen(cmd, cwd=ROOT, stdin=slave, stdout=slave, stderr=slave)
    os.close(slave)
    out = b""
    while True:
        try:
            chunk = os.read(master, 4096)
        except OSError:
            break
        if not chunk:
            break
        out += chunk
    os.close(master)
    eq("aau --warnings on a tty: exit status", 0, proc.wait())
    return out.decode()


with tempfile.TemporaryDirectory() as tmp:
    user, svc = os.path.join(tmp, "user"), os.path.join(tmp, "svc")
    put(svc, OLD)
    w.write_mark(user, "2026-03-01 10:00:00")
    put(svc, line(1, "b", "warning: one"), line(2, "c", "warning: two"), line(3, "d", "STOP: three", rc=3))
    piped = cli(user, svc, "1")
    eq("pipe: all unread shown despite N=1", 3, piped.count("●"))
    eq("pipe: older ones are limited", False, "warning: old" in piped)
    eq("pipe: not marked", "2026-03-01 10:00:00", w.read_mark(user))
    cli(user, svc, "--no-mark", tty=True)
    eq("tty with --no-mark: not marked", "2026-03-01 10:00:00", w.read_mark(user))
    out = cli(user, svc, tty=True)
    eq("tty: red stop, yellow warning", (True, True),
       ("\033[31mSTOP: three" in out, "\033[33mwarning: one" in out))
    eq("tty: marked", "2026-03-01 10:03:00", w.read_mark(user))
    eq("afterwards nothing is new", False, "●" in cli(user, svc))

# ---- aau-logs: the view marks, and keeps ● for the session
loader = importlib.machinery.SourceFileLoader("aaulogs", str(ROOT / "src" / "aau-logs"))
logs = importlib.util.module_from_spec(importlib.util.spec_from_loader("aaulogs", loader))
loader.exec_module(logs)
with tempfile.TemporaryDirectory() as tmp:
    logs.USER_STATE, logs.SVC_STATE = os.path.join(tmp, "user"), os.path.join(tmp, "svc")
    put(logs.SVC_STATE, OLD)
    w.write_mark(logs.USER_STATE, "2026-03-01 10:00:00")
    put(logs.SVC_STATE, line(1, "b", "STOP: new", rc=3))
    screen = Mock()
    screen.getmaxyx.return_value = (5, 30)
    screen.getch.return_value = ord("q")
    eq("view: q quits", "quit", logs.warnings_view(screen))
    eq("view: too small to show = not marked", "2026-03-01 10:00:00", w.read_mark(logs.USER_STATE))
    screen.getmaxyx.return_value = (20, 80)
    screen.getch.return_value = 10
    with patch.object(curses, "color_pair", return_value=0), patch.dict(
            logs.S, {k: 0 for k in ("title", "dim", "key", "warn", "err")}):
        eq("view: Enter opens the selected row", ("aau-b.log", "STOP: new"), logs.warnings_view(screen))
        screen.getch.side_effect = [curses.KEY_DOWN, 10]
        eq("view: Down + Enter opens the next row", ("aau-a.log", "warning: old"), logs.warnings_view(screen))
        screen.getch.side_effect = [10]
        eq("view: the selected row is remembered", ("aau-a.log", "warning: old"), logs.warnings_view(screen))
        screen.getch.side_effect = [27]
        eq("view: Esc goes back without a jump", "logs", logs.warnings_view(screen))
        screen.getch.side_effect = [9]
        eq("view: Tab goes on to the AUR tab", "aur", logs.warnings_view(screen))
        screen.getch.side_effect = None
    eq("view: marked", "2026-03-01 10:01:00", w.read_mark(logs.USER_STATE))
    rows, _latest, err = logs.load_warnings()
    eq("view: newest first, still ● in this session", ([True, False], None), ([r["new"] for r in rows], err))
    doc = logs.warnings_doc(rows, 80)
    eq("view: colours", ["err", "warn"], [s for _t, s in doc])
    with patch.object(logs, "notifications_view", return_value="warnings"), \
            patch.object(logs, "warnings_view", return_value="logs") as view:
        eq("Tab cycle: notices -> warnings -> logs", (False, 1), (logs.tab_views(screen), view.call_count))
    with patch.object(logs, "notifications_view", return_value=False), \
            patch.object(logs, "warnings_view") as view:
        eq("Esc in notices: back to the logs", (False, 0), (logs.tab_views(screen), view.call_count))

doc = logs.Doc([("── run ──", "sep"), ("log: /x/aau-b.log", "dim"), ("==> WARNING: a very ", "warn"),
                ("    long one", "warn"), ("other", "norm")])
doc.cont, doc.runs = {3}, {"aau-b.log": (0, 5)}
eq("jump: a wrapped line is found and marked whole", (2, [2, 3]),
   (logs.warning_line(doc, "aau-b.log", "WARNING: a very long one"), list(doc.span(2))))
eq("jump: STOP text without the prefix", 4, logs.warning_line(doc, "aau-b.log", "STOP: other"))
eq("jump: no matching line = run header", 0, logs.warning_line(doc, "aau-b.log", "exit code 1 (see the log)"))
ref = logs.Doc([("── run ──", "sep"), ("-> AUR auto-build REFUSED foo-git: recipe variable changed: x", "stop")])
ref.runs = {"aau-c.log": (0, 2)}
eq("jump: REFUSED in the log, refused in warnings.log", 1,
   logs.warning_line(ref, "aau-c.log", "AUR auto-build refused foo-git: recipe variable changed: x"))
with tempfile.TemporaryDirectory() as tmp, patch.object(logs, "USER_STATE", tmp), \
        patch.object(logs, "SVC_STATE", tmp):
    before = logs.run_files()
    open(os.path.join(tmp, "aau-20260101-000000-1.log"), "w").close()
    eq("a new run log is noticed", (True, False), (before != logs.run_files(), logs.run_files() != logs.run_files()))
eq("the mark follows its line after a rebuild", 3,
   logs.keep_line(doc, [("new", "norm")] + list(doc), 2))

# ---- tray: label and icon
tray = runpy.run_path(str(ROOT / "src" / "aau-tray"))
snap, icon = tray["Snapshot"], tray["icon_for"]
eq("icon: a stopped update stays red after reading", "aau-tray-failed", icon(snap(True, True, False, (3, 1))))
for result in (1, 2):
    eq("icon: read result %d is normal" % result, "aau-tray-enabled", icon(snap(True, True, False, (result, 1))))
eq("icon: unread warning", "aau-tray-warning", icon(snap(True, True, False, (2, 1), unread=1, unread_level="warn")))
eq("icon: unread stop", "aau-tray-failed", icon(snap(True, True, False, (0, 1), unread=1, unread_level="stop")))
eq("icon: agent failed stays", "aau-tray-failed", icon(snap(True, False, False, None, agent_failed=True)))
eq("label", ("", "To do (3)"), (tray["todo_label"](snap(True, True, False, None)),
                               tray["todo_label"](snap(True, True, False, None, todo=3))))
# ---- a stop at the services question is over after a restart of the computer
warnings = tray["aau_warnings"]
with tempfile.TemporaryDirectory() as tmp:
    def stop_at(ended, why):
        Path(tmp, "last-run").write_text("1234567890123 3 %d\n" % ended)
        Path(tmp, "last.status").write_text("stop=%s\n" % why)
        return warnings.stop_expired(tmp), ("stop",) in warnings.todo(os.path.join(tmp, "user"), tmp)

    services = "a choice needs you: -> Select the service(s) to restart (e.g. 1 3 5)"
    eq("services stop before the boot is gone", (True, False), stop_at(1000, services))
    eq("services stop since the boot stays", (False, True), stop_at(int(time.time()) + 60, services))
    eq("a news stop stays after a boot", (False, True), stop_at(1000, "a choice needs you: -> Select the news to read"))
    eq("a stop after a warning stays", (False, True), stop_at(1000, "earlier warning/error (x) - not answering: " + services))
# ---- the news stop is no new warning once the news were read
with tempfile.TemporaryDirectory() as tmp:
    svc, user = os.path.join(tmp, "svc"), os.path.join(tmp, "user")
    os.mkdir(svc), os.mkdir(user)
    Path(user, "warnings.seen").write_text("2026-01-01 00:00:00\n")
    stop = "STOP: a choice needs you: -> Select the news to read"
    Path(svc, "warnings.log").write_text("2026-01-02 10:00:00\tservice\t3\ta.log\t%s\n" % stop)
    counter = warnings.Counter(user, svc)
    eq("a news stop is new before the news are read", 1, counter.read()[0])
    Path(svc + "-news-last").write_text("1\n")
    eq("and not after they were read", 0, counter.read()[0])
    later = [("2999-01-01 00:00:00", "service", "3", "b.log", stop)]
    eq("a later news stop is new again", (1, True),
       (warnings.summary(later, "", news_read=warnings.news_read_date(svc))[0],
        warnings.rows(later, "", news_read=warnings.news_read_date(svc))[0]["new"]))
    eq("another warning stays new", 1, warnings.summary(
        [("2026-01-02 10:00:00", "service", "0", "a.log", "==> WARNING: x")], "",
        news_read=warnings.news_read_date(svc))[0])
old = snap(True, True, False, (3, 1), unread=1, unread_level="stop", stop_expired=True)
eq("icon and label: an expired stop is not red", ("aau-tray-warning", ""), (icon(old), tray["todo_label"](old)))
eq("every state has an icon file", [], [n for n in tray["ICON_FOR_STATE"].values()
                                        if not (ROOT / "data" / "icons" / (n + ".svg")).is_file()])
sys.exit(1 if fails else 0)
