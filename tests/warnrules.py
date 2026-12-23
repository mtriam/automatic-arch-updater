#!/usr/bin/env python3
# tests/warnrules.py - warning rules: patterns, tray summary, engine no-stop (run by tests/run.sh)
import os
import re
import subprocess
import sys
import tempfile

sys.dont_write_bytecode = True
sys.path.insert(0, "src")
import aau_warnings as w  # noqa: E402

fails = 0


def eq(name, want, got):
    global fails
    if want != got:
        fails += 1
        print("FAIL: %s\n  expected: %r\n  actual:   %r" % (name, want, got))


soft = "warning: umbriel-git-1:1.1.0.r2046.1a37972-1 is up to date -- reinstalling"
hard = "==> WARNING: Using existing $srcdir/ tree"
eq("suggest drops the version", "warning: umbriel-git-* is up to date -- reinstalling", w.suggest(soft))
eq("suggestion matches", True, w.matches(w.suggest(soft), soft))
eq("only * is special", False, w.matches("a?[b]", "axb"))
eq("warning can be silenced", True, w.silenced(hard, ["*"]))
eq("error cannot", False, w.silenced("==> ERROR: boom", ["*"]))
eq("STOP cannot", False, w.silenced("STOP: x", ["*"]))
eq("bare star may not stop-exempt", False, w.nostop_ok("==> WARNING:*"))
eq("real text may", True, w.nostop_ok(hard))
entries = [("2026-01-02 00:00:00", "manual", "0", "a.log", hard)]
eq("silenced is not counted", (0, None), w.summary(entries, "2026-01-01 00:00:00", [hard]))
eq("charset escape is removed", "==> WARNING: x",
   w.parse("2026-01-02 00:00:00\tm\t0\ta\t==> WARNING:\x1b(B x")[0][4])

engine = open("src/engine.sh", encoding="utf-8").read()
procs = "".join(re.search(r"^proc %s \{.*?^\}\n" % n, engine, re.M | re.S).group(0)
                for n in ("clean", "load_nostop", "no_stop", "record_error", "scan_warn"))
with tempfile.TemporaryDirectory() as tmp:
    rules = os.path.join(tmp, "warn-nostop")
    with open(rules, "w", encoding="utf-8") as f:
        f.write("# c\n==> WARNING: Using existing $srcdir/*\n==> WARNING:*\n")
    os.chmod(rules, 0o644)
    script = procs + r'''
set nostop_re {^==> (?:WARNING:)}
set nostop_pats [load_nostop [lindex $argv 0]]
set auto 1; set auto_warned 0; set auto_why ""; set warn_lines {}; set repo_upgrade 0
set warn_re {==> (?:ERROR|WARNING):[^\r\n]*}; set soft_re "\u0001never\u0001"
scan_warn "==> WARNING: Using existing \$srcdir/ tree\n"
puts "$auto_warned [llength $warn_lines]"
scan_warn "==> WARNING: something else entirely\n"
puts $auto_warned
'''
    path = os.path.join(tmp, "t.tcl")
    with open(path, "w", encoding="utf-8") as f:
        f.write(script)

    def run():
        return subprocess.run(["expect", "-f", path, rules], capture_output=True, text=True).stdout.split("\n")[:2]

    if os.geteuid() == 0:
        eq("root rule: no stop, still recorded", ["0 1", "1"], run())
        os.chmod(rules, 0o666)
    eq("rules others can write are ignored", ["1 1", "1"], run())

raise SystemExit(1 if fails else 0)
