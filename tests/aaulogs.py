#!/usr/bin/env python3
# tests/aaulogs.py - tests of the pure parts of src/aau-logs (run by tests/run.sh from the repository root)
import datetime as dt
import io
import tarfile
import importlib.machinery
import importlib.util
import os
import sys
import tempfile
from types import SimpleNamespace as NS
from unittest.mock import Mock, patch
from threading import Event

loader = importlib.machinery.SourceFileLoader("aaulogs", "src/aau-logs")
spec = importlib.util.spec_from_loader("aaulogs", loader)
m = importlib.util.module_from_spec(spec)
loader.exec_module(m)

fails = 0


def eq(name, want, got):
    global fails
    if want != got:
        fails += 1
        print("FAIL: %s\n  expected: %r\n  actual:   %r" % (name, want, got))

with patch.dict(os.environ, {"AAU_CONFIG_MOUSE": "", "AAU_ONE_WINDOW": "0"}), \
     patch.object(m.shutil, "which", return_value="/test/aau-config"), \
     patch.object(m.subprocess, "check_output", return_value="no\n") as config:
    with patch.object(sys.stdin, "isatty", return_value=True), \
         patch.object(sys.stdout, "isatty", return_value=True), \
         patch.object(m.curses, "wrapper") as wrapper:
        with patch.object(sys, "argv", ["aau-logs", "--notifications"]):
            eq("logs honors disabled wheel in notifications", 0, m.main())
            eq("disabled wheel reaches the UI", (m.ui, 1, False, True), wrapper.call_args.args)
        eq("logs reads the shared configuration key", ["/test/aau-config", "--get", "opt.mouse"],
           config.call_args.args[0])
        config.return_value = "yes\n"
        with patch.object(sys, "argv", ["aau-logs"]):
            m.main()
            eq("enabled wheel reaches the UI", (m.ui, 1, True, False), wrapper.call_args.args)
        config.reset_mock()
        with patch.object(sys, "argv", ["aau-logs", "--no-mouse"]):
            m.main()
            eq("--no-mouse disables the wheel", (m.ui, 1, False, False), wrapper.call_args.args)
            eq("--no-mouse skips the config lookup", False, config.called)
    with patch.dict(os.environ, {"AAU_CONFIG_MOUSE": "0"}):
        eq("logs honors the config mouse override", False, m.mouse_enabled())
    config.side_effect = FileNotFoundError
    eq("logs keeps wheel enabled when the config helper is missing", True, m.mouse_enabled())


eq("classify ignored warning", "dim", m.classify("==> WARNING: Possibly missing firmware for module x"))
eq("classify ERROR marker", "err", m.classify("==> ERROR: boom"))
eq("classify error:", "err", m.classify("error: failed to commit"))
eq("classify cross", "err", m.classify("foo \u274c bar"))
eq("classify stop", "stop", m.classify("\u26d4 aau --auto: stopped"))
eq("classify warning:", "warn", m.classify("warning: something"))
eq("classify warning sign", "warn", m.classify("\u26a0 x"))
eq("classify progress", "dim", m.classify("(1/3) upgrading foo"))
eq("classify success", "add", m.classify("\u2705 Update completed"))
eq("classify nothing", None, m.classify("hello"))

# markers in another language come from the .mo files; here they are faked
fake_tr = {"error:": "fehler:", "warning:": "warnung:", "ERROR:": "FEHLER:", "WARNING:": "WARNUNG:"}
real_translated = m.translated
m.translated = lambda dom, ids: set(ids) | {fake_tr[i] for i in ids}
m._MARKERS = None
eq("classify translated plain error", "err", m.classify("fehler: x"))
eq("classify translated makepkg error", "err", m.classify("==> FEHLER: x"))
eq("classify translated plain warning", "warn", m.classify("warnung: x"))
eq("classify translated makepkg warning", "warn", m.classify("==> WARNUNG: x"))
eq("classify English still works next to the translation", "err", m.classify("error: x"))
m.translated = real_translated
m._MARKERS = None
eq("translated: no .mo file = the msgids only", {"error:"}, m.translated("no-such-domain-xyz", ["error:"]))

eq("clean_log", ["a", "red", "last"], m.clean_log("a\r\n\x1b[31mred\x1b[0m\n\n   \nspawn /x --core\nlast\r"))
eq("clean_log progress", ["100%"], m.clean_log("10%\r50%\r100%"))
eq("clean_log C1 control", ["ab"], m.clean_log("a\x9bb"))
eq("parse_ts", dt.datetime(2025, 1, 2, 3, 4, 0), m.parse_ts("2025-01-02", "03:04"))
eq("LG_RE ok", True, bool(m.LG_RE.match("aau-20250101-120000-123.log")))
eq("LG_RE rejects ../", False, bool(m.LG_RE.match("../aau-20250101-120000-123.log")))
eq("LG_RE rejects a path", False, bool(m.LG_RE.match("keep/aau-20250101-120000-123.log")))


def run(rc=0, warn=0, repo=0, aur=0, fp=0, mode="service", start=None, ts=None, ai=0):
    return NS(rc=rc, warn=warn, repo=repo, aur=aur, fp=fp, ai=ai, mode=mode, start=start, ts=ts, stop="", lg="x", dir="")


eq("run_sev failed", 4, m.run_sev(run(rc=1)))
eq("run_sev postponed", 0, m.run_sev(run(rc=4)))
eq("run_info postponed", ("postponed", "dim"), m.run_info([run(rc=4)]))
postponed = run(rc=4)
postponed.postpone_reason = "another package manager is running"
eq("run_info postponed with reason", ("postponed: another package manager is running", "dim"),
   m.run_info([postponed]))
eq("run_sev stopped", 3, m.run_sev(run(rc=3)))
eq("run_sev rc 2", 2, m.run_sev(run(rc=2)))
eq("run_sev warnings", 2, m.run_sev(run(warn=1)))
eq("run_sev updated", 1, m.run_sev(run(repo=1)))
eq("run_sev nothing", 0, m.run_sev(run()))
eq("run_sev AppImage update", 1, m.run_sev(run(ai=1)))
eq("run_info AppImage update", ("ai2", "add"), m.run_info([run(ai=2)]))
eq("run_info all kinds", ("repo2 aur1 fp3 ai4", "add"), m.run_info([run(repo=2, aur=1, fp=3, ai=4)]))
eq("run_info changes", ("repo2 fp1", "add"), m.run_info([run(repo=2, fp=1)]))
eq("run_info failed", ("failed", "err"), m.run_info([run(rc=1)]))
eq("run_info stopped", ("needs you", "stop"), m.run_info([run(rc=3)]))
eq("run_info nothing", ("no change", "dim"), m.run_info([run()]))
eq("tag empty", "", m.tag_of(NS(runs=[])))
eq("tag aau", "aau", m.tag_of(NS(runs=[run(mode="manual")])))
eq("tag service", "service", m.tag_of(NS(runs=[run(mode="service"), run(mode="agent")])))
eq("tag mixed", "mixed", m.tag_of(NS(runs=[run(mode="manual"), run(mode="service")])))

# ---- parse_pacman: a completed transaction with warnings, one that never completed, a plain one
FIXTURE = """[2026-01-01T10:00:00+0100] [PACMAN] Running 'pacman -Syu'
[2026-01-01T10:00:01+0100] [ALPM] transaction started
[2026-01-01T10:00:02+0100] [ALPM] upgraded foo (1.0-1 -> 1.1-1)
[2026-01-01T10:00:02+0100] [ALPM] installed bar (2.0-1)
[2026-01-01T10:00:02+0100] [ALPM] warning: /etc/foo installed as /etc/foo.pacnew
[2026-01-01T10:00:03+0100] [ALPM-SCRIPTLET] ==> WARNING: something odd
[2026-01-01T10:00:04+0100] [ALPM] transaction completed
[2026-01-02T10:00:00+0100] [PACMAN] Running 'pacman -R baz'
[2026-01-02T10:00:01+0100] [ALPM] transaction started
[2026-01-02T10:00:02+0100] [ALPM] removed baz (1.0-1)
[2026-01-03T10:00:00+0100] [PACMAN] Running 'pacman -Syu'
[2026-01-03T10:00:01+0100] [ALPM] transaction started
[2026-01-03T10:00:02+0100] [ALPM] upgraded qux (1-1 -> 2-1)
[2026-01-03T10:00:03+0100] [ALPM] transaction completed
"""
with tempfile.TemporaryDirectory() as d:
    path = os.path.join(d, "pacman.log")
    with open(path, "w") as f:
        f.write(FIXTURE)
    txs, err = m.parse_pacman(path)
    eq("parse_pacman: no error", None, err)
    eq("parse_pacman: three transactions", 3, len(txs))
    eq("parse_pacman: command", "pacman -Syu", txs[0].cmd)
    eq("parse_pacman: counts (+ = -)", (1, 1, 0), txs[0].counts())
    eq("parse_pacman: warnings (err, warn)", (0, 2), txs[0].problems())
    eq("parse_pacman: completed", True, txs[0].done)
    eq("parse_pacman: interrupted one is failed", True, txs[1].failed)
    eq("parse_pacman: removal counted", (0, 0, 1), txs[1].counts())
    eq("parse_pacman: plain one is fine", (0, 0), txs[2].problems())
    eq("parse_pacman: missing file", ([], "pacman.log: missing"), m.parse_pacman(os.path.join(d, "nope")))

# ---- group_runs / build_items: service + agent of one round are one entry, matched to the transaction by time
t0 = dt.datetime(2026, 1, 1, 10, 0, 0)
s = dt.timedelta(seconds=1)
svc = run(repo=1, start=t0, ts=t0 + 30 * s)
agent = run(rc=2, mode="agent", start=t0 + 40 * s, ts=t0 + 60 * s)
svc2 = run(rc=3, start=t0 + 3600 * s, ts=t0 + 3630 * s)
man = run(mode="manual", start=t0 - 3600 * s, ts=t0 - 3570 * s)
eq("group_runs: service + agent merge, others stay apart", 3, len(m.group_runs([svc, agent, svc2, man])))
tx = m.Tx(t0 + 10 * s, "pacman -Syu")
tx.pk = [("=", "foo", "1 -> 2")]
tx.done = True
items = m.build_items([tx], [svc, agent, svc2, man])
eq("build_items: newest first, severities", [3, 2, 0], [i.sev for i in items])
eq("build_items: the transaction got both runs", 2, len(items[1].runs))
eq("build_items: the tag of that entry", "service", m.tag_of(items[1]))
tx2 = m.Tx(t0, "pacman -S x")
tx2.pk = [("+", "x", "1")]
tx2.notes = [("warn", "warning: x")]
eq("build_items: a warning in pacman.log makes the entry yellow", 2, m.build_items([tx2], [])[0].sev)

# ---- two transactions in one run: one entry, the run log once
two_a, two_b = m.Tx(t0 + 5 * s, "pacman -Su"), m.Tx(t0 + 25 * s, "pacman -U x")
two_a.pk, two_b.pk = [("=", "foo", "1 -> 2")], [("=", "bar", "1 -> 2")]
two = m.build_items([two_b, two_a], [svc, agent])
eq("one run = one entry", 1, len(two))
eq("its transactions, oldest first", [two_a, two_b], two[0].txs)
eq("summed counts in the list", ("=2", "p="), m.left_segments(two[0])[6])
two_doc = [t for t, _ in m.build_doc(two[0], 200, NS(run_log=lambda r: ("ok", ["LINE " + r.mode])))]
eq("each run log once", (1, 1), (two_doc.count("LINE service"), two_doc.count("LINE agent")))

# ---- snapper numbers of a transaction
with tempfile.TemporaryDirectory() as d:
    path = os.path.join(d, "pacman.log")
    with open(path, "w") as f:
        for body in ("[PACMAN] Running 'pacman -Su'", "[ALPM] running '05-snap-pac-pre.hook'...",
                     "[ALPM-SCRIPTLET] ==> root: 1807", "[ALPM] transaction started", "[ALPM] upgraded foo (1-1 -> 2-1)",
                     "[ALPM] transaction completed", "[ALPM] running 'zz-snap-pac-post.hook'...",
                     "[ALPM-SCRIPTLET] ==> root: 1808"):
            f.write("[2026-01-01T10:00:00+0100] %s\n" % body)
    eq("parse_pacman: snapper numbers", {"root": (1807, 1808)}, m.parse_pacman(path)[0][0].snaps)
    snap_doc = m.build_doc(m.build_items(m.parse_pacman(path)[0], [])[0], 200, NS(run_log=None))
    eq("snapper: the clickable line", [("changes: root 1807..1808  [d]", "link")], [snap_doc[i] for i in snap_doc.snaps])
    eq("snapper: its numbers", [("root", 1807, 1808)], list(snap_doc.snaps.values()))

# ---- viewer: VIEWER (a file), then PAGER (stdin), then less
def sh_(cmd):
    return (["sh", "-c", cmd], False)


def file_(cmd):
    return (["sh", "-c", cmd + ' "$1"', "aau-view"], True)


for env_, want_ in (({}, (["less"], False)), ({"PAGER": "less"}, (["less"], False)), ({"PAGER": "cat -v"}, sh_("cat -v")),
                    ({"VIEWER": "sort -u", "PAGER": "cat"}, file_("sort -u")),
                    ({"VIEWER": "cat -"}, sh_("cat -")),
                    ({"VIEWER": "no-such-pager-aau", "PAGER": "cat"}, sh_("cat")),
                    ({"VIEWER": "'", "PAGER": ""}, (["less"], False))):
    with patch.dict(os.environ, env_):
        for k_ in ("VIEWER", "PAGER"):
            if k_ not in env_:
                os.environ.pop(k_, None)
        eq("viewer %r" % env_, want_, m.pager_argv())

# a viewer that ignores stdin (like a new terminal window) still gets the text
with tempfile.TemporaryDirectory() as d:
    out_ = os.path.join(d, "out")
    with patch.dict(os.environ, {"VIEWER": "cp -t %s --" % d}), patch("builtins.input"), patch("builtins.print"):
        m.show_text("changed files\n")
    eq("viewer gets a file", ["changed files\n"],
       [open(os.path.join(d, n_)).read() for n_ in os.listdir(d) if n_.startswith("aau-")])

# ---- runs without a history line (still going, or killed)
with tempfile.TemporaryDirectory() as d:
    fresh_n, old_n, done_n = "aau-20260101-100000-11.log", "aau-20260101-090000-10.log", "aau-20260101-080000-9.log"
    for n_ in (fresh_n, old_n, done_n):
        with open(os.path.join(d, n_), "w") as f:
            f.write("x")
    t_ = (dt.datetime.now() - dt.timedelta(hours=2)).timestamp()
    for n_ in (old_n, done_n):
        os.utime(os.path.join(d, n_), (t_, t_))
    with patch.object(m, "run_alive", return_value=False):
        eq("unrecorded_runs: interrupted = unfinished at once", [False, False],
           [r.running for r in m.unrecorded_runs([d], {(d, done_n)})])
    eq("run_alive: the PID now belongs to something else", False, m.run_alive("aau-20260101-100000-%d.log" % os.getpid()))
    eq("run_alive: no such PID", False, m.run_alive("aau-20260101-100000-999999999.log"))
    alive_ = patch.object(m, "run_alive", return_value=None)   # the names below carry made-up PIDs
    alive_.start()
    got = {r.lg: r for r in m.unrecorded_runs([d], {(d, done_n)})}
    eq("unrecorded_runs: a recorded log is skipped", sorted([fresh_n, old_n]), sorted(got))
    eq("unrecorded_runs: fresh = running", (True, False), (got[fresh_n].running, got[fresh_n].unfinished))
    eq("unrecorded_runs: old = unfinished", (False, True), (got[old_n].running, got[old_n].unfinished))
    eq("unrecorded_runs: mode", "manual", got[fresh_n].mode)
    with open(os.path.join(d, fresh_n), "w") as f:
        f.write("aau --agent-run: user part of a service round\n")
    eq("unrecorded_runs: a log of the agent is not a manual run", "agent",
       {r.lg: r for r in m.unrecorded_runs([d], {(d, done_n)})}[fresh_n].mode)
    eq("run_sev running", 1, m.run_sev(got[fresh_n]))
    eq("run_sev unfinished", 2, m.run_sev(got[old_n]))
    eq("run_info running", ("running...", "warn"), m.run_info([got[fresh_n]]))
    eq("run_info unfinished", ("unfinished", "warn"), m.run_info([got[old_n]]))
    alive_.stop()

# ---- history.log: the AppImage column is the 11th field; older lines (10 fields) mean 0
with tempfile.TemporaryDirectory() as d, patch.object(m, "USER_STATE", d), patch.object(m, "SVC_STATE", d):
    lg1, lg2, lg3 = ("aau-20260101-%s0000-%d.log" % (h, i) for i, h in ((1, "10"), (2, "11"), (3, "12")))
    with open(os.path.join(d, "history.log"), "w") as f:
        f.write("2026-01-01 10:05:00\tmanual\t0\t0\t0\t0\t0\t-\t%s\t-\t2\n" % lg1)
        f.write("2026-01-01 11:05:00\tmanual\t0\t1\t0\t0\t0\t-\t%s\t-\n" % lg2)
        f.write("2026-01-01 12:05:00\tmanual\t0\t0\t0\t0\t0\t-\t%s\t-\tx\n" % lg3)
    got = {r.lg: r for r in m.load_runs()[0]}
    eq("load_runs: AppImage column", 2, got[lg1].ai)
    eq("load_runs: a line from before the column", (1, 0), (got[lg2].repo, got[lg2].ai))
    eq("load_runs: junk in the AppImage column = 0", 0, got[lg3].ai)
    eq("run_info: a run with only AppImage updates", ("ai2", "add"), m.run_info([got[lg1]]))

# ---- left pane layout: fitted to the longest entry, with a minimum and a cap
it_ = NS(ts=t0, sev=1, txs=[], runs=[run(mode="manual")])
eq("list_layout: one short entry", (3, 35), m.list_layout([it_], 200))
eq("list_layout: empty list", (3, 30), m.list_layout([], 100))
eq("list_layout: capped at half of the screen (but not below the minimum)", 30, m.list_layout([it_], 40)[1])

# ---- names, flags, identity
eq("mode_name", ("aau", "service", "agent"), (m.mode_name("manual"), m.mode_name("service"), m.mode_name("agent")))
txf = m.Tx(t0, "pacman -Syu")
txf.pk = [("=", "foo", "1 -> 2")]
txf.done = True
ti = m.build_items([txf], [run(rc=1, start=t0 - 5 * s, ts=t0 + 20 * s)])[0]
eq("left_segments: no run note next to a transaction", ("-0", "dim"), m.left_segments(ti)[-1])
eq("ident of a transaction", ("tx", t0, 0), m.ident(ti))

# ---- repeats collapse into one entry (the newest); different results stay apart
reps = [run(rc=1, start=t0 + 3600 * n * s, ts=t0 + 3600 * n * s + 30 * s) for n in (0, 1, 2)]
reps.append(run(rc=3, start=t0 + 3 * 3600 * s, ts=t0 + 3 * 3600 * s + 30 * s))
ritems = m.build_items([], reps)
eq("build_items: four entries before collapsing", 4, len(ritems))
rcol = m.collapse(ritems)
eq("collapse: needs-you stays, the three failed ones merge", [(3, 1), (4, 3)], [(i.sev, i.count) for i in rcol])
eq("collapse: the originals are untouched", [1, 1, 1, 1], [i.count for i in ritems])
eq("collapse: the representative is the newest", ritems[1].ts, rcol[1].ts)
eq("collapse: the merged ones are kept", 2, len(rcol[1].older))
eq("ident of a run entry", ("run", "x"), m.ident(ritems[0]))
eq("left_segments: repeat count", (" \u00d73", "dim"), m.left_segments(rcol[1])[-1])

# ---- visible: collapsing, source filter, search
dv = NS(items=ritems, collapsed=rcol)
eq("visible: collapsed", 2, len(m.visible(dv, 0, "", 0, True)))
eq("visible: every entry", 4, len(m.visible(dv, 0, "", 0, False)))
eq("visible: source filter (service / aau)", (4, 0),
   (len(m.visible(dv, 0, "", 1, False)), len(m.visible(dv, 0, "", 2, False))))
rq = run(rc=3, start=t0, ts=t0 + 30 * s)
rq.stop = "waiting for foo"
qi = m.build_items([], [rq])
dq = NS(items=qi, collapsed=qi, run_log=lambda r: ("ok", ["Error: Boom here"]))
eq("search: the stop reason", 1, len(m.visible(dq, 0, "FOO", 0, False)))
eq("search: the log text", 1, len(m.visible(dq, 0, "boom", 0, False)))
eq("search: no match", 0, len(m.visible(dq, 0, "zzz", 0, False)))
eq("search: a query turns collapsing off", 4, len(m.visible(NS(items=ritems, collapsed=rcol,
   run_log=lambda r: ("ok", ["e"])), 0, "e", 0, True)))

# ---- undo (aau --rollback): numbering, cache and repository checks, the mark in the list
eq("parse_pacman: rollback numbers (the newest completed transaction is 1)", [2, 0, 1], [t.rbn for t in txs])
foo = ("upgraded", "foo", "1.0-1", "1.1-1")
bar = ("installed", "bar", "2.0-1", "")
eq("rollback_check: old version is available", (True, []),
   m.rollback_check(txs[0], {foo: (0, "1.1-1"), bar: (0, "2.0-1")}))
eq("rollback_check: old version missing", (False, ["foo 1.0-1 has no package source available"]),
   m.rollback_check(txs[0], {foo: (3, "1.1-1"), bar: (0, "2.0-1")}))
eq("rollback_check: not completed", None, m.rollback_check(txs[1], {}))
tx_i = m.Tx(t0, "pacman -S x")
tx_i.pk, tx_i.done, tx_i.rbn = [("+", "x", "1-1")], True, 1
entry = ("installed", "x", "1-1", "")
eq("rollback_check: an unchanged install can be undone", (True, []), m.rollback_check(tx_i, {entry: (0, "1-1")}))
eq("rollback_check: a later version blocks rollback", (False, ["x changed since the transaction (installed now: 2-1)"]),
   m.rollback_check(tx_i, {entry: (1, "2-1")}))
eq("rollback_check: an already absent install is a no-op", None,
   m.rollback_check(tx_i, {entry: (2, "absent")}))
tx_r = m.Tx(t0, "pacman -R baz")
tx_r.pk, tx_r.done, tx_r.rbn = [("-", "baz", "1.0-1")], True, 1
entry = ("removed", "baz", "1.0-1", "")
eq("rollback_check: a removal with a package source", (True, []), m.rollback_check(tx_r, {entry: (0, "absent")}))
eq("rollback_check: a removal without a package source", (False, ["baz 1.0-1 has no package source available"]),
   m.rollback_check(tx_r, {entry: (3, "absent")}))
tx_n = m.Tx(t0, "pacman -S x")
tx_n.pk, tx_n.done, tx_n.rbn = [("=", "x", "1-1")], True, 1
eq("rollback_check: a plain reinstall has nothing to undo", None, m.rollback_check(tx_n, {}))
tx_i.rb = (True, [])
it_u = NS(ts=t0, sev=1, txs=[tx_i], runs=[])
eq("undoable: yes", True, m.undoable(it_u))
eq("left_segments: the undo mark", (m.UNDO, "ok"), m.left_segments(it_u)[4])
eq("left_segments: no mark without a transaction", (" ", "ok"), m.left_segments(it_)[4])

# ---- dependency verdict and undo colors
tx_k = m.Tx(t0, "pacman -Syu")
tx_k.pk, tx_k.done, tx_k.rbn, tx_k.rb = [("=", "example-lib", "1-1 -> 2-1")], True, 9, (True, [])
it_p = NS(ts=t0, sev=1, txs=[tx_k], runs=[])
tx_k.rbk = "partial"
tx_k.rbwhy = ["repository package metadata unavailable"]
eq("incomplete dependency check = yellow", (m.UNDO, "warn"), m.left_segments(it_p)[4])
eq("dependency uncertainty is shown", True,
   any("repository package metadata unavailable" in text for text, _ in m.build_doc(it_p, 400, None)))
tx_k.rbk = "clean"
eq("passed dependency check = green despite later transactions", (m.UNDO, "ok"), m.left_segments(it_p)[4])
tx_k.rb = False, ["dependency conflict"]
eq("failed dependency check hides the undo mark", (" ", "ok"), m.left_segments(it_p)[4])

with tempfile.TemporaryDirectory() as d:
    loc = os.path.join(d, "local")
    os.makedirs(loc)
    with open(os.path.join(loc, "ALPM_DB_VERSION"), "w") as f:
        f.write("9\n")
    for pkg, ver, section in [
        ("example-lib", "2-1", "%PROVIDES%\nexample.so=1-64\n\n"),
        ("example-app", "1-1", "%DEPENDS%\nexample-lib\nexample.so=1-64\n\n"),
    ]:
        path = os.path.join(loc, pkg + "-" + ver)
        os.mkdir(path)
        with open(os.path.join(path, "desc"), "w") as f:
            f.write("%%NAME%%\n%s\n\n%%VERSION%%\n%s\n\n%s" % (pkg, ver, section))
        open(os.path.join(path, "files"), "w").close()
    with patch.dict(os.environ, {"AAU_LOGS_DBPATH": d}):
        alpm = m.alpm_handle()
        if alpm is not None:
            for provided, expected in (("1-64", 0), ("0-64", 1)):
                archive = os.path.join(d, "example-lib-1-1-any.pkg.tar")
                metadata = ("pkgname = example-lib\npkgver = 1-1\narch = any\nsize = 1\nbuilddate = 1\npkgdesc = Test library\n"
                            "provides = example.so=" + provided + "\n").encode()
                with tarfile.open(archive, "w") as tar:
                    info = tarfile.TarInfo(".PKGINFO")
                    info.size = len(metadata)
                    tar.addfile(info, io.BytesIO(metadata))
                    payload = tarfile.TarInfo("usr/share/example-lib")
                    payload.size = 1
                    tar.addfile(payload, io.BytesIO(b"x"))
                status, reasons = m.check_rollback_dependencies(alpm, [archive], [])
                eq("libalpm checks the restored library provider " + provided, expected, status)
                if expected:
                    eq("libalpm names the unmet requirement", True,
                       any("example.so=1-64" in text for text in reasons))

# ---- notifications view (Tab): parsing, loading, compact layout
NOTIF = ("2026-01-01 10:00:00\tnormal\tsent\taau: notice\tline one\x1eline two\n"
         "2026-01-02 10:00:00\tcritical\tthrottled\taau: failed\tboom\n"
         "garbage\n"
         "bad-date\tnormal\tsent\tx\ty\n")
ns = m.parse_notifications(NOTIF)
eq("parse_notifications: two valid entries", 2, len(ns))
eq("parse_notifications: body lines", ["line one", "line two"], ns[0].body)
eq("parse_notifications: state and urgency", ("throttled", "critical"), (ns[1].state, ns[1].urg))
ndoc = m.notif_doc(list(reversed(ns)), 80)
eq("notif_doc: critical header is red", "err", ndoc[0][1])
eq("notif_doc: the text follows its header", "    boom", ndoc[1][0])
eq("notif_doc: a blank line between entries", ("", "norm"), ndoc[2])
eq("notif_doc: a sent normal header is cyan", "sep", ndoc[3][1])
eq("notif_doc: body lines are indented", "    line one", ndoc[4][0])
eq("notif_doc: empty list explains itself", "dim", m.notif_doc([], 80)[0][1])
filtered = NS(ts=dt.datetime(2026, 1, 3), urg="normal", state="filtered", title="hidden", body=[])
eq("notif_doc: filtered entries are dim", "dim", m.notif_doc([filtered], 80)[0][1])
with tempfile.TemporaryDirectory() as d:
    old_state = m.USER_STATE
    m.USER_STATE = d
    now_s = dt.datetime.now().strftime("%Y-%m-%d %H:%M:%S")
    with open(os.path.join(d, "notifications.log"), "w") as f:
        f.write("2020-01-01 00:00:00\tnormal\tsent\told\tx\n")
        f.write("%s\tnormal\tfiltered\thidden\tbody\n" % now_s)
        f.write("%s\tnormal\tsent\tnew\tbody\n" % now_s)
    got, lerr = m.load_notifications(90)
    eq("load_notifications: only the period, no error", (["new"], None), ([n.title for n in got], lerr))
    got, lerr = m.load_notifications(90, True)
    eq("load_notifications: all includes filtered entries", (["new", "hidden"], None),
       ([n.title for n in got], lerr))
    m.USER_STATE = os.path.join(d, "nope")
    eq("load_notifications: a missing file is not an error", ([], None), m.load_notifications(90))
    m.USER_STATE = old_state

screen = Mock()
screen.getmaxyx.return_value = (12, 80)
screen.getch.return_value = ord("q")
long_list = [NS(ts=dt.datetime(2026, 1, 1), urg="normal", state="sent", title="n", body=["text"])] * 10
with patch.object(m, "S", dict.fromkeys(("title", "dim", "key", "warn", "sep", "err"), 0)), \
     patch.object(m, "load_notifications", return_value=(long_list, None)):
    m.notifications_view(screen, 90)
drawn = {c.args[0]: c.args[2] for c in screen.addnstr.call_args_list if c.args[1] == 0}
eq("notifications view: a rule above the status line", "─" * 79, drawn.get(10))
eq("notifications view: the text stops above the rule", 9,
   max(c.args[0] for c in screen.addnstr.call_args_list if c.args[1] == 1))

# A pending pacman check must not delay the first render or notifications.
released = Event()
tx_i.ts = dt.datetime.now()
tx_i.log_ts = "test transaction"
tx_i.rb = None

def delayed_rollback(_):
    released.wait(3)
    return {tx_i: {("installed", "x", "1-1", ""): (0, "1-1", "")}}

with patch.object(m, "parse_pacman", return_value=([tx_i], None)), patch.object(m, "load_runs", return_value=([], [])), \
     patch.object(m, "rollback_package_states", side_effect=delayed_rollback), \
     patch.object(m, "rollback_dependencies", return_value=(0, [])):
    data = m.Data(90, background=True)
    eq("logs can render while rollback checks are pending", False, data.apply_rollback())
    released.set()
    eq("background rollback check finishes", True, data.rollback_ready.wait(3))
    eq("completed rollback check updates the transaction", True, data.apply_rollback())
    eq("rollback mark remains available", (True, []), tx_i.rb)

# Auto-refresh keeps the established color until the next verdict replaces it.
fresh_tx = m.Tx(tx_i.ts, tx_i.cmd)
fresh_tx.pk, fresh_tx.done, fresh_tx.rbn, fresh_tx.log_ts = tx_i.pk, True, 2, tx_i.log_ts
released.clear()

def changed_rollback(_):
    released.wait(3)
    return {fresh_tx: {("installed", "x", "1-1", ""): (1, "2-1", "")}}

with patch.object(m, "parse_pacman", return_value=([fresh_tx], None)), patch.object(m, "load_runs", return_value=([], [])), \
     patch.object(m, "rollback_package_states", side_effect=changed_rollback):
    fresh = m.Data(90, background=True)
    fresh.retain_rollback_marks(data)
    eq("pending refresh keeps the previous undo color", ((True, []), "clean"), (fresh_tx.rb, fresh_tx.rbk))
    released.set()
    eq("refreshed rollback check finishes", True, fresh.rollback_ready.wait(3))
    fresh.apply_rollback()
    eq("changed package state replaces the old mark", (False, ""), (fresh_tx.rb[0], fresh_tx.rbk))

with patch.object(m.curses, "curs_set"), patch.object(m, "init_styles"), \
     patch.object(m, "notifications_view", return_value=True), patch.object(m, "Data") as load_history:
    m.ui(Mock(), 1, mouse=False, start_notifications=True)
    eq("closing notifications never loads transaction history", False, load_history.called)

# ---- AUR tab: live versions, remaining cooldown, service start without waiting
real_settings = m.ab_settings
m.ab_settings = lambda: None   # the rows of the service alone, whatever is installed here
with tempfile.TemporaryDirectory() as d, patch.object(m, "SVC_STATE", d):
    with open(os.path.join(d, "ab-status.tsv"), "w") as f:
        f.write("a-git\ta-git\t1\t1-1\tnote\tcooling down\t200000\nb\tb\t1\t1-1\tok\t\nc\tc\t1\t1-1\tok\t\n")
    answer = NS(stdout="a-git 1-1\nb 2-1\n", stderr="error: package 'c' was not found\n", returncode=1)
    with patch.object(m.subprocess, "run", return_value=answer):
        rows = {r["name"]: r for r in m.ab_load()[0]}
    eq("AUR: remaining cooldown", "1d 1h left · cooling down", m.ab_reason(rows["a-git"], 200000 - 90000))
    eq("AUR: updated by hand", ("2-1", "↑ updated"), (rows["b"]["version"], m.ab_state(rows["b"])[0]))
    eq("AUR: removed by hand", "– removed", m.ab_state(rows["c"])[0])
    with patch.object(m.subprocess, "run", side_effect=FileNotFoundError):
        eq("AUR: no pacman keeps the recorded versions", ["1-1"] * 3, [r["version"] for r in m.ab_load()[0]])
with patch.object(m.subprocess, "run", return_value=NS(returncode=0, stderr="")) as run:
    eq("AUR: service start", (True, "service started"), m.service_start())
    eq("AUR: service start does not wait", True, "--no-block" in run.call_args.args[0])

# ---- AUR tab: local packages and the details window
rows = m.ab_parse("mine\tmine\t1\t1-1\tlocal\tnot in the AUR\nok\tok\t1\t1-1\tok\t\n")
eq("AUR: local packages come last", ["ok", "mine"], [r["name"] for r in rows])
eq("AUR: local state", "⌂ local", m.ab_state(rows[1])[0])
eq("AUR: a rebuilt local package stays local", "⌂ local", m.ab_state(dict(rows[1], was="0-1"))[0])
doc = m.ab_detail_doc(rows[0], "\nok (ok)\n    +new\x1b[31m\n    -old\n", "", 60, 0)
eq("AUR details: diff colors, no escapes", [("    +new", "add"), ("    -old", "err")], doc[-2:])
def row(code, reason, **more):
    return dict(name="p", base="p", when="1", version="1-1", code=code, reason=reason, until=0, **more)


eq("AUR: accept only where it helps", ["a", "a", "a", "a", "", "", ""],
   [m.ab_can(row(*x)) for x in (("refused", "maintainer a -> b"), ("refused", "recipe function changed: build"),
    ("note", "no baseline: update p once"), ("refused", "recipe files changed"),
    ("refused", "aur-scan did not pass (log: x)"),
    ("refused", "changed config file(s): ./etc/a"), ("ok", ""))])
eq("AUR: retry only after a failed build", ["t", "t", "t", "", ""],
   [m.ab_can(row("note", why)) for why in ("build failed (log ab-p.log)", "stopped by the build time limit of 2 h",
    "the last build failed less than 6 h ago", "cooling down", "retry allowed: waits for the service")])
eq("AUR: nothing to do on a row updated by hand", "", m.ab_can(row("refused", "maintainer a -> b", was="0-1")))
eq("AUR: scan finding opens the scan log", "ab-scan-p.log", m.ab_log_name(row("refused", "aur-scan did not pass"))[0])
eq("AUR: u only when something can be updated", [False, False, True, True],
   [m.ab_has_update(row(*x)) for x in (("ok", ""), ("local", ""), ("note", "cooling down"), ("refused", "maintainer a -> b"))])
eq("AUR: a config refusal says manual update first", "press U to update by hand: changed config file(s): ./etc/a",
   m.ab_reason(row("refused", "changed config file(s): ./etc/a"), 0))
with tempfile.TemporaryDirectory() as d, patch.object(m, "SVC_STATE", d), \
     patch.object(m.subprocess, "run", side_effect=FileNotFoundError):
    r = row("refused", "changed config file(s): ./etc/a")
    eq("AUR: no diff, no d", False, m.ab_has_diff(r))
    with open(os.path.join(d, "ab-p.confdiff"), "w") as f:
        f.write("x\n")
    eq("AUR: d with a diff, not on a current package", [True, False], [m.ab_has_diff(r), m.ab_has_diff(row("ok", ""))])
    with open(os.path.join(d, "ab-status.tsv"), "w") as f:
        f.write("p\tp\t1\t1-1\tnote\tthe last build failed less than 6 h ago\n")
    loaded = m.ab_load()[0][0]
    eq("AUR: the pause keeps the config refusal", ("✗ refused", ""), (m.ab_state(loaded)[0], m.ab_can(loaded)))
stale = row("refused", "recipe variable changed: x - the baseline was NOT refreshed, so updates of it will be refused")
eq("AUR: a current package with an old baseline offers accept, not u", ("a", False, "review the recipe (A), then run the service (B)"),
   (m.ab_can(stale), m.ab_has_update(stale), m.ab_state(stale)[2]))
for key, answer in (("\n", True), ("\x1b", False)):
    with patch.object(m, "Box"), patch.object(m, "draw_buttons"), patch.object(m, "box_input", return_value=(key, None, None)):
        screen = Mock()
        screen.getmaxyx.return_value = (24, 80)
        eq("AUR: refresh window, key %r" % key, answer, m.ab_ask_refresh(screen, lambda: None))
with tempfile.TemporaryDirectory() as d, patch.object(m, "SVC_STATE", d):
    failed = row("note", "build failed (log ab-p.log)")
    found = row("refused", "aur-scan did not pass (log: /var/lib/aau/ab-scan-p.log)")
    eq("AUR: no log, no L", ["press T to retry: build failed", "press Enter for details: aur-scan did not pass",
                             "retry (T) and run the service (B)", "see the details (Enter), or update yourself (U)", ""],
       [m.ab_reason(failed, 0), m.ab_reason(found, 0), m.ab_state(failed)[2], m.ab_state(found)[2],
        m.ab_log_file(row("ok", ""))])
    for name in ("ab-p.log", "ab-scan-p.log"):
        open(os.path.join(d, name), "w").close()
    logs = tempfile.TemporaryDirectory()
for name in ("ab-p.log", "ab-scan-p.log", "ab-scan-x.log"):
    open(os.path.join(logs.name, name), "w").close()
with patch.object(m, "SVC_STATE", os.path.join(logs.name, "none")):
    eq("AUR: no log, no L in the texts",
       ["press T to retry: build failed", "press Enter for details: aur-scan did not pass",
        "retry (T) and run the service (B)", "see the details (Enter), or update yourself (U)"],
       [m.ab_reason(row("note", "build failed (log ab-p.log)"), 0), m.ab_reason(row("refused", "aur-scan did not pass"), 0),
        m.ab_state(row("note", "build failed"))[2], m.ab_state(row("refused", "aur-scan did not pass"))[2]])
with_logs = patch.object(m, "SVC_STATE", logs.name)
with_logs.start()
eq("AUR: the list names the keys, not commands",
       ["press A to review, then B: recipe variable changed: x", "press A to review, then B: no accepted recipe yet",
        "press A to review, then B: recipe function changed: f", "press L for the log, T to retry: build failed",
        "press L for the scan log: aur-scan did not pass", "cooling down"],
       [m.ab_reason(row(*x), 0) for x in (
           ("refused", "recipe variable changed: x (after reviewing, update with aau or use aau --accept-aur ne)"),
           ("note", "no baseline: update p once by hand with aau, or use aau --accept-aur p"),
           ("refused", "recipe function changed: f - the baseline was NOT refreshed, so upda"),
           ("note", "build failed (log ab-p.log)"), ("refused", "aur-scan did not pass (log: /var/lib/aau/ab-scan-p.log)"),
           ("note", "cooling down"))])
with_logs.stop()
with patch.object(m, "Box"), patch.object(m, "draw_buttons"), \
     patch.object(m, "box_input", return_value=(None, ("outside",), None)):
    screen = Mock()
    screen.getmaxyx.return_value = (24, 80)
    eq("AUR: a click outside closes the windows", (False, ""),
       (m.ab_ask_refresh(screen, lambda: None), m.ab_details(screen, row("ok", ""), lambda: None)))
def arow(name, code, why):
    return {"name": name, "base": name, "when": "0", "version": "1-1", "code": code, "reason": why, "until": 0}


age_now = 2_000_000_000
eq("AUR age: compact elapsed time and missing dates", ["—", "—", "<1h", "3h", "12d", "1y"],
   [m.ab_age(built, age_now) for built in
    (None, age_now + 1, age_now, age_now - 10800, age_now - 12 * 86400, age_now - 365 * 86400)])
db = Mock()
db.get_pkg.side_effect = {"old": NS(name="old", version="1-1", builddate=age_now - 10800),
                          "gone": None, "unknown": NS(name="unknown", version="1-1", builddate=0)}.get
with patch.object(m, "alpm_handle", return_value=(NS(error=ValueError), NS(get_localdb=lambda: db))) as handle:
    eq("AUR age: read installed builds and skip unavailable dates", {"old": ("1-1", age_now - 10800)},
       m.ab_build_metadata({"old", "gone", "unknown"}))
    eq("AUR age: use one local database handle", 1, handle.call_count)
with patch.object(m, "alpm_handle", return_value=None):
    eq("AUR age: no libalpm metadata", {}, m.ab_build_metadata({"old"}))
with patch.object(m.time, "strftime", return_value="2033-05-18 00:33:20 UTC"):
    doc = m.ab_detail_doc(dict(arow("old", "manual", ""), builddate=age_now), None, "", 80, age_now)
    eq("AUR details: show the exact build date for a manual package", True,
       ("Built:     2033-05-18 00:33:20 UTC", "dim") in doc)

for width, heading, value in ((80, True, "3h"), (70, False, "Age 3h")):
    drawn = []
    screen = Mock()
    screen.getmaxyx.return_value = (24, width)
    with patch.object(m, "ab_load", return_value=([arow("old", "ok", "")], "")), \
         patch.object(m, "ab_build_metadata", side_effect=[{"old": ("1-1", age_now - 10800)},
                                                          {"old": ("2-1", age_now - 18000)}]), \
         patch.object(m, "lp_configured", return_value={}), patch.object(m, "service_running", return_value=False), \
         patch.object(m.time, "time", return_value=age_now), \
         patch.object(m, "read_key", side_effect=[ord("r"), ord("q")]), \
         patch.object(m, "tab_bar"), patch.object(m, "hint_line"), \
         patch.object(m, "put", side_effect=lambda *args: drawn.append(args[1:4])), \
         patch.object(m, "S", __import__("collections").defaultdict(int)):
        m.aur_view(screen)
    headers = {x: label for y, x, label in drawn if y == 3}
    expected = {0: "─" * (width - 1), 1: "Package", 27: "Status"}
    if heading:
        expected.update({43: "Age", 48: "Details"})
    eq(f"AUR: column headings in the separator at width {width}", expected, headers)
    labels = [label.strip() for _, _, label in drawn]
    eq("AUR age: the installed version has an age", True, value in labels)
    eq("AUR age: reload hides the age of a different version", True, ("—" if heading else "Age —") in labels)


states = [[arow("x", "refused", "aur-scan did not pass"), arow("y", "refused", "maintainer a -> b")],
          [arow("y", "refused", "maintainer a -> b"), arow("x", "note", "cooling down")]]
keys, opened, hints = [ord("R"), ord("l"), ord("q")], [], []
with patch.object(m, "ab_load", side_effect=[(r, "") for r in states]), \
     patch.object(m, "ab_log_file", return_value="x"), \
     patch.object(m, "service_running", return_value=False), \
     patch.object(m, "SVC_STATE", logs.name), \
     patch.object(m, "read_key", side_effect=lambda *_: keys.pop(0)), \
     patch.object(m, "ab_show_file", side_effect=lambda _, name: opened.append(name) or ""), \
     patch.object(m, "tab_bar"), patch.object(m, "put"), patch.object(m, "S", __import__("collections").defaultdict(int)), \
     patch.object(m, "hint_line", side_effect=lambda *a: hints.extend(a[3])):
    screen = Mock()
    screen.getmaxyx.return_value = (24, 80)
    m.aur_view(screen)
eq("AUR: a reload keeps the selected package", ["ab-x.log"], opened)
eq("AUR: l is named after the log it opens", True, ("l", "scan log") in hints)

# a package built before aau has no log: no L on the bar, and the key says so
keys, opened, hints, shown = [ord("l"), ord("q")], [], [], []
with patch.object(m, "ab_load", return_value=([arow("old", "ok", "")], "")), \
     patch.object(m, "service_running", return_value=False), \
     patch.object(m, "SVC_STATE", logs.name), \
     patch.object(m, "read_key", side_effect=lambda *_: keys.pop(0)), \
     patch.object(m, "ab_show_file", side_effect=lambda _, name: opened.append(name) or ""), \
     patch.object(m, "tab_bar"), patch.object(m, "put", side_effect=lambda *a: shown.append(a[3])), \
     patch.object(m, "S", __import__("collections").defaultdict(int)), \
     patch.object(m, "hint_line", side_effect=lambda *a: hints.extend(a[3])):
    screen = Mock()
    screen.getmaxyx.return_value = (24, 80)
    m.aur_view(screen)
eq("AUR: no log, no l", (False, [], True),
   (any(k == "l" for k, _ in hints), opened, "no log for this package" in shown))
# x on a removed local package by mouse: the second click on the hint answers the question of the first
def click_x():
    row_y, col = next((y, a) for y, areas in m.HITS.items() for a, _, code in areas if code == ord("x"))
    return 0, col, row_y, 0, m.curses.BUTTON1_PRESSED


keys, ran = [m.curses.KEY_MOUSE, ord("x"), m.curses.KEY_MOUSE, ord("x"), ord("q")], []
with patch.object(m, "ab_load", return_value=([dict(arow("mine", "lp-gone", ""), dir="/d")], "")), \
     patch.object(m, "lp_configured", return_value={}), patch.object(m, "lp_apply", side_effect=lambda rows, *_: rows), \
     patch.object(m, "service_running", return_value=False), patch.object(m, "SVC_STATE", logs.name), \
     patch.object(m, "read_key", side_effect=lambda *_: keys.pop(0)), patch.object(m, "get_mouse", side_effect=click_x), \
     patch.object(m.curses, "ungetch"), patch.object(m, "run_outside", side_effect=lambda _, cmd: ran.append(cmd[1:])), \
     patch.object(m, "tab_bar"), patch.object(m, "put"), patch.object(m, "S", __import__("collections").defaultdict(int)):
    screen = Mock()
    screen.getmaxyx.return_value = (24, 80)
    m.aur_view(screen)
eq("AUR: two clicks on x forget the directory", [["--local-remove", "mine"]], ran)
eq("AUR details: without the file", True,
   "next service run" in m.ab_detail_doc(rows[0], None, "missing", 80, 0)[-1][0])

# ---- AUR tab: every package from outside the repositories
cfg = {"aur": True, "auto": True, "pkgs": ["mangowm-git", "foo", "foo-bar", "x-svn"]}
eq("AUR lists: listed, glob, wrong list, not listed", [True, True, False, False],
   [m.ab_listed(n, cfg)[0] for n in ("mangowm-git", "foo-bar", "x-svn", "other")])
eq("AUR lists: the wrong list is named", True, "only -git" in m.ab_listed("x-svn", cfg)[1])
old = [arow("taken-off", "ok", ""), arow("foo", "ok", "")]
merged = m.ab_merge(old, {"foo": "1-1", "mangowm-git": "2-1", "paru": "3-1", "taken-off": "1-1"}, cfg)
eq("AUR merge: auto rows first, stale rows gone",
   [("mangowm-git", "new"), ("foo", "ok"), ("paru", "manual"), ("taken-off", "manual")],
   [(r["name"], r["code"]) for r in merged])
eq("AUR manual row: no accept, no diff, u works", ("", False, True),
   (m.ab_can(merged[2]), m.ab_has_diff(merged[2]), m.ab_has_update(merged[2])))
eq("AUR merge: auto-build off makes every row manual", {"manual"},
   {r["code"] for r in m.ab_merge(old, {"foo": "1-1"}, dict(cfg, auto=False))})
eq("AUR hint", ["", "auto-build is off: u updates by hand", "no package is checked: the service builds nothing"],
   [m.ab_hint(c) for c in (cfg, dict(cfg, auto=False), dict(cfg, pkgs=[]))])
with tempfile.TemporaryDirectory() as d, patch.object(m, "SVC_STATE", d), \
     patch.object(m, "ab_settings", return_value=cfg), patch.object(m, "ab_foreign", return_value={"paru": "3-1"}):
    eq("AUR: a list before the first service run", (["paru"], ""), (lambda r: ([x["name"] for x in r[0]], r[1]))(m.ab_load()))
with patch.object(m, "ab_settings", return_value=dict(cfg, aur=False, master=False)):
    eq("AUR off", ([], "AUR / local package support is off (General)"), m.ab_load())
with patch.object(m, "config_value", side_effect={"aur.master": "yes", "aur.enable": "no", "aur.enable@service": "yes",
                                                  "ab.enable": "yes", "ab.pkgs": "a b:strict"}.get):
    eq("AUR settings", {"master": True, "aur": True, "auto": True, "pkgs": ["a", "b"]}, real_settings())

hand = [arow(n, "manual", "") for n in ("mine", "theirs", "grabbed", "unknown")]
kinds = m.ab_classify(hand, {"grabbed": "local"}, {"mine": False, "theirs": True, "grabbed": True})
eq("AUR origin: local, in the AUR, taken over, not known",
   {"mine": "own", "theirs": "manual", "grabbed": "taken", "unknown": "outside"}, {r["name"]: r["code"] for r in kinds})
eq("AUR origin: u only where it can help", [False, True, False, True],
   [m.ab_has_update(r) for r in sorted(kinds, key=lambda r: ["mine", "theirs", "grabbed", "unknown"].index(r["name"]))])
eq("AUR origin: a later answer replaces an open one", ["own"],
   [r["code"] for r in m.ab_classify(m.ab_classify([arow("x", "manual", "")], {}, {}), {}, {"x": False})])

rows_ = [arow("mine", "own", ""), arow("other", "manual", "")]
eq("local: a directory gives the row its state", [("mine", "lp-commits", True), ("other", "manual", True)],
   [(r["name"], r["code"], m.ab_has_update(r)) for r in m.lp_apply(rows_, {"mine": "/srv/mine"}, {"mine": ("commits", "new")})])
eq("local: an older PKGBUILD is shown, u stays", [("! older", True)],
   [(m.ab_state(r)[0], m.ab_has_update(r)) for r in m.lp_apply(rows_[:1], {"mine": "/srv/mine"}, {"mine": ("older", "old")})])
row_ = m.lp_apply(rows_[:1], {"mine": "/srv/mine"}, None)[0]
lbrow = dict(name="mine", base="mine", when="1", version="1-1", until=0, code="note",
             reason="local recipe: not reviewed yet (aau --accept-aur mine)")
kept = m.lp_apply([lbrow], {"mine": "/srv/mine"}, {"mine": ("commits", "x")})[0]
eq("local build: a missing review stays visible, a accepts", ("note", "… waiting", "a", "/srv/mine"),
   (kept["code"], m.ab_state(kept)[0], m.ab_can(kept), kept["dir"]))
kept = m.lp_apply([dict(lbrow, code="refused", reason="local recipe changed since your review: PKGBUILD")],
                  {"mine": "/srv/mine"}, None)[0]
eq("local build: a changed recipe is refused", ("✗ refused", "a"), (m.ab_state(kept)[0], m.ab_can(kept)))
eq("local build: a quiet row shows the folder's state", "lp-commits",
   m.lp_apply([dict(lbrow, code="ok", reason="accepted recipe, unreviewed source")],
              {"mine": "/srv/mine"}, {"mine": ("commits", "x")})[0]["code"])
eq("local: checking is said, not a state", "… checking", m.ab_state(row_)[0])
eq("local: the directory is in the details", True,
   "directory: /srv/mine" in [t for t, _ in m.ab_detail_doc(row_, None, "", 80, 0)])
eq("local: a long directory keeps its end", "…g/mine", m.lp_short("/srv/very/long/mine", 7))
git_ = [arow("a-git", "manual", ""), arow("b", "manual", "")]
eq("-git: waits, then says what the source has; other rows stay", [("… checking", "✎ manual"), ("↑ commits", "✎ manual")],
   [tuple(m.ab_state(r)[0] for r in sorted(m.vc_apply(git_, got), key=lambda r: r["name"]))
    for got in (None, {"a-git": ("commits", "new")})])
eq("local: before the answer u waits", [False], [m.ab_has_update(r) for r in m.lp_apply(rows_[:1], {"mine": "/srv/mine"}, None)])
eq("local: no answer is not an endless check", [("? commits", True)],
   [(m.ab_state(r)[0], m.ab_has_update(r)) for r in m.lp_apply(rows_[:1], {"mine": "/srv/mine"}, {})])
gone_ = m.lp_apply([], {"mine": "/srv/mine"}, {"mine": ("gone", "not installed")})[0]
eq("local: a removed package is grey, not an error", ("– not installed", "dim", True, ""),
   m.ab_state(gone_)[:2] + (m.ab_has_update(gone_), m.ab_reason(gone_, 0)))
eq("local: a directory has its row even when the list has not", [("gone", "lp-error")],
   [(r["name"], r["code"]) for r in m.lp_apply([], {"gone": "/srv/gone"}, {"gone": ("error", "not installed")})])
lines = [t for t, _, _ in m.status_items(m.status_parse("local\tmine\trebuild\tlibraries changed\nlocal\tok\tok\t\nend\n"), 1)
         if t.strip().startswith("! local")]
eq("status: only local packages that need something", 1, len(lines))
records = m.status_parse("local\tmine\tcommits\tnew commits in the source\nend\n")
for until, want in ((200, ["  local mine: new commits in the source, cooling down"]), (0, ["  ! local mine: new commits in the source"])):
    with patch.object(m.aau_warnings, "cooldown_until", return_value=until):
        got = [t for t, _, _ in m.status_items(records, 100) if "local mine" in t]
    eq("status: local commits, cooling down until %d" % until, want, [t[:len(want[0])] for t in got])
with tempfile.TemporaryDirectory() as d:
    with open(os.path.join(d, "ab-status.tsv"), "w") as f:
        f.write("mine\tmine\t1\t1-1\tok\tx\t200\nbad\tbad\t1\t1-1\trefused\tx\t200\n")
    eq("cooldown of a package", [200, 0, 0], [m.aau_warnings.cooldown_until(n, d) for n in ("mine", "bad", "other")])

# ---- tab Status
with patch.dict(m.AUR_TAB, on=True):   # an earlier UI run may have read aur.master = no of an installed aau
    eq("tabs: order, short names on 50 columns", ("Status", "AUR/Local", "Log", "aur"),
       (m.tab_names(80)[0], m.tab_names(80)[4], m.tab_names(50)[1], m.tab_hit(50, m.tab_spans(50)[4][0])))
with patch.dict(m.AUR_TAB, on=False):
    eq("tabs: no AUR/Local without the support", (4, "", "logs"),
       (len(m.tab_names(80)), m.tab_key(ord("5")), m.tab_key(ord("2"))))
with patch.object(m, "ab_settings", return_value={"master": True, "aur": False, "auto": False, "pkgs": []}), \
     patch.object(m, "ab_foreign", return_value={"mine": "1-1"}):
    eq("AUR off in both modes: still listed, u does nothing", [("off", False)],
       [(r["code"], m.ab_has_update(r)) for r in m.ab_load()[0]])
off = "\n".join(t for t, _, _ in m.status_items(m.status_parse("rebuild-state\toff\nend\n"), 1))
eq("status: a check that is off is not listed", (False, False), ("AUR rebuilds" in off, "not checked" in off))
now = 1_000_000_000
full = m.status_parse("auto\tpaused\t%d\nheld\tfoo\t2-1\t\t\t1-1\nstale\tsshd.service\t0\nkernel\t6.0\t1\n"
                      "pacnew\t/etc/a.pacnew\nrebuild\tbar\norphan\tlonely\t1-1\nignore\tIgnorePkg\tlinux\n"
                      "news\t2026-01-02\tManual step\nend\n" % (now + 60))
items = m.status_items(full, now)
text = "\n".join(t for t, _, _ in items)
eq("status: what can be acted on", [("news",), ("pacnew", "/etc/a.pacnew"), ("run",), ("stale",), ("held", "foo", "2-1"), ("orphans", ["lonely"])],
   [a for _, _, a in items if a])
for title in ("Restart", ".pacnew / .pacsave files (d = diff, Enter = pacdiff)"):
    eq("status: no second section " + title, False, title in [t for t, _, _ in items])
eq("status: listed once", 1, text.count("sshd"))
eq("status: services on old code take one line",
   ["  ! 3 services run old code (Enter = restart): a, c; protected: b"],
   [t for t, _, _ in m.status_items(m.status_parse(
       "stale\ta.service\t0\nstale\tb.service\t1\nstale\tc.service\t0\nend\n"), now) if "old code" in t])
local = m.status_parse("local\tmine\tcommits\tnew commits in the source\nend\n")
shown = "\n".join(t for t, _, _ in m.status_items(local, now, [("aur", "mine", "aur-scan did not pass (log: x)")]))
eq("status: a refused local package is listed once", (1, False), (shown.count("mine"), "local mine" in shown))
eq("AUR tab: a reviews a refused .INSTALL", "a",
   m.ab_can({"code": "refused", "reason": "new or changed .INSTALL scriptlet", "name": "x", "version": "1-1"}))
eq("status: only protected services",
   "! 2 services run old code, protected: a restart may log you out or cut the network (Enter = choose): a, b",
   m.stale_line([("a.service", "1"), ("b.service", "1")]))
known = [("pacnew", 2), ("stale", ["cups.service"])]
text2 = "\n".join(t for t, _, _ in m.status_items(m.status_parse("stale-state\tnoroot\nend\n"), now, known))
eq("status: an unchecked section keeps what the run knew", (True, False, True),
   ("1 service ran old code at the last run: cups" in text2, "Nothing to do" in text2, "needs root" in text2))
text3 = "\n".join(t for t, _, _ in m.status_items(m.status_parse("orphan\tlonely\t1-1\nend\n"), now,
                                                 [("orphans", 1), ("failed_units", ["x.service"])]))
eq("status: orphans and failed units are to do", (1, True), (text3.count("lonely"), "x.service failed" in text3))
with tempfile.TemporaryDirectory() as kept:
    at = int(__import__("time").time())
    with open(kept + "/events.tsv", "w") as f:
        f.write("%d\tfailed_units\ta.service b.service\n%d\treboot_hint\tglibc\n1\treboot_hint\told\n" % (at, at))
    events = m.aau_warnings.kept_events(kept, failed=lambda: {"a.service"})
    eq("status: kept while it holds", [("failed_units", ["a.service"]), ("reboot_hint", "glibc")], events)
with tempfile.TemporaryDirectory() as seen_dir:
    at = int(__import__("time").time())
    with open(seen_dir + "/found.tsv", "w") as f:
        f.write("pacnew\t%d\t2\t/\t/no/such.pacnew\nstale\t%d\ta.service=0\tb.service=1\n" % (at, at))
    state = m.aau_warnings.found_state(seen_dir, seen_dir, current=lambda units, since: {"b.service"})
    eq("status: seen with root, what still holds", ((["/"], 2), [("b.service", "1")]),
       (state["pacnew"][1:], state["stale"][1]))
    shown = "\n".join(t for t, _, _ in m.status_items(
        m.status_parse("pacnew-state\tpartial\nstale-state\tnoroot\nend\n"), at, found=state))
    eq("status: shown without sudo", (True, True, False),
       ("2 .pacnew/.pacsave file(s) in closed" in shown, "1 service runs old code, protected" in shown, "not checked" in shown))
with tempfile.TemporaryDirectory() as dirs:
    os.chmod(dirs, 0o755)
    for name, mode in (("open", 0o755), ("closed", 0o700)):
        os.mkdir(os.path.join(dirs, name))
        os.chmod(os.path.join(dirs, name), mode)
        open(os.path.join(dirs, name, "x.pacnew"), "w").close()
    with patch.object(m.aau_warnings.os, "stat", lambda p, real=os.stat:
                      real(p) if p.startswith(dirs + "/") else real(dirs)):
        for name, left in (("open", True), ("closed", False)):
            shown = "\n".join(t for t, _, _ in m.status_items(
                m.status_parse("pacnew-state\tpartial\npacnew\t%s/%s/x.pacnew\nend\n" % (dirs, name)), now,
                found={"pacnew": (now, [], 1)}))
            eq("status: hidden pacnew with a new one in a %s directory" % name, left,
               "1 .pacnew/.pacsave file(s) in closed" in shown)
with tempfile.TemporaryDirectory() as user:
    m.aau_warnings.write_checked(user, {"stale": [["dbus.service", "1"], ["sshd.service", "0"]]}, user)
    for label in ("after a full check", "kept without sudo"):
        state = m.aau_warnings.found_state(user, user, current=lambda units, since: set(units))
        eq("status: protected " + label, [("dbus.service", "1"), ("sshd.service", "0")], state["stale"][1])
        m.aau_warnings.write_checked(user, {"stale-state": [["noroot"]]}, user)
with tempfile.TemporaryDirectory() as user:
    before = m.aau_warnings.boot_time() - 60
    with patch.object(m.aau_warnings.time, "time", lambda: before):
        m.aau_warnings.write_checked(user, {"stale": [["dbus.service", "1"]]}, user)
    m.aau_warnings.write_checked(user, {"stale-state": [["noroot"]]}, user)
    state = m.aau_warnings.found_state(user, user, current=lambda units, since: set(units))
    eq("status: a list carried over a boot is over", [], state["stale"][1])
    eq("status: and not to do", [], [i for i in m.aau_warnings.todo(user, user) if i[0] == "stale"])
    with open(user + "/status.checked", "w") as f:   # written by an older aau: no time of its own
        f.write("stale=dbus.service\n")
    eq("status: a list without a time is left out", {}, m.aau_warnings.found_state(user, user))
    with open(user + "/last.status", "w") as f:
        f.write("stale=dbus.service\n")
    os.utime(user + "/last.status", (before, before))
    os.remove(user + "/status.checked")
    eq("status: a run before the boot lists no services", [],
       [i for i in m.aau_warnings.todo(user, user) if i[0] == "stale"])
shown = "\n".join(t for t, _, _ in m.status_items(m.status_parse(
    "auto-block\tthe last run stopped and needs you: -> Select the news to read\nnews\t2026-01-02\tStep\nend\n"),
    now, [("stop",)]))
eq("status: a news stop takes one line", (1, False), (shown.count("Step"), "stopped and needs you" in shown))
shown = "\n".join(t for t, _, _ in m.status_items(
    m.status_parse("kernel\t6.0\t0\nend\n"), now, [("reboot_hint", "glibc")]))
eq("status: no 'nothing found' for a recommended restart", (True, False),
   ("restart recommended" in shown, "kernel restart" in shown))
blocked = m.status_parse("auto-block\tthe update stopped and needs you: Q\nauto-block\tthe last run failed (x)\nend\n")
text4 = "\n".join(t for t, _, _ in m.status_items(blocked, now))
eq("status: a reason in the way is never lost", (True, True), ("needs you: Q" in text4, "last run failed (x)" in text4))
orphaned = m.status_items(m.status_parse("orphan\tlonely\t1-1\nend\n"), now)
eq("status: orphans can be removed", [("orphans", ["lonely"])], [a for _, _, a in orphaned if a and a[0] == "orphans"])
stopped = "\n".join(t for t, _, _ in m.status_items(m.status_parse("end\n"), now, [("stop", ["opencv: libx.so.1"])]))
eq("status: a stop names what would break", (True, False),
   ("would break: opencv: libx.so.1" in stopped, "reported libraries" in stopped))
with tempfile.TemporaryDirectory() as rec:
    os.makedirs(rec + "/local/opencv-5.1-1")
    open(rec + "/there.so", "w").close()
    with open(rec + "/libs.broken", "w") as f:
        f.write("opencv: gone.so\nremoved: gone.so\nopencv: there.so\n")
    eq("tray: broken libraries from the records", ["opencv"],
       m.aau_warnings.libs_broken(rec, rec, rec, rec + "/local")[0])
eq("status: nothing to do", True, any("Nothing to do" in t for t, _, _ in m.status_items(m.status_parse("end\n"), now)))
for part in ("paused until", "date and reason not recorded", "IgnorePkg = linux", "restart needed",
             "rebuild the packages below first", "lonely 1-1"):
    eq("status: shows " + part, True, part in text)
text = "\n".join(t for t, _, _ in m.status_items(m.status_parse(
    "stale-state\tnoroot\npacnew-state\tpartial\nrebuild-state\tmissing\nend\n"), now))
eq("status: an unchecked section never says none", (True, False, True, False),
   ("needs root" in text, "services" in text.split("nothing found:")[-1].split("\n")[0] if "nothing found:" in text else False, "needs rebuild-detector" in text,
    "Unread Arch news" in text))
def fake_aau(body):
    with tempfile.NamedTemporaryFile("w", delete=False) as f:
        f.write("#!/bin/sh\n" + body + "\n")
    os.chmod(f.name, 0o755)
    got = []
    with patch.object(m.shutil, "which", return_value=f.name):
        answer = m.status_collect(got.append)
    os.unlink(f.name)
    return answer, got


eq("status: a cut-off answer is not shown", None, fake_aau("printf 'auto\\ton\\t\\n'")[0][0])
eq("status: an older aau", (None, "status not available: usage: aau"), fake_aau("echo 'usage: aau' >&2; exit 1")[0])
answer, got = fake_aau("printf 'held\\tfoo\\ndone\\theld\\n'; sleep 0.3; printf 'done\\tlibs\\nend\\n'")
eq("status: each section is published", (2, "", True), (len(got), answer[1], "end" in answer[0]))
with patch.object(m, "STATUS_TIMEOUT", 1):
    eq("status: no answer", None, fake_aau("exec sleep 5")[0][0])
part = m.status_merge(got[0], None)
text = "\n".join(t for t, _, _ in m.status_items(part, now))
eq("status: checking instead of none", (True, True, False), ("foo" in text, "checking..." in text,
                                                            "none recorded" in text))
merged = m.status_merge(got[0], full)
eq("status: the last answer stays until the new one is there", False,
   "checking..." in "\n".join(t for t, _, _ in m.status_items(merged, now)))
before, after = m.status_items({"partial": [[]]}, now), m.status_items(full, now)
at = [t for t, _, _ in before].index("Automatic updates") + 1
eq("status: the selection stays in its section", "  paused until " + m.status_when(now + 60, now),
   after[m.status_find(after, m.status_anchor(before, at), at)][0])
text = "\n".join(t for t, _, _ in m.status_items(m.status_parse("libs\topencv\tlibx.so.1\twait\nend\n"), now))
eq("status: a broken repository package", True, "opencv needs libx.so.1; wait" in text)
text = "\n".join(t for t, _, _ in m.status_items(m.status_parse("libs-state\tmissing\nend\n"), now))
eq("status: library check without pax-utils", True, "needs pax-utils" in text)
eq("status: the file a .pacsave.1 belongs to", "/etc/x.conf", m.STATUS_SUFFIX_RE.sub("", "/etc/x.conf.pacsave.1"))

with tempfile.TemporaryDirectory() as d:
    a, b = os.path.join(d, "x.conf"), os.path.join(d, "x.conf.pacnew")
    for f in (a, b):
        open(f, "w").close()
    with patch.object(m.shutil, "which", return_value="/usr/bin/meld"):
        with patch.dict(os.environ, {"AAU_DIFFPROG": "", "DIFFPROG": "meld"}):
            eq("diff tool: DIFFPROG", ["meld", a, b], m.diff_tool(a, b))
            eq("diff tool: a missing file stays with the text diff", None, m.diff_tool(a + ".gone", b))
        with patch.dict(os.environ, {"AAU_DIFFPROG": "nvim -d", "DIFFPROG": "meld"}):
            eq("diff tool: AAU_DIFFPROG wins, options kept", ["nvim", "-d", a, b], m.diff_tool(a, b))
        with patch.dict(os.environ, {"AAU_DIFFPROG": "", "DIFFPROG": ""}):
            eq("diff tool: not set", None, m.diff_tool(a, b))

for line in ("-> AUR auto-build REFUSED x-git: recipe variable changed: depends",
             "-> still broken: foo needs libx.so.1", "Could not check for AUR updates (paru -Qua)",
             "-> 'Packages not to check': ignored invalid entries: a:B"):
    eq("classify: " + line[:30], "warn", m.classify(line))
eq("classify: mirror check finding", "warn",
   m.classify("-> hm: mirror status unavailable (exit 3): Arch Linux: download failed - going on"))
eq("classify: an ordinary auto-build line", None, m.classify("-> AUR auto-build: ne is up to date"))
d = m.Doc([("service", "warn"), ("x", "norm"), ("REFUSED", "warn"), ("agent", "warn"), ("y", "norm")])
d.runs = {"a.log": (0, 3), "b.log": (3, 5)}
eq("warn_marks: a header gives way to the warnings below it", [2, 3], m.warn_marks(d))

with tempfile.TemporaryDirectory() as d, patch.object(m, "SVC_STATE", d):
    r = {"name": "p", "code": "refused", "reason": "recipe variable changed: depends - " + m.AB_STALE, "version": "1-1"}
    eq("recipe diff: no file, no d", "", m.ab_diff_name(r))
    open(os.path.join(d, "ab-p.recipediff"), "w").close()
    eq("recipe diff: d on a current package with a stale recipe", "ab-p.recipediff", m.ab_diff_name(r))
    eq("recipe diff: not after an update by hand", "", m.ab_diff_name(dict(r, was="0-1")))
_which, _env = m.shutil.which, dict(os.environ)
m.shutil.which = lambda c: "/usr/bin/" + c
os.environ.pop("AAU_DIFFPROG", None)
eq("pacdiff: as the user", ["pacdiff", "-s"] if os.getuid() else ["pacdiff"], m.pacdiff_argv())
os.environ["AAU_DIFFPROG"] = "meld"
eq("pacdiff: AAU_DIFFPROG wins", ["env", "DIFFPROG=meld", "pacdiff"], m.pacdiff_argv()[:3])
m.shutil.which = lambda c: None
eq("pacdiff: missing", None, m.pacdiff_argv())
m.shutil.which = _which
os.environ.clear()
os.environ.update(_env)
# ---- Notifications and Warnings: rule files, severity, kept position
rt = m.aau_warnings.rules_text
old = "# mine\nfirst*\n\n# about the second\nsecond*\n"
eq("rules: a new one keeps the comments", old + "third\n", rt(["first*", "second*", "third"], old))
eq("rules: an edited one stays in place", old.replace("first*", "changed*"), rt(["changed*", "second*"], old))
eq("rules: a deleted one leaves the rest", "# mine\n\n# about the second\nsecond*\n", rt(["second*"], old))
eq("rules: the order of the file wins", old, rt(["second*", "first*"], old))
eq("classify: error in a package name", ["warn", "warn", "error", "error", "error"],
   [m.aau_warnings.classify(x) for x in (
       "warning: libgpg-error: local is newer than core", "warning: error-chain is out of date",
       "error: failed", "==> ERROR: boom", "ValueError: bad value")])
with patch.object(m, "load_rules", return_value=[["x*", True, False]]), \
     patch.object(m, "Box") as box, patch.object(m, "draw_buttons"), \
     patch.object(m, "box_input", side_effect=[("\n", None, None), ("\x1b", None, None)]), \
     patch.object(m, "rule_dialog", return_value=("", "==> WARNING: ", False, False)), \
     patch.object(m, "store_rules") as store, patch.object(m, "S", __import__("collections").defaultdict(int)):
    screen = Mock()
    screen.getmaxyx.return_value = (24, 80)
    m.rules_view(screen, [])
    eq("rules: an emptied edit deletes nothing", False, store.called)
seen_all = []
m._NOTIF_POS.clear()
with patch.object(m, "load_notifications", side_effect=lambda days, show_all: seen_all.append(show_all) or ([], None)), \
     patch.object(m, "notif_doc", return_value=[("x", "norm")] * 100), \
     patch.object(m, "read_key", side_effect=[ord("a"), m.curses.KEY_DOWN, 9, 9]), \
     patch.object(m, "tab_bar"), patch.object(m, "put"), patch.object(m, "put_segs"), patch.object(m, "hint_line"), \
     patch.object(m, "S", __import__("collections").defaultdict(int)):
    screen = Mock()
    screen.getmaxyx.return_value = (24, 80)
    m.notifications_view(screen, 90)
    m.notifications_view(screen, 90)
eq("notifications: a and the position survive a tab change", ([False, True, True], {"all": True, "top": 1}),
   (seen_all, m._NOTIF_POS))
m._NOTIF_POS.clear()

eq("color_diff: maintainer warning", "\x1b[1;31m!!! x\x1b[0m", m.color_diff("!!! x"))
eq("color_diff", "\x1b[32m+a\x1b[0m\n\x1b[31m-b\x1b[0m\n c", m.color_diff("+a\n-b\n c"))

# ---- parse_pacman: what pacman logs before "transaction started", and two entries of the same second
with tempfile.TemporaryDirectory() as tmp:
    path = os.path.join(tmp, "pacman.log")

    def stamp(second, text):
        return "[2026-03-02T10:00:%02d+0100] %s\n" % (second, text)

    hook = [stamp(1, "[PACMAN] Running 'pacman -Syu'"), stamp(1, "[ALPM] running '00-check.hook'..."),
            stamp(2, "[ALPM] error: command failed to execute correctly")]
    same = "".join(stamp(3, x) for name in ("a", "b") for x in (
        "[PACMAN] Running 'pacman -S %s'" % name, "[ALPM] transaction started",
        "[ALPM] installed %s (1-1)" % name, "[ALPM] transaction completed"))
    with open(path, "w") as f:
        f.write("".join(hook) + same + "".join(hook))   # stopped before another command, and at the end
    txs, _ = m.parse_pacman(path)
    eq("parse_pacman: stopped by a hook is listed", [True, False, False, True], [t.failed for t in txs])
    eq("parse_pacman: its error is kept", (2, 0), txs[0].problems())
    eq("parse_pacman: it cannot be undone", (0, 2, 1, 0), tuple(t.rbn for t in txs))
    ids = [m.ident(NS(txs=[t], runs=[])) for t in txs]
    eq("ident: entries of the same second differ", len(ids), len(set(ids)))
    with open(path, "w") as f:
        f.write(hook[0] + stamp(1, "[ALPM-SCRIPTLET] warning: from a pre hook")
                + stamp(2, "[ALPM] transaction started") + stamp(2, "[ALPM] installed a (1-1)")
                + stamp(2, "[ALPM] transaction completed"))
    txs, _ = m.parse_pacman(path)
    eq("parse_pacman: pre hook output stays with its transaction", (1, False, (0, 1)),
       (len(txs), txs[0].failed, txs[0].problems()))

# ---- status: a failed check keeps the last complete answer
with patch.dict(m._STATUS, {"data": None, "last": None}, clear=True):
    good = {"auto": [["on", ""]]}
    m.status_take(good, "", True)
    m.status_take({"partial": [[]]}, "", False)
    m.status_take(None, "status not available: boom", True)
    eq("status: failed reload keeps the data", (good, good, "status not available: boom"),
       (m._STATUS["data"], m._STATUS["last"], m._STATUS["error"]))
    m.status_take(good, "", True)
    eq("status: the next good answer clears the error", "", m._STATUS["error"])
shown = [x[0] for x in m.status_items({"partial": [[]], "load-failed": [[]]}, 0, [("aur", "foo", "changed recipe")])]
eq("status: failed first check still lists the last run", (True, False, True),
   (any("AUR: foo" in x for x in shown), any("checking" in x for x in shown), "  not checked" in shown))
shown = [x[0] for x in m.status_items({"partial": [[]], "load-failed": [[]]}, 0)]
eq("status: failed check is not 'nothing to do'", (True, False),
   ("  ? not checked (R = reload)" in shown, any("Nothing to do" in x for x in shown)))

# ---- letter keys: either case, only K J H L keep a meaning of their own in the log view
eq("keys: upper case folds", [ord("q"), ord("r"), ord("?"), 9, m.curses.KEY_UP],
   [m.fold(k) for k in (ord("Q"), ord("R"), ord("?"), 9, m.curses.KEY_UP)])
eq("keys: K J H L stay in the log view", [ord(c) for c in "KJHLa"], [m.fold(ord(c), keep="KJHL") for c in "KJHLA"])
eq("keys: the dialogs get text keys", ["y", "\n", None], [m.fold(k) for k in ("Y", "\n", None)])
eq("keys: shown in upper case", ["Q", "Esc", "?", "S-↑"], [m.cap(k) for k in ("q", "Esc", "?", "S-↑")])

# ---- Ctrl-C quits without a traceback
with patch.dict(os.environ, {"AAU_CONFIG_MOUSE": "0", "AAU_ONE_WINDOW": "0"}), \
     patch.object(sys.stdin, "isatty", return_value=True), patch.object(sys.stdout, "isatty", return_value=True), \
     patch.object(sys, "argv", ["aau-logs"]), patch.object(m.curses, "wrapper", side_effect=KeyboardInterrupt):
    eq("Ctrl-C: exit status", 130, m.main())

# ---- Ctrl-C while a command has the terminal: aau-logs must not kill it in the middle of its cleanup
with tempfile.TemporaryDirectory() as d, patch.object(m, "curses"), patch.object(m, "mouse_track"), \
     patch.object(sys, "stdout", io.StringIO()):
    done = os.path.join(d, "done")
    try:
        m.run_outside(Mock(), ["sh", "-c", 'kill -INT "$PPID"; sleep 0.6; : > "$1"', "sh", done], quiet=True)
    except KeyboardInterrupt:
        pass
    survived = os.path.exists(done)
eq("run_outside: Ctrl-C leaves the command to finish", True, survived)

# ---- the no-stop rules: written by root from a pipe (the script is run here as the test user, without sudo)
with tempfile.TemporaryDirectory() as d:
    target = os.path.join(d, "etc", "warn-nostop")
    for text in ("first\n", "second\n"):
        m.subprocess.run(["sh", "-c", m.NOSTOP_WRITE, "sh", target], input=text.encode(), check=True)
    with open(target) as f:
        eq("save_nostop: the script replaces the file", ("second\n", 0o644, ["warn-nostop"]),
           (f.read(), os.stat(target).st_mode & 0o777, os.listdir(os.path.dirname(target))))

# ---- --dump into a pipe that closes early
r_, w_ = os.pipe()
os.close(r_)
env_ = dict(os.environ, AAU_LOGS_PACLOG="/dev/null")
with tempfile.TemporaryDirectory() as d:
    env_.update(AAU_LOGS_USER_STATE=d, AAU_LOGS_SVC_STATE=d)
    with open(os.path.join(d, "history.log"), "w") as f:
        f.write("%s\tmanual\t1\t0\t0\t0\t0\t-\taau-20260101-000000-1.log\t-\t0\n"
                % dt.datetime.now().strftime("%Y-%m-%d %H:%M:%S"))
    p_ = m.subprocess.run([sys.executable, "src/aau-logs", "--dump"], stdout=w_, stderr=m.subprocess.PIPE, env=env_)
os.close(w_)
eq("--dump: a closed pipe is no error", (0, b""), (p_.returncode, p_.stderr))

# ---- history.log: no control characters reach the screen
with tempfile.TemporaryDirectory() as d, patch.object(m, "USER_STATE", d), patch.object(m, "SVC_STATE", d):
    with open(os.path.join(d, "history.log"), "w") as f:
        f.write("2026-01-01 10:05:00\tservice\t3\t0\t0\t0\t0\ta\033]0;x\007b\taau-20260101-100000-1.log\t-\t0\n")
    eq("load_runs: the stop text is cleaned", "a]0;xb", m.load_runs()[0][0].stop)

# ---- --days: a huge number is not a traceback
with patch.object(sys, "argv", ["aau-logs", "--dump", "--days", "999999999"]), patch.object(m, "DAYS", m.DAYS), \
     patch.object(m, "do_dump"), patch.object(m, "Data", side_effect=lambda days: dt.timedelta(days=days) and
                                             (dt.datetime.now() - dt.timedelta(days=days))):
    eq("--days: clamped", 0, m.main())

# columns: CJK takes two, the screen lines stay inside the pane and lose no text
wide = "==> WARNING: " + "署名を確認できません " * 6 + "x" * 50 + " e\u0301nd"
for width in (20, 33, 60):
    part = m.wrapl(wide, width)
    eq("wide text fits %d columns" % width, True, all(m.cells(x) <= width for x in part))
    eq("wide text is whole at %d columns" % width, wide, part[0] + "".join(x[4:] for x in part[1:]))
eq("clip does not split a wide character", "a", m.clip("a署b", 2))
eq("combining mark takes no column", 1, m.cells("e\u0301"))
eq("ASCII field lines as before", [0, 10, 20], m.field_lines("x" * 20, 10))
eq("wide field lines", [0, 5], m.field_lines("署" * 7, 11))
win = Mock()
m.put(win, 0, 0, "署名署名", 0, 5)
eq("put cuts by columns", "署名", win.addnstr.call_args.args[2])

win = Mock()
win.get_wch.side_effect = ["a", "\x1b"]
eq("Esc in the search line cancels", None, m.read_query(win, 0, 0, 10))
win.get_wch.side_effect = ["\n"]
eq("an empty Enter clears the search", "", m.read_query(win, 0, 0, 10))

doc = m.notif_doc([NS(ts=dt.datetime(2001, 2, 3, 4, 5), state="sent", urg="normal", title="t", body=[])], 60)
eq("an old notification shows its year", True, doc[0][0].startswith("01-02-03 04:05"))
doc = m.warnings_doc([dict(new=False, date="d", mode="manual", text="t", count=1, level="warn")], 60)
eq("warnings name a run of yours like the logs do", True, "  aau  " in doc[0][0])

sys.exit(1 if fails else 0)
