#!/usr/bin/env python3
# tests/aaulogs.py - tests of the pure parts of src/aau-logs (run by tests/run.sh from the repository root)
import datetime as dt
import importlib.machinery
import importlib.util
import os
import sys
import tempfile
from types import SimpleNamespace as NS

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


def run(rc=0, warn=0, repo=0, aur=0, fp=0, mode="service", start=None, ts=None):
    return NS(rc=rc, warn=warn, repo=repo, aur=aur, fp=fp, mode=mode, start=start, ts=ts, stop="", lg="x", dir="")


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

# ---- runs without a history line (still going, or killed)
with tempfile.TemporaryDirectory() as d:
    fresh_n, old_n, done_n = "aau-20260101-100000-11.log", "aau-20260101-090000-10.log", "aau-20260101-080000-9.log"
    for n_ in (fresh_n, old_n, done_n):
        with open(os.path.join(d, n_), "w") as f:
            f.write("x")
    t_ = (dt.datetime.now() - dt.timedelta(hours=2)).timestamp()
    for n_ in (old_n, done_n):
        os.utime(os.path.join(d, n_), (t_, t_))
    got = {r.lg: r for r in m.unrecorded_runs([d], {(d, done_n)})}
    eq("unrecorded_runs: a recorded log is skipped", sorted([fresh_n, old_n]), sorted(got))
    eq("unrecorded_runs: fresh = running", (True, False), (got[fresh_n].running, got[fresh_n].unfinished))
    eq("unrecorded_runs: old = unfinished", (False, True), (got[old_n].running, got[old_n].unfinished))
    eq("unrecorded_runs: mode", "manual", got[fresh_n].mode)
    eq("run_sev running", 1, m.run_sev(got[fresh_n]))
    eq("run_sev unfinished", 2, m.run_sev(got[old_n]))
    eq("run_info running", ("running...", "warn"), m.run_info([got[fresh_n]]))
    eq("run_info unfinished", ("unfinished", "warn"), m.run_info([got[old_n]]))

# ---- left pane layout: fitted to the longest entry, with a minimum and a cap
it_ = NS(ts=t0, sev=1, tx=None, runs=[run(mode="manual")])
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
eq("ident of a transaction", ("tx", t0), m.ident(ti))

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
it_u = NS(ts=t0, sev=1, tx=tx_i, runs=[])
eq("undoable: yes", True, m.undoable(it_u))
eq("left_segments: the undo mark", (m.UNDO, "ok"), m.left_segments(it_u)[4])
eq("left_segments: no mark without a transaction", (" ", "ok"), m.left_segments(it_)[4])

# ---- rollback_kind: installs / removals, exact restore, partial-upgrade risk
tx_k = m.Tx(t0, "pacman -Syu")
tx_k.pk, tx_k.done, tx_k.rbn, tx_k.rb = [("=", "foo", "1 -> 2")], True, 1, (True, [])
eq("rollback_kind: upgrade of the newest transaction = exact", "exact", m.rollback_kind(tx_k))
tx_k.rbn = 3
eq("rollback_kind: upgrade with later transactions = partial", "partial", m.rollback_kind(tx_k))
tx_k.rb = (False, ["foo 1"])
eq("rollback_kind: not possible = no kind", "", m.rollback_kind(tx_k))
tx_k.rb = None
eq("rollback_kind: nothing to undo = no kind", "", m.rollback_kind(tx_k))
eq("rollback_kind: an install is plain", "plain", m.rollback_kind(tx_i))
tx_n.rb = (True, [])
eq("rollback_kind: a plain reinstall is plain", "plain", m.rollback_kind(tx_n))
tx_r.rb, tx_r.rbn = (True, []), 5
eq("rollback_kind: a removal is plain even when it is old", "plain", m.rollback_kind(tx_r))

# ---- the undo mark and the panel line follow the kind
tx_k.rb, tx_k.rbk = (True, []), "partial"
it_p = NS(ts=t0, sev=1, tx=tx_k, runs=[])
eq("left_segments: yellow undo mark for a partial-upgrade risk", (m.UNDO, "warn"), m.left_segments(it_p)[4])
tx_k.rbk = "exact"
eq("left_segments: green undo mark for an exact restore", (m.UNDO, "ok"), m.left_segments(it_p)[4])
tx_k.rbk = "plain"
eq("left_segments: green undo mark for installs / removals", (m.UNDO, "ok"), m.left_segments(it_p)[4])


def undo_line(rbk):
    tx_k.rbk = rbk
    return [(t, s) for t, s in m.build_doc(it_p, 400, None) if t.startswith("undo:")]


eq("build_doc: partial = yellow warning", "warn", undo_line("partial")[0][1])
eq("build_doc: partial names the risk", True, "partial upgrade" in undo_line("partial")[0][0])
eq("build_doc: exact = green", "add", undo_line("exact")[0][1])
eq("build_doc: plain = green", "add", undo_line("plain")[0][1])

# ---- dependency graph and drift: a later change matters only when it is linked by dependencies
def db_add(loc, name, ver, depends=(), provides=()):
    p = os.path.join(loc, name + "-" + ver)
    os.makedirs(p)
    body = "%NAME%\n" + name + "\n\n%VERSION%\n" + ver + "\n\n"
    if depends:
        body += "%DEPENDS%\n" + "\n".join(depends) + "\n\n"
    if provides:
        body += "%PROVIDES%\n" + "\n".join(provides) + "\n\n"
    with open(os.path.join(p, "desc"), "w") as f:
        f.write(body)


def mktx(ts, *pk):
    t = m.Tx(ts, "pacman -Syu")
    t.pk, t.done, t.rb = list(pk), True, (True, [])
    return t


with tempfile.TemporaryDirectory() as d:
    loc = os.path.join(d, "local")
    os.makedirs(loc)
    with open(os.path.join(loc, "ALPM_DB_VERSION"), "w") as f:
        f.write("9\n")
    db_add(loc, "perl", "5.40-1")
    db_add(loc, "perl-timedate", "2.38-1", depends=["perl>=5.8"])
    db_add(loc, "glibc", "2.40-1", provides=["libc.so=6-64"])
    db_add(loc, "libpng", "1.6.2-1", depends=["glibc"], provides=["libpng16.so=16-64"])
    db_add(loc, "imagemagick", "7.1-1", depends=["glibc", "libpng"])
    db_add(loc, "app", "1-1", depends=["libpng16.so=16-64"])
    os.environ["AAU_LOGS_DBPATH"] = d
    g = m.load_graph()
    eq("load_graph: read", True, g is not None)
    eq("load_graph: versions are cut", {"perl"}, g[0]["perl-timedate"])
    eq("load_graph: provides are resolved", {"libpng"}, g[0]["app"])
    eq("load_graph: reverse edges", {"app", "imagemagick"}, g[1]["libpng"])
    eq("load_graph: cached", True, m.load_graph() is g)

    tx_pt = mktx(t0, ("=", "perl-timedate", "2.37-1 -> 2.38-1"))
    tx_pt.rbn = 2
    eq("drift: an unrelated later change is no risk", [], m.drift_check(tx_pt, {"imagemagick"}, g))
    eq("drift: a dependency changed later", ["perl-timedate depends on perl (changed later)"],
       m.drift_check(tx_pt, {"perl"}, g))
    tx_lp = mktx(t0, ("=", "libpng", "1.6.1-1 -> 1.6.2-1"))
    eq("drift: a dependent changed later", ["app (changed later) depends on libpng"], m.drift_check(tx_lp, {"app"}, g))
    eq("drift: the package itself changed again", ["libpng: changed again after this transaction"],
       m.drift_check(tx_lp, {"libpng"}, g))
    tx_both = mktx(t0, ("=", "perl-timedate", "2.37-1 -> 2.38-1"), ("=", "perl", "5.39-1 -> 5.40-1"))
    eq("drift: packages of the same transaction go back together", ["perl: changed again after this transaction"],
       m.drift_check(tx_both, {"perl"}, g))

    ta = mktx(t0, ("=", "perl-timedate", "2.37-1 -> 2.38-1"))
    tb = mktx(t0 + 3600 * s, ("=", "imagemagick", "1-1 -> 2-1"))
    ta.rbn, tb.rbn = 2, 1
    m.classify_undo([ta, tb], graph=g)
    eq("classify_undo: unrelated later change = clean, newest = exact", ("clean", "exact"), (ta.rbk, tb.rbk))
    eq("classify_undo: no reasons for a clean one", [], ta.rbwhy)
    tb2 = mktx(t0 + 3600 * s, ("=", "perl", "1-1 -> 2-1"))
    tb2.rbn = 1
    m.classify_undo([ta, tb2], graph=g)
    eq("classify_undo: a linked later change = partial", "partial", ta.rbk)
    eq("classify_undo: ... with the reason", ["perl-timedate depends on perl (changed later)"], ta.rbwhy)
    tp = mktx(t0, ("+", "x", "1"))
    tp.rbn = 3
    m.classify_undo([tp, tb], graph=g)
    eq("classify_undo: an install stays plain", "plain", tp.rbk)

    os.environ["AAU_LOGS_DBPATH"] = os.path.join(d, "nope")
    eq("load_graph: unreadable database", None, m.load_graph())
    m.classify_undo([ta, tb])
    eq("classify_undo: without a graph the old rule stays", ("partial", "exact"), (ta.rbk, tb.rbk))
    del os.environ["AAU_LOGS_DBPATH"]

eq("rollback_kind: drift, nothing later = exact", "exact", m.rollback_kind(tx_k, [], False))
eq("rollback_kind: drift, empty reasons = clean", "clean", m.rollback_kind(tx_k, [], True))
eq("rollback_kind: drift with reasons = partial", "partial", m.rollback_kind(tx_k, ["x"], True))

eq("build_doc: clean = green", "add", undo_line("clean")[0][1])
tx_k.rbk, tx_k.rbwhy = "partial", ["a depends on b (changed later)"]
eq("build_doc: the reasons are listed", True,
   any("a depends on b (changed later)" in t for t, _ in m.build_doc(it_p, 400, None)))
tx_k.rbwhy = []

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

sys.exit(1 if fails else 0)
