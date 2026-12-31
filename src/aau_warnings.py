#!/usr/bin/env python3
"""warnings.log: unread mark, counting, severity and merged rows. Shared by aau, aau-logs and aau-tray.

warnings.log  date TAB mode TAB exit TAB logfile TAB text   (written by record_history in engine.sh, not changed here)
warnings.seen date of the newest line the user has seen (one file in the user's state dir, for both state dirs).
              Unread = lines with a later date. The mark only grows; no log line is ever removed.

Dates are local time without a zone, compared as text. After the clock goes back (end of summer time, a wrong clock
set right) a new line can carry an earlier date than the mark and then counts as read. Accepted.
"""
import datetime as dt
import gettext
import os
import re
import subprocess
import sys
import time
import tempfile

__version__ = "@VERSION@"   # stamped by build.sh

DATE_RE = re.compile(r"^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d$")
CTRL_RE = re.compile(r"[\x00-\x08\x0b-\x1f\x7f-\x9f]")
EXIT_RE = re.compile(r"^exit code \d+ \(see the log\)$")
LOG_NAME = "warnings.log"
MARK_NAME = "warnings.seen"
IGNORE_NAME = "warn-ignore"               # the user's rules: not counted by the tray
NOSTOP_PATH = "/etc/aau/warn-nostop"      # root-owned rules: the service does not stop (read by engine.sh)
CHARSET_RE = re.compile(r"\x1b[()][A-Za-z0-9]")   # "ESC ( B" of tput sgr0: without this "(B" stays in the text
MIN_NOSTOP = 8                            # literal characters a no-stop pattern needs after its marker


def default_user_state():
    return os.path.join(os.environ.get("XDG_STATE_HOME") or os.path.expanduser("~/.local/state"), "aau")


def parse(text):
    """[(date, mode, exit, logfile, message)] sorted by date; broken lines are skipped"""
    out = []
    for line in (text or "").split("\n"):
        p = line.split("\t", 4)
        if len(p) == 5 and DATE_RE.match(p[0]):
            out.append(tuple(CTRL_RE.sub("", CHARSET_RE.sub("", x)) for x in p))
    out.sort(key=lambda e: e[0])
    return out


_ERROR_WORDS = None


def error_words():
    """translations of pacman's, makepkg's and paru's "error:" marker in the active locale"""
    global _ERROR_WORDS
    if _ERROR_WORDS is None:
        words = set()
        localedir = os.environ.get("AAU_LOCALE_DIR", "/usr/share/locale")
        for domain, msgid in (("pacman", "error:"), ("pacman-scripts", "ERROR:"), ("paru", "error:")):
            try:
                tr = gettext.translation(domain, localedir=localedir, fallback=True)
                for key in (msgid, msgid + " "):
                    words.add(tr.gettext(key).strip())
            except (OSError, ValueError):   # a broken .mo file
                pass
        _ERROR_WORDS = tuple(w for w in words if w)
    return _ERROR_WORDS


def classify(message):
    """The one severity rule.
    "stop"  the run stopped or failed: red in the views AND a red tray icon
    "error" an error text in a run that was not stopped: red in the views, the tray treats it as a warning
    "warn"  everything else: yellow"""
    if message.startswith("STOP:") or EXIT_RE.match(message):
        return "stop"
    # not as a part of a package name such as libgpg-error or error-chain
    if message.startswith("exit code") or any(
            re.search(r"(?<![-_+/])%s(?![-_+])" % re.escape(word), message)
            for word in ("ERROR", "Error", "error") + error_words()):
        return "error"
    return "warn"


def ignore_path():
    base = os.environ.get("XDG_CONFIG_HOME") or os.path.expanduser("~/.config")
    return os.path.join(base, "aau", IGNORE_NAME)


def read_rules(path):
    """one pattern per line, * = any text; empty lines and # comments are skipped"""
    try:
        with open(path, "r", encoding="utf-8", errors="replace") as f:
            lines = f.read().split("\n")
    except OSError:
        return []
    return [x.strip() for x in lines if x.strip() and not x.startswith("#")]


def rules_text(rules, old=""):
    """the new content of a rule file; comments, blank lines and the order of the old content are kept"""
    if not old.strip():
        return "# aau warning rules: one per line, * = any text\n" + "".join(r + "\n" for r in rules)
    lines = old.rstrip("\n").split("\n")

    def rule(line):   # as read_rules sees it
        return "" if line.startswith("#") else line.strip()

    present = {rule(x) for x in lines} - {""}
    added = [r for r in rules if r not in present]
    gone = present - set(rules)
    out = []
    for line in lines:
        if not rule(line) or rule(line) in rules:
            out.append(line)
        elif len(gone) == 1 and len(added) == 1:   # an edited rule stays where it was
            out.append(added.pop())
    return "".join(x + "\n" for x in out + added)


def old_rules(path):
    """the content of a rule file, "" when there is none; OSError when it exists and cannot be read"""
    try:
        with open(path, "r", encoding="utf-8", errors="replace") as f:
            return f.read()
    except FileNotFoundError:
        return ""


def matches(pattern, message):
    return re.fullmatch(".*".join(map(re.escape, pattern.split("*"))), message) is not None


def warning_markers(language=None):
    """"WARNING:" and its translation"""
    words = ["WARNING:"]
    tr = _catalog(language)
    if tr is not None and tr.gettext("WARNING:") != "WARNING:":
        words.append(tr.gettext("WARNING:"))
    return words


def _catalog(language=None):
    try:
        return gettext.translation("pacman-scripts", localedir=os.environ.get("AAU_LOCALE_DIR", "/usr/share/locale"),
                                   languages=language, fallback=False)
    except (OSError, ValueError):
        return None


def can_silence(message):
    """warnings only: never a stopped run, never an error"""
    kind = classify(message)
    plain = tuple("==> " + m for m in warning_markers()) + ("warning:",)
    return kind != "stop" and (kind == "warn" or message.startswith(plain))


def silenced(message, rules):
    return can_silence(message) and any(matches(r, message) for r in rules)


def makepkg_warning(message):
    return message.startswith(tuple("==> " + m for m in warning_markers()))


def nostop_ok(pattern):
    """the service prints English: the rule must start with the English marker and name some real text"""
    head = "==> WARNING:"
    return pattern.startswith(head) and len(re.sub(r"[*\s]", "", pattern[len(head):])) >= MIN_NOSTOP


def english(message):
    """the English form of a translated makepkg warning (the service runs with LC_MESSAGES=C), or None"""
    if message.startswith("==> WARNING:"):
        return message
    tr = _catalog()
    mark = next((m for m in warning_markers()[1:] if message.startswith("==> " + m)), None)
    if tr is None or mark is None:
        return None
    body = message[len(mark) + 4:].strip()
    found = []
    for msgid, msgstr in getattr(tr, "_catalog", {}).items():
        if not isinstance(msgid, str) or not msgid or not msgstr:
            continue
        parts = re.split(r"%s", msgstr.strip())
        hit = re.fullmatch("(.*?)".join(map(re.escape, parts)), body)
        if hit and msgid.count("%s") == len(parts) - 1:
            text = msgid.strip()
            for value in hit.groups():
                text = text.replace("%s", value, 1)
            found.append((sum(map(len, parts)), text))
    return "==> WARNING: " + max(found)[1] if found else None


def suggest(message):
    """a pattern without dates, times, versions and counters"""
    p = re.sub(r"\d{4}-\d\d-\d\d|\d\d:\d\d(?::\d\d)?", "*", message)
    p = re.sub(r"(?<=-)(?:\d+:)?\d[\w.+~]*-\d+(?:\.\d+)?(?![\w.])", "*", p)
    p = re.sub(r"(?<![\w.])(?:\d+:)?\d+(?:\.\w+)+(?:-\d+)?", "*", p)
    p = re.sub(r"(?<![\w.])\d+(?!\w|\.\d)", "*", p)
    return re.sub(r"\*(?:[-.:/]?\*)+", "*", p)


def news_file(svc_state="/var/lib/aau", news_last=None):
    """the file of "last seen" Arch news: its time is when they were last read"""
    return news_last or os.environ.get("AAU_NEWS_LAST") or os.path.normpath(svc_state) + "-news-last"


def news_read_date(svc_state="/var/lib/aau"):
    """when the Arch news were last read, as the dates of the logs; "" = not known"""
    try:
        return dt.datetime.fromtimestamp(os.stat(news_file(svc_state)).st_mtime).strftime("%Y-%m-%d %H:%M:%S")
    except (OSError, OverflowError, ValueError):
        return ""


def answered(date, message, news_read):
    """True = a stop at unread Arch news or a warning about them, and they were read since: nothing new any more"""
    about = message.startswith("Unread Arch news ") or (
        message.startswith("STOP: ") and "Select the news to read" in message)
    return about and date <= news_read


def summary(entries, mark, ignore=(), news_read=""):
    """(number of runs with unread lines, "stop" / "warn" / None): runs are counted, not lines"""
    runs, level = set(), None
    for date, _mode, _rc, logfile, message in entries:
        if date > mark and not silenced(message, ignore) and not answered(date, message, news_read):
            runs.add(logfile)
            if classify(message) == "stop":
                level = "stop"
            elif level is None:
                level = "warn"
    return len(runs), level


def rows(entries, mark, merge=True, news_read=""):
    """oldest first: dicts date, mode, count, first, text, level, new. merge: identical (mode, text) is one row."""
    if not merge:
        return [{"date": d, "mode": m, "count": 1, "first": d, "text": t, "level": classify(t),
                 "new": d > mark and not answered(d, t, news_read), "log": lg}
                for d, m, _rc, lg, t in entries]
    seen = {}
    for date, mode, _rc, logfile, text in entries:
        row = seen.get((mode, text))
        if row is None:
            row = seen[(mode, text)] = {"mode": mode, "text": text, "count": 0, "first": date,
                                        "level": classify(text)}
        row["count"] += 1
        row["date"], row["new"], row["log"] = date, date > mark and not answered(date, text, news_read), logfile
    return sorted(seen.values(), key=lambda r: (r["date"], r["mode"], r["text"]))


def read_mark(user_state):
    try:
        with open(os.path.join(user_state, MARK_NAME), "r", encoding="ascii") as f:
            text = f.read(40).strip()
    except (OSError, UnicodeError):
        return None
    return text if DATE_RE.match(text) else None


def write_mark(user_state, date):
    """Move the mark forward to date (never back), atomically. Root writes nothing: it would leave a file the
    user cannot read in the user's own directory."""
    if os.geteuid() == 0 or not DATE_RE.match(date or ""):
        return False
    old = read_mark(user_state)
    if old is not None and old >= date:
        return True
    temp = None
    try:
        os.makedirs(user_state, mode=0o700, exist_ok=True)
        fd, temp = tempfile.mkstemp(prefix=MARK_NAME + ".", dir=user_state)
        with os.fdopen(fd, "w", encoding="ascii") as f:
            f.write(date + "\n")
        os.replace(temp, os.path.join(user_state, MARK_NAME))
    except OSError:
        if temp and os.path.exists(temp):
            os.unlink(temp)
        return False
    return True


def newest(entries):
    return entries[-1][0] if entries else ""


def load_mark(user_state, entries, save=True):
    """the mark; without one everything that already exists counts as read (start from zero)"""
    mark = read_mark(user_state)
    if mark is None:
        mark = newest(entries) or dt.datetime.now().strftime("%Y-%m-%d %H:%M:%S")
        if save:
            write_mark(user_state, mark)
    return mark


class Counter:
    """the tray's unread counter: the logs are parsed only when one of the files changed. No sudo: a log that
    cannot be read is left out."""

    def __init__(self, user_state=None, svc_state="/var/lib/aau"):
        self.user_state = user_state or default_user_state()
        self.svc_state = svc_state
        self.paths = [os.path.join(self.user_state, LOG_NAME), os.path.join(svc_state, LOG_NAME)]
        self.key = self.value = None

    def _stats(self):
        out = []
        for path in self.paths + [os.path.join(self.user_state, MARK_NAME), ignore_path(), news_file(self.svc_state)]:
            try:
                st = os.stat(path)
                out.append((st.st_mtime_ns, st.st_size, st.st_ino, st.st_mode, st.st_gid))
            except OSError:
                out.append(None)
        return tuple(out)

    def read(self):
        key = self._stats()
        if key != self.key or self.value is None:
            text = ""
            for path in dict.fromkeys(self.paths):
                try:
                    with open(path, "r", encoding="utf-8", errors="replace") as f:
                        text += f.read() + "\n"
                except OSError:
                    pass
            entries = parse(text)
            mark = load_mark(self.user_state, entries)
            self.key, self.value = self._stats(), summary(
                entries, mark, read_rules(ignore_path()), news_read_date(self.svc_state))
            if self.key[:2] != key[:2]:   # a log changed while it was read: parse again next time
                self.key = None
        return self.value


CHECKED_NAME = "status.checked"   # what the last full check of the tab Status found (newer than the last run)


def write_checked(user_state, data, svc_state="/var/lib/aau"):
    """data = the records of "aau --status-data"; only what was really and completely checked is written"""
    if os.geteuid() == 0:
        return
    # a check that is incomplete now (no sudo ticket) keeps what a complete one found since the last run
    lines, mtime = _read(os.path.join(user_state, CHECKED_NAME))
    last_run = max(_read(os.path.join(d, n))[1] for d, n in (
        (svc_state, "last.status"), (user_state, "run.status"), (svc_state, "found.tsv"), (user_state, "found.tsv")))
    old = dict(ln.split("=", 1) for ln in lines if "=" in ln) if mtime >= last_run else {}
    out = []
    for key, state, record in (("pacnew", "pacnew-state", "pacnew"), ("rebuild", "rebuild-state", "rebuild"),
                               ("stale", "stale-state", "stale"), ("libs", "libs-state", "libs"),
                               ("orphans", "orphan-state", "orphan")):
        if not data.get(state):
            out.append("%s=%s\n" % (key, " ".join(r[0] for r in data.get(record, ()) if r)))
        elif key in old:
            out.append("%s=%s\n" % (key, old[key]))
    # the list of services holds for one boot: a list carried over keeps the time it was seen, not the time of
    # this write (found_state drops it after a boot, and a unit restarted since)
    seen = str(int(time.time())) if not data.get("stale-state") else old.get("stale_at", "")
    out = [ln for ln in out if seen or not ln.startswith("stale=")]
    if seen:
        out.append("stale_at=%s\n" % seen)
    # which of the stale units are protected: without sudo this cannot be asked again
    protected = old.get("protected", "") if data.get("stale-state") else \
        " ".join(r[0] for r in data.get("stale", ()) if r[1:2] == ["1"])
    if protected:
        out.append("protected=%s\n" % protected)
    try:
        os.makedirs(user_state, mode=0o700, exist_ok=True)
        fd, temp = tempfile.mkstemp(prefix=CHECKED_NAME + ".", dir=user_state)
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write("".join(out))
        os.replace(temp, os.path.join(user_state, CHECKED_NAME))
    except OSError:
        pass


def _read(path):
    """(lines, mtime); ([], 0) when there is no such file"""
    try:
        with open(path, "r", encoding="utf-8", errors="replace") as f:
            return f.read().split("\n"), os.fstat(f.fileno()).st_mtime
    except OSError:
        return [], 0


EVENT_DAYS = 14   # a unit that fails later than this has most likely another reason


def failed_now():
    """the failed system units"""
    try:
        p = subprocess.run(["systemctl", "--failed", "--plain", "--no-legend"], stdin=subprocess.DEVNULL,
                           capture_output=True, text=True, errors="replace", timeout=5)
    except (OSError, subprocess.SubprocessError):
        return set()
    return {line.split()[0] for line in p.stdout.split("\n") if line.split()}


def units_since(units, since):
    """of these units those still active and not restarted after "since"; all when systemctl cannot say"""
    try:
        p = subprocess.run(["systemctl", "show", "--timestamp=unix", "-p", "Id", "-p", "ActiveState",
                            "-p", "ActiveEnterTimestamp", "--"] + units, stdin=subprocess.DEVNULL,
                           capture_output=True, text=True, errors="replace", timeout=5)
    except (OSError, subprocess.SubprocessError):
        return set(units)
    gone = set()
    for block in p.stdout.split("\n\n"):
        v = dict(ln.split("=", 1) for ln in block.split("\n") if "=" in ln)
        at = v.get("ActiveEnterTimestamp", "").lstrip("@")
        if v.get("ActiveState", "active") != "active" or (at.isdigit() and int(at) > since):
            gone.add(v.get("Id"))
    return set(units) - gone


def _checked(lines):
    """the records of CHECKED_NAME; a list of services without its own time cannot be dated: left out"""
    checked = dict(ln.split("=", 1) for ln in lines if "=" in ln)
    if not re.fullmatch("[0-9]{1,12}", checked.get("stale_at", "")):
        checked.pop("stale", None)
    return checked


def boot_time():
    """when the computer booted; 0 when unknown"""
    up = _read("/proc/uptime")[0]
    return time.time() - float(up[0].split()[0]) if up and up[0] else 0


def found_state(user_state=None, svc_state="/var/lib/aau", current=None):
    """What the newest check with root saw and what may still hold:
    {"pacnew": (time, [paths], hidden number), "stale": (time, [(unit, protected)])}"""
    user_state = user_state or default_user_state()
    best = {}
    for d in (svc_state, user_state):
        for line in _read(os.path.join(d, "found.tsv"))[0]:
            f = [CTRL_RE.sub("", x) for x in line.split("\t")]
            if len(f) < 2 or f[0] not in ("pacnew", "stale") or not re.fullmatch("[0-9]{1,12}", f[1]):
                continue
            at = int(f[1])
            if f[0] in best and best[f[0]][0] >= at:
                continue
            if f[0] == "stale":
                best["stale"] = (at, [(x.rpartition("=")[0], x.rpartition("=")[2]) for x in f[2:] if "=" in x])
            elif len(f) > 2 and re.fullmatch("[0-9]{1,6}", f[2]):
                best["pacnew"] = (at, f[3:], int(f[2]))
    lines, mtime = _read(os.path.join(user_state, CHECKED_NAME))
    last_run = max(_read(os.path.join(svc_state, "last.status"))[1], _read(os.path.join(user_state, "run.status"))[1])
    if mtime >= last_run:
        checked = _checked(lines)
        protected = set(checked.get("protected", "").split())
        protected.update(u for u, k in best.get("stale", (0, []))[1] if k == "1")
        for key in ("pacnew", "stale"):
            if key not in checked:
                continue
            at = int(checked["stale_at"]) if key == "stale" else int(mtime)
            if key not in best or at >= best[key][0]:
                names = checked[key].split()
                best[key] = (at, names, 0) if key == "pacnew" else (at, [(n, "1" if n in protected else "0") for n in names])
    if "pacnew" in best:
        at, paths, hidden = best["pacnew"]
        best["pacnew"] = (at, [p for p in paths if not _gone(p)], hidden)
    if "stale" in best:
        at, units = best["stale"]
        if at < boot_time():
            units = []   # booted since
        if units:
            still = (current or units_since)([u for u, _ in units], at)
            units = [(u, k) for u, k in units if u in still]
        best["stale"] = (at, units)
    return best


def closed_path(path):
    """True = a directory above the file is not open to everyone (path_open of the engine, which counts such
    .pacnew files in found.tsv without their names)"""
    d = os.path.dirname(path)
    while d not in ("", os.sep):
        try:
            if os.stat(d).st_mode & 5 != 5:
                return True
        except OSError:
            return True
        d = os.path.dirname(d)
    return False


def _gone(path):
    try:
        os.lstat(path)
    except FileNotFoundError:
        return True
    except OSError:
        pass
    return False


def kept_events(svc_state, failed=None, user_state=None):
    """What earlier rounds saw (events.tsv), as long as it still holds: a unit while it is failed, a recommended
    restart until the computer has booted again."""
    now = time.time()
    up = _read("/proc/uptime")[0]
    boot = now - float(up[0].split()[0]) if up and up[0] else 0
    units, packages = {}, {}
    lines = _read(os.path.join(svc_state, "events.tsv"))[0]
    if user_state and user_state != svc_state:   # manual runs write there
        lines += _read(os.path.join(user_state, "events.tsv"))[0]
    for line in sorted(lines):
        f = [CTRL_RE.sub("", x) for x in line.split("\t")]
        if len(f) != 3 or not re.fullmatch("[0-9]{1,12}", f[0]):
            continue
        at = int(f[0])
        if f[1] in ("failed_units", "after_boot") and now - at < EVENT_DAYS * 86400:
            units.update((name, f[1]) for name in f[2].split())
        elif f[1] == "reboot_hint" and at >= boot:
            packages.update((name, True) for name in f[2].split())
    if units:
        still = (failed or failed_now)()
        units = {name: key for name, key in units.items() if name in still}
    out = []
    for key in ("after_boot", "failed_units"):
        names = [name for name, k in units.items() if k == key]
        if names:
            out.append((key, names))
    if packages:
        out.append(("reboot_hint", " ".join(packages)))
    return out


def libs_broken(user_state, svc_state, sysdir="/usr/lib", local="/var/lib/pacman/local"):
    """(packages of the library records that lack the library now, time of the newest record). A cheap form of
    libs_still: the package is installed and the library is not there."""
    try:
        installed = {d.rsplit("-", 2)[0] for d in os.listdir(local)}
    except OSError:
        installed = None
    names, newest = [], 0
    for d in (svc_state, user_state):
        lines, mtime = _read(os.path.join(d, "libs.broken"))
        newest = max(newest, mtime)
        for line in lines:
            pkg, _, lib = CTRL_RE.sub("", line).partition(": ")
            if (re.fullmatch("[A-Za-z0-9@_+][A-Za-z0-9@._+-]*", pkg) and re.fullmatch("[A-Za-z0-9._+-]+", lib)
                    and pkg not in names and (installed is None or pkg in installed)
                    and not os.path.exists(os.path.join(sysdir, lib))):
                names.append(pkg)
    return names, newest


def stop_expired(svc_state="/var/lib/aau", uptime="/proc/uptime", news_last=None):
    """True = the last service run stopped only at the question which services to restart, and the computer has
    booted since; or it stopped at unread Arch news and they were read since (the file of "last seen" is newer).
    Every other stop stays."""
    last = (_read(os.path.join(svc_state, "last-run"))[0] or [""])[0].split()
    if len(last) < 3 or last[1] != "3" or not re.fullmatch("[0-9]{1,12}", last[2]):
        return False
    why = [ln[5:] for ln in _read(os.path.join(svc_state, "last.status"))[0] if ln.startswith("stop=")]
    if why and "Select the news to read" in why[-1]:
        try:
            read = os.stat(news_file(svc_state, news_last)).st_mtime
        except OSError:
            return False
        return read >= int(last[2])
    if not why or not why[-1].startswith("a choice needs you: ") or "Select the service(s) to restart" not in why[-1]:
        return False
    up = _read(uptime)[0]
    return bool(up and up[0]) and int(last[2]) < time.time() - float(up[0].split()[0])


# the reasons of ab-status.tsv that mean: a build did not give a package (engine.sh)
AB_FAILED = ("build failed", "the last build failed", "stopped by the build time limit", "the build produced",
             "dependencies not in the repositories", "installing the dependencies failed")


def cooldown_until(name, svc_state="/var/lib/aau"):
    """epoch from which the service can build the new commits of this package; 0 = it is not cooling down"""
    for line in _read(os.path.join(svc_state, "ab-status.tsv"))[0]:
        f = line.split("\t")
        if len(f) == 7 and f[0] == name and f[4] in ("ok", "note") and re.fullmatch("[0-9]{1,12}", f[6]):
            return int(f[6])
    return 0


def todo(user_state=None, svc_state="/var/lib/aau", modules="/usr/lib/modules", release=None, counter=None, failed=None):
    """What the user can act on, shared by the tray and the tab Status: ("stop",), ("failed", exit), ("overdue",),
    ("aur", name, reason), ("aur_failed", name, reason), ("aur_pending", n, names), ("pacnew", n), ("rebuild", [names]), ("libs", [names]),
    ("stale", [units]), ("restart", kernel release), ("warnings", runs)"""
    user_state = user_state or default_user_state()
    out = []
    last = (_read(os.path.join(svc_state, "last-run"))[0] or [""])[0].split()
    rc = last[1] if len(last) >= 3 else ""
    if rc == "3":
        if not stop_expired(svc_state):
            out.append(("stop",))
    elif rc not in ("", "0", "2", "4"):
        out.append(("failed", rc))
    if os.path.isfile(os.path.join(user_state, "stale.notified")):
        out.append(("overdue",))
    for line in _read(os.path.join(svc_state, "ab-status.tsv"))[0]:
        f = [CTRL_RE.sub("", x) for x in line.split("\t")]
        if len(f) not in (6, 7):
            continue
        name, code, reason = f[0], f[4], f[5]
        # the run after a config refusal only says "the last build failed": it is still a refusal
        if code == "refused" or (reason.startswith("the last build failed") and "/" not in name
                                 and os.path.isfile(os.path.join(svc_state, "ab-%s.confdiff" % name))):
            out.append(("aur", name, reason if code == "refused" else "changed config file(s) in /etc"))
        elif code == "note" and reason.startswith(AB_FAILED):
            out.append(("aur_failed", name, reason))
    # what the last round reported (system part, then user part), corrected by a newer check of the tab Status
    found, when = {}, 0
    for path in (os.path.join(svc_state, "last.status"), os.path.join(user_state, "run.status")):
        lines, mtime = _read(path)
        when = max(when, mtime)
        found.update(CTRL_RE.sub("", ln).split("=", 1) for ln in lines if "=" in ln
                     # services on old code of a run before this boot run the new code now
                     and not (ln.startswith("stale=") and mtime < boot_time()))
    lines, mtime = _read(os.path.join(user_state, CHECKED_NAME))
    checked = _checked(lines) if mtime >= when else {}

    if found.get("libs_would"):
        out = [("stop", found["libs_would"].split(";")) if i == ("stop",) else i for i in out]

    def number(text):
        return int(text) if re.fullmatch("[0-9]{1,6}", text) else 0

    if number(found.get("aur_pending", "")):
        out.append(("aur_pending", number(found["aur_pending"]), found.get("aur_pending_names", "")))
    count = len(checked["pacnew"].split()) if "pacnew" in checked else number(found.get("pacnew", ""))
    if count:
        out.append(("pacnew", count))
    rebuild = checked["rebuild"].split() if "rebuild" in checked else \
        found.get("rebuild_names", "").replace(",", " ").split()
    if rebuild:
        out.append(("rebuild", rebuild))
    # the check of the tab, unless a run has written the records since
    libs, recorded = libs_broken(user_state, svc_state)
    if "libs" in checked and mtime >= recorded:
        libs = checked["libs"].split()
    if libs:
        out.append(("libs", libs))
    stale = (checked["stale"] if "stale" in checked else found.get("stale", "")).split()
    if stale:
        out.append(("stale", stale))
    state = found_state(user_state, svc_state)
    if "pacnew" in state:
        out = [i for i in out if i[0] != "pacnew"]
        if len(state["pacnew"][1]) + state["pacnew"][2]:
            out.append(("pacnew", len(state["pacnew"][1]) + state["pacnew"][2]))
    if "stale" in state:
        out = [i for i in out if i[0] != "stale"]
        if state["stale"][1]:
            out.append(("stale", [u for u, _ in state["stale"][1]]))
    # the check of the tab can only clear the orphans the last run reported (it does not know au.orphans)
    if number(found.get("orphans", "")) and checked.get("orphans", "-").strip():
        out.append(("orphans", number(found["orphans"])))
    out += kept_events(svc_state, failed, user_state)
    release = release or os.uname().release
    # no modules of the running kernel any more: it was replaced by an update
    if os.path.isdir(modules) and not os.path.isdir(os.path.join(modules, release)):
        out.append(("restart", release))
    unread = (counter or Counter(user_state, svc_state)).read()[0]
    if unread:
        out.append(("warnings", unread))
    return out


def todo_count(items):
    """lines of "To do": one per file or package, one for all the services on old code"""
    return sum(i[1] if i[0] == "pacnew" else len(i[1]) if i[0] in ("rebuild", "libs", "after_boot", "failed_units") else 1
               for i in items)


def main(argv):
    """aau --warnings: the text of the logs on stdin.  show STATE_DIR ALL(0|1) N MARK(0|1) COLOR(0|1)"""
    if len(argv) != 6 or argv[0] != "show" or not argv[3].isdigit():
        print("usage: aau --warnings [-a] [--no-mark] [N]", file=sys.stderr)
        return 2
    state, show_all, limit, may_mark, color = argv[1], argv[2] == "1", int(argv[3]), argv[4] == "1", argv[5] == "1"
    entries = parse(sys.stdin.buffer.read().decode("utf-8", "replace"))
    mark = load_mark(state, entries, save=may_mark)
    r, red, yellow, dim = ("\033[0m", "\033[31m", "\033[33m", "\033[2m") if color else ("",) * 4
    if not entries:
        print("No warnings or errors recorded. Good.")
        return 0
    all_rows = rows(entries, mark, merge=not show_all, news_read=news_read_date())
    # every unread row is shown; the limit applies to the older, already read ones
    first = max(0, len(all_rows) - limit)
    for i, row in enumerate(all_rows):
        if i < first and not row["new"]:
            continue
        extra = "  %s(×%d, since %s)%s" % (dim, row["count"], row["first"], r) if row["count"] > 1 else ""
        print("%s%s%s %s%s  %-7s%s  %s%s%s%s" % (
            yellow if row["new"] else "", "●" if row["new"] else " ", r if row["new"] else "",
            dim, row["date"], row["mode"], r,
            yellow if row["level"] == "warn" else red, row["text"], r, extra))
    print("%sfull log of a run: aau --log -k%s" % (dim, r))
    sys.stdout.flush()
    if may_mark:
        write_mark(state, newest(entries))
    return 0


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    try:
        raise SystemExit(main(sys.argv[1:]))
    except BrokenPipeError:
        raise SystemExit(1)
