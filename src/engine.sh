# engine.sh - the update steps: rules (runtime), core, expect script, history.
# Shared by aau and aau-root; NOT part of aau-config (build.sh checks that nothing there calls it).

# lines that mark a failed step: our ==> ERROR/WARNING and pacman's "error:"
# harmless "==> WARNING:" texts (start of the text after the marker): not treated as a failure
WARN_IGNORE=("Possibly missing firmware" "insufficient columns available for table display")   # @WARN_IGNORE@ synced by build.sh from src/warn-ignore.txt

warn_regex() {
  local alt p k mk='ERROR:|WARNING:' ign=""
  for p in "${WARN_IGNORE[@]}"; do ign+="${ign:+|}$(to_re "$p")"; done
  local -a parts=() alts=()
  # makepkg and the hooks print their markers translated too (gettext domain pacman-scripts)
  for k in 'ERROR:' 'WARNING:'; do
    IFS=$SEP read -ra alts <<<"${LOC["pacman-scripts|$k"]-}"
    for alt in "${alts[@]}"; do [ -n "$alt" ] && mk+="|$(to_re "$alt")"; done
  done
  if [ -n "$ign" ]; then
    parts+=("==> (?:$mk)(?!(?:\\s|\\x1b\\[[0-9;]*m|\\x1b[()][A-Za-z0-9])*(?:$ign))")
  else
    parts+=("==> (?:$mk)")
  fi
  # plain "error:" lines of pacman and paru
  parts+=("$(to_re 'error:')")
  for k in pacman paru; do
    IFS=$SEP read -ra alts <<<"${LOC["$k|error:"]-}"
    for alt in "${alts[@]}"; do [ -n "$alt" ] && parts+=("$(to_re "$alt")"); done
  done
  printf '(?:^|[\\r\\n])(?:\\x1b\\[[0-9;]*m)*(?:%s)[^\\r\\n]*' "$(IFS='|'; echo "${parts[*]}")"
}

# Soft level: pacman's plain "warning:" lines (and their translation). They are recorded like any warning
# (warnings.log, history, notification, exit 2) but never stop the service (no auto_warned): many are harmless.
# Not matched: lines about .pacnew / .pacsave (step_pacnew reports those itself; the suffix is
# language-independent) and WARN_IGNORE texts. Switched off by nt.pacwarn = no (AAU_SOFTWARN=0).
soft_warn_regex() {
  local p t ign="" part
  local -a parts=() alts=()
  for p in "${WARN_IGNORE[@]}"; do ign+="${ign:+|}$(to_re "$p")"; done
  # pacman's own message from WARN_IGNORE, in the language pacman prints it
  if command -v gettext >/dev/null 2>&1; then
    t=$(gettext -e -d pacman 'insufficient columns available for table display\n')
    [ -z "$t" ] || ign+="${ign:+|}$(to_re "$t")"
  fi
  IFS=$SEP read -ra alts <<<"${LOC["pacman|warning:"]-}${SEP}${LOC["paru|warning:"]-}"
  for t in 'warning:' "${alts[@]}"; do
    [ -n "$t" ] || continue
    part=$(to_re "$t")
    part+='(?![^\r\n]*\.pac(?:new|save))'
    [ -z "$ign" ] || part+="(?!(?:\\s|\\x1b\\[[0-9;]*m|\\x1b[()][A-Za-z0-9])*(?:$ign))"
    parts+=("$part")
  done
  printf '(?:^|[\\r\\n])(?:\\x1b\\[[0-9;]*m)*(?:%s)[^\\r\\n]*' "$(IFS='|'; echo "${parts[*]}")"
}

# a yes/no question of paru, in English and in the active language
paru_regex() { # msgid
  local t re
  local -a alts=() parts=()
  IFS=$SEP read -ra alts <<<"${LOC["paru|$1"]-}"
  for t in "$1" "${alts[@]}"; do [ -z "$t" ] || parts+=("$(to_re "$t")"); done
  re=$(IFS='|'; echo "${parts[*]}")
  printf '(?:^|::)\\s*(?:%s)\\s*\\[[A-Za-z]/[A-Za-z]\\](?::|：)?\\s*$' "$re"
}

# action<TAB>kind<TAB>regex, one rule per line
build_rules() {
  local i dom key alt retry
  for dom in Arch-Update pacman pacman-scripts paru libalpm; do load_loc "$dom"; done
  for ((i = 0; i < ${#K[@]}; i++)); do
    case "${T[i]}" in opt|text) continue ;; esac
    act_=${V[i]}
    if [ "${AUTO:-0}" = 1 ] && [ -n "${VS[i]-}" ]; then act_=${VS[i]}; fi   # the service profile (aau-root, agent)
    [ "$act_" = stop ] && act_=ask   # "stop" (service value) = the question stops the run = ask
    case "${K[i]}:$act_" in au.pacnew:ask) act_=ah ;; au.reboot:warn|au.pacnew:notify|au.orphans:notify) act_=no ;; au.services:smart|au.news:warn) act_=skip ;; esac
    printf '%s\t%s\t%s\n' "$act_" "${T[i]}" "$(item_regex "$i")"
  done
  # AUR review: the keyboard stays yours over the pager, and accepting is always your own answer
  printf 'hold\tyn\t%s\n' "$(paru_regex "${PARU_REVIEW_IDS[0]}")"
  printf 'ask\tyn\t%s\n' "$(paru_regex "${PARU_REVIEW_IDS[1]}")"
  # without the review paru asks "Proceed with installation?" itself, and its translation can differ from
  # pacman's: the same answer as Install updates (pm.install)
  i=$(idx_of pr.noreview)
  if [ "$i" -ge 0 ] && [ "${V[i]}" = yes ]; then
    i=$(idx_of pm.install)
    [ "$i" -lt 0 ] || printf '%s\tyn\t%s\n' "${V[i]}" "$(paru_regex "Proceed with installation?")"
  fi
  printf 'error\twarn\t%s\n' "$(warn_regex)"
  # lines that a rule of /etc/aau/warn-nostop may exempt: makepkg warnings only, never errors
  local -a nsm=() nsa=()
  local m
  IFS=$SEP read -ra nsa <<<"${LOC["pacman-scripts|WARNING:"]-}"
  for m in 'WARNING:' "${nsa[@]}"; do [ -z "$m" ] || nsm+=("$(to_re "$m")"); done
  printf 'nostop\tnostop\t^==> (?:%s)\n' "$(IFS='|'; echo "${nsm[*]}")"
  retry=$(to_re "failed retrieving file '%s' from %s : %s")
  for key in "${!LOC[@]}"; do
    [[ $key == "libalpm|failed retrieving file "* ]] || continue
    local -a translations
    IFS=$SEP read -ra translations <<<"${LOC[$key]}"
    for alt in "${translations[@]}"; do retry+="|$(to_re "$alt")"; done
  done
  printf 'retry\tdownload_error\t%s\n' "^[^:]+:\s*(?:$retry)$"
  if [ "${AAU_SOFTWARN:-1}" = 1 ]; then printf 'soft\tsoftwarn\t%s\n' "$(soft_warn_regex)"; fi
}

# options from the config; an exported AAU_SQUEEZE / AAU_SUMMARY wins
apply_opts() {
  local i
  for ((i = 0; i < ${#K[@]}; i++)); do
    case "${K[i]}" in
      opt.squeeze) [ -z "${AAU_SQUEEZE+x}" ] && { [ "${V[i]}" = yes ] && SQUEEZE=1 || SQUEEZE=0; } ;;
      opt.hm)      if [ "${V[i]}" = yes ]; then AAU_HM=1; else AAU_HM=0; fi; export AAU_HM ;;
      hm.partial)  mode_val "$i"; AAU_HM_PARTIAL=$MV; export AAU_HM_PARTIAL ;;
      hm.none)     mode_val "$i"; AAU_HM_NONE=$MV; export AAU_HM_NONE ;;
      hm.api)      mode_val "$i"; AAU_HM_API=$MV; export AAU_HM_API ;;
      au.services) mode_val "$i"; AAU_SERVICES=$MV; export AAU_SERVICES ;;
      au.keep)     AAU_SERVICES_PROT=${V[i]}; export AAU_SERVICES_PROT ;;
      au.allow)    AAU_SERVICES_ALLOW=${V[i]}; export AAU_SERVICES_ALLOW ;;
      au.keepn)    AAU_CACHE_KEEP=${V[i]}; export AAU_CACHE_KEEP ;;
      au.news)     mode_val "$i"; AAU_NEWS_MODE=$MV; export AAU_NEWS_MODE ;;
      au.newsfail) AAU_NEWS_FAIL=${V[i]}; export AAU_NEWS_FAIL ;;
      au.libs)     AAU_LIBS=${V[i]}; export AAU_LIBS ;;
      au.orphans)  mode_val "$i"; AAU_ORPHANS=$MV; export AAU_ORPHANS ;;
      au.pacnew)   mode_val "$i"; AAU_PACNEW=$MV; export AAU_PACNEW ;;
      au.reboot)   mode_val "$i"; AAU_REBOOT=$MV; export AAU_REBOOT ;;
      fp.update)   mode_val "$i"; if [ "$MV" = yes ]; then AAU_FLATPAK=1; else AAU_FLATPAK=0; fi; export AAU_FLATPAK ;;
      ai.update)   mode_val "$i"; if [ "$MV" = yes ]; then AAU_APPIMAGE=1; else AAU_APPIMAGE=0; fi; export AAU_APPIMAGE ;;
      aur.enable)  mode_val "$i"; if [ "$MV" = yes ] && [ "$(aur_master)" = yes ]; then AAU_AUR_ON=1; else AAU_AUR_ON=0; fi; export AAU_AUR_ON ;;
      pr.noreview) if [ "${V[i]}" = yes ]; then AAU_NOREVIEW=1; else AAU_NOREVIEW=0; fi; export AAU_NOREVIEW ;;
      ab.enable)   if [ "${V[i]}" = yes ]; then AAU_AB=1; else AAU_AB=0; fi; export AAU_AB ;;
      ab.source)   AAU_AB_SOURCE=${V[i]}; export AAU_AB_SOURCE ;;
      ab.pkgs)     AAU_AB_PKGS=${V[i]}; export AAU_AB_PKGS ;;
      ab.cooldown) AAU_AB_DAYS=$((10#${V[i]})); export AAU_AB_DAYS ;;
      ab.deps)     if [ "${V[i]}" = yes ]; then AAU_AB_DEPS=1; else AAU_AB_DEPS=0; fi; export AAU_AB_DEPS ;;
      ab.minmem)   AAU_AB_MEM_GB=${V[i]}; export AAU_AB_MEM_GB ;;
      ab.cpuwait)  if [ "${V[i]}" = yes ]; then AAU_AB_CPUWAIT=1; else AAU_AB_CPUWAIT=0; fi; export AAU_AB_CPUWAIT ;;
      ab.cpucore)  AAU_AB_CPU_CORE=${V[i]}; export AAU_AB_CPU_CORE ;;
      ab.cputotal) AAU_AB_CPU_TOTAL=${V[i]}; export AAU_AB_CPU_TOTAL ;;
      ab.cpuwin)   AAU_AB_CPU_WIN=${V[i]}; export AAU_AB_CPU_WIN ;;
      ab.retry)    AAU_AB_RETRY=${V[i]}; export AAU_AB_RETRY ;;
      ab.prio)     AAU_AB_PRIO=${V[i]}; export AAU_AB_PRIO ;;
      ab.timeout)  AAU_AB_TIMEOUT_H=${V[i]}; export AAU_AB_TIMEOUT_H ;;
      up.ac)       if [ "${V[i]}" = yes ]; then AAU_UP_AC=1; else AAU_UP_AC=0; fi; export AAU_UP_AC ;;
      up.minbat)   AAU_UP_MINBAT=${V[i]}; export AAU_UP_MINBAT ;;
      ab.ac)       if [ "${V[i]}" = yes ]; then AAU_AB_AC=1; else AAU_AB_AC=0; fi; export AAU_AB_AC ;;
      ab.minbat)   AAU_AB_MINBAT=${V[i]}; export AAU_AB_MINBAT ;;
      ck.scan)     if [ "${V[i]}" = yes ]; then AAU_AB_SCAN=1; else AAU_AB_SCAN=0; fi; export AAU_AB_SCAN ;;
      ck.ignore)   AAU_CK_IGNORE=${V[i]}; export AAU_CK_IGNORE ;;
      opt.summary) [ -z "${AAU_SUMMARY+x}" ] && { [ "${V[i]}" = yes ] && SUMMARY=1 || SUMMARY=0; } ;;
      nt.pacwarn)  if [ "${V[i]}" = yes ]; then AAU_SOFTWARN=1; else AAU_SOFTWARN=0; fi; export AAU_SOFTWARN ;;
    esac
  done
}

# ============================================================ core (the update steps)
# Runs inside the expect pty ("aau --core"). It prints the same questions the rules
# know (texts from the catalog) and calls pacman / paru / flatpak / paccache / pacdiff
# itself. Warnings and errors use the "==> WARNING:" / "==> ERROR:" markers that the
# expect part watches; print one only for a real problem (in the service it stops the run).

# Arch news: python3 standard library only. Subcommands:
#   list N LAST CACHE   print the N newest news, [NEW] = newer than LAST (epoch);
#                       exit 10 = nothing new, 11 = could not fetch
#   show CACHE N...     print the chosen news (numbers from "list")
#   full N LAST         print the unread ones of the N newest in full (exit codes as "list")
#   seen CACHE FILE     store the newest timestamp of CACHE in FILE
read -r -d '' NEWS_PY <<'PYEOF'
import json, os, re, sys, time, urllib.request
import xml.etree.ElementTree as ET
from email.utils import parsedate_to_datetime
from html.parser import HTMLParser

FEED = os.environ.get("AAU_NEWS_URL", "https://archlinux.org/feeds/news/")

class Text(HTMLParser):
    def __init__(self):
        super().__init__()
        self.out = []
        self.href = None
    def handle_starttag(self, tag, attrs):
        if tag in ("p", "div", "br", "pre", "h1", "h2", "h3", "h4", "ul", "ol"):
            self.out.append("\n")
        elif tag == "li":
            self.out.append("\n  * ")
        elif tag == "a":
            self.href = dict(attrs).get("href")
    def handle_endtag(self, tag):
        if tag in ("p", "pre", "h1", "h2", "h3", "h4", "ul", "ol"):
            self.out.append("\n")
        elif tag == "a" and self.href and self.href.startswith("http"):
            self.out.append(" <" + self.href + ">")
            self.href = None
    def handle_data(self, data):
        self.out.append(data)

def to_text(markup):
    p = Text()
    p.feed(markup)
    return re.sub(r"\n{3,}", "\n\n", "".join(p.out)).strip()

def fetch():
    req = urllib.request.Request(FEED, headers={"User-Agent": "aau"})
    with urllib.request.urlopen(req, timeout=20) as r:
        root = ET.fromstring(r.read(2000000))
    items = []
    for it in root.iter("item"):
        ts = int(parsedate_to_datetime(it.findtext("pubDate")).timestamp())
        items.append((ts, (it.findtext("title") or "").strip(),
                      (it.findtext("link") or "").strip(),
                      it.findtext("description") or ""))
    items.sort(key=lambda x: x[0], reverse=True)
    return items

def day(ts):
    return time.strftime("%Y-%m-%d", time.gmtime(ts))

def main():
    cmd = sys.argv[1]
    if cmd == "list":
        n, last, cache = int(sys.argv[2]), int(sys.argv[3]), sys.argv[4]
        try:
            items = fetch()[:n]
        except Exception as e:
            print("%s: %s" % (type(e).__name__, e))
            return 11
        with open(cache, "w") as f:
            json.dump([{"ts": t, "title": ti, "link": l, "text": to_text(d)}
                       for t, ti, l, d in items], f)
        if not any(t > last for t, _, _, _ in items):
            return 10
        for k, (t, ti, l, d) in enumerate(items, 1):
            print("  %d) %s %s  %s" % (k, "[NEW]" if t > last else "     ", day(t), ti))
        return 0
    if cmd == "full":   # the news newer than LAST in full; the first line is the time of the newest one
        n, last = int(sys.argv[2]), int(sys.argv[3])
        try:
            new = [i for i in fetch()[:n] if i[0] > last]
        except Exception as e:
            print("%s: %s" % (type(e).__name__, e))
            return 11
        if not new:
            return 10
        print(new[0][0])
        for t, ti, l, d in new:
            print("\n== %s (%s) ==\n%s\n\n%s" % (ti, day(t), l, to_text(d)))
        return 0
    if cmd == "show":
        with open(sys.argv[2]) as f:
            data = json.load(f)
        for a in sys.argv[3:]:
            i = int(a) - 1
            if 0 <= i < len(data):
                d = data[i]
                print("\n== %s (%s) ==\n%s\n\n%s" % (d["title"], day(d["ts"]), d["link"], d["text"]))
        return 0
    if cmd == "seen":
        with open(sys.argv[2]) as f:
            data = json.load(f)
        if data:
            with open(sys.argv[3], "w") as f:
                f.write("%d\n" % max(d["ts"] for d in data))
        return 0
    if cmd == "ts":
        with open(sys.argv[2]) as f:
            data = json.load(f)
        print(max([d["ts"] for d in data] or [0]))
        return 0
    return 2

sys.exit(main())
PYEOF

# stale services: running units whose main process still maps deleted files (needs root)
read -r -d '' STALE_SH <<'SHEOF'
systemctl list-units --type=service --state=running --no-legend --plain 2>/dev/null |
while read -r unit _; do
  case "$unit" in aau.service|aau-agent.service|aau-run.service) continue ;; esac
  pid=$(systemctl show -p MainPID --value "$unit" 2>/dev/null)
  case "$pid" in ''|0|1|*[!0-9]*) continue ;; esac
  if grep -qE ' (/usr|/lib|/opt)[^ ]* \(deleted\)$' "/proc/$pid/maps" 2>/dev/null; then
    echo "$unit"
  fi
done
SHEOF

cinfo() { printf '%s\n' "$*"; }
# one line per update source after its check: name, list of pending updates
src_state() {
  local n; n=$(count "$2")
  if [ "$n" -gt 0 ]; then cinfo "-> $1: $n pending"; else cinfo "-> $1: up to date"; fi
}
# run status for the notification (read by auto_notify)
st() { [ -n "${AAU_STATUS:-}" ] && printf '%s=%s\n' "$1" "$2" >> "$AAU_STATUS"; return 0; }
# like st, and kept for the tab Status: the next round overwrites the run status (the 50 newest records stay)
st_keep() { # key value
  st "$1" "$2"
  [ -n "${STATE_DIR:-}" ] || return 0
  local f=$STATE_DIR/events.tsv
  ( umask 022; { tail -n 49 -- "$f"; printf '%s\t%s\t%s\n' "$(date +%s)" "$1" "$2"; } > "$f.new" \
      && mv -f -- "$f.new" "$f" ) 2>/dev/null
  return 0
}
# 0 = every directory above the file is open to everyone, so its name is no secret
path_open() { # absolute path
  local d=${1%/*} m
  while [ -n "$d" ]; do
    m=$(stat -c %a -- "$d" 2>/dev/null) || return 1
    (( (8#$m & 5) == 5 )) || return 1
    d=${d%/*}
  done
  return 0
}
# What the tab Status shows without sudo (found.tsv): the present state, one line per check with its time. Of
# .pacnew files in closed directories only the number is kept. A check that cannot be made keeps its old line.
st_found() {
  [ -n "${STATE_DIR:-}" ] || return 0
  [ "$(id -u)" = 0 ] || sudo -n true 2>/dev/null || return 0
  local f=$STATE_DIR/found.tsv now out p u keep hidden=0 names="" pac stale
  now=$(date +%s)
  pac=$(grep -a '^pacnew'$'\t' "$f" 2>/dev/null) || pac=""
  stale=$(grep -a '^stale'$'\t' "$f" 2>/dev/null) || stale=""
  if [ "${AAU_PACNEW:-}" = no ]; then pac=""
  elif command -v pacdiff >/dev/null 2>&1 && out=$(probe_root pacdiff -o 2>/dev/null); then
    while IFS= read -r p; do
      [[ $p == /* ]] || continue
      if path_open "$p"; then names+=$'\t'${p//[[:cntrl:]]/ }; else hidden=$((hidden + 1)); fi
    done <<<"$out"
    pac=pacnew$'\t'$now$'\t'$hidden$names
  fi
  if out=$(probe_root bash -c "$STALE_SH" 2>/dev/null); then
    stale=stale$'\t'$now
    while IFS= read -r u; do
      [ -n "$u" ] || continue
      if svc_keep "$u"; then keep=1; else keep=0; fi
      stale+=$'\t'$u=$keep
    done <<<"$out"
  fi
  ( umask 022; printf '%s\n' "$pac" "$stale" > "$f.new" && mv -f -- "$f.new" "$f" ) 2>/dev/null
  return 0
}
# the running kernel's modules are gone -> a newer kernel replaced it
reboot_pending() { [ ! -d "/usr/lib/modules/$(uname -r)" ]; }
cwarn() { printf '==> WARNING: %s\n' "$*"; }
cerr()  { printf '==> ERROR: %s\n' "$*"; }

# chaotic-aur packages with a pending update that the AUR check could not vouch for.
# $1 = checkupdates output. The only input is AAU_HOLD, set by the process that ran the check itself
# (names; "*" = every one). A name counts only if it is valid and pacman really gets it from chaotic-aur.
held_back() {
  local tok n r all=0 out=""
  local re='^[A-Za-z0-9@_+][A-Za-z0-9@._+-]*$'
  local -a toks=()
  local -A want=()
  read -ra toks <<<"${AAU_HOLD-}"
  for tok in "${toks[@]}"; do
    if [ "$tok" = '*' ]; then all=1
    elif [[ $tok =~ $re ]]; then want[$tok]=1; fi
  done
  [ "$all" = 1 ] || [ "${#want[@]}" -gt 0 ] || return 0
  while read -r n _; do
    [[ $n =~ $re ]] || continue
    if [ "$all" = 1 ] || [ -n "${want[$n]-}" ]; then
      r=$(LC_ALL=C pacman -Si -- "$n" 2>/dev/null | awk '/^Repository/ { print $3; exit }')
      [ "$r" = "${ATOLL_CHAOTIC_REPO:-chaotic-aur}" ] && out+="${out:+ }$n"
    fi
  done <<<"$1"
  printf '%s' "$out"
}

# ---- versions held after "aau --rollback": "name version [epoch reason]" per line. Only exactly that version is
# skipped. epoch and reason are only shown (aau logs, tab Status); holds written by older versions lack them.
held_file() { echo "${AAU_HELD_FILE:-/etc/aau/held}"; }
held_rows() { # the valid lines in full: "name version" or "name version epoch reason"
  local f n v at why; f=$(held_file)
  [ -r "$f" ] || return 0
  while read -r n v at why; do
    [[ $n =~ $AB_NAME_RE && $v =~ $AB_VER_RE ]] || continue
    if [[ $at =~ ^[0-9]{1,12}$ ]]; then printf '%s %s %s %s\n' "$n" "$v" "$at" "${why//[[:cntrl:]]/ }"
    else printf '%s %s\n' "$n" "$v"; fi
  done < "$f"
  return 0
}
held_list() { held_rows | awk '{ print $1, $2 }'; }
held_write() { # the whole list on stdin
  local f; f=$(held_file)
  if [ -w "${f%/*}" ]; then cat > "$f" && chmod 644 -- "$f"
  else # before the first save of the config there is no /etc/aau yet
    { [ -d "${f%/*}" ] || as_root install -d -m 755 -o root -g root -- "${f%/*}"; } &&
      as_root tee -- "$f" >/dev/null && as_root chmod 644 -- "$f"
  fi
}
held_add() { # "name version" ... ; HELD_WHY = why they are held. A hold that exists keeps its time and reason.
  local all now; now=$(date +%s)
  all=$( { held_rows; printf '%s\n' "$@" | awk -v at="$now" -v why="${HELD_WHY:-}" 'NF >= 2 { print $1, $2, at, why }'; } \
    | awk '!seen[$1 " " $2]++' | sort )
  held_write <<<"$all"
}
held_remove() { # package names, or "all"
  local all=""
  [ "${1:-}" = all ] || all=$(held_rows | awk -v r=" $* " 'index(r, " " $1 " ") == 0')
  held_write <<<"$all"
}
held_match() { grep -qxF -- "$1 $2" <<<"$(held_list)"; }
held_commit() { # name upstream-commit -> the commit is the one of a held -git version
  local n v hex
  while read -r n v; do
    [ "$n" = "$1" ] || continue
    hex=$(ab_hex_of "$v")
    [ -n "$hex" ] && [[ $2 == "$hex"* ]] && return 0
  done < <(held_list)
  return 1
}
# $1 = pending list "name old -> new" -> HV_KEEP (the list without held ones), HV_SKIP (their names)
held_split() {
  local line n a b v all
  HV_KEEP=""; HV_SKIP=""; all=$(held_list)
  [ -n "$all" ] || { HV_KEEP=$1; return 0; }
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    read -r n a b v _ <<<"$line"
    if grep -qxF -- "$n $v" <<<"$all"; then
      HV_SKIP+="${HV_SKIP:+ }$n"
      cinfo "-> held after undo: $n $v (release: aau --unhold $n)"
    else
      HV_KEEP+="${HV_KEEP:+$'\n'}$line"
    fi
  done <<<"$1"
}
# drop holds that are obsolete: a newer version than the held one is installed
held_prune() {
  local n v rest cur keep="" old=0
  while read -r n v rest; do
    cur=$(pacman -Q -- "$n" 2>/dev/null | awk '{ print $2 }')
    if [ -n "$cur" ] && [ "$(vercmp "$cur" "$v" 2>/dev/null)" = 1 ]; then old=1
    else keep+="$n $v${rest:+ $rest}"$'\n'; fi
  done < <(held_rows)
  [ "$old" = 0 ] || printf '%s' "$keep" | held_write
}

# ---- failed units after the reboot that follows an update
health_file() { echo "${AAU_HEALTH_FILE:-/var/lib/aau/health}"; }
boot_id() { echo "${AAU_BOOT_ID:-$(cat /proc/sys/kernel/random/boot_id 2>/dev/null)}"; }
# after an update: remember the boot, the time and what had failed before; the first update of a boot wins
health_arm() {
  local f id first="" data; f=$(health_file); id=$(boot_id)
  [ -r "$f" ] && read -r first < "$f"
  [ "$first" != "$id" ] || return 0
  data=$(printf '%s\n%s\n%s' "$id" "$(date '+%F %R')" "${FAILED_BEFORE:-}")
  if [ -w "${f%/*}" ]; then printf '%s\n' "$data" > "$f"
  else printf '%s\n' "$data" | as_root tee -- "$f" >/dev/null 2>&1; fi
  return 0
}
health_check() {
  local f new; local -a l=()
  f=$(health_file)
  [ -r "$f" ] && { [ -w "${f%/*}" ] || [ "$(id -u)" = 0 ]; } || return 0
  mapfile -t l < "$f"
  [ "${l[0]:-}" != "$(boot_id)" ] || return 0
  new=$(comm -13 <(printf '%s\n' "${l[@]:2}" | sort -u) <(failed_units) | grep . | paste -sd' ' -)
  if [ -n "$new" ]; then
    cinfo "-> after the reboot these unit(s) fail (last updates since ${l[1]:-?}): $new"
    st_keep after_boot "$new"
  fi
  rm -f -- "$f"
}

count() { local n=0; [ -n "$1" ] && n=$(printf '%s\n' "$1" | grep -c .); echo "$n"; }

# first column of a package list ("name old -> new"), joined by spaces; safe characters only
names_of() { printf '%s\n' "$1" | awk 'NF { print $1 }' | tr -cd 'A-Za-z0-9@._+\n-' | paste -sd' ' -; }

# yes/no question, same shape as pacman's; Enter = yes
ask_yn() {
  local a
  IFS= read -r -p ":: $1 [Y/n] " a || return 1
  case "$a" in ''|[yYtT]*) return 0 ;; *) return 1 ;; esac
}

# $1 = number of items, $2 = typed answer -> chosen numbers, one per line (0 = all)
# The numbers come out as plain decimals: callers use them in arithmetic ("${units[i - 1]}"), where a typed 08 is an octal
# error that ends the whole run and 010 would be item 8. The answer is split without globbing: a typed * or ? is not a
# pattern for the file names of the current directory.
pick() {
  local max=$1 r=${2//,/ } t
  local -a toks=()
  read -ra toks <<<"$r"
  for t in "${toks[@]}"; do
    case "$t" in
      0) seq 1 "$max"; return ;;
      *[!0-9]*) ;;
      *) [ "${#t}" -le 6 ] || continue   # no item number is that long, and it keeps the arithmetic in range
         t=$((10#$t))
         if [ "$t" -ge 1 ] && [ "$t" -le "$max" ]; then echo "$t"; fi ;;
    esac
  done
}

# paccache dry run -> number of candidates
cache_count() {
  local out n
  out=$(paccache "$@" 2>&1) || true
  n=$(sed -n 's/.*finished[^:]*: *\([0-9][0-9]*\) candidate.*/\1/p' <<<"$out" | tail -1)
  echo "${n:-0}"
}

# root loop that keeps the USER's sudo ticket alive (paru calls sudo as the user), ONLY while paru runs.
# Works only when the ticket is shared between ptys (Defaults timestamp_type=global).
TICKET_PID=""
keep_user_ticket() {
  [ "$(id -u)" = 0 ] && [ -n "$RUSER" ] || return 0
  [ "${AAU_KEEP_SUDO:-1}" = 0 ] && return 0
  local me=$$
  ( while kill -0 "$me" 2>/dev/null; do
      runuser -u "$RUSER" -- sudo -n -v >/dev/null 2>&1
      sleep 50
    done ) </dev/null >/dev/null 2>&1 &
  TICKET_PID=$!
}
stop_user_ticket() { [ -n "$TICKET_PID" ] && kill "$TICKET_PID" 2>/dev/null; TICKET_PID=""; return 0; }

# The C1 control characters (U+0080..U+009F, UTF-8 bytes C2 80..C2 9F) include CSI (U+009B) and OSC (U+009D): some
# terminals act on them like on ESC [ and ESC ]. tr cannot drop a two-byte sequence, so this is a separate step.
# Only that exact pair goes: the other bytes 80..9F are continuation bytes of ordinary UTF-8 text.
strip_c1() { LC_ALL=C sed -E 's/\xc2[\x80-\x9f]//g'; }

# text from the network -> printable text: control characters removed, and anything that looks like
# a [Y/n] prompt is defused, so news text can never pass for a question that aau answers
news_clean() {
  LC_ALL=C tr -d '\000-\010\013-\037\177' | strip_c1 | sed -E 's/\[([A-Za-z](\/[A-Za-z])+)\]/(\1)/g'
}

# the Arch news could not be checked. $1 = how a manual run reports it (cinfo/cwarn), $2 = reason.
# Service: au.newsfail = warn records a warning and goes on, stop ends the run (needs you).
news_failed() {
  local how=$1 why=$2
  if [ "${AAU_AUTO:-0}" != 1 ]; then "$how" "$why"; return 0; fi
  cinfo "-> Arch news not checked: $why"
  if [ "${AAU_NEWS_FAIL:-warn}" = stop ] && [ "${AAU_NEWS_MODE:-ask}" != skip ]; then
    ask_yn "Arch news could not be checked. Continue with the update anyway?"
    return 1
  fi
  st warn "Arch news could not be checked: $why"
  return 0
}

# record the news up to this time as seen (shared root-owned file): only a validated number crosses to root
news_mark() { # epoch
  local tmp rc=1
  [[ $1 =~ ^[0-9]{1,12}$ ]] && [ $((10#$1)) -le $(( $(date +%s) + 3600 )) ] || return 1
  tmp=$(mktemp) || return 1
  printf '%s\n' "$1" > "$tmp" && as_root install -m 644 -o root -g root -- "$tmp" "$NEWS_LAST" && rc=0
  rm -f -- "$tmp"
  return $rc
}

# $1 = direct: not under expect (aau news), no \002 \003 markers. NEWS_RESULT = none, read, unsaved or failed.
step_news() {
  local o=$'\002' c=$'\003'
  [ "${1:-}" != direct ] || { o=""; c=""; }
  NEWS_RESULT=failed
  command -v python3 >/dev/null 2>&1 || { news_failed cinfo "-> Arch news skipped (python3 missing)"; return; }
  have_user || { news_failed cinfo "-> Arch news skipped (no normal user to fetch them as)"; return; }
  local last=0 num=${AAU_NEWS_NUM:-5} out rc n sel ids tdir cache ts
  # fetching and parsing happen as the normal user, in its own temp dir; root only gets a number back
  tdir=$(as_user mktemp -d 2>/dev/null) || { news_failed cwarn "could not create a temp directory for the Arch news"; return; }
  cache="$tdir/news.json"
  [ -r "$NEWS_LAST" ] && last=$(<"$NEWS_LAST")
  case "$last" in ''|*[!0-9]*) last=0 ;; esac
  out=$(as_user python3 -I -c "$NEWS_PY" list "$num" "$last" "$cache" 2>&1); rc=$?
  out=$(printf '%s\n' "$out" | news_clean)
  case "$rc" in
    0) ;;
    10) as_user rm -rf -- "$tdir"; NEWS_RESULT=none; return 0 ;;
    *) as_user rm -rf -- "$tdir"; news_failed cwarn "could not read the Arch Linux news: ${out##*$'\n'}"; return ;;
  esac
  # text from the network goes between \002 and \003: the expect part shows and logs it but matches NO rule
  # against it (see raw_block), so it can neither answer a question nor stop the run. news_clean removes
  # every control character, so the text cannot contain the markers itself.
  n=$(printf '%s\n' "$out" | grep -cE '^ *[0-9]+\)')
  printf '\n'
  cinfo "Arch Linux news ($n newest, [NEW] = not seen yet):"
  printf '%s%s\n%s' "$o" "$out" "$c"
  IFS= read -r -p "-> Select the news to read (e.g. 1 3 5, 0 = all, Enter = continue): " sel || sel=""
  ids=$(pick "$n" "$sel" | sort -nu | tr '\n' ' ')
  # shellcheck disable=SC2086
  if [ -n "$ids" ]; then
    printf '%s' "$o"
    as_user python3 -I -c "$NEWS_PY" show "$cache" $ids 2>&1 | news_clean
    printf '%s' "$c"
  fi
  # remember them
  ts=$(as_user python3 -I -c "$NEWS_PY" ts "$cache" 2>/dev/null)
  case "$ts" in ''|*[!0-9]*) ts="" ;; esac
  # the service with au.news = warn / skip only presses Enter: nobody has seen these news, a manual run must still
  # show them. warn also reports the unread titles as a warning of this run
  if [ "${AAU_AUTO:-0}" = 1 ] && [ -z "$ids" ]; then
    case "${AAU_NEWS_MODE:-ask}" in
      warn)
        ts=""
        st warn "Unread Arch news (aau news): $(printf '%s\n' "$out" \
          | sed -nE 's/^ *[0-9]+\) \[NEW\] ([0-9-]+ +)?//p' | awk '{ s = s (NR > 1 ? "; " : "") $0 } END { print s }')" ;;
      skip) ts="" ;;
    esac
  fi
  NEWS_RESULT=unsaved
  if news_mark "$ts"; then NEWS_RESULT="read"; fi
  as_user rm -rf -- "$tdir"
  return 0
}

svc_keep() { # 0 = leave this unit alone; an exception (au.allow) wins over the protected list
  svc_matches "$1" "${AAU_SERVICES_ALLOW:-}" && return 1
  svc_matches "$1" "${AAU_SERVICES_PROT:-$SERVICES_KEEP_DEFAULT} ${AAU_SERVICES_KEEP:-}"
}

step_services() {
  local list left n i u sel ids
  local -a units=() chosen=() ok=() still=()
  local -A was_left=() was_chosen=()
  list=$(probe_root bash -c "$STALE_SH" 2>/dev/null) || true
  n=$(count "$list"); [ "$n" -gt 0 ] || return 0
  mapfile -t units <<<"$list"
  cinfo "Service(s) still running old code:"
  for ((i = 0; i < ${#units[@]}; i++)); do printf '  %d) %s\n' "$((i + 1))" "${units[i]}"; done
  if [ "${AAU_SERVICES:-}" = smart ]; then
    for u in "${units[@]}"; do svc_keep "$u" || chosen+=("$u"); done
    if [ "${#chosen[@]}" -eq 0 ]; then
      cinfo "-> smart restart: all services on old code are protected"
      st stale "${units[*]}"; return 0
    fi
    cinfo "-> smart restart: ${chosen[*]}"
  else
    IFS= read -r -p "-> Select the service(s) to restart (e.g. 1 3 5, 0 = all, Enter = none): " sel || sel=""
    ids=$(pick "${#units[@]}" "$sel" | sort -nu)
    if [ -z "$ids" ]; then st stale "${units[*]}"; return 0; fi
    for i in $ids; do chosen+=("${units[i - 1]}"); done
  fi
  as_root systemctl restart -- "${chosen[@]}" || cinfo "-> systemctl restart returned an error"
  sleep 3
  # look again: what is no longer stale was really restarted
  left=$(probe_root bash -c "$STALE_SH" 2>/dev/null) || true
  while IFS= read -r u; do [ -n "$u" ] && was_left[$u]=1; done <<<"$left"
  for u in "${chosen[@]}"; do
    was_chosen[$u]=1
    if [ -n "${was_left[$u]-}" ]; then still+=("$u"); else ok+=("$u"); fi
  done
  for u in "${units[@]}"; do [ -z "${was_chosen[$u]-}" ] && still+=("$u"); done
  if [ "${#ok[@]}" -gt 0 ]; then cinfo "Restarted: ${ok[*]}"; st restarted "${ok[*]}"; fi
  if [ "${#still[@]}" -gt 0 ]; then cinfo "Still running old code: ${still[*]}"; st stale "${still[*]}"; fi
  return 0
}

# aau --restart-services: look again what runs old code NOW (a notification about it may be
# hours old) and restart your choice. Enter = all but the protected ones; a protected one only when you pick it.
restart_services_now() {
  local list i u sel mark rc=0
  local -a units=() chosen=()
  list=$(as_root bash -c "$STALE_SH") || { echo "aau: cannot check the services (sudo needed)" >&2; return 1; }
  [ -n "$list" ] || { cinfo "No service is running old code."; return 0; }
  mapfile -t units <<<"$list"
  cinfo "Service(s) still running old code:"
  for ((i = 0; i < ${#units[@]}; i++)); do
    u=${units[i]}; mark=""
    if svc_keep "$u"; then mark="   [protected: restarting may log you out or cut the network]"; else chosen+=("$u"); fi
    printf '  %d) %s%s\n' "$((i + 1))" "$u" "$mark"
  done
  # no answer at all (closed input) restarts nothing
  IFS= read -r -p "-> Restart: Enter = all not protected, numbers (e.g. 1 3), 0 = all, n = none: " sel || sel=n
  if [ -n "$sel" ]; then
    chosen=()
    for i in $(pick "${#units[@]}" "$sel" | sort -nu); do chosen+=("${units[i - 1]}"); done
  fi
  [ "${#chosen[@]}" -gt 0 ] || { cinfo "Nothing restarted."; return 0; }
  as_root systemctl restart -- "${chosen[@]}" || { cinfo "-> systemctl restart returned an error"; rc=1; }
  sleep 3
  list=$(as_root bash -c "$STALE_SH") || { echo "aau: cannot check the services again" >&2; return 1; }
  for u in "${chosen[@]}"; do
    if grep -qxF -- "$u" <<<"$list"; then cinfo "Still running old code: $u"; rc=1
    elif ! systemctl is-active --quiet "$u"; then cinfo "Not active after the restart: $u (systemctl status $u)"; rc=1
    else cinfo "Restarted: $u"; fi
  done
  return "$rc"
}

step_orphans() {
  local o n q
  local -a arr=()
  o=$(pacman -Qdtq 2>/dev/null) || true
  n=$(count "$o"); [ "$n" -gt 0 ] || return 0
  # service: no = leave them, silently (your decision: no status, no reminder); notify = leave them and remind you
  if [ "${AAU_AUTO:-0}" = 1 ]; then
    case "${AAU_ORPHANS:-}" in
      no)     return 0 ;;
      notify) st orphans "$n"; cinfo "Orphan package(s) left alone: $n (the service only reminds you)"; return 0 ;;
    esac
  fi
  st orphans "$n"
  if [ "${AAU_ORPHANS:-}" = yes ] && up_power_wait; then
    cinfo "-> orphan removal postponed: $POWER_WHY"
    return 0
  fi
  cinfo "Orphan package(s):"; sed 's/^/  /' <<<"$o"
  if [ "$n" -eq 1 ]; then q="Would you like to remove this orphan package (and its potential dependencies) now?"
  else q="Would you like to remove these orphan packages (and their potential dependencies) now?"; fi
  ask_yn "$q" || return 0
  mapfile -t arr <<<"$o"
  pm_run pacman -Rns -- "${arr[@]}"; q=$?
  if [ "$q" -ne 0 ]; then cinfo "-> pacman -Rns stopped (code $q)"; return 0; fi
  o=$(pacman -Qdtq 2>/dev/null) || true
  n=$(count "$o")
  if [ "$n" -gt 0 ]; then st orphans "$n"; else st orphans ""; fi   # st_get takes the last value
  return 0
}

# is a package manager running, or is the pacman lock there? 0 = yes (do not touch the cache)
pm_busy() {
  local db lk
  db=$(pacman-conf DBPath 2>/dev/null); lk="${db:-/var/lib/pacman/}"; lk="${lk%/}/db.lck"
  [ -e "$lk" ] && return 0
  pgrep -x 'pacman|paru|yay|pamac|pamac-daemon|octopi|packagekitd' >/dev/null 2>&1
}

# pacman downloads into <CacheDir>/download-XXXXXX and removes that directory itself; an interrupted download
# (Ctrl-C, killed process, lost network, suspend) leaves it behind with .part files, and paccache never touches it.
# Prints the ones older than AAU_DL_STALE_MIN minutes (default 1440 = 24 h), one per line, so a download that is
# still going is never taken for a leftover. Only real directories of exactly that name (no symlinks, no files).
stale_downloads() {
  local cdir m=${AAU_DL_STALE_MIN:-1440}
  local -a cdirs=()
  [[ $m =~ ^[0-9]+$ ]] || m=1440
  mapfile -t cdirs < <(pacman-conf CacheDir 2>/dev/null)
  [ "${#cdirs[@]}" -gt 0 ] || cdirs=(/var/cache/pacman/pkg/)
  for cdir in "${cdirs[@]}"; do
    [ -d "$cdir" ] || continue
    find "${cdir%/}" -maxdepth 1 -type d -name 'download-??????' -mmin +"$m" -print 2>/dev/null
  done
}

# the list is made again here: in a manual run a long time can pass between the question and the answer
remove_stale_downloads() {
  local d
  local -a dirs=()
  if pm_busy; then
    cinfo "-> stale download dirs left alone: a package manager is running (or the pacman lock exists)"
    return 0
  fi
  while IFS= read -r d; do
    case "${d##*/}" in download-??????) dirs+=("$d") ;; esac
  done < <(stale_downloads)
  [ "${#dirs[@]}" -gt 0 ] || return 0
  if as_root rm -rf --one-file-system -- "${dirs[@]}"; then
    cinfo "Removed ${#dirs[@]} stale download dir(s)"
  else
    cinfo "-> could not remove every stale download dir"
  fi
  return 0
}

# two separate questions: old package files (au.cache, keeps AAU_CACHE_KEEP versions) and the leftovers of
# interrupted downloads (au.dl)
step_cache() {
  local n1=0 n2=0 n q keep=${AAU_CACHE_KEEP:-3}
  [[ $keep =~ ^[1-9][0-9]?$ ]] || keep=3
  if command -v paccache >/dev/null 2>&1; then
    n1=$(cache_count -dk"$keep"); n2=$(cache_count -duk0)
  fi
  n=$((n1 + n2))
  if [ "$n" -gt 0 ]; then
    cinfo "Package cache: $n1 old (the newest $keep version(s) stay) and $n2 uninstalled package file(s) can be removed"
    if [ "$n" -eq 1 ]; then q="Would you like to remove it from the cache now?"
    else q="Would you like to remove them from the cache now?"; fi
    if ask_yn "$q"; then
      as_root paccache -rk"$keep" || true
      as_root paccache -ruk0 || true
    fi
  fi
  step_downloads
  return 0
}

step_downloads() {
  local n3 q
  n3=$(count "$(stale_downloads)")
  [ "$n3" -gt 0 ] || return 0
  cinfo "Package cache: $n3 stale download dir(s) (interrupted downloads) can be removed"
  if [ "$n3" -eq 1 ]; then q="Would you like to remove this stale download directory now?"
  else q="Would you like to remove these stale download directories now?"; fi
  ask_yn "$q" || return 0
  remove_stale_downloads
  return 0
}

step_pacnew() {
  command -v pacdiff >/dev/null 2>&1 || return 0
  local f n q
  f=$(probe_root pacdiff -o 2>/dev/null) || true
  n=$(count "$f"); [ "$n" -gt 0 ] || return 0
  # service: no = skip, silently; notify = skip and remind you (the merge itself needs you: run aau)
  if [ "${AAU_AUTO:-0}" = 1 ]; then
    case "${AAU_PACNEW:-}" in
      no)     return 0 ;;
      notify) st pacnew "$n"; cinfo "Pacnew / pacsave file(s) waiting: $n (the service only reminds you: run aau to merge them)"; return 0 ;;
    esac
  fi
  st pacnew "$n"
  cinfo "Pacnew / pacsave file(s):"; sed 's/^/  /' <<<"$f"
  if [ "$n" -eq 1 ]; then q="Would you like to process this file now?"
  else q="Would you like to process these files now?"; fi
  ask_yn "$q" || return 0
  # sudo drops DIFFPROG, so it is handed over by name
  local dp=${AAU_DIFFPROG:-${DIFFPROG:-}}
  if [ -n "$dp" ]; then as_root env DIFFPROG="$dp" pacdiff
  else as_root pacdiff; fi
  return 0
}

# AppImages: the installed AppImage tool (Shelly, see ai_backend) updates them as the normal user.
# ai_pending prints the pending updates, one "name version" per line (Shelly: "list-updates appimage" prints
# "<name> v<version> is available", or "No appimage updates available"). rc 1 = the check did not work: that is not
# a warning by itself (the update step still runs and reports what it did). Nothing is printed when AppImage
# updates are off or no tool is installed.
ai_pending() {
  [ "${AAU_APPIMAGE:-0}" = 1 ] || return 0
  have_user || return 0
  ai_backend
  [ -n "$AI_TOOL" ] || return 0
  local out=""
  case "$AI_TOOL" in
    shelly) out=$(as_user timeout "${AAU_APPIMAGE_CHECK_TIMEOUT:-120}" "${AAU_SHELLY_BIN:-shelly}" list-updates appimage 2>/dev/null </dev/null) || return 1 ;;
    *) return 0 ;;
  esac
  printf '%s\n' "$out" | tr '\r' '\n' | ai_clean | sed -nE 's/^[[:space:]]*(.+) v?([^ ]+) is available[[:space:]]*$/\1 \2/p'
  return 0
}

# Text from the AppImage tool (names and versions come from upstream) is untrusted: no terminal escape sequences
# (CSI, OSC incl. hyperlinks) and no control characters except newline and tab reach the screen or the log.
ai_clean() {
  sed -E -e 's/\x1b\[[0-9;?]*[A-Za-z]//g' -e 's/\x1b\][^\x07\x1b]*(\x07|\x1b\\)//g' | LC_ALL=C tr -d '\000-\010\013-\037\177' | strip_c1
}

# "gridcraft-0.19.1-linux-x86_64" -> "gridcraft" (the file name carries the old version and the platform)
ai_short() {
  local n
  n=$(printf '%s' "$1" | sed -E 's/[-_.]?v?[0-9]+(\.[0-9]+)+.*$//')
  printf '%s' "${n:-$1}"
}

# The update itself. Its output goes to the run log. What was updated is counted from the tool's own report
# ("Updated AppImage <name> to <version> at ...") and recorded for the notification (appimage_updated / _names),
# also when the tool fails half way. A failure is a warning (it reaches the notification) and ends the run with 1,
# like a failed flatpak update. stdin is closed so that a question cannot hang the run.
step_appimage() {
  [ "${AAU_APPIMAGE:-0}" = 1 ] || return 0
  have_user || return 0
  ai_backend
  [ -n "$AI_TOOL" ] || return 0
  local out="" rc=0 msg limit=${AAU_APPIMAGE_TIMEOUT:-1800} done_="" nm n=0 names=""
  case "$AI_TOOL" in
    shelly)
      cinfo "AppImage (shelly upgrade appimage):"
      out=$(as_user timeout "$limit" "${AAU_SHELLY_BIN:-shelly}" upgrade appimage --no-confirm 2>&1 </dev/null); rc=$? ;;
    *) return 0 ;;
  esac
  # untrusted text (upstream controls it): in a raw block (\002..\003), so the expect part applies no rule to it.
  # Otherwise a line like "... [Y/n]" in a release name would be taken for a question and answered.
  [ -z "$out" ] || { printf '\002'; printf '%s\n' "$out" | tr -d '\r' | ai_clean | sed -e 's/^/  /'; printf '\003'; }
  if [ "$AI_TOOL" = shelly ]; then
    done_=$(printf '%s\n' "$out" | tr '\r' '\n' | ai_clean \
      | sed -nE 's/.*Updated AppImage (.+) to ([^ ]+) at .*/\1/p')
  fi
  while IFS= read -r nm; do
    [ -n "$nm" ] || continue
    n=$((n + 1)); names+="${names:+$'\n'}$(ai_short "$nm" | tr ' ' '_')"
  done <<<"$done_"
  if [ "$n" -gt 0 ]; then st appimage_updated "$n"; st appimage_names "$(names_of "$names")"; fi
  if [ "$rc" -eq 0 ]; then
    if [ "$n" -gt 0 ]; then cinfo "-> AppImage update finished ($AI_TOOL): $n updated"
    else cinfo "-> AppImage update finished ($AI_TOOL)"; fi
    return 0
  fi
  if [ "$rc" -eq 124 ]; then msg="timed out after ${limit} s"; else msg="code $rc"; fi
  cinfo "-> $AI_TOOL stopped ($msg)"
  st warn "AppImage update failed ($AI_TOOL upgrade appimage: $msg) - see the log"
  return 1
}

# What "flatpak uninstall --unused" would remove, one numbered line each. flatpak has no dry run: without a terminal
# it answers its own question with "n" (the "n" on stdin is a second safeguard). One installation at a time, because
# the first "n" ends the command.
flatpak_unused_list() {
  local s
  for s in --user --system; do
    printf 'n\n' | as_user flatpak uninstall "$s" --unused 2>/dev/null | grep -E '^ *[0-9]+\.'
  done
  return 0
}

step_flatpak_unused() {
  command -v flatpak >/dev/null 2>&1 || return 0
  have_user || return 0
  local out n q
  out=$(flatpak_unused_list)
  n=$(count "$out"); [ "$n" -gt 0 ] || return 0
  cinfo "Unused Flatpak package(s):"; printf '%s\n' "$out"
  if [ "$n" -eq 1 ]; then q="Would you like to remove this Flatpak unused package now?"
  else q="Would you like to remove these Flatpak unused packages now?"; fi
  ask_yn "$q" || return 0
  as_user flatpak uninstall --unused -y || cinfo "-> flatpak uninstall stopped (code $?)"
  return 0
}

# is a real user logged in (not a greeter)? 0 = yes (or unknown), 1 = nobody
reboot_sessions() {
  local sid cl stt
  command -v loginctl >/dev/null 2>&1 || return 0
  while read -r sid _; do
    [ -n "$sid" ] || continue
    cl=$(loginctl show-session "$sid" -p Class --value 2>/dev/null)
    stt=$(loginctl show-session "$sid" -p State --value 2>/dev/null)
    if [ "$cl" = user ]; then case "$stt" in active|online) return 0 ;; esac; fi
  done < <(loginctl list-sessions --no-legend 2>/dev/null)
  return 1
}

# notification with buttons on the user's session bus. Prints ONE word:
# now | postpone | cancel | timeout (no reaction) | closed (dismissed) | undelivered (could not ask)
reboot_prompt() {
  local secs=${AAU_REBOOT_WAIT:-60} post=${AAU_REBOOT_POSTPONE:-3600} sock out rc c caps plabel
  [[ $secs =~ ^[0-9]+$ ]] && [ "$secs" -ge 10 ] || secs=60
  [[ $post =~ ^[0-9]+$ ]] && [ "$post" -ge 60 ] || post=3600
  if [ "$post" -ge 3600 ]; then plabel="Postpone $((post / 3600)) h"; else plabel="Postpone $((post / 60)) min"; fi
  sock="/run/user/$RUID/bus"
  if [ -z "$RUSER" ] || [ ! -S "$sock" ] || ! command -v notify-send >/dev/null 2>&1; then echo undelivered; return 0; fi
  local -a ue=(env HOME="$RHOME" XDG_RUNTIME_DIR="/run/user/$RUID" DBUS_SESSION_BUS_ADDRESS="unix:path=$sock")
  if command -v gdbus >/dev/null 2>&1; then
    caps=$(timeout 5 runuser -u "$RUSER" -- "${ue[@]}" gdbus call --session --dest org.freedesktop.Notifications \
      --object-path /org/freedesktop/Notifications --method org.freedesktop.Notifications.GetCapabilities 2>/dev/null </dev/null)
    case "$caps" in *"'actions'"*) ;; *) echo undelivered; return 0 ;; esac
  fi
  out=$(timeout -k 3 "$secs" runuser -u "$RUSER" -- "${ue[@]}" notify-send -u critical -a aau -i system-reboot \
        -t $((secs * 1000)) -A now="Restart now" -A postpone="$plabel" -A cancel="Cancel" --wait \
        -- "aau: restarting in ${secs} s" "A new kernel was installed. Without a reaction the computer restarts." 2>/dev/null </dev/null)
  rc=$?
  c=$(printf '%s\n' "$out" | head -n 1 | tr -cd 'a-z')
  case "$c" in now|postpone|cancel) echo "$c"; return 0 ;; esac
  case "$rc" in 124|137) echo timeout ;; 0) echo closed ;; *) echo undelivered ;; esac
  return 0
}

# the service: warn = only the notification (st reboot 1 was set); yes = ask, then schedule the reboot
reboot_auto() {
  local kern now cur until choice d post=${AAU_REBOOT_POSTPONE:-3600}
  [ "${AAU_REBOOT:-warn}" = yes ] || { cinfo "-> a reboot is needed (the service only notifies you)"; return 0; }
  [[ $post =~ ^[0-9]+$ ]] && [ "$post" -ge 60 ] || post=3600
  d=${AAU_REBOOT_DELAY:-20}; [[ $d =~ ^[0-9]+$ ]] || d=20
  kern=$(uname -r); now=$(date +%s)
  cur=$(cat -- "$STATE_DIR/reboot.cancel" 2>/dev/null)
  if [ "$cur" = "$kern" ]; then cinfo "-> restart was cancelled earlier for kernel $kern"; return 0; fi
  until=$(cat -- "$STATE_DIR/reboot.postpone" 2>/dev/null)
  if [[ $until =~ ^[0-9]+$ ]] && [ "$now" -lt "$until" ]; then
    cinfo "-> restart postponed until $(date -d "@$until" '+%F %T')"; return 0
  fi
  if reboot_sessions; then
    cinfo "-> asking whether to restart now (notification with buttons)..."
    choice=$(reboot_prompt)
    case "$choice" in
      now|timeout) ;;
      postpone|closed)
        printf '%s\n' $((now + post)) > "$STATE_DIR/reboot.postpone"
        cinfo "-> restart postponed for $((post / 60)) min"; return 0 ;;
      cancel)
        printf '%s\n' "$kern" > "$STATE_DIR/reboot.cancel"
        cinfo "-> restart cancelled for kernel $kern"; return 0 ;;
      *)
        cinfo "-> could not show a notification with buttons: not restarting, only notifying you"
        st warn "reboot needed, but the notification with buttons could not be shown: not restarting"
        return 0 ;;
    esac
  else
    cinfo "-> nobody is logged in: restarting"
  fi
  cinfo "-> restarting in ${d}s (stop it with: systemctl stop aau-reboot.timer)"
  as_root systemd-run --quiet --on-active="$d" --unit=aau-reboot -- systemctl reboot \
    || { cinfo "-> systemd-run failed, restarting directly"; as_root systemctl reboot; }
  return 0
}

step_reboot() {
  reboot_pending || return 0
  st reboot 1
  cinfo "The running kernel ($(uname -r)) was replaced: a reboot is needed"
  local rb_wait="" rb_n
  for rb_n in $RB_PENDING; do
    ! ab_handles "$rb_n" || rb_wait+="${rb_wait:+ }$rb_n"
  done
  if [ -n "$RB_PENDING" ]; then
    cinfo "-> WARNING: a restart now leaves $RB_PENDING without the libraries they were built against: they may not start until they are rebuilt"
  fi
  if [ "${AAU_AUTO:-0}" = 1 ]; then
    if [ -n "$rb_wait" ]; then
      # the auto-build of the service still has to rebuild them: restarting now would leave them broken
      cinfo "-> automatic restart postponed: $rb_wait still need a rebuild (the next round does it, then the restart follows)"
      return 0
    fi
    reboot_auto; return 0
  fi
  ask_yn "Would you like to reboot now?" || return 0
  local s
  for s in 5 4 3 2 1; do printf 'Rebooting in %s s (Ctrl-C = cancel)\n' "$s"; sleep 1; done
  as_root systemctl reboot
  return 0
}

# ---- "Restart when done": a restart from the desktop menu cannot be stopped from here, so while AUR packages wait
# for their rebuild the user gets a notification with a button. The button leaves a time stamp in
# $STATE_DIR/reboot.after; when the run has finished and nothing the service rebuilds is left, it restarts (rb_after_go).
rb_after_wanted() { # 0 = the button was pressed less than 6 h ago
  local f=$STATE_DIR/reboot.after at
  [ -f "$f" ] || return 1
  at=$(cat -- "$f" 2>/dev/null)
  if [[ $at =~ ^[0-9]+$ ]] && [ $(( $(date +%s) - at )) -lt 21600 ]; then return 0; fi
  rm -f -- "$f"
  return 1
}

# runs in the background (rb_after_ask): shows the notification, waits for the button, records the press
rb_after_notify() { # names of the packages that wait for a rebuild
  local o=$STATE_DIR/reboot.ask.out secs=1800 np="" c
  local -a ue=(env HOME="$RHOME" XDG_RUNTIME_DIR="/run/user/$RUID" DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$RUID/bus")
  trap '[ -z "${np:-}" ] || kill "$np" 2>/dev/null; exit 0' TERM
  timeout -k 3 "$secs" runuser -u "$RUSER" -- "${ue[@]}" notify-send -u normal -a aau -i system-reboot \
    -t $((secs * 1000)) -A after="Restart when done" --wait \
    -- "aau: rebuilding AUR packages" "Do not restart yet: $1 will not start until it is rebuilt. The button restarts the computer as soon as this run has finished." \
    >"$o" 2>/dev/null </dev/null & np=$!
  wait "$np" 2>/dev/null
  c=$(head -n 1 -- "$o" 2>/dev/null | tr -cd 'a-z')
  rm -f -- "$o"
  [ "$c" = after ] || return 0
  ( umask 077; date +%s > "$STATE_DIR/reboot.after.tmp" && mv -f -- "$STATE_DIR/reboot.after.tmp" "$STATE_DIR/reboot.after" ) 2>/dev/null
  cinfo "-> restart requested (button): it follows when this run has finished and everything is rebuilt"
  return 0
}

rb_after_ask() { # names of the packages that wait for a rebuild
  local sock="/run/user/$RUID/bus" caps
  RB_ASK_PID=""
  if rb_after_wanted; then
    cinfo "-> a restart after this run was already requested (button): it follows when everything is rebuilt"
    return 0
  fi
  [ -n "$RUSER" ] && [ -S "$sock" ] && command -v notify-send >/dev/null 2>&1 && command -v gdbus >/dev/null 2>&1 || return 0
  caps=$(timeout 5 runuser -u "$RUSER" -- env HOME="$RHOME" XDG_RUNTIME_DIR="/run/user/$RUID" DBUS_SESSION_BUS_ADDRESS="unix:path=$sock" \
    gdbus call --session --dest org.freedesktop.Notifications --object-path /org/freedesktop/Notifications \
    --method org.freedesktop.Notifications.GetCapabilities 2>/dev/null </dev/null)
  case "$caps" in *"'actions'"*) ;; *) return 0 ;; esac
  rb_after_notify "$1" & RB_ASK_PID=$!
  return 0
}

rb_after_stop() {
  if [ -n "${RB_ASK_PID:-}" ]; then
    kill "$RB_ASK_PID" 2>/dev/null
    wait "$RB_ASK_PID" 2>/dev/null
  fi
  RB_ASK_PID=""
  [ -z "${STATE_DIR:-}" ] || rm -f -- "$STATE_DIR/reboot.ask.out"
  return 0
}

# end of the run of the service: restart if the button was pressed and nothing is left that the service still has to rebuild
rb_after_go() { # $1 = exit code of the run
  [ "${AAU_PART:-all}" = root ] && [ -n "${STATE_DIR:-}" ] && rb_after_wanted || return 0
  local n wait="" d=${AAU_REBOOT_DELAY:-20}
  [[ $d =~ ^[0-9]+$ ]] || d=20
  case "$1" in
    0|1) ;;
    *) cinfo "-> restart requested (button): this run ended with code $1, the restart waits for the next one"; return 0 ;;
  esac
  if pm_busy; then
    cinfo "-> restart requested (button): another package manager is running, the restart waits"
    return 0
  fi
  for n in $RB_PENDING; do
    ! ab_handles "$n" || wait+="${wait:+ }$n"
  done
  if [ -n "$wait" ]; then
    cinfo "-> restart requested (button): $wait still need a rebuild, the restart waits for the next round"
    return 0
  fi
  rm -f -- "$STATE_DIR/reboot.after"
  cinfo "-> restart requested (button) and the run has finished: restarting in ${d}s (stop it with: systemctl stop aau-reboot.timer)"
  as_root systemd-run --quiet --on-active="$d" --unit=aau-reboot -- systemctl reboot \
    || { cinfo "-> systemd-run failed, restarting directly"; as_root systemctl reboot; }
  return 0
}

# ---- mirror check (hm) before checking for repository updates
# aau-hm is a root-owned copy of the hm script (installed by the package). It runs as root, before
# checkupdates, to verify mirror health and synchronization before checking for available updates.
# It runs only if the root-owned config enables it (AAU_HM=1 is set by apply_opts from opt.hm;
# the caller's environment does not count).
HM_BIN=/usr/lib/aau/aau-hm
HM_DIRTY=0

hm_trusted() {
  local p o m
  for p in "$HM_BIN" "${HM_BIN%/*}"; do
    o=$(stat -c %u -- "$p" 2>/dev/null) && m=$(stat -c %a -- "$p" 2>/dev/null) || return 1
    [ "$o" = 0 ] && [ $((8#$m & 022)) -eq 0 ] || return 1
  done
  [ -f "$HM_BIN" ] && [ ! -L "$HM_BIN" ] && [ -x "$HM_BIN" ]
}

# 0 = go on, 1 = do not start the update, 2 = you cancelled (not an error).
# Works with the original hm (no status file): the exit code says what happened
# (0 ok, 1 error or no healthy mirror, 2 lists left unchanged, 3 mirror status unavailable);
# exit 1 is split by hm's own message "no mirror list was updated" (= no healthy mirror).
hm_before() {
  [ "${AAU_HM:-0}" = 1 ] || return 0
  local hrc kind act why q msg out detail
  if ! hm_trusted; then
    cwarn "hm is switched on in the config, but $HM_BIN is missing or not root-owned (reinstall: ./install.sh)"
    return 0
  fi
  HM_DIRTY=1
  out=$(mktemp) || { cerr "could not create a temp file for the hm output"; return 1; }
  cinfo "Checking the mirrors ..."
  ( umask 022; as_root env HM_NOTIFY=never "$HM_BIN" 2>&1 >/dev/null ) | tee "$out"
  hrc=${PIPESTATUS[0]}
  case "$hrc" in
    0) kind=ok ;;
    1) if grep -qa 'no mirror list was updated' "$out"; then kind=none; else kind=error; fi ;;
    2) kind=partial ;;
    3) kind=api ;;
    *) kind=error ;;
  esac
  # the reason (first matching line of hm), for the warnings and the notification
  detail=$(sed -nE 's/^WARNING: (left unchanged|no mirror list was updated|mirror status unavailable): //p; s/^hm: cannot get the mirror status: //p' "$out" | head -n 1 | tr -d '[:cntrl:]')
  rm -f -- "$out"
  case "$kind" in
    ok) return 0 ;;
    error)
      cerr "hm failed (exit $hrc): the mirror lists were not changed, the update was not started"
      return 1 ;;
    partial) act=${AAU_HM_PARTIAL:-warn}; why="mirror lists left unchanged" ;;
    none)    act=${AAU_HM_NONE:-ask};     why="no healthy mirror found" ;;
    api)     act=${AAU_HM_API:-warn};     why="mirror status unavailable" ;;
  esac
  case "$act" in go|warn|ask|stop) ;; *) act=ask ;; esac
  # the service cannot ask: ask = stop (also when the config has no separate service value)
  if [ "${AAU_AUTO:-0}" = 1 ] && [ "$act" = ask ]; then act=stop; fi
  msg="hm: $why (exit $hrc)${detail:+: ${detail:0:400}}"
  q="Mirror check: $why. Continue with the update anyway?"
  case "$act" in
    go)
      cinfo "-> $msg - going on" ;;
    warn)
      cinfo "-> $msg - going on"
      st warn "$msg" ;;
    ask)
      cinfo "-> $msg"
      ask_yn "$q" || { cinfo "Update cancelled"; return 2; } ;;
    stop)
      if [ "${AAU_AUTO:-0}" = 1 ]; then
        # a question nobody answers: the expect part stops the service (exit 3, "needs you") and notifies you
        cinfo "-> $msg"
        st warn "$msg"
        ask_yn "$q"
        return 1
      fi
      cerr "$msg: the update was not started (setting: stop)"
      return 1 ;;
  esac
  return 0
}

# switch the mirrors back on (idempotent; also called from the EXIT trap)
hm_clean() {
  [ "$HM_DIRTY" = 1 ] || return 0
  HM_DIRTY=0
  cinfo "Restoring the mirror lists (hm --clean)..."
  ( umask 022; as_root env HM_NOTIFY=never "$HM_BIN" --clean ) \
    || cwarn "hm --clean failed: #UH# marks may be left in /etc/pacman.d (run: sudo $HM_BIN --clean)"
  return 0
}

# ============================================================ AUR auto-build (service, root part only)
# Builds the AUR updates of allowlisted, installed packages as the unprivileged user aau-build and installs
# them with pacman -U. All output of untrusted programs goes to files, never to the pty (expect would
# match rules against it). Policy gates replace the review; see the catalog entries ab.*.
AB_USER=aau-build
AB_DIR=/var/cache/aau-build      # clones, build trees, results (owned by aau-build)
AB_STATE=/var/lib/aau/aur        # baselines (root-owned): c:commit m:maintainer h:host i:file:sha256
AB_PKGS=/var/lib/aau/pkgs        # verified packages (root-owned) handed to pacman -U
AUR_URL=https://aur.archlinux.org
AB_VAUR_URL=https://vaur.butterfly.so
# where the auto-build gets recipes and package data (ab.source): VAUR unless "aur" is chosen, never a fallback
ab_vaur() { [ "${AAU_AB_SOURCE:-vaur}" != aur ]; }
ab_url() { if ab_vaur; then printf '%s' "$AB_VAUR_URL"; else printf '%s' "$AUR_URL"; fi; }
ab_src() { if ab_vaur; then printf VAUR; else printf AUR; fi; }

# manual runs use the same source: these options override AurUrl / AurRpcUrl of paru.conf
paru_src_args() { PARU_SRC=(--aururl "$(ab_url)" --aurrpcurl "$(ab_url)/rpc"); }
paru_conf_file() {
  local conf=${PARU_CONF:-${XDG_CONFIG_HOME:-${RHOME:-$HOME}/.config}/paru/paru.conf}
  [ -f "$conf" ] || conf=/etc/paru.conf
  [ ! -f "$conf" ] || printf '%s' "$conf"
}
# the AurUrl paru would use by itself (not set = the AUR)
paru_conf_url() {
  local conf u=""
  conf=$(paru_conf_file)
  [ -z "$conf" ] || u=$(sed -nE 's/^[[:space:]]*AurUrl[[:space:]]*=[[:space:]]*([^[:space:]]+).*/\1/p' "$conf" | tail -n 1)
  u=${u:-$AUR_URL}
  printf '%s' "${u%/}"
}
paru_clone_dir() {
  local conf dir=${AURDEST:-}
  conf=$(paru_conf_file)
  [ -n "$dir" ] || [ -z "$conf" ] || dir=$(sed -nE 's/^[[:space:]]*CloneDir[[:space:]]*=[[:space:]]*(.*[^[:space:]])[[:space:]]*$/\1/p' "$conf" | tail -n 1)
  dir=${dir:-${XDG_CACHE_HOME:-${RHOME:-$HOME}/.cache}/paru/clone}
  printf '%s' "${dir/#\~/${RHOME:-$HOME}}"
}
# paru runs "git fetch" in an existing clone, so it keeps the old origin whatever --aururl says. A clone of the
# other source (AUR / VAUR only, never another address) is moved aside; paru then clones it again.
paru_fix_clones() {
  local dir d url want other
  dir=$(paru_clone_dir); want=$(ab_url)
  if ab_vaur; then other=$AUR_URL; else other=$AB_VAUR_URL; fi
  for d in "$dir"/*/; do
    d=${d%/}
    [[ -d $d/.git && $d != *.aau-old.* ]] || continue
    url=$(as_user git -C "$d" remote get-url origin 2>/dev/null) || continue
    [[ $url == "$other"/* ]] || continue
    if as_user mv -- "$d" "$d.aau-old.$(date +%s)"; then
      cinfo "-> ${d##*/}: the cached clone came from $other, moved aside (paru clones it again from $want)"
    else
      cwarn "${d##*/}: cannot move the cached clone of $other aside: remove $d yourself"
    fi
  done
  return 0
}
AB_NAME_RE='^[A-Za-z0-9@_+][A-Za-z0-9@._+-]*$'
AB_VER_RE='^[A-Za-z0-9._+:~-]+$'
AB_FILE_RE='^[A-Za-z0-9@_+][A-Za-z0-9@._+:~-]*$'   # package file names: an epoch gives "name-1:1.0-1-x86_64.pkg.tar.zst"
AB_NOTE=""; AB_FILES=(); AB_NAMES=(); AB_COMMIT=""; AB_FACTS=""; AB_WHY=""
AB_ISVCS=0; AB_UPHEAD=""; AB_UPREF=""; AB_UPURL=""; AB_UPDIR=""; AB_PIN=""; AB_REFUSED=0; AB_DB_FRESH=0
AB_REBUILD=0   # 1 = the package in work is current but linked against changed libraries: the same version is built again
AB_RB_WARN=""  # allowlisted packages that wait for a rebuild in this run (named in the "do not restart" warnings)
RB_PENDING=""  # packages that still need a rebuild at the end of the run (step_rebuild); step_reboot warns about them
RB_ASK_PID="" # the notification with the button "Restart when done" (background job while the auto-build runs)
# Inspect configuration entries and capabilities in a pax stream without extracting files.
# Only the installed package uses its recorded mtree, so local edits do not affect the comparison.
read -r -d '' AB_PACKAGE_PY <<'PYEOF'
import base64, gzip, hashlib, json, os, re, struct, sys, tarfile

def config_path(path):
    return path.split("/", 1)[0] in ("etc", "boot")

def record(records, path, kind, mode, uid, gid, digest="-", target=""):
    if path in records or any(part in ("", ".", "..") for part in path.split("/")):
        raise ValueError("duplicate or unsupported config path")
    if any(ord(c) < 32 or ord(c) == 127 for c in path):
        raise ValueError("control character in config path")
    if kind == "link":
        digest = hashlib.sha256(os.fsencode(target)).hexdigest()
    if kind in ("file", "link") and not re.fullmatch(r"[0-9a-f]{64}", digest):
        raise ValueError("missing config digest")
    records[path] = f"./{path}\t{digest}\t{kind}\t{mode:04o}\t{uid}\t{gid}"
    if kind == "link":
        records[path] += "\t" + json.dumps(target, ensure_ascii=True)

def elf_soname(data):
    """DT_SONAME of an ELF file ("" = none, None = not ELF); a damaged file raises, so the package is refused."""
    if data[:4] != b"\x7fELF":
        return None
    wide, order = data[4] == 2, "<" if data[5] == 1 else ">"
    phoff = struct.unpack_from(order + ("Q" if wide else "I"), data, 32 if wide else 28)[0]
    phentsize, phnum = struct.unpack_from(order + "HH", data, 54 if wide else 42)
    loads, dynamic = [], None
    for i in range(phnum):
        at = phoff + i * phentsize
        if wide:
            kind, _, offset, vaddr, _, size = struct.unpack_from(order + "IIQQQQ", data, at)
        else:
            kind, offset, vaddr, _, size = struct.unpack_from(order + "IIIII", data, at)
        if kind == 1:
            loads.append((vaddr, offset, size))
        elif kind == 2:
            dynamic = (offset, size)
    if dynamic is None:
        return ""
    tags, form = {}, order + ("qQ" if wide else "iI")
    for at in range(dynamic[0], dynamic[0] + dynamic[1], struct.calcsize(form)):
        tag, value = struct.unpack_from(form, data, at)
        if tag == 0:
            break
        tags[tag] = value
    if 14 not in tags:
        return ""
    for vaddr, offset, size in loads:
        if vaddr <= tags[5] < vaddr + size:
            start = tags[5] - vaddr + offset + tags[14]
            return data[start:data.index(b"\0", start)].decode("utf-8")
    raise ValueError("unreadable SONAME")

def library_name(path):
    name = path.rsplit("/", 1)[-1]
    return name.startswith(("lib", "ld-")) and ".so" in name

def decode_mtree(value):
    return os.fsdecode(re.sub(rb"\\([0-3][0-7]{2})", lambda m: bytes([int(m[1], 8)]), value))

def read_mtree(file):
    records = {}
    with gzip.GzipFile(fileobj=file) as stream:
        data = stream.read(33554433)
    if len(data) > 33554432 or not data.startswith(b"#mtree"):
        raise ValueError("missing or oversized mtree")
    defaults = {}
    for line in data.splitlines():
        fields = line.split()
        if not fields or fields[0].startswith(b"#"):
            continue
        name, *attributes = fields
        if name == b"/set":
            defaults.update(item.split(b"=", 1) for item in attributes)
            continue
        if name == b"/unset":
            for key in attributes:
                if key == b"all":
                    defaults.clear()
                else:
                    defaults.pop(key, None)
            continue
        path = decode_mtree(name).removeprefix("./")
        if not config_path(path):
            continue
        properties = defaults | dict(item.split(b"=", 1) for item in attributes)
        kind = properties[b"type"].decode("ascii")
        if kind not in ("file", "dir", "link"):
            raise ValueError("unsupported mtree entry type")
        record(records, path, kind, int(properties[b"mode"], 8), int(properties[b"uid"]), int(properties[b"gid"]),
               properties.get(b"sha256digest", b"-").decode("ascii"),
               decode_mtree(properties[b"link"]) if kind == "link" else "")
    return records

if sys.argv[1] == "installed":
    records = read_mtree(sys.stdin.buffer)
else:
    records = {}
    declared = None
    seen, files, sonames, links = set(), {}, {}, {}
    with tarfile.open(fileobj=sys.stdin.buffer, mode="r|") as stream:
        for entry in stream:
            if entry.name == ".MTREE":
                if declared is not None or not entry.isreg():
                    sys.exit(1)
                with stream.extractfile(entry) as file:
                    declared = read_mtree(file)
                continue
            caps = {k: v for k, v in entry.pax_headers.items() if k.endswith("xattr.security.capability")}
            if caps:
                if "\n" in entry.name or "\t" in entry.name:
                    sys.exit(1)
                encoded = caps.get("LIBARCHIVE.xattr.security.capability")   # base64 without padding: exact bytes
                if encoded is not None:
                    value = base64.b64decode(encoded + "=" * (-len(encoded) % 4), validate=True)
                else:
                    value = next(iter(caps.values())).encode("utf-8", "surrogateescape")
                print(f"capability\t{entry.name}\t{value.hex()}")
            normalized = os.path.normpath("/" + entry.name).lstrip("/")
            if any(ord(c) < 32 or ord(c) == 127 for c in entry.name + entry.linkname):
                sys.exit(1)
            if normalized in seen:
                print(f"bad\tthe package lists a path twice: {normalized}")
            seen.add(normalized)
            # pacman creates device nodes and fifos as they are: a world-writable disk node is root for everyone
            if not (entry.isreg() or entry.isdir() or entry.issym() or entry.islnk()):
                print(f"bad\tdevice or other special file: {normalized}")
                continue
            meta = (entry.mode, entry.uid, entry.gid)
            if entry.mode & 0o6000 and not entry.issym():
                print(f"suid\t{normalized}\t{entry.uid}\t{entry.gid}\t{entry.mode:o}")
            # a hard link is another name of one inode: only of an identical file of this package, never of a file
            # that is on the system already
            if entry.islnk() and (entry.size or files.get(entry.linkname) != meta):
                print(f"bad\thard link that is not an identical copy of a file of the package: {normalized}")
            # pacman applies the numeric owner
            if (entry.isreg() or entry.isdir()) and (entry.uid or entry.gid or entry.mode & 0o002):
                print(f"owner\t{normalized}\t{entry.uid}\t{entry.gid}\t{entry.mode:o}")
            data = None
            if entry.isreg():
                files[entry.name] = meta
                if ".so" in normalized.rsplit("/", 1)[-1] and not config_path(normalized):
                    with stream.extractfile(entry) as file:
                        data = file.read()
                    soname = elf_soname(data)
                    if soname is not None:
                        sonames[normalized] = soname
            elif entry.issym():
                links[normalized] = entry.linkname
            elif entry.islnk() and entry.linkname in sonames:
                sonames[normalized] = sonames[entry.linkname]
            if not config_path(normalized):
                continue
            path = entry.name.rstrip("/") if entry.isdir() else entry.name
            if path != normalized:
                sys.exit(1)
            if entry.isreg():
                with stream.extractfile(entry) as file:
                    digest = hashlib.file_digest(file, "sha256").hexdigest()
                record(records, path, "file", entry.mode, entry.uid, entry.gid, digest)
            elif entry.issym():
                record(records, path, "link", entry.mode, entry.uid, entry.gid, target=entry.linkname)
            elif entry.isdir():
                record(records, path, "dir", entry.mode, entry.uid, entry.gid)
            else:
                sys.exit(1)
    # makepkg never puts a member below a symlink of the same package: it would be written wherever the link leads
    for path in sorted(seen):
        parent = os.path.dirname(path)
        while parent and parent not in links:
            parent = os.path.dirname(parent)
        if parent:
            print(f"bad\tfile below a symlink of the package: {path}")
            break
    # what ldconfig would register: <soname> <link target>, "-" = none
    for path, soname in sonames.items():
        if library_name(path):
            print(f"lib\t{path}\t{soname or path.rsplit('/', 1)[-1]}\t-")
    for path, target in links.items():
        if not library_name(path):
            continue
        end = path
        for _ in range(40):
            if end not in links:
                break
            end = os.path.normpath(os.path.join("/", os.path.dirname(end), links[end])).lstrip("/")
        if end in sonames:
            print(f"lib\t{path}\t{sonames[end] or end.rsplit('/', 1)[-1]}\t-")
        else:   # outside the package, or a file in it whose SONAME was not read
            print(f"lib\t{path}\t-\t{target}")
    # Pacman will keep this mtree for the next upgrade. It must describe the bytes and metadata we checked.
    if records != (declared or {}):
        print("inconsistent-mtree")

for value in records.values():
    print("config\t" + value)

PYEOF

# New files that must be refused (everything else of a package that is built automatically is judged by the allowlist
# below). The last alternative: the root part looks up checkrebuild, msgunfmt and gettext by name (command -v) and runs
# them as root when they exist; they are optional dependencies, root's PATH ends in /usr/bin, so a NEW file of that name
# in an auto-built package would be run as root by the next round. A command that is installed already cannot be taken
# over like this (pacman refuses to overwrite the file of another package). tests/run.sh checks that every command
# that the root code looks up by name is either listed here or marked as safe there.
AB_SENS_RE='^(etc/|boot/|usr/share/libalpm/|usr/local/|usr/lib/systemd/(system|system-generators|system-sleep|system-shutdown|system-environment-generators|network)/|usr/lib/(modules|NetworkManager|elogind|pm-utils|kernel)/|usr/lib/systemd/[a-z]+\.conf\.d/|usr/lib/udev/|usr/lib/(sysusers|tmpfiles|modules-load|sysctl|binfmt|modprobe)\.d/|usr/share/polkit-1/|usr/share/dbus-1/(system|system-services|system\.d)/|usr/lib/security/|usr/lib/initcpio/|usr/lib/dracut/|usr/lib/python3[0-9.]*/site-packages/([^/]+\.pth|sitecustomize\.py|usercustomize\.py)$|usr/share/fish/(vendor_conf|vendor_functions)\.d/|usr/bin/(checkrebuild|msgunfmt|gettext|scanelf|fakeroot)$)'

# files that root reads or runs on its own and that must stay byte-identical when the package already ships them
# (no etc/ and no boot/: those are config files that you legitimately edit)
AB_HASH_RE='^usr/(share/libalpm/|lib/systemd/(system|system-generators|system-sleep|system-shutdown|system-environment-generators|network)/|lib/(NetworkManager|elogind|kernel)/|lib/udev/|lib/(sysusers|tmpfiles|modules-load|sysctl|binfmt|modprobe)\.d/|share/polkit-1/|share/dbus-1/(system|system-services|system\.d)/)'

# new files in a built package are accepted only here (besides usr/{share,lib}/<name>/, opt/<name>/ and the deeper
# directories that the installed package already uses): nothing in these places runs as root on its own
AB_NEW_OK_RE='^usr/(bin/|include/|share/(doc|man|licenses|icons|applications|locale|pixmaps|metainfo|info|bash-completion|zsh|fish)/|lib/(pkgconfig|cmake|perl5|node_modules|python3[0-9.]*/site-packages)/)|^usr/lib/[^/]+\.(so|a)(\.[0-9]+)*$'

# A new completion file must not take over a command of someone else: zsh and fish prefer the vendor directories to
# their own files, and completions also run in root's shell. Prints the first such file.
AB_ZSH_STOCK=/usr/share/zsh/functions
AB_FISH_STOCK=/usr/share/fish/completions
ab_bad_completion() { # package-file new-files all-files
  local p b w first
  local -a words=()
  while IFS= read -r p; do
    case "$p" in
      usr/share/fish/vendor_completions.d/*)
        [ ! -e "$AB_FISH_STOCK/${p##*/}" ] || { printf '%s' "$p"; return 0; } ;;
      usr/share/zsh/site-functions/*)
        b=${p##*/}
        [ -z "$(find "$AB_ZSH_STOCK" -name "$b" -print -quit 2>/dev/null)" ] || { printf '%s' "$p"; return 0; }
        # compinit goes by the first line, not by the file name: only the package's own commands may be named
        first=$(ab_run bsdtar -xOf "$1" "$p" </dev/null 2>/dev/null | head -n 1 | tr -d '\000')
        [[ $first == '#compdef'* ]] || continue
        read -ra words <<<"${first#'#compdef'}"
        for w in "${words[@]}"; do
          if ! grep -qxF -- "usr/bin/$w" <<<"$3" ||
             [ -n "$(find "$AB_ZSH_STOCK" -name "_$w" -print -quit 2>/dev/null)" ]; then
            printf '%s' "$p"; return 0
          fi
        done ;;
    esac
  done <<<"$2"
  return 0
}

ab_resolv_conf() { cat /etc/resolv.conf 2>/dev/null; }
ab_nss_resolve() {
  [ -S /run/systemd/resolve/io.systemd.Resolve ] && grep -qE '^[[:space:]]*hosts:[^#]*[[:space:]]resolve([[:space:]]|$)' /etc/nsswitch.conf 2>/dev/null
}
# run a command as the build user: clean environment, own session (no tty), -n = no network
# (AAU_AB_NET=1 in the unit allows the network for the compile phase too)
# the sandbox of the build user: a transient systemd unit. $1 = 1: with network (but not localhost / LAN)
ab_sandbox() {
  local p r ns _
  AB_UNIT=(--quiet --pipe --wait --collect --expand-environment=no --uid="$AB_USER")
  local -a props=("WorkingDirectory=$AB_DIR" UMask=0022 NoNewPrivileges=yes CapabilityBoundingSet=
    ProtectSystem=strict "ReadWritePaths=$AB_DIR" ProtectHome=yes "InaccessiblePaths=-/var/lib/aau"
    PrivateTmp=yes PrivateDevices=yes ProtectProc=invisible ProtectKernelTunables=yes ProtectKernelModules=yes
    ProtectKernelLogs=yes ProtectControlGroups=yes ProtectHostname=yes ProtectClock=yes RestrictRealtime=yes
    RemoveIPC=yes TasksMax=8192 MemoryMax=80% LimitFSIZE=16G
    "TemporaryFileSystem=/run:ro" "BindReadOnlyPaths=-/run/systemd/resolve")
  # /run is empty (no D-Bus, no user sockets); only the resolver configuration comes back
  r=$(readlink -f /etc/resolv.conf 2>/dev/null)
  [[ $r != /run/* ]] || props+=("BindReadOnlyPaths=-${r%/*}")
  if [ "$1" = 1 ]; then
    props+=("IPAddressDeny=127.0.0.0/8 ::1/128 169.254.0.0/16 fe80::/64 224.0.0.0/4 ff00::/8 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 100.64.0.0/10 fc00::/7")
    # IPAddressAllow opens EVERY port of an address. With nss-resolve the names are resolved over the socket in
    # /run/systemd/resolve, so no address is needed; without it only a resolver outside this host is allowed.
    if ! ab_nss_resolve; then
      while read -r p ns _; do
        ns=${ns%\%*}
        [ "$p" = nameserver ] && [[ $ns =~ ^[0-9A-Fa-f.:]+$ ]] || continue
        [[ $ns =~ ^(127\.|0\.|::ffff:127\.|::1?$) ]] || props+=("IPAddressAllow=$ns")
      done < <(ab_resolv_conf)
    fi
  else
    props+=(PrivateNetwork=yes)
  fi
  # stopping the service stops the build too
  [ "${AAU_AUTO:-0}" != 1 ] || props+=(PartOf=aau-run.service)
  for p in "${props[@]}"; do AB_UNIT+=(-p "$p"); done
}

# run a command as the build user: sandbox, clean environment, no tty, -n = no network
# (AAU_AB_NET=1 in the unit allows the network for the compile phase too)
ab_run() {
  local net=1
  local -a pri=() AB_UNIT=()
  local -a slice=()
  # AB_LOW=1 (set by ab_build): the build runs with the priority of ab.prio. nice only counts inside one group of
  # processes; what protects the user's programs is the weight of the slice (ab_prio_apply).
  if [ "${AB_LOW:-0}" = 1 ]; then
    case "${AAU_AB_PRIO:-idle}" in
      normal) ;;
      low)    pri=(nice -n 19 ionice -c 2 -n 7); slice=(--slice="$AB_SLICE") ;;
      *)      pri=(nice -n 19 ionice -c 3 chrt -i 0); slice=(--slice="$AB_SLICE") ;;
    esac
  fi
  if [ "${1:-}" = -n ]; then
    shift
    [ "${AAU_AB_NET:-0}" = 1 ] || net=0
  fi
  ab_sandbox "$net"
  systemd-run "${AB_UNIT[@]}" "${slice[@]}" -- /usr/bin/env -i PATH=/usr/local/bin:/usr/bin LC_ALL=C HOME="$AB_DIR" \
    GIT_TERMINAL_PROMPT=0 "${pri[@]}" "$@"
}

declare -gA AB_ST=()   # package -> "code|reason" of this round, for the AUR tab of aau --log
declare -gA AB_UNTIL=()   # package -> epoch when its cooldown ends (only while it is cooling down)
AB_CAND=()
ab_st() { if [[ $1 =~ $AB_NAME_RE ]]; then AB_ST[$1]="$2|$(ab_clean "${3:-}")"; unset "AB_UNTIL[$1]"; fi; }
ab_note() {
  AB_NOTE+="${AB_NOTE:+; }$1"
  # a build that failed just now: the notification says it once for each package and version
  case ${1#*": "} in
    "build failed"*|"stopped by the build time limit"*|"the build produced"*) st ab_failver "${1%%: *} ${AB_FAILVER:-}" ;;
  esac
  [[ $1 != *": "* ]] || ab_st "${1%%: *}" note "${1#*: }"
}
# written by the service after each round; group readable, so the viewer needs no sudo. A package that this round did
# not get to keeps its previous line.
ab_snapshot() {
  local f=${STATE_DIR:-}/ab-status.tsv n v line
  [ -n "${STATE_DIR:-}" ] && [ -d "$STATE_DIR" ] && [ "${#AB_CAND[@]}" -gt 0 ] || return 0
  for n in "${AB_CAND[@]}"; do
    v=${AB_ST[$n]-}
    if [ -z "$v" ]; then
      line=$(N=$n awk -F'\t' '$1 == ENVIRON["N"]' "$f" 2>/dev/null | head -n 1)
      if [ -n "$line" ]; then printf '%s\n' "$line"; continue; fi
      v="unknown|"
    fi
    printf '%s\t%s\t%s\t%s\t%s\t%s%s\n' "$n" "$(ab_base_of "$n")" "$(date +%s)" \
      "$(pacman -Q -- "$n" 2>/dev/null | awk '{print $2}')" "${v%%|*}" "${v#*|}" \
      "${AB_UNTIL[$n]:+$'\t'${AB_UNTIL[$n]}}"
  done > "$f.tmp" && mv -f -- "$f.tmp" "$f"
  # the details window of the AUR tab: what --ab-status says, without the questions to the network
  for n in "${AB_CAND[@]}"; do
    [[ $n =~ $AB_NAME_RE ]] || continue
    f=$STATE_DIR/ab-$n.status
    if AB_OFFLINE=1 ab_status "$n" > "$f.tmp" 2>/dev/null; then mv -f -- "$f.tmp" "$f"; else rm -f -- "$f.tmp" "$f"; fi
  done
  return 0
}
# the service round: auto-build off or nothing on the lists = drop the report of an earlier round (AUR tab)
ab_forget() {
  [ "${AAU_PART:-all}" = root ] && [ -n "${STATE_DIR:-}" ] && [ -d "$STATE_DIR" ] || return 0
  if [ "${AAU_AB:-0}" != 1 ] || [ "${AAU_AUR_ON:-1}" != 1 ] || [ -z "${AAU_AB_PKGS:-}" ]; then
    rm -f -- "$STATE_DIR/ab-status.tsv" "$STATE_DIR"/ab-*.status
  fi
  return 0
}
AB_REFUSE=0   # set by ab_prepare: 1 = it said no on security grounds (not just "not now")

# A package the auto-build REFUSED on security grounds (as opposed to "not now": cooldown, no baseline, failed
# build...). Three records: a status line (auto_notify sends its own critical notification for it), a warning
# (history, aau --warnings) and a de-duplicated line in ab-refused.log (aau --refused).
# The reason may contain text from an untrusted package: it becomes one printable line and is shown only inside
# a raw block (\002..\003), so the expect part applies no rule to it.
ab_refuse() { # name reason
  local n r f=${STATE_DIR:-}/ab-refused.log
  n=$(printf '%s' "$1" | LC_ALL=C tr '\n\t' '  ' | news_clean | cut -c1-100)
  r=$(printf '%s' "$2" | LC_ALL=C tr '\n\t' '  ' | news_clean | cut -c1-400)
  printf '\002-> AUR auto-build REFUSED %s: %s\n\003' "$n" "$r"
  st ab_refused "$n: $r"
  st warn "AUR auto-build refused $n: $r"
  ab_st "$n" refused "$r"
  [ -n "${STATE_DIR:-}" ] && [ -d "$STATE_DIR" ] || return 0
  if ! tail -n 200 -- "$f" 2>/dev/null | AB_N=$n AB_R=$r awk -F'\t' '$2 == ENVIRON["AB_N"] && $3 == ENVIRON["AB_R"] { f = 1 } END { exit !f }'; then
    printf '%s\t%s\t%s\n' "$(date '+%F %T')" "$n" "$r" >> "$f"
    if [ "$(wc -l < "$f")" -gt 600 ]; then tail -n 400 -- "$f" > "$f.tmp" && mv -f -- "$f.tmp" "$f"; fi
  fi
  return 0
}

# text that comes from a built (untrusted) package -> one printable line without anything that looks like a prompt
ab_clean() { printf '%s' "$1" | LC_ALL=C tr '\n\t' '  ' | news_clean | cut -c1-200; }

ab_listed() { ab_mode_in "$1" "${AAU_AB_PKGS:-}"; }

# The mode of a build: the strictest of the listed packages of the pkgbase of $1 (they are built together)
# -> AAU_AB_MODE (callers keep it local)
ab_mode_set() { # name
  local t n base r=0 k
  local -a a=()
  base=$(ab_base_of "$1")
  read -ra a <<<"${AAU_AB_PKGS:-}"
  for t in ${a[@]+"${a[@]}"}; do
    n=${t%%:*}
    [ "$n" = "$1" ] || { pacman -Q -- "$n" >/dev/null 2>&1 && [ "$(ab_base_of "$n")" = "$base" ]; } || continue
    case "$t" in *:strict) k=3 ;; *:relaxed) k=1 ;; *) k=2 ;; esac
    [ "$k" -le "$r" ] || r=$k
  done
  case $r in 1) AAU_AB_MODE=relaxed ;; 3) AAU_AB_MODE=strict ;; *) AAU_AB_MODE=normal ;; esac
}

ab_mode_allows_build() ( # package build-mode
  ab_mode_set "$1"
  case "$AAU_AB_MODE:$2" in
    strict:strict|normal:strict|normal:normal|relaxed:strict|relaxed:normal|relaxed:relaxed) return 0 ;;
    *) return 1 ;;
  esac
)

ab_output_names() { # srcinfo expected-base
  awk -v base="$2" '
    $1 == "pkgbase" && $2 == "=" { if (NF != 3 || $3 != base) exit 1; found = 1 }
    $1 == "pkgname" && $2 == "=" && NF == 3 { print $3; names = 1 }
    END { if (!found || !names) exit 1 }
  ' <<<"$1"
}

# The built packages also go into pacman's cache: pacman -U of a local file does not put them there and ab_cleanup
# deletes them, so an auto-built update could never be undone (aau --rollback, aau-logs) and paccache never saw it.
ab_cache_keep() { # package files...
  local cd f
  cd=$(pacman-conf CacheDir 2>/dev/null | head -n 1); cd=${cd:-/var/cache/pacman/pkg/}
  [ -d "$cd" ] || return 0
  for f in "$@"; do
    [ -f "$f" ] && [ ! -L "$f" ] || continue
    [ -e "${cd%/}/${f##*/}" ] && continue
    install -m 644 -o root -g root -- "$f" "${cd%/}/${f##*/}" || cinfo "-> could not keep ${f##*/} in the package cache"
  done
  return 0
}

ab_home_reset() {
  ab_kill_all || return 1
  find -P "${AB_DIR:?}" -mindepth 1 -xdev -delete || return 1
  install -d -m 700 -o "$AB_USER" -g "$AB_USER" -- "$AB_DIR/src" "$AB_DIR/out"
}

ab_cleanup() {
  rm -f -- "${AB_PKGS:?}"/* 2>/dev/null
  ab_home_reset
}

# fresh clone as aau-build; prints the commit
ab_sync() {
  local d=$AB_DIR/src/$1
  ab_run rm -rf -- "$d" </dev/null >/dev/null 2>&1
  # VAUR serves git over dumb HTTP, which cannot make shallow clones
  local -a depth=()
  ab_vaur || depth=(--depth 1)
  ab_run timeout 120 git clone -q "${depth[@]}" -- "$(ab_url)/$1.git" "$d" </dev/null >/dev/null 2>&1 || return 1
  ab_run git -C "$d" rev-parse HEAD </dev/null 2>/dev/null
}

ab_rpc_info() {
  local json name
  local -a args=()
  for name in "$@"; do args+=(--data-urlencode "arg[]=$name"); done
  json=$(ab_run curl -gfsS -m 30 -G "$(ab_url)/rpc" -d v=5 -d type=info "${args[@]}" </dev/null 2>/dev/null) || return 1
  jq -r 'if .type != "error" and (.results|type)=="array" then .results[] | [.Name,.PackageBase,.Version,(.Maintainer // "-")] | @tsv else error("missing AUR results") end' <<<"$json"
}

# names that the AUR has but the VAUR rows do not. A locally built package is in neither: nothing to report.
ab_vaur_missing() { # vaur-rows name...
  local rows=$1 n out
  local -a absent=()
  shift
  for n in "$@"; do
    grep -qxF -- "$n" < <(cut -f1 <<<"$rows") || absent+=("$n")
  done
  [ "${#absent[@]}" -gt 0 ] || return 0
  out=$(AAU_AB_SOURCE=aur ab_rpc_info "${absent[@]}" 2>/dev/null) || return 1
  cut -f1 <<<"$out"
}

# local packages, as in the AUR check (aurck): a candidate that no AUR knows and that was never seen there was
# built on this machine. The kind goes into the same history; a name recorded as local that the AUR has now was
# taken by somebody else and is never built.
declare -gA AB_TAKEN=()
ab_known_local() { [ "$(aur_seen_read | awk -v n="$1" '$2 == n { print $1; exit }')" = local ]; }
ab_local_mark() { # rows names-only-in-the-AUR complete(0 = the AUR was not asked) name...
  local rows=$1 absent=$2 complete=$3 n kind new
  local -A known=() hist=()
  shift 3
  AB_TAKEN=()
  while IFS=$'\t' read -r n _; do [ -z "$n" ] || known[$n]=1; done <<<"$rows"
  while read -r n; do [ -z "$n" ] || known[$n]=1; done <<<"$absent"
  while read -r kind n; do
    [[ $kind =~ ^(aur|local)$ && $n =~ $AB_NAME_RE ]] && [ -z "${hist[$n]-}" ] && hist[$n]=$kind
  done < <(aur_seen_read)
  new=$(mktemp) || return 0
  for n in "$@"; do
    if [ -n "${known[$n]-}" ]; then
      if [ "${hist[$n]-}" = local ]; then
        AB_TAKEN[$n]=1
        ab_refuse "$n" "was a local package, now the name is in the AUR: not built"
      else
        printf 'aur %s\n' "$n" >> "$new"
      fi
    elif [ "$complete" = 1 ]; then
      if [ "${hist[$n]-}" = aur ]; then
        ab_st "$n" note "no longer in the AUR (removed or renamed)"
      else
        cinfo "-> AUR auto-build: $n is a local package (not in the AUR): left alone"
        ab_st "$n" local "not in the AUR: built on this machine"
        printf 'local %s\n' "$n" >> "$new"
      fi
    fi
  done
  aur_seen_add "$new"
  rm -f -- "$new"
  return 0
}

# Strict-mode metadata is read as data, including before an approval is available.
ab_srcinfo() { # base [online]
  local d=$AB_DIR/src/$1
  local -a network=(-n)
  if [ "${AAU_AB_MODE:-normal}" = strict ]; then
    ab_run -n git -C "$d" show HEAD:.SRCINFO </dev/null 2>/dev/null
    return $?
  fi
  [ "${2:-}" != online ] || network=()
  ab_run "${network[@]}" bash -c 'cd "$1" && makepkg --printsrcinfo' _ "$d" </dev/null 2>/dev/null
}

# Facts of the checked-out recipe: source hosts, unchecked sources, install scripts and the strict file manifest.
ab_facts() {
  local d=$AB_DIR/src/$1 info f h access=-n manifest=""
  [ "${AB_FACTS_NET:-0}" = 1 ] && access=online
  if [ "${AAU_AB_MODE:-normal}" = strict ]; then
    manifest=$(ab_recipe_facts "$1") || return 1
  fi
  info=$(ab_srcinfo "$1" "$access") || return 1
  [ -n "$info" ] || return 1
  info=$(printf '%s\n' "$info" | LC_ALL=C tr -cd '[:alnum:]:/._+@=~ \n-')
  printf '%s\n' "$info" | sed -nE 's/^[[:space:]]*source(_[A-Za-z0-9_]+)? = (.*::)?([A-Za-z+]+:\/\/[^\/ ]+).*$/h:\3/p' | sort -u
  # non-VCS sources without any checksum (SKIP): their content can change after the cooldown has passed.
  # One "s:<file name>" line each, with pkgver replaced by %V so that a version bump changes nothing.
  printf '%s\n' "$info" | awk '
    { sub(/^[[:space:]]+/, "") }
    $2 != "=" { next }
    { key = $1; val = substr($0, index($0, " = ") + 3); sfx = "" }
    key == "pkgver" { ver = val; next }
    match(key, /_.*/) { sfx = substr(key, RSTART); key = substr(key, 1, RSTART - 1) }
    key == "source" { src[sfx, ++n[sfx]] = val; next }
    key ~ /^(md5|sha1|sha224|sha256|sha384|sha512|b2|ck)sums$/ {
      i = ++c[sfx, key]
      if (val == "SKIP") skipped[sfx, i] = 1; else summed[sfx, i] = 1
    }
    END {
      for (k in src) {
        if (!(k in skipped) || (k in summed)) continue
        name = url = src[k]
        if ((p = index(url, "::")) > 0) { name = substr(url, 1, p - 1); url = substr(url, p + 2) }
        else { sub(/\/+$/, "", name); sub(/.*\//, "", name) }
        if (url ~ /^(git|svn|hg|bzr)(\+|:\/\/)/) continue
        if (length(ver) >= 3)
          while ((p = index(name, ver)) > 0) name = substr(name, 1, p - 1) "%V" substr(name, p + length(ver))
        print "s:" name
      }
    }' | sort -u
  echo "v:3"
  for f in $(printf '%s\n' "$info" | sed -nE 's/^[[:space:]]*install = ([A-Za-z0-9._+-]+)$/\1/p' | sort -u); do
    if [ "${AAU_AB_MODE:-normal}" = strict ]; then
      h=$(awk -F: -v name="$f" '$1 == "p" && $2 == name {print $3}' <<<"$manifest")
      [[ $h =~ ^[0-9a-f]{64}$ ]] || return 1
    else
      h=$(ab_run cat -- "$d/$f" </dev/null 2>/dev/null | sha256sum | cut -d' ' -f1)
    fi
    printf 'i:%s:%s\n' "$f" "$h"
  done
  [ -z "$manifest" ] || printf '%s\n' "$manifest"
}


ab_recipe_facts() { # base
  local commit=""
  if [ "${AB_FACTS_NET:-0}" = 1 ]; then
    # Prepared builds contain downloaded/generated files. Only VCS builds may rewrite pkgver.
    commit=prepared
    if [ "${AB_ISVCS:-0}" = 1 ]; then
      [[ ${AB_COMMIT:-} =~ ^[0-9a-f]{40,64}$ ]] || return 1
      commit=$AB_COMMIT
    fi
  fi
  ab_run -n timeout 60 python3 -I -c "$AB_RECIPE_PY" "$AB_DIR/src/$1" "$commit" </dev/null 2>/dev/null
}

# Old dynamic records cannot authorize a build. Compare the complete approved file manifest.
ab_gate_recipe() {
  grep -qxF -- 'z:recipe-static-v1' <<<"$1" || return 2
  grep -qxF -- 'z:recipe-static-v1' <<<"$2" || { echo "the recipe could not be fingerprinted"; return 1; }
  ab_recipe_same "$1" "$2" || ab_recipe_bump "$1" "$2" || { echo "recipe files changed"; return 1; }
}

ab_rec_get() { [ -f "$AB_STATE/$1" ] && [ ! -L "$AB_STATE/$1" ] && cat -- "$AB_STATE/$1"; }

ab_rec_put() { # base commit maintainer   (facts on stdin)
  local tmp
  tmp=$(mktemp "$AB_STATE/.new.XXXXXX") || return 1
  { printf 'c:%s\nm:%s\n' "$2" "$3"; cat; } > "$tmp" && mv -f -- "$tmp" "$AB_STATE/$1" || return 1
  ab_hint_put "$1"
}

# The install scripts you said yes to in --accept-aur. A file of its own: the service rewrites the record on its
# own (ab_refresh, after a build), and what nobody reviewed must not pass the .INSTALL check of ab_pkg_gate.
ab_install_ok_put() { # base facts
  local tmp
  tmp=$(mktemp "$AB_STATE/.new.XXXXXX") || return 1
  awk -F: '$1 == "i" { print $3 }' <<<"$2" > "$tmp" && mv -f -- "$tmp" "$AB_STATE/.install-ok-$1"
}
# of those, the ones the recipe being built names
ab_install_ok() { # base facts
  local h
  while IFS= read -r h; do
    [[ $h =~ ^[0-9a-f]{64}$ ]] && grep -qE "^i:[^:]+:$h$" <<<"$2" && printf '%s ' "$h"
  done < <(cat -- "$AB_STATE/.install-ok-$1" 2>/dev/null)
  return 0
}

# A readable copy of what was accepted (commit, file hashes; no paths, no recipe text), so that aau-config knows
# what to ask about without sudo. Only a hint: a build is decided by the record in AB_STATE alone.
ab_hint_put() { # record name
  local d=${AB_STATE%/*}/reviewed rec dir
  rec=$(ab_rec_get "$1") || return 0
  mkdir -p -- "$d" 2>/dev/null && chmod 2755 -- "$d" || return 0
  {
    printf 'v 3\n'
    sed -n 's/^\([pqnwk]:\)/r \1/p' <<<"$rec"   # file names and hashes, for review_state
    sed -n 's/^c:/c /p' <<<"$rec"
    if grep -qxF 'z:recipe-static-v1' <<<"$rec"; then printf 'strict yes\n'; fi
    if [[ $1 == .local-* ]]; then
      dir=$(sed -n 's/^m://p' <<<"$rec" | head -n 1)
      printf 'd %s\n' "$(printf '%s' "$dir" | sha256sum | cut -d' ' -f1)"
      sed -n 's/^p:\([^:]*\):\([0-9a-f]*\)$/p \1 \2/p' <<<"$rec"
    fi
  } > "$d/.new" 2>/dev/null && chmod 644 -- "$d/.new" && mv -f -- "$d/.new" "$d/$1"
  return 0
}

# hints for records made before there were hints
ab_hint_sync() {
  local f
  for f in "$AB_STATE"/[!.]* "$AB_STATE"/.local-*; do
    [ ! -f "$f" ] || grep -qxF 'v 3' "${AB_STATE%/*}/reviewed/${f##*/}" 2>/dev/null || ab_hint_put "${f##*/}"
  done
  return 0
}

# 0 = facts agree with the baseline; else the reason on stdout
ab_gate() { # base maintainer facts
  local rec rm l
  rec=$(ab_rec_get "$1") || { echo "no baseline"; return 1; }
  rm=$(sed -n 's/^m://p' <<<"$rec" | head -1)
  [ "$rm" = "$2" ] || { echo "maintainer $rm -> $2"; return 1; }
  while IFS= read -r l; do
    [ -n "$l" ] || continue
    case "$l" in v:*|z:*|p:*|q:*|n:*|w:*|k:*) continue ;; esac
    grep -qxF -- "$l" <<<"$rec" && continue
    case "$l" in
      h:*) echo "new source host ${l#h:}" ;;
      s:*) # v:3 knows the names; v:2 only knows "there was one"; older baselines know nothing
           if grep -qxF -- 'v:3' <<<"$rec"; then echo "source without checksum (SKIP) appeared: ${l#s:}"
           elif grep -qxF -- 'v:2' <<<"$rec" && ! grep -qxF -- 's:SKIP' <<<"$rec"; then echo "source without checksum (SKIP) appeared"
           else continue; fi ;;
      *)   l=${l#i:}; echo "new or changed install script ${l%%:*}" ;;
    esac
    return 1
  done <<<"$3"
  return 0
}

# strict + manual run: paru showed you the build files and installed the updates. For every package of the auto-build
# lists that is now installed in the new version, a root-owned marker "<version> <epoch>" is left; the service's next
# round takes that state (and only that state) over as the new accepted recipe (ab_refresh). Needs sudo (manual run).
AB_REVIEW_MAX=172800   # a marker is valid for 2 days and is used once
# Fingerprint the committed tree, including the metadata strict mode reads.
ab_tree_fp() {
  local tree
  tree=$(cat) && [ -n "$tree" ] || return 1
  printf 'recipe-static-v1\n%s\n' "$tree" | sha256sum | cut -d' ' -f1
}

# manual run (normal user): the recipe paru has checked out, i.e. the one you were asked to review and that was built
ab_paru_fp() { # base
  local dir c
  dir=$(paru_clone_dir)
  c=$(as_user git -C "$dir/$1" ls-tree -r --full-tree HEAD 2>/dev/null) || return 1
  ab_tree_fp <<<"$c"
}

# service: is the freshly cloned recipe of base $2 the one recorded in the marker of package $1?
ab_reviewed_same() { # name base
  local v="" t="" fp="" now
  read -r v t fp < "$AB_STATE/.reviewed-$1" || return 1
  [[ $fp =~ ^[0-9a-f]{64}$ ]] || return 1
  now=$(ab_run git -C "$AB_DIR/src/$2" ls-tree -r --full-tree HEAD </dev/null 2>/dev/null) || return 1
  now=$(ab_tree_fp <<<"$now") || return 1
  [ "$now" = "$fp" ]
}

ab_mark_reviewed() { # the "name old -> new" lines of the AUR updates
  local nm ov nv iv fp AAU_AB_MODE
  [ "${AAU_NOREVIEW:-0}" != 1 ] || return 0   # built without review: nothing was reviewed by you
  [ "${AAU_AB:-0}" = 1 ] || return 0
  while read -r nm ov _ nv; do
    [[ $nm =~ $AB_NAME_RE && $ov =~ $AB_VER_RE && $nv =~ $AB_VER_RE ]] || continue
    ab_handles "$nm" || continue
    ab_mode_set "$nm"; [ "$AAU_AB_MODE" = strict ] || continue
    iv=$(pacman -Q -- "$nm" 2>/dev/null | awk '{print $2}')
    [ -n "$iv" ] && [ "$iv" != "$ov" ] || continue
    [ "$iv" = "$nv" ] || [ "$nv" = latest-commit ] || [[ $nm == *-git ]] || continue
    if ! fp=$(ab_paru_fp "$(ab_base_of "$nm")"); then
      cwarn "strict: cannot read the recipe paru built for $nm: review it with: aau --accept-aur $nm"
      continue
    fi
    if as_root test -d "$AB_STATE" &&
       printf '%s %s %s\n' "$iv" "$(date +%s)" "$fp" | as_root tee -- "$AB_STATE/.reviewed-$nm" >/dev/null; then
      cinfo "-> strict: $nm $iv installed by you: the auto-build takes this state as the new accepted recipe"
    else
      cwarn "strict: could not record the manual review of $nm"
    fi
  done <<<"$1"
  return 0
}

# 0 = a valid marker of package $1: left by a manual run, for the version that is installed now, not older than 2 days
ab_reviewed_ok() {
  local f="$AB_STATE/.reviewed-$1" v="" t="" fp="" inst
  [[ $1 =~ $AB_NAME_RE ]] && [ -f "$f" ] && [ ! -L "$f" ] || return 1
  read -r v t fp < "$f" || return 1
  [[ $fp =~ ^[0-9a-f]{64}$ ]] || return 1
  [[ $t =~ ^[0-9]{1,12}$ ]] || return 1
  inst=$(pacman -Q -- "$1" 2>/dev/null | awk '{print $2}')
  [ -n "$v" ] && [ "$v" = "$inst" ] && [ $(( $(date +%s) - t )) -le "$AB_REVIEW_MAX" ]
}

ab_reviewed_drop() { [[ ${1:-} =~ $AB_NAME_RE ]] && rm -f -- "$AB_STATE/.reviewed-$1"; return 0; }

# A strict record from before the version-bump facts gets them while the accepted commit is still the current one.
# Tried once for each accepted commit (.upgrade-<base>): it takes a clone, and this runs in every service round.
ab_rec_upgrade() { # base record
  local c f head mark=$AB_STATE/.upgrade-$1
  grep -qxF -- 'z:recipe-static-v1' <<<"$2" && ! grep -q '^w:' <<<"$2" || return 0
  c=$(sed -n 's/^c://p' <<<"$2" | head -n 1)
  [ -n "$c" ] && [ "$(cat -- "$mark" 2>/dev/null)" != "$c" ] || return 0
  head=$(ab_sync "$1") && [ -n "$head" ] || return 0   # no answer: again next round
  printf '%s\n' "$c" > "$mark"
  [ "$head" = "$c" ] && f=$(ab_facts "$1") && ab_recipe_same "$2" "$f" || return 0
  ab_rec_put "$1" "$c" "$(sed -n 's/^m://p' <<<"$2" | head -n 1)" <<<"$f"
  return 0
}

# installed == AUR: keep the baseline current (a changed maintainer or new facts are NOT accepted silently).
# $3 (strict, optional) = the package name: a valid "reviewed" marker of it lets the state you installed by hand
# replace the baseline (no gates: you reviewed it).
ab_refresh() { # base maintainer [pkgname]
  local rec="" recorded c f why rv=0
  # Relaxed leaves records as they were. Strict requires an explicit review, even on the first run.
  [ "${AAU_AB_MODE:-normal}" != relaxed ] || return 0
  rec=$(ab_rec_get "$1") || rec=""
  if [ "${AAU_AB_MODE:-normal}" = strict ]; then
    [ -n "${3:-}" ] && ab_reviewed_ok "$3" || { ab_rec_upgrade "$1" "$rec"; return 0; }
    rv=1
  fi
  recorded=$(sed -n 's/^c://p' <<<"$rec" | head -1)
  if [ "$rv" = 1 ] && ! grep -qxF -- 'z:recipe-static-v1' <<<"$rec"; then
    recorded=""
  fi
  if [ -n "$recorded" ]; then
    c=$(ab_run timeout 60 git ls-remote "$(ab_url)/$1.git" HEAD </dev/null 2>/dev/null | awk '$2 == "HEAD" { print $1; exit }')
    if [ "$recorded" = "$c" ]; then
      if [ "$rv" = 1 ]; then cinfo "-> AUR auto-build: $3: the current AUR commit is already recorded as accepted (strict)"; fi
      if [ -n "${3:-}" ]; then ab_reviewed_drop "$3"; fi
      return 0
    fi
  fi
  c=$(ab_sync "$1") && [[ $c =~ ^[0-9a-f]{40,64}$ ]] || return 0
  if [ "$recorded" = "$c" ]; then
    if [ "$rv" = 1 ]; then cinfo "-> AUR auto-build: $3: the current AUR commit is already recorded as accepted (strict)"; fi
    if [ -n "${3:-}" ]; then ab_reviewed_drop "$3"; fi
    return 0
  fi
  if [ "$rv" = 1 ] && ! ab_reviewed_same "$3" "$1"; then
    cinfo "-> AUR auto-build: $3: the recipe differs from the one you installed by hand (review with: aau --accept-aur $3)"
    ab_reviewed_drop "$3"; return 0
  fi
  f=$(ab_facts "$1") || return 0
  if [ -n "$rec" ] && [ "$rv" = 0 ]; then
    why=$(ab_gate "$1" "$2" "$f") || { ab_recipe_diff_save "${3:-$1}" "$1" "$c" "$2"; ab_refuse "$1" "$why - the baseline was NOT refreshed, so updates of it will be refused (after reviewing: aau --accept-aur ${3:-$1}; aau-logs: AUR tab, a)"; return 0; }
  fi
  ab_rec_put "$1" "$c" "$2" <<<"$f" || return 0
  if [ -n "${3:-}" ]; then ab_reviewed_drop "$3"; fi
  if [ "$rv" = 1 ]; then cinfo "-> AUR auto-build: $3: the version you installed by hand is the new accepted state (strict)"; fi
  return 0
}

# does the service's auto-build take care of package $1 (allowlisted)? Then it is not "waiting for a manual run":
# the root part builds it itself, after the cooldown. Same classification as in step_autobuild.
ab_handles() {
  [ "${AAU_AB:-0}" = 1 ] || return 1
  ! ab_known_local "$1" || return 1   # never built by the service: it must not be waited for
  case "$1" in *-svn|*-hg|*-bzr|*-darcs|*-nightly) return 1 ;; esac
  ab_listed "$1"
}

# does ck.ignore (SCAN in "Packages") skip aur-scan for this package? An entry without ":checks" skips
# every check, one with it only those it names. Then the auto-build does not run aur-scan for it either
ab_scan_ignored() {
  local p; local -a pats=()
  read -ra pats <<<"${AAU_CK_IGNORE:-}"
  for p in "${pats[@]}"; do
    if [[ $p =~ $CK_SUFFIX_RE ]]; then
      [[ ${p##*:} == *scan* ]] || continue
      p=${p%:*}
    fi
    [[ $1 == $p ]] && return 0
  done
  return 1
}

# the scan is on but aur-scanner is not installed: say so (once in the report), the build goes on without it
ab_scan_missing() {
  command -v aur-scan >/dev/null 2>&1 && return 1
  cinfo "-> AUR auto-build: aur-scan is not installed: $1 is built without the security scan"
  st warn "aur-scan is not installed: automatic AUR builds run without the security scan"
  return 0
}

# commit hash at the end of a version ("0.17.4.r2.ge979638-2" -> e979638); it must contain a letter a-f
# (otherwise it may be a date). Prints nothing when there is none.
ab_hex_of() {
  local v=${1%-*}
  # ".g<hash>" (git describe style) is unambiguous: a hash made only of digits (558209818) counts too.
  # Only a plain ".<digits>" could be a date and needs a letter a-f (unless "any").
  if [[ $v =~ \.g([0-9a-f]{7,40})$ ]]; then printf '%s' "${BASH_REMATCH[1]}"; return 0; fi
  # ".r<count>.<hash>" (the usual -git pkgver) is a commit too, also when it has digits only
  if [[ $v =~ \.r[0-9]+\.([0-9a-f]{7,40})$ ]]; then printf '%s' "${BASH_REMATCH[1]}"; return 0; fi
  [[ $v =~ [.g]([0-9a-f]{7,40})$ ]] || return 0
  [ "${2:-}" = any ] || [[ ${BASH_REMATCH[1]} == *[a-f]* ]] || return 0
  printf '%s' "${BASH_REMATCH[1]}"
  return 0
}

# is a VCS package outdated? args: base installed-version vercmp(AUR, installed)
# return 0 = outdated (AB_UPHEAD = upstream HEAD, empty when the source is pinned), 1 = current,
# 2 = cannot tell. AB_WHY explains both 1 and 2. Uses git clone and git ls-remote as aau-build.
ab_vcs_state() {
  local info
  AB_UPHEAD=""; AB_UPREF=""; AB_UPURL=""; AB_WHY=""
  ab_sync "$1" >/dev/null || { AB_WHY="could not fetch the repository"; return 2; }
  info=$(ab_srcinfo "$1") || { AB_WHY="could not read the recipe metadata"; return 2; }
  ab_vcs_compare "$2" "$3" "$info"
}

ab_vcs_compare() { # installed-version vercmp(AUR, installed) source-info
  local line u fr hex pinned=0 br
  AB_UPHEAD=""; AB_UPREF=""; AB_UPURL=""; AB_UPDIR=""; AB_PIN=""; AB_WHY=""
  line=$(LC_ALL=C tr -cd '[:alnum:]:/._+@=~# \n-' <<<"$3" |
    sed -nE 's/^[[:space:]]*source = ([^:= ]+::)?git\+(https:\/\/[^# ]+)(#(.*))?$/\2 \4/p' | head -1)
  read -r u fr <<<"$line"
  AB_UPDIR=$(ab_src_dirname "$(sed -nE 's/^[[:space:]]*source = (([^:= ]+::)?git\+https:\/\/.*)$/\1/p' <<<"$3" | head -n 1)") || AB_UPDIR=""
  [[ ${u:-} =~ ^https://[A-Za-z0-9.-]+/[A-Za-z0-9._/+~@-]+$ ]] || { AB_WHY="no https git source in the PKGBUILD"; return 2; }
  # the other sources too: git://, git+http, git+ssh, svn, hg, bzr, fossil are not accepted
  if grep -qvE ' = ([^:= ]+::)?git\+https://' \
     < <(grep -E '^[[:space:]]*source(_[A-Za-z0-9_]+)? = ([^:= ]+::)?(git|svn|hg|bzr|fossil)(\+|://)' <<<"$3"); then
    AB_WHY="a repository source is not git+https"; return 2
  fi
  case "${fr:-}" in
    "")       AB_UPREF=HEAD ;;
    branch=*) br=${fr#branch=}
              [[ $br =~ ^[A-Za-z0-9._/+-]+$ ]] || { AB_WHY="unusual branch name in the source"; return 2; }
              AB_UPREF=refs/heads/$br ;;
    *)        pinned=1 ;;
  esac
  AB_UPURL=$u
  if [ "$pinned" = 0 ]; then
    AB_UPHEAD=$(ab_run timeout 60 git ls-remote "$u" "$AB_UPREF" </dev/null 2>/dev/null | head -1 | cut -f1)
    [[ $AB_UPHEAD =~ ^[0-9a-f]{40,64}$ ]] || { AB_UPHEAD=""; AB_WHY="could not read the upstream HEAD"; return 2; }
  fi
  [ "$2" -gt 0 ] && return 0                      # newer pkgver/pkgrel in AUR
  if [ "$pinned" = 1 ]; then
    AB_WHY="the source is pinned and the AUR version is not newer"
    return 1
  fi
  hex=$(ab_hex_of "$1")
  [ -n "$hex" ] || { AB_WHY="the installed version has no commit hash, cannot compare with upstream"; return 2; }
  if [[ $AB_UPHEAD == "$hex"* ]]; then
    AB_WHY="installed commit $hex matches $AB_UPREF at ${AB_UPHEAD:0:12}"
    return 1
  fi
  return 0
}

# Cooldown of the upstream code. A busy project always has a young HEAD, so waiting for HEAD to age would never
# build it. Instead every HEAD the service sees is remembered with the time it was first seen (.hist-<base>), and
# the newest one that was seen (and committed) at least ab.cooldown days ago and is still part of HEAD's history is
# built: AB_UPHEAD becomes that commit, AB_PIN tells ab_build to check out exactly it. Commit dates alone are not
# trusted (they can be backdated). ab.cooldown 0 builds HEAD.
ab_vcs_age() { # base [pkgname]
  local d=$AB_DIR/src/$1.up f="$AB_STATE/.hist-$1" days=$((10#${AAU_AB_DAYS:-3}))
  local head now cut h t ct pick="" ptime=0 hist="" inst="" hex="" full=""
  local -a br=()
  AB_PIN=""; AB_READY=""
  # no cooldown: still build the commit that was checked, the upstream may move before makepkg fetches it
  [ "$days" -gt 0 ] || { [ -z "$AB_UPDIR" ] || AB_PIN=$AB_UPHEAD; return 0; }
  case "$AB_UPREF" in refs/heads/*) br=(--branch "${AB_UPREF#refs/heads/}") ;; esac
  ab_run rm -rf -- "$d" </dev/null >/dev/null 2>&1
  # history without files (--filter=tree:0): needed to ask what contains what
  ab_run timeout 300 git clone -q --bare --single-branch --filter=tree:0 "${br[@]}" "$AB_UPURL" "$d" \
    </dev/null >/dev/null 2>&1 || { AB_WHY="could not read the upstream repository"; return 1; }
  head=$(ab_run git --git-dir="$d" rev-parse HEAD </dev/null 2>/dev/null)
  [[ $head =~ ^[0-9a-f]{40,64}$ ]] || { AB_WHY="unreadable upstream commit"; return 1; }
  now=$(date +%s); cut=$((now - days * 86400))
  [ -f "$f" ] && [ ! -L "$f" ] && hist=$(cat -- "$f")
  # continue from the single entry older versions kept
  if [ -z "$hist" ] && [ -f "$AB_STATE/.seen-$1.up" ]; then hist=$(cat -- "$AB_STATE/.seen-$1.up"); fi
  hist=$(grep -aE '^[0-9a-f]{40,64} [0-9]{1,12}$' <<<"$hist")
  grep -q -- "^$head " <<<"$hist" || hist+="${hist:+$'\n'}$head $now"
  while read -r h t; do
    [ "$t" -le "$cut" ] && [ "$t" -ge "$ptime" ] || continue
    ab_run git --git-dir="$d" merge-base --is-ancestor "$h" "$head" </dev/null >/dev/null 2>&1 || continue
    ct=$(ab_run git --git-dir="$d" log -1 --format=%ct "$h" </dev/null 2>/dev/null)
    [[ $ct =~ ^[0-9]+$ ]] && [ "$ct" -le "$cut" ] || continue
    pick=$h; ptime=$t
  done <<<"$hist"
  # entries older than the chosen one are never needed again
  { awk -v p="$ptime" '$2 >= p' <<<"$hist" | tail -n 2000 > "$f.tmp" && mv -f -- "$f.tmp" "$f"; } 2>/dev/null || true
  if [ -z "$pick" ]; then
    # the first commit seen that is still too young is the next one to become old enough
    t=$(awk -v c="$cut" '$2 > c { print $2; exit }' <<<"$hist")
    [ -z "$t" ] || AB_READY=$((t + days * 86400))
    AB_WHY="no upstream commit is $days day(s) old yet (cooling down)"; return 1
  fi
  # never go back: does the installed commit already contain the chosen one?
  [ -z "${2:-}" ] || inst=$(pacman -Q -- "$2" 2>/dev/null | awk '{print $2}')
  [ -z "$inst" ] || hex=$(ab_hex_of "$inst")
  [ -z "$hex" ] || full=$(ab_run git --git-dir="$d" rev-parse --verify -q "$hex^{commit}" </dev/null 2>/dev/null)
  if [ -n "$full" ] && ab_run git --git-dir="$d" merge-base --is-ancestor "$pick" "$full" </dev/null >/dev/null 2>&1; then
    # a rebuild against changed libraries uses the installed commit again
    if [ "${AB_REBUILD:-0}" != 1 ]; then
      AB_WHY="the installed commit already includes the newest one that is $days day(s) old"
      # newer commits are cooling down: when the first of them can be built
      while read -r h t; do
        [ "$t" -gt "$cut" ] || continue
        ab_run git --git-dir="$d" merge-base --is-ancestor "$h" "$full" </dev/null >/dev/null 2>&1 && continue
        AB_READY=$((t + days * 86400)); break
      done <<<"$hist"
      return 1
    fi
    pick=$full
  fi
  AB_UPHEAD=$pick; AB_PIN=$pick
  return 0
}

# the directory makepkg expects in SRCDEST for a git source ("name::url" or the last part of the URL)
ab_src_dirname() { # source-value
  local s=$1
  if [[ $s == *::* ]]; then s=${s%%::*}; else s=${s%%#*}; s=${s%%\?*}; s=${s%/}; s=${s##*/}; s=${s%.git}; fi
  [[ $s =~ ^[A-Za-z0-9_+][A-Za-z0-9._+@~-]*$ ]] || return 1
  printf '%s' "$s"
}

# prepare that directory with the branch set to AB_PIN; "makepkg --holdver" then does not fetch over it
ab_pin_source() { # build-dir
  local m ref
  [ -n "$AB_UPDIR" ] || return 1
  m=$1/$AB_UPDIR
  ab_run rm -rf -- "$m" </dev/null >/dev/null 2>&1
  ab_run timeout 900 git clone -q --origin=origin --mirror "$AB_UPURL" "$m" </dev/null || return 1
  ref=$AB_UPREF
  [ "$ref" != HEAD ] || ref=$(ab_run git --git-dir="$m" symbolic-ref HEAD </dev/null) || return 1
  ab_run git --git-dir="$m" update-ref "$ref" "$AB_PIN" </dev/null
}

# vercmp of two VCS versions. When they differ only in the commit hash (the same revision count: a rewritten or
# merged upstream), the order of the hashes says nothing: the build of the checked commit (AB_UPHEAD) is the newer
# one. Args: built-version installed-version; prints like vercmp.
ab_vcs_vercmp() {
  local r new old v=${1%-*} i=${2%-*}
  r=$(vercmp "$1" "$2")
  new=$(ab_hex_of "$1" any); old=$(ab_hex_of "$2" any)
  if [ "$r" -le 0 ] && [ -n "${AB_UPHEAD:-}" ] && [ -n "$new" ] && [ -n "$old" ] \
     && [[ $AB_UPHEAD == "$new"* && $AB_UPHEAD != "$old"* ]] \
     && [[ ${v%"$new"} =~ \.r[0-9]+\.g?$ && ${v%"$new"} == "${i%"$old"}" ]] \
     && [ "$(vercmp "${1##*-}" "${2##*-}")" -ge 0 ]; then
    r=1
  fi
  printf '%s' "$r"
}

# a VCS build is accepted only if it is newer than what is installed and was built from the HEAD we checked
ab_vcs_verok() { # pkgname built-version
  local inst hex
  inst=$(pacman -Q -- "$1" 2>/dev/null | awk '{print $2}')
  [ -n "$inst" ] || { AB_WHY="not installed"; return 1; }
  if [ "${AB_REBUILD:-0}" = 1 ]; then
    # a rebuild against changed libraries: the same version is fine, an older one never
    [ "$(ab_vcs_vercmp "$2" "$inst")" -ge 0 ] || { AB_WHY="built version $2 is older than the installed $inst"; return 1; }
  else
    [ "$(ab_vcs_vercmp "$2" "$inst")" -gt 0 ] || { AB_WHY="built version $2 is not newer than the installed $inst"; return 1; }
  fi
  [ -n "$AB_UPHEAD" ] || return 0
  hex=$(ab_hex_of "$2" any)
  [ -n "$hex" ] || { AB_WHY="the built version $2 has no commit hash to compare with upstream ${AB_UPHEAD:0:7}"; return 1; }
  [[ $AB_UPHEAD == "$hex"* ]] || { AB_WHY="built from $hex, but the upstream HEAD checked before the build was ${AB_UPHEAD:0:7} (upstream moved during the build?)"; return 1; }
  return 0
}

# built, but not installed - and not a security refusal: say why (the text may come from the package: raw block)
ab_skip() { # name reason
  local n r
  n=$(ab_clean "$1"); r=$(ab_clean "$2")
  printf '\002-> AUR auto-build: %s NOT installed: %s\n\003' "$n" "$r"
  ab_note "$n: build failed, not installed: $r"
  AB_REPORTED=1   # already reported: step_autobuild then adds no general note
}

# why a build is paused: keeps the reason that the last round recorded, so the AUR tab, "To do" and the
# notification do not end up with "failed less than 6 h ago" alone
ab_fail_why() { # name
  local w
  w=$(N=$1 awk -F'\t' '$1 == ENVIRON["N"] && $5 == "note" { print $6; exit }' "${STATE_DIR:-}/ab-status.tsv" 2>/dev/null)
  case $w in
    "the last build failed less than 6 h ago: "*) w=${w#*: } ;;
    "build failed"*|"stopped by the build time limit"*|"the build produced"*) ;;
    "dependencies not in the repositories"*|"installing the dependencies failed"*) ;;
    *) w="" ;;
  esac
  printf 'the last build failed less than 6 h ago%s' "${w:+: $w}"
}

# age of a commit counts from the moment root FIRST SAW it, never from its commit date alone (the date is set by
# the committer, so a hijacked account could backdate it and skip the cooldown). Prints max(ctime, first seen).
# If the record cannot be written, the commit looks new every round: the cooldown never ends (fails safe).
# Reset by hand: sudo rm $AB_STATE/.seen-<base>
ab_seen() { # key commit ctime
  local f="$AB_STATE/.seen-$1" h="" t=""
  if [ -f "$f" ] && [ ! -L "$f" ]; then read -r h t < "$f" || true; fi
  if [ "$h" != "$2" ] || ! [[ $t =~ ^[0-9]{1,12}$ ]]; then
    t=$(date +%s)
    { printf '%s %s\n' "$2" "$t" > "$f.tmp" && mv -f -- "$f.tmp" "$f"; } 2>/dev/null || true
  fi
  if [[ ${3:-} =~ ^[0-9]+$ ]] && [ "$3" -gt "$t" ]; then t=$3; fi
  printf '%s' "$t"
}

# 0 = may be built now (sets AB_COMMIT, AB_FACTS); 1 = not now (sets AB_WHY)
ab_prepare() { # base maintainer pkgname
  local c c2 ct f why ff sc miss relaxed=0 rc2
  AB_WHY=""; AB_REFUSE=0; AB_READY=""; AB_PIN=""
  [ "${AAU_AB_MODE:-normal}" != relaxed ] || relaxed=1
  [ "$relaxed" = 1 ] || [ -f "$AB_STATE/$1" ] || { AB_WHY="no baseline: update $3 once by hand with aau, or use aau --accept-aur $3"; return 1; }
  ff=$(cat -- "$AB_STATE/.fail-$1" 2>/dev/null); [[ $ff =~ ^[0-9]{1,12}$ ]] || ff=0
  [ $(( $(date +%s) - ff )) -ge 21600 ] || { AB_WHY=$(ab_fail_why "$3"); return 1; }
  # an earlier look at this package (update check, baseline refresh) may have run the PKGBUILD: start with an empty home
  ab_home_reset || { AB_WHY="could not reset the AUR build directory"; return 1; }
  c=$(ab_sync "$1") && [[ $c =~ ^[0-9a-f]{40,64}$ ]] || { AB_WHY="could not fetch the repository"; return 1; }
  ct=$(ab_run git -C "$AB_DIR/src/$1" log -1 --format=%ct </dev/null 2>/dev/null)
  [[ $ct =~ ^[0-9]+$ ]] || { AB_WHY="no commit date"; return 1; }
  ct=$(ab_seen "$1" "$c" "$ct")
  if [ $(( $(date +%s) - ct )) -lt $(( 10#${AAU_AB_DAYS:-3} * 86400 )) ]; then
    AB_READY=$(( ct + 10#${AAU_AB_DAYS:-3} * 86400 )); AB_WHY="cooling down"; return 1
  fi
  if [ "$AB_ISVCS" = 1 ] && [ -n "$AB_UPHEAD" ]; then ab_vcs_age "$1" "$3" || return 1; fi
  if [ "$relaxed" = 1 ]; then
    f=""   # relaxed: no baseline comparison (aur-scan, cooldown and the technical checks below still apply)
  else
    f=$(ab_facts "$1") || { AB_WHY="could not read the PKGBUILD"; return 1; }
    why=$(ab_gate "$1" "$2" "$f") || { ab_recipe_diff_save "$3" "$1" "$c" "$2"; AB_WHY=$why; AB_REFUSE=1; return 1; }
    if [ "${AAU_AB_MODE:-normal}" = strict ]; then
      why=$(ab_gate_recipe "$(ab_rec_get "$1")" "$f"); rc2=$?
      case "$rc2" in
        0) ;;
        2) AB_WHY="strict: the baseline has no recipe record yet (update $3 with aau or use aau --accept-aur $3)"; return 1 ;;
        *) ab_recipe_diff_save "$3" "$1" "$c" "$2"; AB_WHY="$why (after reviewing, update with aau or use aau --accept-aur $3; aau-logs: AUR tab, a)"; AB_REFUSE=1; return 1 ;;
      esac
    fi
  fi
  # Missing repository dependencies and no permission to install them: not now, and no point in running the
  # (slow) aur-scan every round for a package that cannot be built anyway. This only LOOKS; with
  # "Install what a build needs" = yes the install happens later (ab_deps), after the scan has passed.
  if [ "${AAU_AB_DEPS:-0}" != 1 ]; then
    miss=$(ab_missing_deps "$1") || { AB_WHY="could not read the dependencies of the PKGBUILD"; return 1; }
    if [ -n "$miss" ]; then
      AB_WHY="missing dependencies: $(printf '%s\n' "$miss" | sed -E 's/[<>=].*//' | sort -u | paste -sd' ' -) (set \"Install what a build needs\" = yes, or install them yourself)"
      return 1
    fi
  fi
  # ab_facts and ab_missing_deps run the top level of the PKGBUILD, which can write to the build user's home
  # (~/.makepkg.conf, ~/.gitconfig) and change its own files: aur-scan and the build get an empty home and a new clone
  ab_home_reset || { AB_WHY="could not reset the AUR build directory"; return 1; }
  c2=$(ab_sync "$1") || c2=""
  [ "$c2" = "$c" ] || { AB_WHY="could not fetch the same commit again (checked again next round)"; return 1; }
  if [ "${AAU_AB_SCAN:-1}" = 1 ] && ab_scan_ignored "$3"; then
    cinfo "-> AUR auto-build: aur-scan skipped for $3 (switched off in 'Packages')"
  elif [ "${AAU_AB_SCAN:-1}" = 1 ] && ! ab_scan_missing "$3"; then
    # VAUR: scan the files that will be built; by name aur-scan would fetch the AUR recipe
    local -a scan=("$3")
    ! ab_vaur || scan=(--local "$AB_DIR/src/$1")
    ab_run timeout 180 aur-scan check --no-deps --no-confirm --fail-on high "${scan[@]}" \
      </dev/null >"$STATE_DIR/ab-scan-$1.log" 2>&1; sc=$?
    if [ "$sc" != 0 ]; then
      # a timeout or a network error is no finding about the package: not now, no security alarm (same rule as aurck)
      if [ "$sc" = 124 ]; then AB_WHY="aur-scan timed out (checked again next round)"; return 1; fi
      if grep -qF -- "unexpected argument '--local'" "$STATE_DIR/ab-scan-$1.log" 2>/dev/null; then
        AB_WHY="this aur-scan cannot scan local files (needed for VAUR): update aur-scanner"; return 1
      fi
      if grep -qiE 'network error|error sending request' "$STATE_DIR/ab-scan-$1.log" 2>/dev/null &&
         ! grep -qE '\[(CRITICAL|HIGH|MEDIUM|LOW)\]' "$STATE_DIR/ab-scan-$1.log"; then
        AB_WHY="aur-scan could not reach AUR (checked again next round)"; return 1
      fi
      AB_WHY="aur-scan did not pass (log: $STATE_DIR/ab-scan-$1.log)"; AB_REFUSE=1; return 1
    fi
    c2=$(ab_run timeout 60 git ls-remote "$(ab_url)/$1.git" HEAD </dev/null 2>/dev/null | awk '$2 == "HEAD" { print $1; exit }')
    [ -n "$c2" ] || { AB_WHY="could not re-check the repository after the scan"; return 1; }
    [ "$c2" = "$c" ] || { AB_WHY="the repository changed during the scan (checked again next round)"; return 1; }
  fi
  AB_COMMIT=$c; AB_FACTS=$f
  return 0
}

# a line every minute so the run is not taken for silent during a long build
ab_beat() { # base: shows the last line of the build log every minute (untrusted text: raw block \002..\003)
  local lg=$STATE_DIR/ab-$1.log m=0 last sp=""
  # the caller ends this loop with kill: take the sleep along, or it lingers for up to a minute
  trap '[ -z "$sp" ] || kill "$sp" 2>/dev/null; exit 0' TERM
  while :; do
    sleep 60 >/dev/null 2>&1 </dev/null &
    sp=$!
    wait "$sp" 2>/dev/null || break
    m=$((m + 1))
    cinfo "-> still building $1 (${m} min)"
    [ -z "${AB_RB_WARN:-}" ] || cinfo "-> do not restart yet: $AB_RB_WARN will not start until it is rebuilt"
    last=$(tail -n 1 -- "$lg" 2>/dev/null | LC_ALL=C sed -E 's/\r$//; s/.*\r//; s/\x1b\[[0-9;?]*[A-Za-z]//g' | cut -c1-160 | news_clean)
    [ -z "$last" ] || printf '\002     %s\n\003' "$last"
  done
}

# kill EVERYTHING the build user runs and wait until nothing is left (a child forked while the signal is on its
# way would survive a single pkill). 0 = nothing of it is alive any more.
ab_kill_all() {
  local i
  for i in $(seq 1 30); do
    pkill -KILL -u "$AB_USER" 2>/dev/null || break
    sleep 0.2
  done
  pgrep -u "$AB_USER" >/dev/null 2>&1 && return 1
  return 0
}

# The tray shows which package is being built: $STATE_DIR/building holds the pkgbase while ab_build runs
# (the tray only reads it while an update is running, so a marker left by a killed run is harmless).
ab_building_set() { # pkgbase
  [ -n "${STATE_DIR:-}" ] && [ -d "$STATE_DIR" ] || return 0
  { printf '%s\n' "$1" > "$STATE_DIR/building.tmp" && mv -f -- "$STATE_DIR/building.tmp" "$STATE_DIR/building"; } 2>/dev/null
  return 0
}
ab_building_clear() {
  [ -n "${STATE_DIR:-}" ] || return 0
  rm -f -- "$STATE_DIR/building" "$STATE_DIR/building.tmp" 2>/dev/null
  return 0
}

# no dash in the name: "a-b.slice" would be inside a.slice, and the weight must count against user.slice
AB_SLICE=aaubuild.slice
ab_prio_apply() {
  local -a w=()
  case "${AAU_AB_PRIO:-idle}" in
    normal) return 0 ;;
    low)    w=(CPUWeight=20 IOWeight=20) ;;
    *)      w=(CPUWeight=idle IOWeight=1) ;;
  esac
  # not a warning: in the service a warning stops the run, and the build still has nice
  systemctl set-property --runtime "$AB_SLICE" "${w[@]}" >/dev/null 2>&1 ||
    cinfo "-> AUR auto-build: could not lower the weight of $AB_SLICE, the build has nice / ionice only"
  return 0
}

ab_build() { # base -> 0 = built; AB_TIMED_OUT=1: stopped by the time limit
  local d=$AB_DIR/src/$1 o=$AB_DIR/out/$1 lg=$STATE_DIR/ab-$1.log hb rc=0 f2 t0 src
  local limit=$(( ${AAU_AB_TIMEOUT_H:-2} * 3600 ))
  AB_TIMED_OUT=0
  if [ "${AAU_AB_MODE:-normal}" = strict ]; then
    f2=$(ab_recipe_facts "$1") || f2=""
    if ! ab_recipe_same "$AB_FACTS" "$f2"; then
      ab_refuse "$1" "tracked recipe files changed before the build"
      AB_REFUSED=1
      return 1
    fi
  fi
  ab_run rm -rf -- "$o" </dev/null >/dev/null 2>&1
  ab_run mkdir -m 700 -p -- "$o" </dev/null >/dev/null 2>&1 || return 1
  cinfo "-> AUR auto-build: $1: downloading sources and preparing (full log: $lg)"
  ab_building_set "$1"
  ab_beat "$1" & hb=$!
  ab_prio_apply
  AB_LOW=1
  : >"$lg"
  local -a hold=()
  if [ -n "${AB_PIN:-}" ]; then
    cinfo "-> AUR auto-build: $1: building the checked upstream commit ${AB_PIN:0:12}"
    hold=(--holdver)
    ab_pin_source "$d" >>"$lg" 2>&1 || { rc=1; echo "aau: could not check out upstream commit $AB_PIN" >>"$lg"; }
  fi
  [ "$rc" != 0 ] || ab_run bash -c 'cd "$1" && shift && export BUILDDIR="$PWD" SRCDEST="$PWD" PKGDEST="$PWD" SRCPKGDEST="$PWD" LOGDEST="$PWD" && exec timeout 900 makepkg --nobuild -f --noconfirm --noprogressbar "$@"' _ "$d" "${hold[@]}" \
    </dev/null >>"$lg" 2>&1 || rc=1
  if [ "$rc" = 0 ] && [ "${AAU_AB_MODE:-normal}" != relaxed ]; then
    # the same facts again, now WITH network and after the download and prepare() phase: a PKGBUILD that shows
    # something else without network, or changes its own files while preparing, is refused
    f2=$(AB_FACTS_NET=1 ab_facts "$1") || f2="?"
    if [ "$(grep -av '^n:' <<<"$f2" | LC_ALL=C sort)" != "$(grep -av '^n:' <<<"$AB_FACTS" | LC_ALL=C sort)" ]; then
      ab_refuse "$1" "its build facts changed after the download phase (network, prepare()); details in $lg"
      AB_REFUSED=1
      { printf 'facts before:\n%s\nfacts after:\n%s\n' "$AB_FACTS" "$f2"; } >> "$lg"
      rc=1
    fi
  fi
  if [ "$rc" = 0 ]; then
    cinfo "-> AUR auto-build: $1: compiling and packaging (no network), progress every minute"
    t0=$SECONDS; src=0
    ab_run -n bash -c 'cd "$1" && export BUILDDIR="$1" SRCDEST="$1" PKGDEST="$2" SRCPKGDEST="$1" LOGDEST="$1" && exec timeout -k 60 "$3" makepkg --noprepare --noextract -f --noconfirm --noprogressbar' _ "$d" "$o" "$limit" \
      </dev/null >>"$lg" 2>&1 || src=$?
    if [ "$src" != 0 ]; then
      rc=1
      # 124: stopped by timeout; 137: it had to be killed
      if { [ "$src" = 124 ] || [ "$src" = 137 ]; } && [ $((SECONDS - t0)) -ge "$limit" ]; then AB_TIMED_OUT=1; fi
    fi
  fi
  kill "$hb" 2>/dev/null; { wait "$hb"; } 2>/dev/null
  AB_LOW=0
  ab_building_clear
  # nothing of the build may survive: root reads the results next
  ab_kill_all || { ab_refuse "$1" "processes of $AB_USER survived the kill, the build was discarded"; AB_REFUSED=1; rc=1; }
  return $rc
}

# one field of `pacman -Qi` / `-Qpi` (stdin): one token per line, versions cut off ("foo>=1" -> "foo")
ab_field() {
  awk -v f="$1" '{ i = index($0, ":"); if (i > 0) { k = substr($0, 1, i - 1); sub(/[ \t]+$/, "", k)
       if (k == f) { v = substr($0, i + 1); sub(/^[ \t]+/, "", v); if (v != "None") print v; exit } } }' |
    tr -s ' ' '\n' | sed -E 's/[<>=].*//' | grep . | sort -u
}

# Changed etc/ and boot/ files, old -> new. The old text is the installed file, shown only while it still is what
# the package shipped: your own edits (which may hold secrets) never reach the log.
ab_confdiff() { # package-file name old-records new-records
  local f=$1 nm=$2 p kind old have out=""
  while IFS=$'\t' read -r p _ kind _; do
    [ "$kind" = file ] || continue
    p=${p#./}
    [ -n "$p" ] && [[ $p != *\\* ]] || continue
    old=$(P="./$p" awk -F'\t' '$1 == ENVIRON["P"] && $3 == "file" { print $2; exit }' <<<"$3")
    if [ -z "$old" ]; then have=/dev/null
    elif [ -f "/$p" ] && [ ! -L "/$p" ] && [ "$(sha256sum < "/$p" | cut -d' ' -f1)" = "$old" ]; then have="/$p"
    else out+="/$p: changed, but your copy differs from the packaged one: no diff shown"$'\n'; continue; fi
    out+=$(ab_run bsdtar -xOf "$f" "$p" </dev/null 2>/dev/null | diff -u --label "/$p (installed package)" \
             --label "/$p (new package)" "$have" - 2>/dev/null)$'\n'
  done < <(LC_ALL=C comm -13 <(printf '%s\n' "$3") <(printf '%s\n' "$4"))
  out=$(printf '%s' "$out" | LC_ALL=C tr -d '\000-\010\013-\037\177' | strip_c1 | cut -c1-200 | head -n 200)
  [ -n "$out" ] || return 0
  printf '\002-> AUR auto-build: %s: changed config files (at most 200 lines):\n%s\n\003' "$nm" "$out"
  [ -z "${STATE_DIR:-}" ] || [ ! -d "$STATE_DIR" ] || printf '%s\n' "$out" > "$STATE_DIR/ab-$nm.confdiff"
}

AB_ROOT=""   # the tests set another root
# "soname path" of every library that the dynamic loader knows
ab_ldcache() { ldconfig -p 2>/dev/null | awk '$NF ~ /^\// { print $1, $NF }'; }

# the capability of an installed file, as the inspector prints the one of the package
AB_CAP_PY='import os, sys; print(os.getxattr(sys.argv[1], "security.capability", follow_symlinks=False).hex())'

# setuid / setgid: each bit must be on the installed file already, for the same owner (setuid) or group (setgid),
# and the new file must not have more permissions. A symlink on the system counts as "not there": following it would
# let a new set-id file take the bits of the link target. $1 = inspector output. 1 = refused (AB_WHY).
ab_setid_gate() {
  local p uid gid mode m have hu hg hm
  while IFS=$'\t' read -r _ p uid gid mode; do
    [ -n "$p" ] || continue
    m=$((8#$mode))
    if [ -e "$AB_ROOT/$p" ] && [ ! -L "$AB_ROOT/$p" ] && have=$(stat -c '%u %g %a' -- "$AB_ROOT/$p"); then
      read -r hu hg hm <<<"$have"
      hm=$((8#$hm))
      if (( (m & 8#777 & ~hm) == 0 )) &&
         (( (m & 8#4000) == 0 || ((hm & 8#4000) && uid == hu) )) &&
         (( (m & 8#2000) == 0 || ((hm & 8#2000) && gid == hg) )); then continue; fi
    fi
    AB_WHY="new setuid/setgid file $p (uid $uid, gid $gid, mode $mode)"; return 1
  done < <(grep $'^suid\t' <<<"$1")
  return 0
}

# Owners and libraries of the package (the "owner" and "lib" lines of AB_PACKAGE_PY) against this system.
# $1 = inspector output, $2 = files of the installed package. 1 = refused (AB_WHY).
ab_inode_gate() {
  local archive=$1 old=$2 p uid gid mode have soname target cache dirs c r
  # a new file that belongs to a normal user (the build user!) or that anyone can write to can be changed later
  while IFS=$'\t' read -r _ p uid gid mode; do
    [ -n "$p" ] || continue
    if [ -e "$AB_ROOT/$p" ] && [ ! -L "$AB_ROOT/$p" ] &&
       have=$(stat -c '%u %g %a' -- "$AB_ROOT/$p") && [[ $have == "$uid $gid "* ]] &&
       { (( (8#$mode & 2) == 0 )) || (( (8#${have##* } & 2) != 0 )); }; then continue; fi
    AB_WHY="new non-root or world-writable file: $p (uid $uid, gid $gid, mode $mode)"; return 1
  done < <(grep $'^owner\t' <<<"$archive")
  grep -q $'^lib\t' <<<"$archive" || return 0
  # ldconfig runs after pacman -U and points the link of a SONAME at the newest file that claims it: a package
  # must not claim the SONAME of another library
  cache=$(ab_ldcache)
  dirs=$'\n'$({ echo usr/lib; sed -n 's|^[^ ]* /\(.*\)/[^/]*$|\1|p' <<<"$cache"; } | grep -vx 'usr/lib32' | sort -u)$'\n'
  while IFS=$'\t' read -r _ p soname target; do
    [[ $dirs == *$'\n'"${p%/*}"$'\n'* || $p == usr/lib/glibc-hwcaps/* ]] || continue
    if [ "$target" != - ]; then
      [ "$(readlink -- "$AB_ROOT/$p" 2>/dev/null)" = "$target" ] ||
        { AB_WHY="new library link that points outside the package: $p -> $target"; return 1; }
      continue
    fi
    [[ $soname != */* ]] || { AB_WHY="unusual SONAME in $p"; return 1; }
    while IFS= read -r c; do
      [ -n "$c" ] && [ -e "$AB_ROOT$c" ] || continue
      [[ $p == usr/lib32/* || $c != /usr/lib32/* ]] || continue
      r=$(realpath -- "$AB_ROOT$c"); r=${r#"$AB_ROOT"}; r=${r#/}
      grep -qxF -- "$r" <<<"$old" || grep -qxF -- "${c#/}" <<<"$old" ||
        { AB_WHY="library $p takes over $soname (now /$r, not a file of this package)"; return 1; }
    done < <(printf '/usr/lib/%s\n' "$soname"; awk -v s="$soname" '$1 == s { print $2 }' <<<"$cache")
  done < <(grep $'^lib\t' <<<"$archive")
  return 0
}

# what the built package does that the installed one did not: the review the service cannot do by eye.
# 0 = ok, 1 = refused (AB_WHY). Runs on the package as built by aau-build; compares with what root has installed.
ab_pkg_gate() { # package-file name
  local f=$1 nm=$2 lst old old_paths p cur new fld a b t qo qn re='^[A-Za-z0-9@._+ -]+$' ni iv oi newf odirs co cn archive db
  local -a arr=()
  lst=$(ab_run bsdtar -tf "$f" </dev/null 2>/dev/null | grep -vE '^\.(PKGINFO|BUILDINFO|MTREE|INSTALL|CHANGELOG)$' | grep -v '/$')
  [ -n "$lst" ] || { AB_WHY="cannot list the package files"; return 1; }
  # makepkg never writes an absolute path, a "./" prefix or a ".." component. The checks below match on the path as
  # spelled, so a package that spells it differently is refused instead of being matched against the wrong string.
  if grep -qE '(^|/)\.\.?(/|$)|^/|//' <<<"$lst"; then AB_WHY="unusual path in the package (absolute, //, ./ or ..)"; return 1; fi
  old_paths=$(pacman -Ql -- "$nm" 2>/dev/null) || { AB_WHY="cannot list the installed package"; return 1; }
  old_paths=$(sed 's/^[^ ]* \///' <<<"$old_paths")
  old=$(grep -v '/$' <<<"$old_paths")
  # file capabilities (xattr security.capability) are what setuid is for, one level down: a new binary that carries one
  # gives its power to every local user. bsdtar -tv does not show xattrs, pacman applies them. A capability is
  # accepted only when the file on this system has exactly the same one. A package that cannot be inspected is refused.
  if ! archive=$(set -o pipefail
    ab_run -n bsdtar -cf - --format=pax "@$f" </dev/null 2>/dev/null |
      ab_run -n python3 -I -c "$AB_PACKAGE_PY" archive 2>/dev/null
  ); then
    AB_WHY="cannot inspect the configuration files or extended attributes of the package"; return 1
  fi
  t=$(sed -n $'s/^bad\t//p' <<<"$archive" | head -n 1)
  [ -z "$t" ] || { AB_WHY=$t; return 1; }
  ab_setid_gate "$archive" || return 1
  ab_inode_gate "$archive" "$old" || return 1
  while IFS=$'\t' read -r _ p new; do
    [ -n "$p" ] || continue
    if [ -f "$AB_ROOT/$p" ] && [ ! -L "$AB_ROOT/$p" ] && cur=$(python3 -I -c "$AB_CAP_PY" "$AB_ROOT/$p" 2>/dev/null) &&
       [ "$cur" = "$new" ]; then continue; fi
    AB_WHY="new file capability on $p"; return 1
  done < <(grep $'^capability\t' <<<"$archive")
  # new files in places that root executes or reads on its own
  t=$(comm -13 <(sort <<<"$old") <(sort <<<"$lst") | grep -E "$AB_SENS_RE" | head -3 | paste -sd' ' -)
  [ -z "$t" ] || { AB_WHY="new file(s) in sensitive locations: $t"; return 1; }
  # allowlist: a new file must be in a harmless place, in a directory of the package itself, or in a (3+ levels deep)
  # directory that the installed package already uses
  newf=$(LC_ALL=C comm -13 <(LC_ALL=C sort <<<"$old") <(LC_ALL=C sort <<<"$lst"))
  if [ -n "$newf" ]; then
    odirs=$(sed -E 's|/[^/]*$||' <<<"$old" | awk -F/ 'NF >= 3' | LC_ALL=C sort -u)
    t=$(AB_R="$AB_NEW_OK_RE" AB_N="$nm" AB_D="$odirs" awk '
      BEGIN { n = split(ENVIRON["AB_D"], d, "\n"); re = ENVIRON["AB_R"]; nm = ENVIRON["AB_N"] }
      { p = $0
        if (p ~ re) next
        if (index(p, "usr/share/" nm "/") == 1 || index(p, "usr/lib/" nm "/") == 1 || index(p, "opt/" nm "/") == 1) next
        for (i = 1; i <= n; i++) if (d[i] != "" && index(p, d[i] "/") == 1) next
        print p }' <<<"$newf" | head -3 | paste -sd' ' -)
    [ -z "$t" ] || { AB_WHY="new file(s) outside the allowed locations: $t"; return 1; }
    t=$(ab_bad_completion "$f" "$newf" "$lst")
    [ -z "$t" ] || { AB_WHY="new completion that takes over another command: $t"; return 1; }
  fi
  # changed pacman hooks, system units, udev / polkit / dbus / sysusers / tmpfiles ... files
  while IFS= read -r p; do
    [ -f "/$p" ] || continue
    cur=$(sha256sum < "/$p" | cut -d' ' -f1)
    new=$(ab_run bsdtar -xOf "$f" "$p" </dev/null 2>/dev/null | sha256sum | cut -d' ' -f1)
    [ "$cur" = "$new" ] || { AB_WHY="changed hook/unit/rule: $p"; return 1; }
  done < <(grep -E "$AB_HASH_RE" <<<"$lst")
  # Compare actual archive bytes and entry metadata with the installed package's manifest.
  cn=$(sed -n $'s/^config\t//p' <<<"$archive" | LC_ALL=C sort)
  if [ -n "$cn" ] || grep -qE '^(etc|boot)(/|$)' <<<"$old_paths"; then
    iv=$(pacman -Q -- "$nm" 2>/dev/null | awk '{print $2}')
    db=$(pacman-conf DBPath 2>/dev/null)
    if [ -z "$iv" ] || [ -z "$db" ] || ! co=$(
      ab_run -n python3 -I -c "$AB_PACKAGE_PY" installed 2>/dev/null < "${db%/}/local/$nm-$iv/mtree"
    ); then
      AB_WHY="cannot compare the config files (etc/, boot/) with the installed package"; return 1
    fi
    co=$(sed -n $'s/^config\t//p' <<<"$co" | LC_ALL=C sort)
    if [ -n "$(LC_ALL=C comm -23 \
      <(grep -E '^(etc|boot)(/|$)' <<<"$old_paths" | sed -e 's:/$::' -e 's:^:./:' | LC_ALL=C sort -u) \
      <(cut -f1 <<<"$co" | LC_ALL=C sort -u))" ]; then
      AB_WHY="cannot compare the config files (installed manifest is incomplete)"; return 1
    fi
    AB_CONF_OLD=$co; AB_CONF_NEW=$cn
    if [ "$co" != "$cn" ] && [ "${AB_CONF_OK:-0}" != 1 ]; then
      t=$(LC_ALL=C comm -3 <(printf '%s\n' "$co") <(printf '%s\n' "$cn") |
        sed $'s/^\t//' | cut -f1 | grep . | LC_ALL=C sort -u | head -3 | paste -sd' ' -)
      AB_WHY="changed config file(s): $t"
      ab_confdiff "$f" "$nm" "$co" "$cn"
      return 1
    fi
    [ "$co" != "$cn" ] || [ -z "${STATE_DIR:-}" ] || rm -f -- "$STATE_DIR/ab-$nm.confdiff"
  fi
  if grep -qxF 'inconsistent-mtree' <<<"$archive"; then
    AB_WHY="the package mtree does not match its config entries"
    return 1
  fi
  # .INSTALL runs as root in pacman -U: it must be identical to the one of the installed package
  if grep -qx '\.INSTALL' < <(ab_run bsdtar -tf "$f" </dev/null 2>/dev/null); then
    ni=$(ab_run bsdtar -xOf "$f" .INSTALL </dev/null 2>/dev/null | sha256sum | cut -d' ' -f1)
    iv=$(pacman -Q -- "$nm" 2>/dev/null | awk '{print $2}')
    oi=$(sha256sum 2>/dev/null < "$(pacman-conf DBPath 2>/dev/null)local/$nm-$iv/install" | cut -d' ' -f1)
    # AB_INSTALL_OK: the install scripts you accepted with the recipe pass as well
    [ -n "$oi" ] && [ "$ni" = "$oi" ] || [[ -n $ni && " ${AB_INSTALL_OK:-} " == *" $ni "* ]] ||
      { AB_WHY="new or changed .INSTALL scriptlet"; return 1; }
  fi
  # package relations
  qo=$(LC_ALL=C pacman -Qi -- "$nm" 2>/dev/null)
  qn=$(ab_run pacman -Qpi -- "$f" </dev/null 2>/dev/null)
  for fld in "Provides" "Conflicts With" "Replaces"; do
    a=$(ab_field "$fld" <<<"$qo"); b=$(ab_field "$fld" <<<"$qn")
    t=$(comm -13 <(printf '%s\n' "$a") <(printf '%s\n' "$b") | grep . | head -3 | paste -sd' ' -)
    [ -z "$t" ] || { AB_WHY="new entries in '$fld': $t"; return 1; }
  done
  a=$(ab_field "Depends On" <<<"$qo"); b=$(ab_field "Depends On" <<<"$qn")
  t=$(comm -13 <(printf '%s\n' "$a") <(printf '%s\n' "$b") | grep . | paste -sd' ' -)
  if [ -n "$t" ]; then
    [[ $t =~ $re ]] || { AB_WHY="unusual dependency names"; return 1; }
    read -ra arr <<<"$t"
    t=$(pacman -T -- "${arr[@]}" 2>/dev/null | paste -sd' ' -)
    [ -z "$t" ] || { AB_WHY="new dependencies that are not installed: $t"; return 1; }
  fi
  return 0
}

# ---- a build refused ONLY for changed config files is kept, so that you can look at the change and install exactly
# that file (aau --accept-build). Nothing is built again. $AB_HELD/<pkg>/: the package, meta, facts (root-owned).
AB_HELD=/var/lib/aau/held-pkgs
AB_HELD_DAYS=7
AB_INSTALL_OK=""      # hashes of reviewed install scripts, set while a package is collected or a kept one checked
AB_CONF_OK=0          # 1: ab_pkg_gate lets changed config files pass (every other check stays)
AB_CONF_OLD=""; AB_CONF_NEW=""

ab_held_meta() { sed -n "s/^$2=//p" "$AB_HELD/$1/meta" 2>/dev/null | head -n 1; }

# 0 = the kept build of $1 still fits the system (also readable by the normal user)
ab_held_ok() {
  local file t inst base
  [[ $1 =~ $AB_NAME_RE ]] || return 1
  file=$(ab_held_meta "$1" file); t=$(ab_held_meta "$1" time)
  [[ $file =~ $AB_FILE_RE && $t =~ ^[0-9]{1,12}$ ]] && [ -f "$AB_HELD/$1/$file" ] || return 1
  [ $(($(date +%s) - 10#$t)) -lt $((AB_HELD_DAYS * 86400)) ] || return 1
  base=$(ab_held_meta "$1" base)
  [ "$base" = "$(ab_base_of "$1")" ] && ab_listed "$1" &&
    ab_mode_allows_build "$1" "$(ab_held_meta "$1" build-mode)" || return 1
  grep -qxF -- "$1" < <(pacman -Qmq 2>/dev/null) || return 1
  inst=$(pacman -Q -- "$1" 2>/dev/null | awk '{print $2}')
  [ -n "$inst" ] && [ "$inst" = "$(ab_held_meta "$1" installed)" ]
}

# names with a usable kept build
ab_held_list() {
  local d out=""
  for d in "$AB_HELD"/*/; do
    d=${d%/}; d=${d##*/}
    ! ab_held_ok "$d" || out+="${out:+ }$d"
  done
  printf '%s' "$out"
}

ab_held_drop() { [[ $1 =~ $AB_NAME_RE ]] && rm -rf -- "${AB_HELD:?}/$1"; return 0; }

ab_hold() { # package-file name base original-sha    (called right after the refusal; AB_WHY = its reason)
  local f=$1 nm=$2 why=$AB_WHY d=$AB_HELD/$2 bn=${1##*/} sha=$4 rc=0
  [[ $why == "changed config file(s): "* ]] || return 0
  [[ $sha =~ ^[0-9a-f]{64}$ ]] || return 0
  # is it the ONLY objection? (AB_INSTALL_OK is the caller's: --accept-build gets it from meta)
  AB_CONF_OK=1; ab_pkg_gate "$f" "$nm" >/dev/null || rc=1; AB_CONF_OK=0
  AB_WHY=$why
  [ "$rc" = 0 ] || return 0
  ab_held_drop "$nm"
  if ! install -d -m 755 -- "$AB_HELD" "$d" || ! install -m 644 -- "$f" "$d/$bn" ||
     [ "$(sha256sum < "$d/$bn" | cut -d' ' -f1)" != "$sha" ]; then
    ab_held_drop "$nm"
    return 0
  fi
  printf '%s' "${AB_FACTS:-}" > "$d/facts"
  printf '%s\n' "file=$bn" "sha=$sha" "time=$(date +%s)" \
    "installed=$(pacman -Q -- "$nm" 2>/dev/null | awk '{print $2}')" "base=$3" "commit=${AB_COMMIT:-}" \
    "build-mode=${AAU_AB_MODE:-normal}" "maint=${maint:-?}" "up=${AB_UPURL:-}${AB_UPURL:+ }${AB_UPHEAD:-}" "install-ok=${AB_INSTALL_OK:-}" > "$d/meta"
  chmod 644 -- "$d/meta" "$d/facts"
  cinfo "-> AUR auto-build: $nm: the built package is kept: look at the change and install it with: aau --accept-build $nm"
}

# Generate the review from the exact file bytes checked by ab_pkg_gate.
ab_conf_review_text() { # package-file temp-dir
  local f=$1 tmp=$2 p digest kind old have added removed rc
  removed=$(LC_ALL=C comm -23 <(printf '%s\n' "$AB_CONF_OLD") <(printf '%s\n' "$AB_CONF_NEW")) || return 1
  added=$(LC_ALL=C comm -13 <(printf '%s\n' "$AB_CONF_OLD") <(printf '%s\n' "$AB_CONF_NEW")) || return 1
  echo "Changed config entries (- installed package, + new package: path, sha256, type, mode, uid, gid, link target):"
  [ -z "$removed" ] || sed 's/^/- /' <<<"$removed"
  [ -z "$added" ] || sed 's/^/+ /' <<<"$added"
  while IFS=$'\t' read -r p digest kind _; do
    [ "$kind" = file ] || continue
    p=${p#./}
    old=$(P="./$p" awk -F'\t' '$1 == ENVIRON["P"] && $3 == "file" { print $2; exit }' <<<"$AB_CONF_OLD")
    [ "$old" != "$digest" ] || continue
    ab_run -n bsdtar -xOf "$f" "$p" </dev/null > "$tmp/new" || return 1
    [ "$(sha256sum < "$tmp/new" | cut -d' ' -f1)" = "$digest" ] || return 1
    have=/dev/null
    printf '\n'
    if [ -n "$old" ]; then
      # Copy once and only display the bytes if they match the installed package's digest.
      if [ -f "/$p" ] && [ ! -L "/$p" ] && cat -- "/$p" > "$tmp/old" &&
         [ "$(sha256sum < "$tmp/old" | cut -d' ' -f1)" = "$old" ]; then
        have=$tmp/old
      else
        echo "/$p: your copy differs from the packaged one; the whole NEW file follows"
      fi
    fi
    rc=0
    LC_ALL=C diff -u --label "/$p ($([ "$have" = /dev/null ] && echo empty || echo installed))" \
      --label "/$p (new package)" "$have" "$tmp/new" || rc=$?
    [ "$rc" -le 1 ] || return 1
  done <<<"$added"
}

ab_conf_show() ( # package-file
  local tmp
  set -o pipefail
  tmp=$(mktemp -d) || return 1
  trap 'rm -rf -- "$tmp"' EXIT
  ab_conf_review_text "$1" "$tmp" 2>/dev/null | ab_text > "$tmp/review" || return 1
  [ "$(wc -l < "$tmp/review")" -le 3000 ] && ! grep -q '^Binary files ' "$tmp/review" || return 1
  cat -- "$tmp/review"
)

# aau --accept-build [pkg ...]; 0 = installed, 10 = you declined, 1 = error
ab_accept_build() {
  local n file held copy sha a rc=0 declined=0 base up
  local -a names=("$@") files=() ok=()
  [ -d "$AB_DIR" ] && getent passwd "$AB_USER" >/dev/null ||
    { cerr "AUR build user or directories missing (run: aau --install)"; return 1; }
  [ "${#names[@]}" -gt 0 ] || read -ra names <<<"$(ab_held_list)"
  [ "${#names[@]}" -gt 0 ] || { cinfo "No kept AUR build is waiting"; return 0; }
  for n in "${names[@]}"; do
    if ! ab_held_ok "$n"; then
      cerr "$(ab_clean "$n"): no kept build that fits (none, older than $AB_HELD_DAYS days, or the installed version changed)"
      ab_held_drop "$n"; rc=1; continue
    fi
    file=$(ab_held_meta "$n" file); held=$AB_HELD/$n/$file; sha=$(ab_held_meta "$n" sha)
    ab_home_reset || { cerr "could not reset the AUR build directory"; return 1; }
    # the sandbox cannot read /var/lib/aau: the checks run on a copy
    copy=$AB_DIR/out/$file
    install -m 644 -- "$held" "$copy" && [ "$(sha256sum < "$copy" | cut -d' ' -f1)" = "$sha" ] ||
      { cerr "$n: the kept package is damaged"; ab_held_drop "$n"; rc=1; continue; }
    AB_CONF_OLD=""; AB_CONF_NEW=""; AB_CONF_OK=1
    local AB_INSTALL_OK
    AB_INSTALL_OK=$(ab_held_meta "$n" install-ok)
    if ! ab_pkg_gate "$copy" "$n" >/dev/null; then
      AB_CONF_OK=0; cerr "$n: not installed: $(ab_clean "$AB_WHY")"; rc=1; continue
    fi
    AB_CONF_OK=0
    ab_head "$n: $(ab_held_meta "$n" installed) -> new build (kept by the service)"
    if ! ab_conf_show "$copy"; then
      cerr "$n: the change cannot be shown completely (unreadable, binary or too long): not offered for installation"; rc=1; continue
    fi
    a=""
    IFS= read -r -p ":: Install $n with these changes? [y/N] " a || a=""
    case "$a" in [yYtT]*) ;; *) cinfo "-> $n: not installed"; declined=1; continue ;; esac
    [ "$(sha256sum < "$held" | cut -d' ' -f1)" = "$sha" ] && ab_held_ok "$n" ||
      { cerr "$n: changed while you were looking: not installed"; rc=1; continue; }
    files+=("$held"); ok+=("$n")
  done
  ab_home_reset || { cerr "could not reset the AUR build directory"; rc=1; }
  if [ "${#files[@]}" -gt 0 ]; then
    update_preflight || return 1
    ( umask 022; pm_run pacman -U -- "${files[@]}" ) || { cerr "pacman -U stopped, nothing was recorded"; return 1; }
    ab_cache_keep "${files[@]}"
    for n in "${ok[@]}"; do
      base=$(ab_held_meta "$n" base); up=$(ab_held_meta "$n" up)
      if [[ $base =~ $AB_NAME_RE ]]; then
        [ ! -s "$AB_HELD/$n/facts" ] ||
          ab_rec_put "$base" "$(ab_held_meta "$n" commit)" "$(ab_held_meta "$n" maint)" < "$AB_HELD/$n/facts"
        rm -f -- "$AB_STATE/.fail-$base"
        [ -z "$up" ] || vcs_log_add "$base $up"
        ab_status_mark "$base" "installed after your review"
      fi
      rm -f -- "${STATE_DIR:?}/ab-$n.confdiff"
      ab_held_drop "$n"
      ab_lr_done "$n"
      cinfo "-> $n installed"
    done
  fi
  [ "$rc" = 0 ] || return 1
  [ "$declined" = 0 ] || return 10
  return 0
}

# manual run: the root part asks about the kept builds (names = what ab_held_list gave before paru)
held_offer() { # name ...
  local n rc before="" after done_=() total
  [ "$#" -gt 0 ] || return 0
  cinfo "AUR build(s) kept for your decision: $*"
  for n in "$@"; do before+="$n $(pacman -Q -- "$n" 2>/dev/null)"$'\n'; done
  as_root "$ROOT_BIN" --accept-build "$@"; rc=$?
  for n in "$@"; do
    grep -qxF -- "$n $(pacman -Q -- "$n" 2>/dev/null)" <<<"$before" || done_+=("$n")
  done
  if [ "${#done_[@]}" -gt 0 ]; then
    total=$(st_get aur_updated); [[ $total =~ ^[0-9]+$ ]] || total=0
    st aur_updated $((total + ${#done_[@]}))
    # the last aur_names record counts: keep the names paru has already updated
    st aur_names "$(names_of "$({ st_get aur_names | tr ' ' '\n'; printf '%s\n' "${done_[@]}"; })")"
  fi
  case "$rc" in 0|10) return 0 ;; *) return 1 ;; esac
}

# verified packages of the build -> $AB_PKGS (only names that are installed, only the expected version)
ab_collect() { # base version allowed-output-names (one per line)
  local o=$AB_DIR/out/$1 f bn info nm ver h1 h2 h3 inst
  AB_REFUSED=0; AB_REPORTED=0
  [ -d "$o" ] && [ ! -L "$o" ] || return 0
  for f in "$o"/*.pkg.tar.*; do
    [ -f "$f" ] && [ ! -L "$f" ] || continue
    bn=${f##*/}
    case "$bn" in *.sig) continue ;; esac
    [[ $bn =~ $AB_FILE_RE ]] || continue
    h1=$(sha256sum < "$f" | cut -d' ' -f1)
    info=$(ab_run pacman -Qp -- "$f" </dev/null 2>/dev/null) || continue
    read -r nm ver <<<"$info"
    [[ $nm =~ $AB_NAME_RE ]] && pacman -Qq -- "$nm" >/dev/null 2>&1 || continue
    # only a foreign (AUR) package that is on an allowlist may be replaced: a split package must not carry a repo package along
    if ! grep -qxF -- "$nm" < <(pacman -Qmq 2>/dev/null); then
      ab_refuse "$nm" "the build produced a package that is not a foreign (AUR) one"; AB_REFUSED=1; continue
    fi
    if ! ab_listed "$nm"; then
      cinfo "-> AUR auto-build: $nm (built together with $1) is not on the list of packages to build, skipped"; continue
    fi
    if [ "$(ab_base_of "$nm")" != "$1" ] || ! grep -qxF -- "$nm" <<<"$3"; then
      ab_refuse "$nm" "the package is not a declared output of $1"; AB_REFUSED=1; continue
    fi
    if ! ab_mode_allows_build "$nm" "${AAU_AB_MODE:-normal}"; then
      ab_refuse "$nm" "the build did not use this package's required mode"; AB_REFUSED=1; continue
    fi
    if [ "$AB_ISVCS" = 1 ]; then
      ab_vcs_verok "$nm" "$ver" || { ab_skip "$nm" "$AB_WHY"; continue; }
    else
      # the clone is fetched after the RPC answer, so it may be newer than $2: that commit went through every gate
      # (cooldown, facts, aur-scan), so a version >= $2 that is newer than the installed one is fine
      inst=$(pacman -Q -- "$nm" 2>/dev/null | awk '{print $2}')
      # (a rebuild against changed libraries, AB_REBUILD=1, may produce the installed version again)
      if [ "$(vercmp "$ver" "$2")" -lt 0 ] || [ -z "$inst" ] \
         || { [ "${AB_REBUILD:-0}" = 1 ] && [ "$(vercmp "$ver" "$inst")" -lt 0 ]; } \
         || { [ "${AB_REBUILD:-0}" != 1 ] && [ "$(vercmp "$ver" "$inst")" -le 0 ]; }; then
        ab_skip "$nm" "the build produced version $ver (expected at least $2, installed ${inst:-none})"; continue
      fi
    fi
    [ "${AAU_AB_MODE:-normal}" = relaxed ] || ab_pkg_gate "$f" "$nm" || {
      # AB_WHY holds file names and fields of the untrusted package: cleaned, and shown in a raw block (\002..\003)
      # so that the expect part applies no rule to it and it cannot inject lines into the status file
      ab_refuse "$nm" "$AB_WHY"; AB_REFUSED=1; ab_hold "$f" "$nm" "$1" "$h1"; continue
    }
    install -m 644 -o root -g root -- "$f" "$AB_PKGS/$bn" || continue
    # the file that was checked, the file at the end of the check and the root-owned copy must be the same bytes
    h2=$(sha256sum < "$AB_PKGS/$bn" | cut -d' ' -f1); h3=$(sha256sum < "$f" | cut -d' ' -f1)
    if [ -z "$h1" ] || [ "$h1" != "$h2" ] || [ "$h1" != "$h3" ]; then
      rm -f -- "$AB_PKGS/$bn"
      ab_refuse "$nm" "the package file changed while it was checked"; AB_REFUSED=1; continue
    fi
    AB_FILES+=("$AB_PKGS/$bn"); AB_NAMES+=("$nm")
  done
}

# the tail of the build log goes into the run log inside a raw block (\002..\003): shown and logged, but the
# expect part applies no rule to it and does not scan it for warnings (the text comes from an untrusted PKGBUILD)
ab_showlog() { # base rc
  local lg=$STATE_DIR/ab-$1.log n=30
  [ "$2" = 0 ] || n=80
  [ -f "$lg" ] || return 0
  cinfo "-> build log of $1 (last $n lines; full: $lg)"
  printf '\002'
  tail -n "$n" -- "$lg" | LC_ALL=C sed -E 's/\r$//; s/.*\r//; s/\x1b\[[0-9;?]*[A-Za-z]//g' | cut -c1-300 | news_clean
  printf '\n\003'
}

# repository packages the build needs (depends, makedepends, checkdepends of the PKGBUILD, for this CPU) that are
# not satisfied: one entry per line. Return 1 = the PKGBUILD could not be read.
ab_missing_deps() { # base
  local info l dep sfx
  local -a arr=()
  local re='^[[:space:]]*(make|check)?depends(_[A-Za-z0-9_]+)?[[:space:]]*=[[:space:]]*([^[:space:]]+)[[:space:]]*$'
  local dre='^[A-Za-z0-9@_+][A-Za-z0-9@._+-]*(([<>]=?|=)[A-Za-z0-9._+:~-]+)?$'
  info=$(ab_srcinfo "$1") || return 1
  [ -n "$info" ] || return 1
  while IFS= read -r l; do
    [[ $l =~ $re ]] || continue
    sfx=${BASH_REMATCH[2]}; dep=${BASH_REMATCH[3]}
    [ -z "$sfx" ] || [ "$sfx" = "_$(uname -m)" ] || continue
    [[ $dep =~ $dre ]] || continue
    arr+=("$dep")
  done <<<"$info"
  [ "${#arr[@]}" -gt 0 ] || return 0
  pacman -T -- "${arr[@]}" 2>/dev/null
  return 0
}

# are the dependencies of the build there? 0 = ready to build, 1 = not now (AB_WHY set).
# The missing ones are installed only with "Install what a build needs" = yes (AAU_AB_DEPS=1).
ab_deps() { # base
  local miss pending
  local -a arr=() inst=()
  miss=$(ab_missing_deps "$1") || { AB_WHY="could not read the dependencies of the PKGBUILD"; return 1; }
  [ -n "$miss" ] || return 0
  mapfile -t arr <<<"$miss"
  mapfile -t inst < <(printf '%s\n' "${arr[@]%%[<>=]*}" | sort -u)
  if [ "${AAU_AB_DEPS:-0}" != 1 ]; then
    AB_WHY="missing dependencies: ${inst[*]} (set \"Install what a build needs\" = yes, or install them yourself)"
    return 1
  fi
  # Never install from a stale sync database next to a system that is not fully upgraded (that is a partial upgrade).
  # The database must have been refreshed by this run's pacman -Syu; otherwise it is refreshed now, but only when no
  # update is pending (checkupdates works on its own fresh copy). In both cases nothing may be left to upgrade.
  if [ "${AB_DB_FRESH:-0}" != 1 ]; then
    local cu=0
    as_user checkupdates >/dev/null 2>&1 || cu=$?
    if [ "$cu" != 2 ]; then
      AB_WHY="updates are pending (or could not be checked): the dependencies are installed after the next update"
      return 1
    fi
    if ! pm_run pacman -Sy; then AB_WHY="could not refresh the package database"; return 1; fi
  fi
  pending=$(pacman -Qu 2>/dev/null) || :
  if [ -n "$pending" ] && grep -qv '\[ignored\]' <<<"$pending"; then
    AB_WHY="the system is not fully upgraded (held back or new updates): the dependencies are installed when it is"
    return 1
  fi
  # all of them must exist in the repositories first (output to /dev/null: a "target not found" here
  # must not look like an error of the run)
  if ! timeout 60 pacman -Sp --needed --noconfirm -- "${inst[@]}" </dev/null >/dev/null 2>&1; then
    AB_WHY="dependencies not in the repositories: ${inst[*]} (the service never installs AUR dependencies)"
    date +%s > "$AB_STATE/.fail-$1"
    return 1
  fi
  cinfo "-> AUR auto-build: installing dependencies of $1: ${inst[*]}"
  if ! pm_run pacman -S --needed --asdeps -- "${inst[@]}"; then
    AB_WHY="installing the dependencies failed"
    date +%s > "$AB_STATE/.fail-$1"
    return 1
  fi
  return 0
}

# ---- when to build: a package is started only while the machine is quiet (menu: "when to build").
# Waiting is not a failure: no .fail-* record, no notification; the agent looks again after ab.retry minutes.
# 0 = less memory is available than needed (AB_WHY says how much). AAU_AB_MIN_MEM_MB (MB, set in a unit drop-in)
# wins over the menu value (AAU_AB_MEM_GB); 0 = no check.
ab_mem_low() {
  local need=${AAU_AB_MIN_MEM_MB:-} gb=${AAU_AB_MEM_GB:-3} mem
  if ! [[ $need =~ ^[0-9]+$ ]]; then
    valid_gb "$gb" || gb=3
    need=$((gb * 1024))
  fi
  [ "$need" -gt 0 ] || return 1
  mem=$(awk '/^MemAvailable:/ { print int($2 / 1024) }' "${AAU_PROC_MEMINFO:-/proc/meminfo}" 2>/dev/null)
  [[ ${mem:-} =~ ^[0-9]+$ ]] || return 1
  [ "$mem" -lt "$need" ] || return 1
  AB_WHY="only $mem MB of memory available, $need MB needed"
  return 0
}

# "<cpu|cpuN> <busy> <total>" per CPU line of /proc/stat (busy = everything but idle and iowait)
ab_cpu_sample() {
  local n u ni s i io irq sirq st _
  while read -r n u ni s i io irq sirq st _; do
    case "$n" in cpu|cpu[0-9]*) ;; *) continue ;; esac
    printf '%s %s %s\n' "$n" $((u + ni + s + irq + sirq + st)) $((u + ni + s + i + io + irq + sirq + st))
  done < "${AAU_PROC_STAT:-/proc/stat}"
}

# 0 = the CPU was busy during the measuring time (AB_WHY says which limit): the busiest single core at or above
# AAU_AB_CPU_CORE %, or the whole CPU at or above AAU_AB_CPU_TOTAL %. A limit of 0 is not checked.
ab_cpu_busy() {
  local win=${AAU_AB_CPU_WIN:-5} lcore=${AAU_AB_CPU_CORE:-80} ltotal=${AAU_AB_CPU_TOTAL:-40}
  local before after n b1 t1 b2 t2 b0 t0 dt pct worst=0 worstn="" total=0
  local -A B0=() T0=()
  valid_win "$win" || win=5
  valid_pct "$lcore" || lcore=80
  valid_pct "$ltotal" || ltotal=40
  [ "$lcore" -gt 0 ] || [ "$ltotal" -gt 0 ] || return 1
  before=$(ab_cpu_sample)
  sleep "$win"
  after=$(ab_cpu_sample)
  while read -r n b1 t1; do
    [ -n "$n" ] || continue
    B0[$n]=$b1; T0[$n]=$t1
  done <<<"$before"
  while read -r n b2 t2; do
    [ -n "${T0[$n]-}" ] || continue
    b0=${B0[$n]}; t0=${T0[$n]}
    dt=$((t2 - t0))
    [ "$dt" -gt 0 ] || continue
    pct=$(( (b2 - b0) * 100 / dt ))
    if [ "$n" = cpu ]; then total=$pct
    elif [ "$pct" -gt "$worst" ]; then worst=$pct; worstn=${n#cpu}; fi
  done <<<"$after"
  if [ "$lcore" -gt 0 ] && [ "$worst" -ge "$lcore" ]; then
    AB_WHY="CPU core $worstn is ${worst}% busy (limit ${lcore}%)"; return 0
  fi
  if [ "$ltotal" -gt 0 ] && [ "$total" -ge "$ltotal" ]; then
    AB_WHY="the CPU is ${total}% busy (limit ${ltotal}%)"; return 0
  fi
  return 1
}

# 0 = wait (not now, AB_WHY says why), 1 = go. Memory first (instant), then the CPU (measures for a few seconds).
ab_gate_wait() {
  if power_wait "${AAU_AB_MINBAT:-40}" "${AAU_AB_AC:-0}"; then AB_WHY=$POWER_WHY; return 0; fi
  ab_mem_low && return 0
  if [ "${AAU_AB_CPUWAIT:-0}" = 1 ] && ab_cpu_busy; then return 0; fi
  return 1
}

# names (one per line) of the foreign (AUR) packages that are linked against libraries which changed or disappeared
# (checkrebuild from rebuild-detector; nothing when it is not installed)
ab_rebuild_names() {
  command -v checkrebuild >/dev/null 2>&1 || return 0
  probe_root checkrebuild 2>/dev/null | awk 'NF { print $NF }' | tr -cd 'A-Za-z0-9@._+\n-'
  return 0
}

# the auto-build with the "Restart when done" notification (started by step_autobuild_run) stopped on every way out
step_autobuild() {
  local rc
  AB_ST=(); AB_UNTIL=(); AB_CAND=()
  [ "${AAU_PART:-all}" != root ] || [ ! -d "$AB_STATE" ] || ab_hint_sync
  step_autobuild_run; rc=$?
  rb_after_stop
  ab_forget
  ab_snapshot
  return "$rc"
}

step_autobuild_run() {
  [ "${AAU_PART:-all}" = root ] && [ "${AAU_AB:-0}" = 1 ] && [ "${AAU_AUR_ON:-1}" = 1 ] || return 0
  local bok t n base aver maint inst rows info outputs rc=0 b before newer vs lbl pf aurck_done=0 AURCK_BAD=""
  local -a cand=() okb=() lcand=()
  local -A seen=() NB_COMMIT=() NB_MAINT=() NB_FACTS=() NB_UP=() ISVCS=() NEEDRB=()
  local AAU_AB_MODE=normal
  AB_NOTE=""; AB_FILES=(); AB_NAMES=()

  [ -n "${AAU_AB_PKGS:-}" ] || { cinfo "-> AUR auto-build is on but no package is checked to be built"; return 0; }
  for t in git curl jq makepkg fakeroot systemd-run runuser timeout vercmp pkill pgrep nice ionice chrt; do
    command -v "$t" >/dev/null 2>&1 || { cinfo "-> AUR auto-build skipped: '$t' is missing"; st aur_note "AUR auto-build skipped: '$t' is missing"; return 0; }
  done
  if ! getent passwd "$AB_USER" >/dev/null 2>&1 || [ ! -d "$AB_DIR" ] || [ ! -d "$AB_STATE" ] || [ ! -d "$AB_PKGS" ]; then
    cinfo "-> AUR auto-build skipped: build user or directories missing (run: aau --install)"
    st aur_note "AUR auto-build skipped: run aau --install"
    return 0
  fi

  while read -r n _; do
    [[ $n =~ $AB_NAME_RE ]] || continue
    ab_listed "$n" || continue
    if ab_lr_has "$n"; then
      if ab_lr_want "$n"; then lcand+=("$n")
      else cinfo "-> AUR auto-build: $n is a local package: it is built in strict mode only"; ab_note "$n: a local package is built in strict mode only"; AB_CAND+=("$n"); fi
      continue
    fi
    case "$n" in
      *-git) ISVCS[$n]=1 ;;
      *-svn|*-hg|*-bzr|*-darcs|*-nightly)
             cinfo "-> AUR auto-build: $n is not a -git package: only -git VCS packages are built by the service"
             ab_note "$n: only -git VCS packages are auto-built, update it with aau"
             continue ;;
    esac
    cand+=("$n")
  done < <(pacman -Qm 2>/dev/null)
  [ $(( ${#cand[@]} + ${#lcand[@]} )) -gt 0 ] || { [ -z "$AB_NOTE" ] || st aur_note "AUR auto-build: ${AB_NOTE:0:300}"; return 0; }
  [ "${#cand[@]}" -le 100 ] || cand=("${cand[@]:0:100}")
  AB_CAND+=("${cand[@]}" "${lcand[@]}")
  local free
  free=$(df -Pm -- "$AB_DIR" 2>/dev/null | awk 'NR==2 {print $4}')
  if [[ ${free:-} =~ ^[0-9]+$ ]] && [ "$free" -lt "${AAU_AB_MIN_FREE_MB:-4096}" ]; then
    cinfo "-> AUR auto-build skipped: only $free MB free on the build disk (AAU_AB_MIN_FREE_MB=${AAU_AB_MIN_FREE_MB:-4096})"
    st aur_note "AUR auto-build skipped: only $free MB free on the build disk"
    return 0
  fi
  # memory and CPU are checked before each package (ab_gate_wait), not once here

  ab_cleanup || { cerr "could not reset the AUR build directory"; return 1; }
  rows=""
  if [ "${#cand[@]}" -gt 0 ]; then
    if ! rows=$(ab_rpc_info "${cand[@]}" 2>/dev/null); then
      cinfo "-> AUR auto-build: no usable answer from the $(ab_src) RPC"
      [ "${#lcand[@]}" -gt 0 ] || return 0
      rows=""
    else
      cinfo "-> AUR auto-build source: $(ab_src)"
      local absent="" complete=1
      if ab_vaur; then
        if absent=$(ab_vaur_missing "$rows" "${cand[@]}"); then
          while read -r n; do
            [[ $n =~ $AB_NAME_RE ]] || continue
            cinfo "-> AUR auto-build: $n not built: not in VAUR (unsafe, held or not published)"
            ab_note "$n: not in VAUR"
          done <<<"$absent"
        else
          complete=0
          cinfo "-> AUR auto-build: could not ask the AUR about the packages that are not in VAUR"
        fi
      fi
      ab_local_mark "$rows" "$absent" "$complete" "${cand[@]}"
    fi
  fi

  if [ -z "$rows" ] && [ "${#lcand[@]}" = 0 ]; then
    cinfo "-> AUR auto-build: none of the checked packages was found in $(ab_src)"
    [ -z "$AB_NOTE" ] || st aur_note "AUR auto-build: ${AB_NOTE:0:300}"
    return 0
  fi
  update_preflight; pf=$?
  [ "$pf" = 0 ] || return "$pf"

  # packages that are current but linked against changed libraries (a library update of this very run included)
  # are built again from the same recipe: pacman cannot do it and an old binary may not even start
  while read -r n; do
    [[ $n =~ $AB_NAME_RE ]] && NEEDRB[$n]=1
  done < <(ab_rebuild_names)
  AB_RB_WARN=""
  for n in "${cand[@]}"; do
    [ -z "${NEEDRB[$n]-}" ] || ab_known_local "$n" || AB_RB_WARN+="${AB_RB_WARN:+ }$n"
  done
  for n in "${lcand[@]}"; do [ -z "${NEEDRB[$n]-}" ] || AB_RB_WARN+="${AB_RB_WARN:+ }$n"; done
  if [ -n "$AB_RB_WARN" ]; then
    cinfo "-> WARNING: do not restart until this run has finished: $AB_RB_WARN will not start until it is rebuilt (linked against changed libraries)"
    rb_after_ask "$AB_RB_WARN"
  fi

  while IFS=$'\t' read -r -u 3 n base aver maint; do
    [[ $n =~ $AB_NAME_RE && $base =~ $AB_NAME_RE && $aver =~ $AB_VER_RE ]] || continue
    [[ $maint =~ ^[A-Za-z0-9._-]+$ ]] || maint="?"
    [ -z "${AB_TAKEN[$n]-}" ] || continue
    # a split package is looked at once: the others of the same base get the same line in the AUR tab
    b=${seen[$base]-}
    if [ -n "$b" ]; then
      if [ -z "${AB_ST[$n]-}" ] && [ -n "${AB_ST[$b]-}" ]; then
        AB_ST[$n]=${AB_ST[$b]}
        [ -z "${AB_UNTIL[$b]-}" ] || AB_UNTIL[$n]=${AB_UNTIL[$b]}
      fi
      continue
    fi
    seen[$base]=$n
    inst=$(pacman -Q -- "$n" 2>/dev/null | awk '{print $2}')
    [ -n "$inst" ] || continue
    ab_mode_set "$n"
    ab_home_reset || { cerr "could not reset the AUR build directory"; return 1; }
    ab_st "$n" ok
    AB_ISVCS=0; AB_UPHEAD=""; AB_REBUILD=0; [ -z "${ISVCS[$n]-}" ] || AB_ISVCS=1
    if [ "$AB_ISVCS" = 1 ] && [ "${AAU_AB_MODE:-normal}" = strict ] && ab_reviewed_ok "$n"; then
      ab_refresh "$base" "$maint" "$n"
    fi
    newer=$(vercmp "$aver" "$inst")
    if [ "$AB_ISVCS" = 1 ]; then
      ab_vcs_state "$base" "$inst" "$newer"; vs=$?
      if [ "$vs" = 2 ]; then cinfo "-> AUR auto-build: $n not checked ($AB_WHY)"; ab_note "$n: $AB_WHY"; continue; fi
      if [ "$vs" = 1 ]; then
        if [ -n "${NEEDRB[$n]-}" ]; then
          AB_REBUILD=1
          cinfo "-> AUR auto-build: $n is current ($AB_WHY) but linked against changed libraries: it is built again"
          ab_refresh "$base" "$maint" "$n"
        else
          cinfo "-> AUR auto-build: $n is up to date ($AB_WHY)"
          ab_refresh "$base" "$maint" "$n"
          continue
        fi
      fi
    elif [ "$newer" -le 0 ]; then
      # VAUR behind the installed version: its older recipe must not become the baseline
      if [ "$newer" -lt 0 ] && ab_vaur; then
        cinfo "-> AUR auto-build: $n: VAUR has $aver, older than the installed $inst: waiting for VAUR"
        continue
      fi
      if [ "$newer" -eq 0 ] && [ -n "${NEEDRB[$n]-}" ]; then
        AB_REBUILD=1
        cinfo "-> AUR auto-build: $n is current (installed $inst) but linked against changed libraries: it is built again"
        ab_refresh "$base" "$maint" "$n"
      else
        cinfo "-> AUR auto-build: $n is up to date (installed $inst, $(ab_src) $aver)"
        ab_refresh "$base" "$maint" "$n"
        continue
      fi
    fi
    if { [ "$AB_ISVCS" != 1 ] && held_match "$n" "$aver"; } ||
       { [ "$AB_ISVCS" = 1 ] && [ -n "$AB_UPHEAD" ] && held_commit "$n" "$AB_UPHEAD"; }; then
      cinfo "-> AUR auto-build: $n held after undo (release: aau --unhold $n)"
      ab_st "$n" note "held after undo"
      continue
    fi
    # there is something to build: only while the machine is quiet. Not a failure and no note (that would be
    # a notification every round); the agent sees ab_wait and looks again after ab.retry minutes.
    if ab_gate_wait; then
      cinfo "-> AUR auto-build: waiting ($AB_WHY); $n is built when the machine is quiet (next look in ${AAU_AB_RETRY:-5} min)"
      st ab_wait 1
      ab_st "$n" note "waiting for a quiet machine: $AB_WHY"
      break
    fi
    if [ "$aurck_done" = 0 ]; then
      aurck_done=1
      if ! step_aurck 1 0 && [ "$AURCK_INFRA" = 1 ]; then
        st aur_note "AUR auto-build skipped: the AUR check failed"
        return 0
      fi
    fi
    if [[ " ${AURCK_BAD:-} " == *" $n "* ]]; then
      ab_note "$n: held by the AUR check"
      continue
    fi
    lbl=$aver
    [ "$AB_ISVCS" = 1 ] && [ -n "$AB_UPHEAD" ] && lbl="upstream ${AB_UPHEAD:0:7}"
    cinfo "-> AUR auto-build: checking $n, mode $AAU_AB_MODE (repository, cooldown, gates, aur-scan)"
    if ! ab_prepare "$base" "$maint" "$n"; then
      [ "$AB_ISVCS" = 1 ] && [ -n "$AB_UPHEAD" ] && lbl="upstream ${AB_UPHEAD:0:7}"
      if [ "$AB_REFUSE" = 1 ]; then
        ab_refuse "$n" "$AB_WHY"
      else
        cinfo "-> AUR auto-build: $n $lbl not built now ($AB_WHY)"
        ab_note "$n: $AB_WHY"
        [ -z "${AB_READY:-}" ] || AB_UNTIL[$n]=$AB_READY
      fi
      continue
    fi
    [ "$AB_ISVCS" = 1 ] && [ -n "$AB_UPHEAD" ] && lbl="upstream ${AB_UPHEAD:0:7}"
    if [ "$AB_ISVCS" = 1 ] && [ -n "$AB_UPHEAD" ] && held_commit "$n" "$AB_UPHEAD"; then
      cinfo "-> AUR auto-build: $n $lbl held after undo (release: aau --unhold $n)"
      ab_st "$n" note "held after undo"
      continue
    fi
    if ! info=$(ab_run -n git -C "$AB_DIR/src/$base" show "$AB_COMMIT:.SRCINFO" </dev/null 2>/dev/null) ||
       ! outputs=$(ab_output_names "$info" "$base") || ! grep -qxF -- "$n" <<<"$outputs"; then
      ab_refuse "$n" "cannot verify the declared packages of $base"
      continue
    fi
    update_preflight; pf=$?
    if [ "$pf" != 0 ]; then
      ab_cleanup || { cerr "could not reset the AUR build directory"; return 1; }
      return "$pf"
    fi
    if ! ab_deps "$base"; then
      cinfo "-> AUR auto-build: $n $lbl not built now ($AB_WHY)"
      ab_note "$n: $AB_WHY"
      continue
    fi
    cinfo "-> AUR auto-build: building $base $lbl"
    [ -z "${STATE_DIR:-}" ] || rm -f -- "$STATE_DIR/ab-$n.confdiff"   # only the diff of this build may stay
    AB_REFUSED=0; AB_REPORTED=0; AB_FAILVER="$aver ${AB_UPHEAD:0:7}"; ab_build "$base"; bok=$?
    ab_showlog "$base" "$bok"
    if [ "$bok" = 0 ]; then
      before=${#AB_FILES[@]}
      AB_INSTALL_OK=$(ab_install_ok "$base" "$AB_FACTS")
      ab_collect "$base" "$aver" "$outputs"
      AB_INSTALL_OK=""
      if [ "${#AB_FILES[@]}" -gt "$before" ]; then
        [ "$AB_REBUILD" != 1 ] || cinfo "-> AUR auto-build: $n was built again against the current libraries (same version)"
        okb+=("$base"); NB_COMMIT[$base]=$AB_COMMIT; NB_MAINT[$base]=$maint; NB_FACTS[$base]=$AB_FACTS
        if [ "$AB_ISVCS" = 1 ] && [ -n "$AB_UPHEAD" ] && [ -n "$AB_UPURL" ]; then NB_UP[$base]="$AB_UPURL $AB_UPHEAD"; fi
      else
        [ "${AB_REFUSED:-0}" = 1 ] || [ "${AB_REPORTED:-0}" = 1 ] || ab_note "$n: the build produced no matching package (VCS: upstream may have moved)"
        case "$AB_WHY" in
          *"upstream moved"*) [ "${AB_REFUSED:-0}" = 1 ] && date +%s > "$AB_STATE/.fail-$base" \
                                || echo $(( $(date +%s) - 18000 )) > "$AB_STATE/.fail-$base" ;;   # not a failure: retry in ~1 h, not 6 h
          *) date +%s > "$AB_STATE/.fail-$base" ;;
        esac
      fi
    elif [ "${AB_REFUSED:-0}" = 1 ]; then
      date +%s > "$AB_STATE/.fail-$base"   # refused inside the build (already reported by ab_refuse)
    else
      if [ "${AB_TIMED_OUT:-0}" = 1 ]; then
        cinfo "-> AUR auto-build: $base stopped by the build time limit (${AAU_AB_TIMEOUT_H:-2} h). Raise \"Build time limit\" or set \"Build priority\" to low in aau --config"
        ab_note "$n: stopped by the build time limit of ${AAU_AB_TIMEOUT_H:-2} h (log ab-$base.log)"
      else
        cinfo "-> AUR auto-build: $base failed (log: $STATE_DIR/ab-$base.log)"
        ab_note "$n: build failed (log ab-$base.log)"
      fi
      date +%s > "$AB_STATE/.fail-$base"
    fi
  done 3<<<"$rows"
  for n in "${lcand[@]}"; do
    ab_lr_round "$n"; pf=$?
    case "$pf" in
      0) ;;
      2) break ;;
      *) ab_cleanup || { cerr "could not reset the AUR build directory"; return 1; }; return "$pf" ;;
    esac
  done
  AB_REBUILD=0

  if [ "${#AB_FILES[@]}" -gt 0 ]; then
    update_preflight; pf=$?
    if [ "$pf" != 0 ]; then
      ab_cleanup || { cerr "could not reset the AUR build directory"; return 1; }
      return "$pf"
    fi
    cinfo "AUR auto-build: installing ${#AB_FILES[@]} package file(s)"
    pm_run pacman -U -- "${AB_FILES[@]}"; rc=$?
    if [ "$rc" -eq 0 ]; then
      ab_cache_keep "${AB_FILES[@]}"
      for b in "${AB_NAMES[@]}"; do ab_held_drop "$b"; ab_lr_done "$b"; done
      health_arm
      for b in "${okb[@]}"; do
        [ -z "${NB_FACTS[$b]}" ] || ab_rec_put "$b" "${NB_COMMIT[$b]}" "${NB_MAINT[$b]}" <<<"${NB_FACTS[$b]}"; rm -f -- "$AB_STATE/.fail-$b"
        if [ -n "${NB_UP[$b]-}" ]; then st vcs_done "$b ${NB_UP[$b]}"; vcs_log_add "$b ${NB_UP[$b]}"; fi
      done
      st aur_updated "${#AB_NAMES[@]}"
      st aur_names "$(names_of "$(printf '%s\n' "${AB_NAMES[@]}")")"
    else
      cinfo "-> pacman -U stopped (code $rc)"
      for b in "${okb[@]}"; do date +%s > "$AB_STATE/.fail-$b"; done
      for b in "${AB_NAMES[@]}"; do ! ab_lr_has "$b" || date +%s > "$AB_STATE/.fail-$(ab_base_of "$b")"; done
    fi
  fi
  AB_RB_WARN=""
  ab_cleanup || { cerr "could not reset the AUR build directory"; return 1; }
  if [ -n "$AB_NOTE" ]; then st aur_note "AUR auto-build: ${AB_NOTE:0:300}"; fi
  [ "$rc" -eq 0 ]
}

# ---- paru tracks -git packages in its own devel.toml and updates it only when IT builds. A package that the
# auto-build installed with pacman -U would be listed as "latest-commit" forever (and rebuilt by hand for nothing),
# so the commit that was built is written there. Runs as the normal user (the agent), never as root.
# args: devel.toml pkgbase url full-hash.  rc 0 = in sync, 10 = no entry in a format we know (nothing changed),
# 12 = unreadable file, 13 = could not write.
read -r -d '' DEVEL_PY <<'PYEOF'
import copy, os, re, shutil, sys, tempfile, tomllib
path, base, url, head = sys.argv[1:5]
def norm(u):
    u = u.rstrip("/")
    return u[:-4] if u.endswith(".git") else u
try:
    with open(path, encoding="utf-8") as f:
        raw = f.read()
    data = tomllib.loads(raw)
except (OSError, ValueError):
    sys.exit(12)
entries = data.get(base)
if not isinstance(entries, list):
    sys.exit(10)
idx = {i for i, e in enumerate(entries)
       if isinstance(e, dict) and isinstance(e.get("url"), str) and norm(e["url"]) == norm(url)}
if not idx:
    sys.exit(10)
todo = {i for i in idx if entries[i].get("commit") != head}
if not todo:
    sys.exit(0)
COMMIT = re.compile(r'^(\s*commit\s*=\s*)"[^"]*"(.*)$')
out, k, cur, done = [], -1, -1, set()
for line in raw.splitlines(keepends=True):
    s = line.strip()
    if s.startswith("["):
        try:
            t = tomllib.loads(s + "\n")
        except ValueError:
            t = None
        if s.startswith("[[") and isinstance(t, dict) and list(t.keys()) == [base]:
            k += 1
            cur = k
        else:
            cur = -1
    elif cur in todo and cur not in done:
        body = line.rstrip("\r\n")
        m = COMMIT.match(body)
        if m:
            line = m.group(1) + '"' + head + '"' + m.group(2) + line[len(body):]
            done.add(cur)
    out.append(line)
if done != todo:
    sys.exit(13)
new = "".join(out)
expected = copy.deepcopy(data)
for i in todo:
    expected[base][i]["commit"] = head
try:
    if tomllib.loads(new) != expected:
        sys.exit(13)
except ValueError:
    sys.exit(13)
d = os.path.dirname(os.path.abspath(path))
bak = path + ".aau-bak"
try:
    if not os.path.exists(bak):
        shutil.copyfile(path, bak)
    fd, tmp = tempfile.mkstemp(dir=d, prefix=".devel.aau.")
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        f.write(new)
    os.chmod(tmp, os.stat(path).st_mode & 0o777)
    os.replace(tmp, path)
except OSError:
    sys.exit(13)
PYEOF

paru_devel_sync() { python3 -I -c "$DEVEL_PY" "$@"; }

# The root part logs every -git package it installed ("epoch pkg url hash"), so the entry survives the next run
# (last.status is overwritten every round). At most 100 lines, then the newest 50 stay.
VCS_LOG=/var/lib/aau/vcs-done
vcs_log_add() { # "pkg url hash"
  printf '%s %s\n' "$(date +%s)" "$1" >> "$VCS_LOG" 2>/dev/null || return 0
  if [ "$(wc -l < "$VCS_LOG")" -gt 100 ]; then
    tail -n 50 -- "$VCS_LOG" > "$VCS_LOG.tmp" && mv -f -- "$VCS_LOG.tmp" "$VCS_LOG"
  fi
  return 0
}

# The agent side (normal user, may write paru's devel.toml): applies the newest log entry of every package.
# The agent cannot clear the root log, so the handled "pkg hash" keys are kept in a file of its own.
# args: root log, handled-keys file, devel.toml. Prints one line per result (the caller adds the date).
devel_sync_pending() {
  local log=$1 donef=$2 dev=$3 l t b u h rc key
  local -a pend=()
  [ -r "$log" ] || return 0
  mapfile -t pend < <(awk 'NF >= 4 { if (!($2 in last)) order[++n] = $2; last[$2] = $0 } END { for (i = 1; i <= n; i++) print last[order[i]] }' "$log")
  for l in "${pend[@]}"; do
    read -r t b u h <<<"$l"
    [[ $b =~ $AB_NAME_RE ]] && [[ $u =~ ^https://[A-Za-z0-9.-]+/[A-Za-z0-9._/+~@-]+$ ]] && [[ $h =~ ^[0-9a-f]{40,64}$ ]] || continue
    key="$b $h"
    grep -qxF -- "$key" "$donef" 2>/dev/null && continue
    if [ ! -f "$dev" ]; then
      printf '%s not found: paru will keep listing the auto-built -git packages as outdated\n' "$dev"
      return 0
    fi
    paru_devel_sync "$dev" "$b" "$u" "$h" >/dev/null 2>&1; rc=$?
    case "$rc" in
      0)  printf 'paru devel.toml: %s is in sync (%s)\n' "$b" "${h:0:7}" ;;
      10) printf 'paru devel.toml: no entry for %s matching %s (paru does not track it, or the url differs): left unchanged\n' "$b" "$u" ;;
      *)  printf 'paru devel.toml: could not update %s (code %s), will retry\n' "$b" "$rc"; continue ;;
    esac
    printf '%s\n' "$key" >> "$donef"
  done
  if [ -f "$donef" ] && [ "$(wc -l < "$donef")" -gt 400 ]; then
    tail -n 200 -- "$donef" > "$donef.tmp" && mv -f -- "$donef.tmp" "$donef"
  fi
  return 0
}

# Terminal emulator for the notification buttons: AAU_TERMINAL ("foot --app-id aau"), else TERMINAL, else
# xdg-terminal-exec, else the first one found. Same variables and the same list/order as src/aau-terminal (tests/aaterminal.py compares the lists).
# Prints the ABSOLUTE path of the program (systemd-run does not search the caller's PATH) plus the given options.
find_terminal() {
  local t p pref=${AAU_TERMINAL:-${TERMINAL:-}}
  local -a parts=()
  if [ -n "$pref" ]; then
    read -ra parts <<<"$pref"
    p=$(command -v "${parts[0]}" 2>/dev/null) || return 1
    printf '%s' "$p"
    [ "${#parts[@]}" -le 1 ] || printf ' %s' "${parts[@]:1}"
    return 0
  fi
  # the user's default terminal, when xdg-terminal-exec finds one that is not a flatpak (as src/aau-terminal)
  if p=$(command -v xdg-terminal-exec 2>/dev/null) && t=$("$p" --print-path 2>/dev/null </dev/null) \
     && [[ $t != */flatpak/exports/* ]]; then
    printf '%s' "$p"; return 0
  fi
  for t in foot kitty alacritty wezterm konsole xfce4-terminal gnome-terminal xterm urxvt x-terminal-emulator; do
    p=$(command -v "$t" 2>/dev/null) && { printf '%s' "$p"; return 0; }
  done
  return 1
}

# "terminal [options]" command... -> TERM_ARGV (every emulator wants the command in its own way)
term_argv() {
  local t=$1 b
  local -a tparts=() sep=(-e)
  shift
  read -ra tparts <<<"$t"
  b=${tparts[0]##*/}
  case "$b" in
    kitty|xdg-terminal-exec) sep=() ;;
    wezterm)        sep=(start --); [[ " ${tparts[*]:1} " != *" start "* ]] || sep=(--) ;;
    gnome-terminal) sep=(--) ;;
    xfce4-terminal) sep=(--disable-server --execute) ;;
  esac
  # a separator the preference already ends with is not repeated
  if [ "${#tparts[@]}" -gt 1 ] && [ "${#sep[@]}" -gt 0 ] && [ "${tparts[-1]}" = "${sep[-1]}" ]; then sep=(); fi
  TERM_ARGV=("${tparts[@]}" ${sep[@]+"${sep[@]}"} "$@")
}

# ---- safety around the pacman transaction
# commit.flag exists while a pacman transaction runs (written by pm_run): the expect part then does not take an
# unfinished last line for a question and waits much longer before it calls the run silent (a hook, DKMS or
# mkinitcpio can be quiet for minutes, and Ctrl-C in the middle of them leaves a half-installed system).
commit_begin() { [ -n "${STATE_DIR:-}" ] && : > "$STATE_DIR/commit.flag"; return 0; }
commit_end()   { [ -n "${STATE_DIR:-}" ] && rm -f -- "$STATE_DIR/commit.flag"; return 0; }

# a pacman command as root, held by a shutdown/sleep inhibitor, with the commit flag raised
pm_run() {
  local rc
  commit_begin
  if command -v systemd-inhibit >/dev/null 2>&1; then
    as_root systemd-inhibit --what=shutdown:sleep --who=aau --why="package update in progress" --mode=block "$@"
  else
    as_root "$@"
  fi
  rc=$?
  commit_end
  return $rc
}

# A copy of the sync databases, so that a run which stops after "pacman -Sy" but before "pacman -Su" can put them
# back (otherwise every later "pacman -S pkg" by hand is a partial upgrade). Best effort: prints the directory of the
# copy, or nothing when it could not be made.
db_sync_save() {
  local db bak
  db=$(pacman-conf DBPath 2>/dev/null) || return 0
  db="${db%/}/sync"
  [ -d "$db" ] || return 0
  bak=$(as_root mktemp -d 2>/dev/null) || return 0
  [ -n "$bak" ] || return 0
  if as_root cp -a -- "$db/." "$bak/" 2>/dev/null; then
    printf '%s' "$bak"
  else
    as_root rm -rf -- "$bak" 2>/dev/null
  fi
  return 0
}

# put the copy of db_sync_save back ("" = there is none: only warn)
db_sync_restore() {
  local db
  DB_PENDING=""   # restored once: the EXIT trap (db_sync_abort) must not try again with the removed copy
  if [ -z "${1:-}" ]; then
    cwarn "the package databases were refreshed but nothing was upgraded, and they could not be put back: do not install single packages until the next successful update"
    return 0
  fi
  db=$(pacman-conf DBPath 2>/dev/null) || db=/var/lib/pacman/
  db="${db%/}/sync"
  if as_root cp -a -- "$1/." "$db/"; then
    cinfo "-> the package databases were put back as they were before this run (no partial upgrade is left behind)"
    as_root rm -rf -- "$1"
  else
    cwarn "could not put the package databases back (the copy is kept in $1): do not install single packages until the next successful update"
  fi
  return 0
}

db_sync_drop() { [ -z "${1:-}" ] || as_root rm -rf -- "$1" 2>/dev/null; return 0; }

# battery / AC gate, shared by the update (preflight) and the AUR build (ab_gate_wait).
# $1 = minimum charge in % (0 or invalid = no limit), $2 = 1: AC power required.
# 0 = wait (POWER_WHY says why), 1 = go. No battery (desktop), or a battery that is not discharging, never waits.
power_wait() {
  local minb=$1 ac=${2:-0} bat bst cap
  POWER_WHY=""
  [[ $minb =~ ^[0-9]{1,3}$ ]] && minb=$((10#$minb)) || minb=0
  for bat in "${AAU_POWER_DIR:-/sys/class/power_supply}"/BAT*; do
    [ -r "$bat/status" ] && [ -r "$bat/capacity" ] || continue
    bst=$(<"$bat/status"); cap=$(<"$bat/capacity")
    [ "$bst" = Discharging ] || continue
    if [ "$ac" = 1 ]; then POWER_WHY="on battery (AC power required)"; return 0; fi
    if [[ $cap =~ ^[0-9]+$ ]] && [ "$minb" -gt 0 ] && [ "$cap" -lt "$minb" ]; then
      POWER_WHY="low battery ($cap%, limit $minb%)"; return 0
    fi
  done
  return 1
}

# the service on battery: 0 = up.ac / up.minbat hold back changes (POWER_WHY says why). Manual runs are never held.
up_power_wait() {
  [ "${AAU_AUTO:-0}" = 1 ] && power_wait "${AAU_MIN_BATTERY:-${AAU_UP_MINBAT:-30}}" "${AAU_UP_AC:-0}"
}

# before pacman -Syu: 0 = go on, 1 = stop (error), 2 = postpone quietly
preflight() {
  local m free min db lk
  local minf=${AAU_MIN_FREE_MB:-2048} minb=${AAU_MIN_BATTERY:-${AAU_UP_MINBAT:-30}}
  # a /boot or ESP that is in fstab but not mounted: the kernel would land on the root filesystem
  for m in /boot /efi /boot/efi; do
    if awk -v m="$m" '$1 !~ /^#/ && $2 == m { f = 1 } END { exit !f }' "${AAU_FSTAB:-/etc/fstab}" 2>/dev/null && ! mountpoint -q "$m" 2>/dev/null; then
      cerr "$m is in /etc/fstab but not mounted: not updating (a new kernel would be installed in the wrong place)"
      return 1
    fi
  done
  # free space on / and on the boot partitions
  for m in / /boot /efi /boot/efi; do
    [ "$m" = / ] || mountpoint -q "$m" 2>/dev/null || continue
    free=$(df -Pm -- "$m" 2>/dev/null | awk 'NR==2 {print $4}')
    [[ $free =~ ^[0-9]+$ ]] || continue
    min=$minf; [ "$m" = / ] || min=${AAU_MIN_BOOT_MB:-100}
    if [ "$free" -lt "$min" ]; then
      cerr "only $free MB free on $m (needs $min): not updating (AAU_MIN_FREE_MB / AAU_MIN_BOOT_MB)"
      return 1
    fi
  done
  # pacman lock: a running package manager = wait; a lock with nobody behind it = stale, needs you
  db=$(pacman-conf DBPath 2>/dev/null); lk="${db:-/var/lib/pacman/}"; lk="${lk%/}/db.lck"
  if [ -e "$lk" ]; then
    if pgrep -x 'pacman|paru|yay|pamac|pamac-daemon|octopi|packagekitd' >/dev/null 2>&1; then
      st postpone_reason "another package manager is running"
      cinfo "-> another package manager is running: the update is postponed"
      return 2
    fi
    cerr "stale pacman lock $lk (no package manager is running): check with ps, then: sudo rm $lk"
    return 1
  fi
  # the service on a low battery (or off AC power, if configured): a power loss in the middle of an install is the
  # worst case. Settings: "When to update" (up.ac, up.minbat); manual runs are never held back.
  if [ "${AAU_AUTO:-0}" = 1 ] && power_wait "$minb" "${AAU_UP_AC:-0}"; then
    st postpone_reason "$POWER_WHY"
    cinfo "-> update postponed: $POWER_WHY"
    return 2
  fi
  return 0
}

# Libraries that the pending repository update removes while an installed package still needs them (au.libs).
# Works on a private copy of the sync and files databases: nothing is downloaded into the cache, the system is untouched.
libs_only() { sed 's|^/||' | grep -E '^usr/lib/[^/]+\.so(\.|$)' | LC_ALL=C sort -u; }
# $1 = files of the installed versions, $2 = files of all packages of the update -> library paths that disappear
libs_gone() { LC_ALL=C comm -23 <(printf '%s\n' "$1" | libs_only) <(printf '%s\n' "$2" | libs_only); }

# $1 = library names (one per line) -> "name<TAB>file" for every ELF file that needs one of them
libs_users() {
  local d out
  local -a dirs=()
  for d in ${AAU_LIBS_DIRS:-/usr/bin /usr/lib /opt}; do [ -d "$d" ] && dirs+=("$d"); done
  out=$(as_user scanelf -qRBF '%n %F' "${dirs[@]}" 2>/dev/null) || return 1
  printf '%s\n' "$out" | AAU_GONE=$1 awk '
    BEGIN { n = split(ENVIRON["AAU_GONE"], g, "\n"); for (i = 1; i <= n; i++) if (g[i] != "") want[g[i]] = 1 }
    { i = index($0, " "); if (!i) next
      f = substr($0, i + 1); n = split(substr($0, 1, i - 1), a, ",")
      for (k = 1; k <= n; k++) if (a[k] in want) print a[k] "\t" f }'
}

# $1 = library name, $2 = file that needs it: true if the program has its own copy (same directory, RPATH, /opt/app)
libs_private() {
  local lib=$1 f=$2 d p rp
  local -a parts=()
  d=${f%/*}
  [ "$d" != /usr/lib ] && [ -e "$d/$lib" ] && return 0
  rp=$(as_user scanelf -qBF '%r' "$f" 2>/dev/null)
  IFS=: read -ra parts <<<"$rp"
  for p in "${parts[@]}"; do
    p=${p//'$ORIGIN'/$d}; p=${p//'${ORIGIN}'/$d}; p=${p%"${p##*[![:space:]]}"}
    [[ $p == /* && $p != /usr/lib && -e $p/$lib ]] && return 0
  done
  if [[ $f =~ ^(/usr/lib/[^/]+|/opt/[^/]+)/ ]]; then
    [ -n "$(find "${BASH_REMATCH[1]}" -name "$lib" -print -quit 2>/dev/null)" ] && return 0
  fi
  return 1
}

# $1 = packages held back -> LIBS_BAD ("package: library" lines), LIBS_AUR (foreign packages to rebuild).
# rc 1 = could not check (LIBS_WHY says why)
libs_pending() {
  local db uid out rc plan new old names gone users foreign lib f owner
  local -a ign=() targets=() have=()
  LIBS_BAD=""; LIBS_AUR=""; LIBS_WHY=""
  have_user || { LIBS_WHY="no normal user"; return 1; }
  command -v scanelf >/dev/null 2>&1 || { LIBS_WHY="scanelf is missing (package: pax-utils)"; return 1; }
  command -v fakeroot >/dev/null 2>&1 || { LIBS_WHY="fakeroot is missing"; return 1; }
  uid=$(as_user id -u) || { LIBS_WHY="no normal user"; return 1; }
  db=${AAU_LIBS_DB:-/var/tmp/aau-libs-$uid}
  as_user mkdir -m 700 -- "$db" 2>/dev/null
  { as_user test -d "$db" && as_user test -O "$db" && as_user test ! -L "$db"; } ||
    { LIBS_WHY="$db is not a directory of its own user"; return 1; }
  out=$(as_user env CHECKUPDATES_DB="$db" checkupdates 2>/dev/null); rc=$?
  [ "$rc" != 2 ] || return 0
  [ "$rc" = 0 ] || { LIBS_WHY="checkupdates failed (code $rc)"; return 1; }
  # pacman 7.1 needs the extra option under fakeroot; older versions do not know it
  as_user fakeroot -- pacman -Fy --dbpath "$db" --logfile /dev/null --disable-sandbox-filesystem >/dev/null 2>&1 ||
    as_user fakeroot -- pacman -Fy --dbpath "$db" --logfile /dev/null >/dev/null 2>&1 ||
    { LIBS_WHY="could not download the files databases (pacman -Fy)"; return 1; }
  [ -z "$1" ] || ign=(--ignore "${1// /,}")
  plan=$(as_user pacman -Sup --noconfirm --dbpath "$db" --print-format '%r %n' "${ign[@]}" 2>/dev/null) ||
    { LIBS_WHY="could not list the packages of the update"; return 1; }
  plan=$(printf '%s\n' "$plan" | grep -E '^[A-Za-z0-9@_+][A-Za-z0-9@._+-]* [A-Za-z0-9@_+][A-Za-z0-9@._+-]*$')
  [ -n "$plan" ] || return 0
  mapfile -t targets < <(printf '%s\n' "$plan" | awk '{ print $1 "/" $2 }')
  names=" $(printf '%s\n' "$plan" | awk '{ print $2 }' | paste -sd' ' -) "
  new=$(as_user pacman -Fl --dbpath "$db" "${targets[@]}" 2>/dev/null) ||
    { LIBS_WHY="a package of the update is missing in the files databases"; return 1; }
  new=$(printf '%s\n' "$new" | sed 's/^[^ ]* //')
  mapfile -t have < <(pacman -Qq 2>/dev/null | AAU_NAMES=$names awk 'index(ENVIRON["AAU_NAMES"], " " $0 " ")')
  [ "${#have[@]}" -gt 0 ] || return 0
  old=$(pacman -Qlq -- "${have[@]}" 2>/dev/null) || { LIBS_WHY="could not list the installed files"; return 1; }
  gone=$(libs_gone "$old" "$new" | sed 's|.*/||')
  [ -n "$gone" ] || return 0
  users=$(libs_users "$gone") || { LIBS_WHY="scanelf failed"; return 1; }
  foreign=" $(pacman -Qmq 2>/dev/null | paste -sd' ' -) "
  while IFS=$'\t' read -r -u 3 lib f; do
    [ -n "$f" ] || continue
    owner=$(pacman -Qoq -- "$f" 2>/dev/null) || continue
    [[ $names != *" $owner "* ]] || continue
    libs_private "$lib" "$f" && continue
    if [[ $foreign == *" $owner "* ]]; then
      [[ " $LIBS_AUR " == *" $owner "* ]] || LIBS_AUR+="${LIBS_AUR:+ }$owner"
    else
      [[ $'\n'$LIBS_BAD == *$'\n'"$owner: $lib"$'\n'* ]] || LIBS_BAD+="$owner: $lib"$'\n'
    fi
  done 3<<<"$users"
  return 0
}

# a finding with au.libs = stop: the service never goes on by itself (the question stops it), a manual run decides
libs_ask() {
  local a
  IFS= read -r -p ":: $1 Continue with the update anyway? [y/N] " a || return 1
  case "$a" in [yYtT]*) [ "${AAU_AUTO:-0}" != 1 ] ;; *) return 1 ;; esac
}

# $1 = package, $2 = sync database directory ("" = the system one) -> what to do about it. A later repository of
# pacman.conf with a newer version is named; that build is NOT checked. Testing repositories and chaotic-aur never.
libs_hint() {
  local pkg=$1 have repo ver
  local -a at=() run=()
  # a database directory of the user is read as the user, not as root
  [ -z "${2:-}" ] || { at=(--dbpath "$2"); run=(as_user); }
  have=$(pacman -Q -- "$pkg" 2>/dev/null | awk '{ print $2 }')
  while read -r repo ver; do
    case "$repo" in *testing*|chaotic-aur|'') continue ;; esac
    if [ -n "$have" ] && [ "$(vercmp "$ver" "$have" 2>/dev/null)" = 1 ]; then
      printf 'try: sudo pacman -Syu %s/%s (%s, not checked)' "$repo" "$pkg" "$ver"
      return 0
    fi
  done < <(LC_ALL=C "${run[@]}" pacman -Si "${at[@]}" -- "$pkg" 2>/dev/null |
    awk -F' +: ' '$1 ~ /^Repository/ { r = $2 } $1 ~ /^Version/ { print r, $2 }')
  printf 'wait for a rebuild on your mirror'
}

# $1 = "package: library" lines -> "package<TAB>library, library"
libs_group() {
  printf '%s' "$1" | awk -F': ' 'NF == 2 { if (!($1 in l)) o[++n] = $1; l[$1] = l[$1] (l[$1] == "" ? "" : ", ") $2 }
    END { for (i = 1; i <= n; i++) print o[i] "\t" l[o[i]] }'
}

# remember what was reported ($1 = "package: library" lines), so that later runs can remind
libs_record() {
  local f=${STATE_DIR:-}/libs.broken
  [ -n "${STATE_DIR:-}" ] && [ -d "$STATE_DIR" ] || return 0
  { cat -- "$f" 2>/dev/null; printf '%s' "$1"; } | awk 'NF && !seen[$0]++' > "$f.tmp" && mv -f -- "$f.tmp" "$f"
  : > "$STATE_DIR/libs.reminded"
}

# rc 0 while package $1 still needs library $2 and the system does not have it
libs_still() {
  local out
  local -a files=()
  pacman -Qq -- "$1" >/dev/null 2>&1 || return 1
  [ ! -e "${AAU_LIBS_SYSDIR:-/usr/lib}/$2" ] || return 1
  mapfile -t files < <(pacman -Qlq -- "$1" 2>/dev/null | grep -E '^/(usr/(bin|lib)|opt)/.*[^/]$')
  [ "${#files[@]}" -gt 0 ] || return 1
  out=$(as_user scanelf -qBF '%n' "${files[@]}" 2>/dev/null) || return 0   # cannot tell: keep it
  printf '%s\n' "$out" | tr ',' '\n' | awk -v l="$2" '$1 == l { found = 1 } END { exit !found }'
}

# Packages reported earlier that are broken now. Fixed ones are forgotten. The service repeats it once a day.
libs_remind() {
  local f=${STATE_DIR:-}/libs.broken pkg lib keep="" list hint
  case "${AAU_LIBS:-no}" in warn|stop) ;; *) return 0 ;; esac
  [ -n "${STATE_DIR:-}" ] && [ -s "$f" ] || return 0
  libs_ready || return 0
  while IFS= read -r -u 4 list; do
    pkg=${list%%: *}; lib=${list#*: }
    ! libs_still "$pkg" "$lib" || keep+="$list"$'\n'
  done 4< "$f"
  if [ -z "$keep" ]; then rm -f -- "$f" "$STATE_DIR/libs.reminded"; return 0; fi
  printf '%s' "$keep" > "$f"
  if [ "${AAU_AUTO:-0}" = 1 ] && [ -n "$(find "$STATE_DIR/libs.reminded" -mmin -1440 2>/dev/null)" ]; then return 0; fi
  while IFS=$'\t' read -r -u 4 pkg list; do
    hint=$(libs_hint "$pkg")
    cinfo "-> still broken: $pkg needs $list; $hint"
    st warn "Still broken: $pkg: $list - $hint"
  done 4< <(libs_group "$keep")
  : > "$STATE_DIR/libs.reminded"
}

# say that load_config dropped entries of ck.ignore. The service repeats the same list once a day.
ck_dropped_remind() {
  local f=${STATE_DIR:-}/ck.reminded
  [ -z "${CONF_INVALID:-}" ] || { cinfo "-> $(conf_invalid_text)"; st warn "$(conf_invalid_text)"; }
  [ -n "${CK_DROPPED:-}" ] || return 0
  if [ "${AAU_AUTO:-0}" = 1 ] && [ "$(cat -- "$f" 2>/dev/null)" = "$CK_DROPPED" ] &&
     [ -n "$(find "$f" -mmin -1440 2>/dev/null)" ]; then return 0; fi
  cinfo "-> $(ck_dropped_text)"
  st warn "$(ck_dropped_text)"
  [ -z "${STATE_DIR:-}" ] || printf '%s\n' "$CK_DROPPED" 2>/dev/null > "$f"
  return 0
}

# $1 = packages held back; rc 1 = do not upgrade
step_libs() {
  local mode=${AAU_LIBS:-no} pkg libs hint db
  case "$mode" in warn|stop) ;; *) return 0 ;; esac
  libs_ready || return 0
  cinfo "-> Checking the libraries of the pending update..."
  if ! libs_pending "$1"; then
    # no "==> WARNING:" here: after one the service answers no further question, and warn must go on
    cinfo "-> libraries not checked: $LIBS_WHY"
    if [ "$mode" = stop ]; then libs_ask "Libraries could not be checked."; return; fi
    st warn "Libraries not checked: $LIBS_WHY"
    return 0
  fi
  [ -z "$LIBS_AUR" ] || cinfo "-> AUR packages that will need a rebuild after the update: $LIBS_AUR"
  if [ -z "$LIBS_BAD" ]; then cinfo "-> Libraries: no repository package was found to lose one"; return 0; fi
  cinfo "-> the update removes libraries that packages it does not update still need:"
  db=${AAU_LIBS_DB:-/var/tmp/aau-libs-$(as_user id -u)}   # the fresh databases of this check
  while IFS=$'\t' read -r -u 4 pkg libs; do
    hint=$(libs_hint "$pkg" "$db")
    cinfo "  $pkg: $libs; $hint"
    st warn "Libraries would break: $pkg: $libs - $hint"
  done 4< <(libs_group "$LIBS_BAD")
  libs_record "$LIBS_BAD"
  [ "$mode" = stop ] || return 0
  st libs_would "$(libs_group "$LIBS_BAD" | awk -F'\t' '{ printf "%s%s: %s", s, $1, $2; s = ";" }')"
  libs_ask "These packages may stop working."
}

# 0 = logind is already suspending or shutting down: it then refuses the inhibitor, and pm_run cannot start pacman
inhibit_busy() {
  local out
  command -v systemd-inhibit >/dev/null 2>&1 || return 1
  out=$(LC_ALL=C probe_root systemd-inhibit --what=shutdown:sleep --who=aau --why=probe --mode=block true 2>&1) && return 1
  [[ $out == *"operation inhibition has been requested for is already running"* ]]
}

update_preflight() {
  local rc
  preflight; rc=$?
  if [ "$rc" = 0 ] && inhibit_busy; then
    st postpone_reason "the system is going to sleep or shutting down"
    cinfo "-> the system is going to sleep or shutting down: the update is postponed"
    rc=2
  fi
  if [ "$rc" = 2 ]; then
    st postponed 1
    return 4
  fi
  return "$rc"
}

# paru -Qua exits 1 with no output when no updates exist. Errors also use 1
# but write diagnostics to stderr, so keep stderr separate from the package list.
aur_update_list() (
  local errors output rc
  errors=$(mktemp) || exit 1
  trap 'rm -f -- "$errors"' EXIT
  paru_src_args
  output=$(as_user paru "${PARU_SRC[@]}" -Qua "$@" 2>"$errors"); rc=$?
  case "$rc" in
    0) printf '%s' "$output" ;;
    1) [ -z "$output" ] && [ ! -s "$errors" ] ;;
    *) return "$rc" ;;
  esac
)

# Record strict baselines for pending updates, or for installed packages explicitly named by the caller.
# accept-aur: the screen. Fixed paths on purpose: this runs as root, nothing here comes from the environment.
AB_LESS=/usr/bin/less
AB_BAT=/usr/bin/bat
AB_COLOR=0      # 1 while accept-aur prints to a terminal that may get colors
AB_DIFF_FULL=0  # set by ab_show_changes: 1 = its output holds every change
AB_VIEW=""      # temporary directory of the running review

ab_tty() { [ -t 0 ] && [ -t 1 ] && [ "${TERM:-dumb}" != dumb ]; }

# characters that reorder or hide text on the screen are written out as <U+XXXX>
ab_show_hidden() {
  LC_ALL=C sed -e 's/\xd8\x9c/<U+061C>/g' -e 's/\xef\xbb\xbf/<U+FEFF>/g' \
    -e 's/\xe2\x80\x8b/<U+200B>/g' -e 's/\xe2\x80\x8c/<U+200C>/g' -e 's/\xe2\x80\x8d/<U+200D>/g' \
    -e 's/\xe2\x80\x8e/<U+200E>/g' -e 's/\xe2\x80\x8f/<U+200F>/g' \
    -e 's/\xe2\x80\xaa/<U+202A>/g' -e 's/\xe2\x80\xab/<U+202B>/g' -e 's/\xe2\x80\xac/<U+202C>/g' \
    -e 's/\xe2\x80\xad/<U+202D>/g' -e 's/\xe2\x80\xae/<U+202E>/g' \
    -e 's/\xe2\x81\xa6/<U+2066>/g' -e 's/\xe2\x81\xa7/<U+2067>/g' -e 's/\xe2\x81\xa8/<U+2068>/g' \
    -e 's/\xe2\x81\xa9/<U+2069>/g'
}

# untrusted recipe text -> what may go to the screen (colors are added only after this)
ab_text() { LC_ALL=C tr -d '\000-\010\013-\037\177' | strip_c1 | ab_show_hidden; }

ab_head() { if [ "$AB_COLOR" = 1 ]; then printf '\n\033[1m%s\033[0m\n' "$1"; else printf '\n%s\n' "$1"; fi; }

# stdin = cleaned file text. bat (as the build user, no configuration) only adds colors: when its output
# without the color codes is not exactly the input, the plain text is shown.
ab_paint() { # file name
  local text out lang=""
  text=$(cat; echo x); text=${text%x}
  case $1 in PKGBUILD|*.install|*.sh) lang="bash" ;; *.patch|*.diff) lang="diff" ;; esac
  if [ "$AB_COLOR" = 1 ] && [ -n "$lang" ] && [ -x "$AB_BAT" ]; then
    out=$(printf '%s' "$text" | ab_run "$AB_BAT" --no-config --color=always --paging=never --style=plain \
            --theme=ansi --tabs=0 --wrap=never --language="$lang" - 2>/dev/null; echo x)
    out=${out%x}
    if [ "$(printf '%s' "$out" | LC_ALL=C sed 's/\x1b\[[0-9;]*m//g')" = "$(printf '%s' "$text")" ]; then
      printf '%s' "$out"
      return 0
    fi
  fi
  printf '%s' "$text"
}

ab_color_diff() { # stdin = cleaned diff
  if [ "$AB_COLOR" != 1 ]; then cat; return; fi
  LC_ALL=C awk '{ c = ""
    if (/^(diff |\+\+\+ |--- |=== )/) c = "1"; else if (/^\+/) c = "32"; else if (/^-/) c = "31"; else if (/^@@/) c = "36"
    if (c == "") print; else printf "\033[%sm%s\033[0m\n", c, $0 }'
}

# less with a clean environment and no shell escapes; long lines wrap, so nothing is off the screen
ab_page() { # file
  if ab_tty && [ -x "$AB_LESS" ]; then
    env -i TERM="$TERM" LESSSECURE=1 LESSCHARSET=utf-8 "$AB_LESS" -R -F -X <"$1" 3<&-
  else
    cat -- "$1"
  fi
}

# accept-aur: print the tracked files besides PKGBUILD; AB_SEEN[file] = sha256 of what was put into the full view
ab_show_files() { # base
  local d=$AB_DIR/src/$1 list mode f h size
  AB_SEEN=()
  list=$(ab_run git -C "$d" ls-files -s </dev/null 2>/dev/null) || return 1
  while IFS=$' \t' read -r -u 4 mode _ _ f; do
    case "$f" in PKGBUILD|'') continue ;; esac
    ab_head "--- $1/$(ab_clean "$f") ---"
    if [ "$mode" = 120000 ]; then echo "(symbolic link: not shown)"; continue; fi
    size=$(ab_run stat -c %s -- "$d/$f" </dev/null 2>/dev/null) || return 1
    h=$(ab_run sha256sum < /dev/null -- "$d/$f" 2>/dev/null) || return 1
    h=${h%% *}
    if [ "$(ab_run cat -- "$d/$f" </dev/null | LC_ALL=C tr -d '\000' | sha256sum | cut -d' ' -f1)" != "$h" ]; then
      echo "(binary file, $size bytes, sha256 $h: its content cannot be reviewed here)"
      AB_SEEN[$f]=bin:$h
    elif [ "$size" -gt 262144 ]; then
      echo "(too large to show: $size bytes)"
    else
      ab_run cat -- "$d/$f" </dev/null | ab_text | ab_paint "$f"
      AB_SEEN[$f]=$h
    fi
  done 4<<<"$list"
  return 0
}

# the install scripts the facts name, whole (they run as root)
ab_show_install() { # base facts
  local f
  while IFS= read -r f; do
    [ -n "$f" ] && [ -n "${AB_SEEN[$f]-}" ] || continue   # not shown by ab_show_files: ab_facts_shown refuses it
    ab_head "--- $1/$(ab_clean "$f") (install script, runs as root) ---"
    ab_run cat -- "$AB_DIR/src/$1/$f" </dev/null | ab_text | ab_paint "$f"
  done < <(sed -nE 's/^i:([^:]+):.*/\1/p' <<<"$2")
}

# 1 = the facts record an .install or local file that was not on the screen as it is now (names on stdout)
ab_facts_shown() { # facts
  local kind f h bad=""
  while IFS=: read -r kind f h; do
    case "$kind" in
      i) [ "${AB_SEEN[$f]-}" = "$h" ] || bad+=" $f" ;;
      p) [ "${AB_SEEN[$f]-}" = "$h" ] || [ "${AB_SEEN[$f]-}" = "bin:$h" ] || bad+=" $f" ;;
    esac
  done <<<"$1"
  [ -z "$bad" ] || { echo "${bad# }"; return 1; }
}

ab_already_accepted() { # base maintainer commit
  local rec f
  rec=$(ab_rec_get "$1") || return 1
  grep -qxF -- 'z:recipe-static-v1' <<<"$rec" && [ "$(sed -n 's/^c://p' <<<"$rec" | head -n 1)" = "$3" ] || return 1
  f=$(ab_facts "$1") || return 1
  ab_gate "$1" "$2" "$f" >/dev/null && ab_gate_recipe "$rec" "$f" >/dev/null
}

# 2. why is (or is not) a package built? Read only: nothing in the state is written.
# the AUR tab shows the last service run: after accept or retry the row says so at once. Its details are dropped,
# they describe the state before. cp -p keeps the group that lets the viewer read the file.
ab_status_mark() { # base reason
  local f=${STATE_DIR:-}/ab-status.tsv n
  [ -n "${STATE_DIR:-}" ] && [ -f "$f" ] && cp -p -- "$f" "$f.tmp" || return 0
  while IFS= read -r n; do
    [[ ! $n =~ $AB_NAME_RE ]] || rm -f -- "$STATE_DIR/ab-$n.status"
  done < <(B=$1 awk -F'\t' '$2 == ENVIRON["B"] { print $1 }' "$f")
  B=$1 R=$2 awk -F'\t' -v OFS='\t' '$2 == ENVIRON["B"] { $5 = "note"; $6 = ENVIRON["R"]; NF = 6 } { print }' \
    "$f" > "$f.tmp" && mv -f -- "$f.tmp" "$f"
  return 0
}

ab_status() { # [name ...]
  local -a names=("$@")
  local n base inst rec c t h left url head f="${STATE_DIR:-}/ab-refused.log"
  if [ "${#names[@]}" = 0 ]; then
    while read -r n _; do
      [[ $n =~ $AB_NAME_RE ]] || continue
      if ab_listed "$n"; then names+=("$n"); fi
    done < <(pacman -Qm 2>/dev/null)
  fi
  [ "${#names[@]}" -gt 0 ] || { cinfo "No installed package is checked to be built"; return 0; }
  for n in "${names[@]}"; do
    [[ $n =~ $AB_NAME_RE ]] && inst=$(pacman -Q -- "$n" 2>/dev/null | awk '{print $2}') && [ -n "$inst" ] ||
      { cerr "not an installed package: $(ab_clean "$n")"; return 1; }
    base=$(ab_base_of "$n")
    printf '\n%s (%s)\n  installed:        %s\n' "$n" "$base" "$inst"
    local AAU_AB_MODE
    ab_mode_set "$n"
    printf '  mode:             %s, source %s, auto-build %s\n' "$AAU_AB_MODE" "$(ab_src)" \
      "$([ "${AAU_AB:-0}" = 1 ] && echo on || echo off)"
    ab_listed "$n" || echo "  list:             BUILD is not checked in Packages"
    if ab_lr_has "$n"; then
      printf '  package:          local, folder %s%s\n' "$(ab_clean "$(ab_lr_dir "$n")")" \
        "$(ab_lr_want "$n" || echo ' (built in strict mode only)')"
      printf '  local review:     %s\n' "$(ab_rec_get ".local-$n" >/dev/null && echo recorded || echo "none (aau --accept-aur $n)")"
    else
      ! ab_known_local "$n" || echo "  package:          local (built on this machine): the auto-build leaves it alone"
    fi
    rec=$(ab_rec_get "$base") || rec=""
    c=$(sed -n 's/^c://p' <<<"$rec" | head -n 1)
    printf '  accepted commit:  %s\n' "${c:-none (no baseline)}"
    if [ "${AB_OFFLINE:-0}" != 1 ]; then
      h=$(ab_run timeout 60 git ls-remote "$(ab_url)/$base.git" HEAD </dev/null 2>/dev/null | awk '$2 == "HEAD" { print $1; exit }')
      printf '  recipe HEAD:      %s\n' "${h:-unknown}"
    fi
    url=$(sed -nE 's/^u:[^:]*:([^:]+::)?git\+(https:\/\/[^# ]+).*/\2/p' <<<"$rec" | head -n 1)
    if [ "${AB_OFFLINE:-0}" != 1 ] && [[ $url =~ ^https://[A-Za-z0-9.-]+/[A-Za-z0-9._/+~@-]+$ ]]; then
      head=$(ab_run timeout 60 git ls-remote "$url" HEAD </dev/null 2>/dev/null | head -n 1 | cut -f1)
      printf '  upstream HEAD:    %s\n' "${head:-unknown}"
    fi
    h=""; left=""
    [ -f "$AB_STATE/.seen-$base" ] && read -r h left < "$AB_STATE/.seen-$base"
    if [[ $left =~ ^[0-9]{1,12}$ ]]; then
      left=$(( left + 10#${AAU_AB_DAYS:-3} * 86400 - $(date +%s) ))
      [ "$left" -gt 0 ] || left=0
      printf '  recipe cooldown:  %s h left (%s, first seen by the service; a later commit date makes it longer)\n' \
        "$(( (left + 3599) / 3600 ))" "${h:0:12}"
    fi
    if [ -f "$AB_STATE/.hist-$base" ]; then
      left=$(( $(date +%s) - 10#${AAU_AB_DAYS:-3} * 86400 ))
      h=$(awk -v c="$left" '$2 <= c { h = $1 } END { print h }' "$AB_STATE/.hist-$base")
      if [ -n "$h" ]; then printf '  upstream ripe:    %s (old enough; checked again before a build)\n' "${h:0:12}"
      else
        t=$(awk 'NR == 1 { print $2 }' "$AB_STATE/.hist-$base")
        [[ $t =~ ^[0-9]{1,12}$ ]] && printf '  upstream ripe:    none yet, first in %s h\n' "$(( (t - left + 3599) / 3600 ))"
      fi
    fi
    t=$(cat -- "$AB_STATE/.fail-$base" 2>/dev/null); left=0
    [[ $t =~ ^[0-9]{1,12}$ ]] && left=$(( t + 21600 - $(date +%s) ))
    if [ "$left" -gt 0 ]; then printf '  failed build:     blocked for %s min (aau --ab-retry %s)\n' "$(( (left + 59) / 60 ))" "$n"; fi
    if ab_reviewed_ok "$n"; then echo "  manual review:    waiting to be taken over by the next service round"; fi
    h=$(N=$n awk -F'\t' '$2 == ENVIRON["N"] { l = $1 "  " $3 } END { print l }' "$f" 2>/dev/null)
    printf '  last refusal:     %s\n' "${h:-none}"
    if [ -f "${STATE_DIR:-}/ab-$n.confdiff" ]; then
      echo "  config diff of the last config refusal:"
      sed 's/^/    /' "$STATE_DIR/ab-$n.confdiff"
    fi
  done
}

# 4. forget the 6 h pause after a failed or refused build. Cooldown and gates are untouched.
ab_retry() { # name ...
  local n base
  [ "$#" -gt 0 ] || { cerr "usage: aau --ab-retry PACKAGE ..."; return 1; }
  for n in "$@"; do
    [[ $n =~ $AB_NAME_RE ]] && pacman -Q -- "$n" >/dev/null 2>&1 ||
      { cerr "not an installed package: $(ab_clean "$n")"; return 1; }
    base=$(ab_base_of "$n")
    # also when the pause is over already and the AUR tab still says "failed"
    if [ -e "$AB_STATE/.fail-$base" ] || N=$n awk -F'\t' \
        '$1 == ENVIRON["N"] && $5 == "note" && $6 ~ /failed|build time limit|no matching package/ { f = 1 }
         END { exit !f }' "${STATE_DIR:-}/ab-status.tsv" 2>/dev/null; then
      rm -f -- "$AB_STATE/.fail-$base" || return 1
      ab_status_mark "$base" "retry allowed: waits for the service"
    fi
    cinfo "$n: the next service round may try again (cooldown and all checks still apply)"
  done
}

# accept-aur: what changed since the accepted recipe (git only: nothing of the new recipe is run)
ab_show_changes() { # base commit
  local d=$AB_DIR/src/$1 old out
  AB_DIFF_FULL=0
  old=$(ab_rec_get "$1" 2>/dev/null | sed -n 's/^c://p' | head -n 1)
  [[ $old =~ ^[0-9a-f]{40,64}$ ]] || return 0   # first review: nothing to compare with
  printf '\n=== %s: changes since the accepted recipe (%s -> %s) ===\n' "$1" "${old:0:12}" "${2:0:12}"
  [ "$old" != "$2" ] || { echo "(the same commit: no file changed)"; return 0; }
  # the AUR clone is shallow: fetch the history only when the accepted commit is missing
  ab_run git -C "$d" cat-file -e "$old^{commit}" </dev/null >/dev/null 2>&1 ||
    ab_run timeout 120 git -C "$d" fetch -q --unshallow </dev/null >/dev/null 2>&1
  if ! out=$(ab_run git -C "$d" diff --text --no-color --no-ext-diff --no-textconv "$old" "$2" -- </dev/null 2>/dev/null); then
    echo "(the accepted commit is not in the history: review the whole recipe)"
    return 0
  fi
  printf '%s\n' "$out" | sed -n '1,400p' | ab_text | ab_color_diff
  if [ "$(printf '%s\n' "$out" | wc -l)" -le 400 ]; then AB_DIFF_FULL=1
  else echo "(diff cut after 400 lines: read the whole recipe)"; fi
  return 0
}

# the changes of a refused recipe, for key d of the AUR tab (written while the clone is still there)
ab_recipe_diff_save() { # pkgname base commit maintainer
  local out who changed=0
  [[ $1 =~ $AB_NAME_RE ]] && [ -n "${STATE_DIR:-}" ] && [ -d "$STATE_DIR" ] || return 0
  rm -f -- "$STATE_DIR/ab-$1.recipediff"
  out=$(ab_show_changes "$2" "$3")
  who=$(AB_COLOR=0 ab_maint_line "$2" "$4") || changed=1
  # a new maintainer is worth showing even when there is no recipe diff
  [ -z "$out" ] && [ "$changed" = 0 ] || printf '%s\n' "$who" ${out:+"$out"} > "$STATE_DIR/ab-$1.recipediff"
  return 0
}

# 0 = a binary file of the recipe differs from the accepted one (a diff cannot show that)
ab_binary_changed() { # base commit
  local f old
  old=$(ab_rec_get "$1" 2>/dev/null | sed -n 's/^c://p' | head -n 1)
  for f in "${!AB_SEEN[@]}"; do
    [[ ${AB_SEEN[$f]} == bin:* ]] || continue
    ab_run git -C "$AB_DIR/src/$1" diff --quiet --no-ext-diff --no-textconv "$old" "$2" -- ":(literal)$f" \
      </dev/null >/dev/null 2>&1 || return 0
  done
  return 1
}

# accept-aur: who maintains the package now, against the record; 1 = it changed. "-" = nobody (orphaned)
ab_maint_line() { # base maintainer
  local old now=$2 rc=0 text
  old=$(ab_rec_get "$1" 2>/dev/null | sed -n 's/^m://p' | head -n 1)
  [ "$now" != - ] || now="none (orphaned)"
  if [ -z "$old" ]; then text="maintainer: $now (nothing recorded to compare with)"
  elif [ "$old" = "$2" ]; then text="maintainer: $now (same as recorded)"
  else
    [ "$old" != - ] || old="none (orphaned)"
    text="!!! MAINTAINER CHANGED: $(ab_clean "$old") -> $now"; rc=1
  fi
  if [ "$rc" = 1 ] && [ "$AB_COLOR" = 1 ]; then printf '\033[1;31m%s\033[0m\n' "$text"; else printf '%s\n' "$text"; fi
  return "$rc"
}

# accept-aur: show one recipe and ask; 0 = yes, 1 = no, 2 = no answer (EOF), 3 = it could not be shown.
# The diff comes first. The whole recipe is shown unasked unless the diff holds every change.
ab_review() { # base commit recipe maintainer facts
  local base=$1 c=$2 full=$AB_VIEW/full diff=$AB_VIEW/diff brief=0 keys="" answer who changed=0
  AB_COLOR=0
  if ab_tty && [ -z "${NO_COLOR:-}" ]; then AB_COLOR=1; fi
  who=$(ab_maint_line "$base" "$4") || changed=1
  {
    printf '%s\n' "$who"
    ab_head "--- $base/PKGBUILD ($c) ---"
    printf '%s' "$3" | ab_text | ab_paint PKGBUILD
    ab_show_files "$base" || return 3
    AB_SEEN[PKGBUILD]=$(printf '%s' "$3" | sha256sum | cut -d' ' -f1)
  } >"$full" || return 3   # no pipe: AB_SEEN must stay in this shell
  ab_show_changes "$base" "$c" >"$diff"
  if [ -s "$diff" ] && [ "$AB_DIFF_FULL" = 1 ] && ! ab_binary_changed "$base" "$c"; then brief=1; fi
  if [ -s "$diff" ]; then
    echo "(compared with the recorded recipe; the service may have recorded it without you reading it)" >>"$diff"
    # with the diff alone, an unchanged install script would be approved without having been on the screen
    { printf '%s\n' "$who"; [ "$brief" != 1 ] || ab_show_install "$base" "${5:-}"; cat -- "$diff"; } >"$diff.new" &&
      mv -f -- "$diff.new" "$diff" || return 3
    ab_page "$diff"
  fi
  if ab_tty; then
    [ "$brief" = 1 ] || ab_page "$full"
    keys=" (p = whole recipe$([ ! -s "$diff" ] || printf ', d = diff'))"
  else
    cat -- "$full"
  fi
  while :; do
    [ "$changed" = 0 ] || printf '\n%s' "$who"   # again next to the question: less may have scrolled it away
    printf '\nAccept the AUR recipe for %s? [y/N]%s ' "$base" "$keys"
    IFS= read -r answer || return 2
    case "${answer,,}" in
      y|yes) return 0 ;;
      p) ab_page "$full" ;;
      d) if [ -s "$diff" ]; then ab_page "$diff"; else echo "(no diff for this recipe)"; fi ;;
      *) return 1 ;;
    esac
  done
}

# ---- local packages (aau --local-add) in the auto-build: strict mode only, and only a recipe you accepted.
# The folder belongs to the user, so every program of that account can change it. Root therefore keeps the hashes of
# the accepted files (.local-<name>); the service reads each file WITH THE RIGHTS OF THE USER, compares it before
# anything of the recipe runs, and builds a copy in the sandbox (which cannot see /home). The upstream source code
# is not reviewed, as with -git.
AB_LOCAL_CONF=/etc/aau/local-packages   # fixed: root trusts this file (client.sh: LP_CONF)
AB_LR_MAX=262144                        # largest recipe file that can be shown for review
AB_LR_NAME_RE='^[A-Za-z0-9_+][A-Za-z0-9@._+-]*$'

ab_lr_dir() { awk -v n="$1" '$1 == n { sub(/^[^ ]+ +/, ""); print; exit }' "$AB_LOCAL_CONF" 2>/dev/null; }

# 0 = a package with a folder that did not come from the AUR
ab_lr_has() {
  [ -n "$(ab_lr_dir "$1")" ] && [ "$(aur_seen_read | awk -v n="$1" '$2 == n { print $1; exit }')" != aur ]
}
# 0 = the auto-build takes care of it
ab_lr_want() {
  ab_lr_has "$1" && ab_listed "$1" && ( ab_mode_set "$1"; [ "$AAU_AB_MODE" = strict ] )
}

# one file of the folder -> $3 (a file of root). Never read with the rights of root: a link there could point anywhere.
ab_lr_read() { # directory name target
  [ "$(id -u)" != 0 ] || [ -n "${RUSER:-}" ] || return 1
  [[ $2 =~ $AB_LR_NAME_RE ]] || return 1
  as_user sh -c '[ -d "$1" ] && [ -O "$1" ] && [ -f "$2" ] && [ ! -L "$2" ] && [ -O "$2" ] && exec head -c "$3" -- "$2"' \
    _ "$1" "$1/$2" "$((AB_LR_MAX + 1))" </dev/null >"$3" 2>/dev/null || return 1
  [ "$(wc -c <"$3")" -le "$AB_LR_MAX" ]
}

ab_lr_put() { # base name   (content on stdin)
  ab_run -n sh -c 'mkdir -p -- "$1" && cat > "$1/$2"' _ "$AB_DIR/src/$1" "$2" >/dev/null 2>&1
}

# Run the top level of the PKGBUILD in the sandbox. During discovery, makepkg
# must let us read install/changelog declarations before we can copy those files.
ab_lr_srcinfo() { # base [lint: 0 for discovery, 1 to validate the staged files]
  ab_run -n bash -c 'cd "$1" && export MAKEPKG_LINT_PKGBUILD="$2" &&
    exec timeout 60 makepkg --printsrcinfo' _ "$AB_DIR/src/$1" "${2:-1}" </dev/null
}

# add .SRCINFO and make the copy a git repository: from here on it is checked like a strict AUR recipe
ab_lr_commit() { # base srcinfo
  printf '%s\n' "$2" | ab_lr_put "$1" .SRCINFO || return 1
  ab_run -n sh -c 'cd "$1" && git init -q && git add -A -f &&
    git -c user.name=aau -c user.email=aau@localhost -c commit.gpgsign=false commit -qm recipe && git rev-parse HEAD' \
    _ "$AB_DIR/src/$1" </dev/null 2>/dev/null
}

# values of one .SRCINFO key, the variant for this CPU included
ab_lr_values() { # key srcinfo
  awk -v k="$1" -v a="$1_$(uname -m)" '{ sub(/^[[:space:]]+/, "") }
    $2 == "=" && ($1 == k || $1 == a) { print substr($0, index($0, " = ") + 3) }' <<<"$2"
}
ab_lr_version() {
  awk '{ sub(/^[[:space:]]+/, "") } $1 == "pkgver" { v = $3 } $1 == "pkgrel" { r = $3 } $1 == "epoch" { e = $3 ":" }
       $1 == "pkgname" { exit } END { print e v "-" r }' <<<"$1"
}
# git sources that can move (not pinned to a commit or a tag)
ab_lr_moving() { ab_lr_values source "$1" | grep -E '^([^/:]+::)?git\+https://[^#]+(#branch=.*)?$'; }

# Which files of the folder belong to the recipe -> one name per line; 1 = not usable (reason on stdout)
ab_lr_files() { # srcinfo
  local s
  echo PKGBUILD
  while IFS= read -r s; do
    [ -n "$s" ] || continue
    if [[ $s == *://* ]]; then
      [[ $s =~ ^([^/:]+::)?(git\+)?https:// ]] || { echo "source is neither https nor a file of the folder: $(ab_clean "$s")"; return 1; }
    else
      [[ $s =~ $AB_LR_NAME_RE ]] || { echo "unusual file name: $(ab_clean "$s")"; return 1; }
      echo "$s"
    fi
  done < <(ab_lr_values source "$1")
  while IFS= read -r s; do
    [ -n "$s" ] || continue
    [[ $s =~ $AB_LR_NAME_RE ]] || { echo "unusual file name: $(ab_clean "$s")"; return 1; }
    echo "$s"
  done < <(ab_lr_values install "$1"; ab_lr_values changelog "$1")
  [ "$(ab_lr_moving "$1" | grep -c .)" -le 1 ] || { echo "more than one git source that can move"; return 1; }
}

# The accepted recipe, copied into the sandbox from the folder and compared. 0 = identical (AB_COMMIT, AB_FACTS,
# AB_LR_INFO); 1 = not accepted or changed (AB_WHY); 2 = could not check (AB_WHY)
# is the second PKGBUILD only what makepkg makes of the first one after pkgver(): a new pkgver and pkgrel=1?
ab_lr_bumped() { # accepted-PKGBUILD new-PKGBUILD
  local v
  grep -qE '^[[:space:]]*(function[[:space:]]+)?pkgver[[:space:]]*\(\)' "$1" 2>/dev/null || return 1
  v=$(sed -n 's/^pkgver=\(.*\)$/\1/p' "$2")
  [[ $v =~ ^[A-Za-z0-9._+~]+$ ]] || return 1
  sed "s/^pkgver=[^ ]*/pkgver=$v/; s/^pkgrel=[^ ]*/pkgrel=1/" "$1" | cmp -s - "$2"
}
ab_lr_stage() { # name base
  local n=$1 base=$2 dir rec tmp f want have info rc=0 bumped=0 old=$AB_STATE/.lcopy-$1/PKGBUILD
  AB_WHY=""; AB_COMMIT=""; AB_FACTS=""; AB_LR_INFO=""
  dir=$(ab_lr_dir "$n")
  rec=$(ab_rec_get ".local-$n") || { AB_WHY="local recipe: not reviewed yet (aau --accept-aur $n)"; return 1; }
  [ "$(sed -n 's/^m://p' <<<"$rec" | head -n 1)" = "$dir" ] ||
    { AB_WHY="local recipe: the folder changed since your review (aau --accept-aur $n)"; return 1; }
  tmp=$(mktemp) || { AB_WHY="no temporary file"; return 2; }
  while IFS=: read -r _ f want; do
    [ "$f" != .SRCINFO ] || continue
    if ! ab_lr_read "$dir" "$f" "$tmp"; then
      AB_WHY="local recipe changed since your review: $f is missing or not a file of yours (aau --accept-aur $n)"; rc=1; break
    fi
    have=$(sha256sum <"$tmp" | cut -d' ' -f1)
    if [ "$have" != "$want" ]; then
      # your own makepkg run wrote the new pkgver into the PKGBUILD: nothing to review
      if [ "$f" = PKGBUILD ] && [ "$(sha256sum 2>/dev/null <"$old" | cut -d' ' -f1)" = "$want" ] && ab_lr_bumped "$old" "$tmp"
      then bumped=1
      else AB_WHY="local recipe changed since your review: $f (aau --accept-aur $n)"; rc=1; break; fi
    fi
    ab_lr_put "$base" "$f" <"$tmp" || { AB_WHY="could not copy the recipe"; rc=2; break; }
  done < <(grep '^p:' <<<"$rec")
  rm -f -- "$tmp"
  [ "$rc" = 0 ] || return "$rc"
  info=$(ab_lr_srcinfo "$base" 2>/dev/null) && [ -n "$info" ] || { AB_WHY="could not read the recipe metadata"; return 2; }
  AB_COMMIT=$(ab_lr_commit "$base" "$info") && [[ $AB_COMMIT =~ ^[0-9a-f]{40,64}$ ]] ||
    { AB_WHY="could not copy the recipe"; return 2; }
  AB_FACTS=$(ab_facts "$base") || { AB_WHY="could not read the recipe"; return 2; }
  if ! ab_recipe_same "$rec" "$AB_FACTS"; then
    # the same checksums and, apart from the version, the same .SRCINFO and files: record it as the accepted one
    [ "$bumped" = 1 ] && ab_recipe_bump "$rec" "$AB_FACTS" && [ "$(grep '^k:' <<<"$rec")" = "$(grep '^k:' <<<"$AB_FACTS")" ] ||
      { AB_WHY="local recipe changed since your review (aau --accept-aur $n)"; return 1; }
    ab_rec_put ".local-$n" "$AB_COMMIT" "$dir" <<<"$AB_FACTS" && cat -- "$AB_DIR/src/$base/PKGBUILD" >"$old" ||
      { AB_WHY="could not record the new pkgver"; return 2; }
  fi
  AB_LR_INFO=$info
}

# hashes, as recorded at your review, of the files that the recipe names as install script
ab_lr_install() { # name srcinfo
  local rec f
  rec=$(ab_rec_get ".local-$1") || return 0
  while IFS= read -r f; do
    [ -z "$f" ] || awk -F: -v f="$f" '$1 == "p" && $2 == f { printf "%s ", $3 }' <<<"$rec"
  done < <(ab_lr_values install "$2")
}

# the upstream commit of a package that pacman installed: the next build needs a newer one
ab_lr_done() { # name
  [ ! -f "$AB_STATE/.ltry-$1" ] || mv -f -- "$AB_STATE/.ltry-$1" "$AB_STATE/.ldone-$1"
}

# A changed recipe with nothing to build is a review that waits, not a refused build. The changed recipe is not run:
# only literal epoch/pkgver/pkgrel lines are read. Anything less certain (a computed or repeated assignment, pkgver(),
# a git source, a rebuild for changed libraries) = 1, and the refusal stays.
ab_lr_idle() { # name installed-version
  local tmp ver=""
  [ -z "${NEEDRB[$1]-}" ] || return 1
  tmp=$(mktemp) || return 1
  if ab_lr_read "$(ab_lr_dir "$1")" PKGBUILD "$tmp"; then
    ver=$(awk '
      /^[[:space:]]*#/ { next }
      /git\+|pkgver[[:space:]]*\(\)/ { bad = 1 }
      /(^|[;&|{(]|[[:space:]])(epoch|pkgver|pkgrel)\+?=/ {
        if ($0 !~ /^(epoch|pkgver|pkgrel)=["\047]?[A-Za-z0-9._+]+["\047]?[[:space:]]*(#.*)?$/) { bad = 1; next }
        k = substr($0, 1, index($0, "=") - 1); v = substr($0, index($0, "=") + 1)
        sub(/[[:space:]]*(#.*)?$/, "", v); gsub(/["\047]/, "", v)
        if (k in val) bad = 1
        val[k] = v
      }
      END {
        if (bad || !("pkgver" in val) || !("pkgrel" in val)) exit 1
        print ("epoch" in val ? val["epoch"] ":" : "") val["pkgver"] "-" val["pkgrel"]
      }' "$tmp") || ver=""
  fi
  rm -f -- "$tmp"
  [[ $ver =~ $AB_VER_RE ]] && [ "$(vercmp "$ver" "$2")" -le 0 ]
}

# one local package in a service round; uses NEEDRB, seen and AB_FILES of step_autobuild_run.
# rc: 0 = go on, 2 = stop the round (machine busy), other = update_preflight stopped the run
ab_lr_round() { # name
  local n=$1 base inst newer ver outputs moving="" why="" pf bok before dyn=0 head=""
  local AB_INSTALL_OK=""
  local AAU_AB_MODE=strict
  base=$(ab_base_of "$n")
  [ -z "${seen[$base]-}" ] || return 0   # the AUR loop has this base already
  inst=$(pacman -Q -- "$n" 2>/dev/null | awk '{print $2}')
  [ -n "$inst" ] || return 0
  ab_home_reset || { cerr "could not reset the AUR build directory"; return 1; }
  AB_ISVCS=0; AB_UPHEAD=""; AB_UPURL=""; AB_UPDIR=""; AB_PIN=""; AB_REBUILD=0; AB_READY=""
  ab_lr_stage "$n" "$base"
  case $? in
    0) ;;
    1) if ab_rec_get ".local-$n" >/dev/null &&
          ! { [[ $AB_WHY == "local recipe changed since your review"* ]] && ab_lr_idle "$n" "$inst"; }; then
         ab_refuse "$n" "$AB_WHY"
       else cinfo "-> AUR auto-build: $n: $AB_WHY"; ab_note "$n: $AB_WHY"; fi
       return 0 ;;
    *) cinfo "-> AUR auto-build: $n not checked ($AB_WHY)"; ab_note "$n: $AB_WHY"; return 0 ;;
  esac
  if ! outputs=$(ab_output_names "$AB_LR_INFO" "$base") || ! grep -qxF -- "$n" <<<"$outputs"; then
    ab_refuse "$n" "cannot verify the declared packages of $base"
    return 0
  fi
  ab_st "$n" ok "accepted recipe, unreviewed source"
  ver=$(ab_lr_version "$AB_LR_INFO")
  [[ $ver =~ $AB_VER_RE ]] || { ab_note "$n: unusable version in the PKGBUILD"; return 0; }
  # pkgver() rewrites the version during the build: the literal one says nothing
  ! grep -qE '^[[:space:]]*(function[[:space:]]+)?pkgver[[:space:]]*\(\)' "$AB_DIR/src/$base/PKGBUILD" || dyn=1
  newer=0; [ "$dyn" = 1 ] || newer=$(vercmp "$ver" "$inst")
  [ "$newer" -le 0 ] || why="version $ver"
  [ -z "${NEEDRB[$n]-}" ] || why=${why:-"linked against changed libraries"}
  moving=$(ab_lr_moving "$AB_LR_INFO")
  if [ -n "$moving" ]; then
    if ! ab_vcs_compare "$inst" 1 "source = $moving"; then
      cinfo "-> AUR auto-build: $n not checked ($AB_WHY)"; ab_note "$n: $AB_WHY"; return 0
    fi
    [ -z "$why" ] || AB_REBUILD=1   # there is a reason to build: the installed commit may be used again
    if ! ab_vcs_age "$base" "$n"; then
      cinfo "-> AUR auto-build: $n: $AB_WHY"
      # nothing ripe at all is noted; an up to date build with younger commits only records when they are ripe
      if [ -n "$AB_READY" ]; then
        [[ $AB_WHY != "no upstream commit"* ]] || ab_note "$n: $AB_WHY"
        AB_UNTIL[$n]=$AB_READY
      fi
      return 0
    fi
    head=$AB_UPHEAD
    if [ "$head" != "$(cat -- "$AB_STATE/.ldone-$n" 2>/dev/null)" ]; then
      local hex; hex=$(ab_hex_of "$inst")
      { [ -n "$hex" ] && [[ $head == "$hex"* ]]; } || why=${why:-"upstream commit ${head:0:7}"}
    fi
  fi
  [ -n "$why" ] || { cinfo "-> AUR auto-build: $n is up to date (local, installed $inst)"; return 0; }
  if held_match "$n" "$ver" || { [ -n "$head" ] && held_commit "$n" "$head"; }; then
    cinfo "-> AUR auto-build: $n held after undo (release: aau --unhold $n)"
    ab_st "$n" note "held after undo"; return 0
  fi
  if ab_held_ok "$n"; then ab_note "$n: the built package waits for you (aau --accept-build $n)"; return 0; fi
  local ff; ff=$(cat -- "$AB_STATE/.fail-$base" 2>/dev/null); [[ $ff =~ ^[0-9]{1,12}$ ]] || ff=0
  [ $(( $(date +%s) - ff )) -ge 21600 ] || { ab_note "$n: $(ab_fail_why "$n")"; return 0; }
  if ab_gate_wait; then
    cinfo "-> AUR auto-build: waiting ($AB_WHY); $n is built when the machine is quiet (next look in ${AAU_AB_RETRY:-5} min)"
    st ab_wait 1
    ab_st "$n" note "waiting for a quiet machine: $AB_WHY"
    return 2
  fi
  if [ "${AAU_AB_SCAN:-1}" = 1 ] && ! ab_scan_ignored "$n" && ! ab_scan_missing "$n"; then
    local sc=0
    ab_run timeout 180 aur-scan check --no-deps --no-confirm --fail-on high --local "$AB_DIR/src/$base" \
      </dev/null >"$STATE_DIR/ab-scan-$base.log" 2>&1 || sc=$?
    if [ "$sc" != 0 ]; then
      # a timeout or a scanner without --local is no finding about the package (as for the AUR ones)
      if [ "$sc" = 124 ]; then ab_note "$n: aur-scan timed out (checked again next round)"
      elif grep -qF -- "unexpected argument '--local'" "$STATE_DIR/ab-scan-$base.log" 2>/dev/null; then
        ab_note "$n: this aur-scan cannot scan local files: update aur-scanner"
      else ab_refuse "$n" "aur-scan did not pass (log: $STATE_DIR/ab-scan-$base.log)"; fi
      return 0
    fi
  fi
  update_preflight; pf=$?
  [ "$pf" = 0 ] || return "$pf"
  if ! ab_deps "$base"; then ab_note "$n: $AB_WHY"; return 0; fi
  cinfo "-> AUR auto-build: building $base, local recipe ($why)"
  rm -f -- "$AB_STATE/.ltry-$n"
  [ "$dyn" != 1 ] || AB_ISVCS=1   # accept the pkgver/pkgrel rewrite of makepkg
  rm -f -- "$STATE_DIR/ab-$n.confdiff"
  AB_REFUSED=0; AB_REPORTED=0; AB_FAILVER="$ver ${head:0:7}"; ab_build "$base"; bok=$?
  ab_showlog "$base" "$bok"
  if [ "$bok" != 0 ]; then
    [ "${AB_REFUSED:-0}" = 1 ] || ab_note "$n: build failed (log ab-$base.log)"
    date +%s > "$AB_STATE/.fail-$base"
    return 0
  fi
  [ -z "$head" ] || printf '%s\n' "$head" > "$AB_STATE/.ltry-$n"
  # a build for a new commit or new libraries may keep the version; a kept package records no AUR baseline
  [ "$newer" -gt 0 ] || AB_REBUILD=1
  AB_ISVCS=0; AB_FACTS=""; AB_COMMIT=""; AB_UPURL=""; AB_UPHEAD=""
  before=${#AB_FILES[@]}
  [ "$dyn" != 1 ] || ver=$inst
  AB_INSTALL_OK=$(ab_lr_install "$n" "$AB_LR_INFO")
  ab_collect "$base" "$ver" "$outputs"
  if [ "${#AB_FILES[@]}" = "$before" ]; then
    [ "${AB_REFUSED:-0}" = 1 ] || [ "${AB_REPORTED:-0}" = 1 ] || ab_note "$n: the build produced no matching package"
    date +%s > "$AB_STATE/.fail-$base"
  else
    seen[$base]=$n
  fi
  return 0
}

# aau --accept-aur for a local package: show every file of the recipe, ask, record the hashes. 0 = accepted or
# skipped, 1 = error
ab_lr_accept() { # name
  local n=$1 dir info files base f tmp full facts c answer old bad="" why err checked show o ask="Accept the local recipe of %s?"
  local AAU_AB_MODE=strict
  dir=$(ab_lr_dir "$n")
  ab_listed "$n" && ( ab_mode_set "$n"; [ "$AAU_AB_MODE" = strict ] ) ||
    { cerr "$n: a local package is auto-built in strict mode only (check it as strict in aau --config, then W)"; return 1; }
  base=$(ab_base_of "$n")
  tmp=$AB_VIEW/file; full=$AB_VIEW/full; err=$AB_VIEW/srcinfo.err
  ab_home_reset || { cerr "could not reset the AUR build directory"; return 1; }
  ab_lr_read "$dir" PKGBUILD "$tmp" && ab_lr_put "$base" PKGBUILD <"$tmp" ||
    { cerr "$n: no readable PKGBUILD of yours in $(ab_clean "$dir")"; return 1; }
  if ! info=$(ab_lr_srcinfo "$base" 0 2>"$err") || [ -z "$info" ]; then
    why=$(head -n 1 -- "$err" | news_clean)
    cerr "$n: could not read the PKGBUILD${why:+ ($why)}"
    return 1
  fi
  [ "$(awk '$1 == "pkgbase" { print $3; exit }' <<<"$info")" = "$base" ] &&
    awk -v n="$n" '$1 == "pkgname" && $3 == n { f = 1 } END { exit !f }' <<<"$info" ||
    { cerr "$n: the PKGBUILD does not build $n (pkgbase $base)"; return 1; }
  files=$(ab_lr_files "$info") || { cerr "$n: $(tail -n 1 <<<"$files")"; return 1; }
  files=$(LC_ALL=C sort -u <<<"$files")
  # a fresh copy: nothing the PKGBUILD may have written while it was read
  ab_home_reset || { cerr "could not reset the AUR build directory"; return 1; }
  while IFS= read -r f; do
    ab_lr_read "$dir" "$f" "$tmp" && ab_lr_put "$base" "$f" <"$tmp" ||
      { cerr "$n: cannot read $f (missing, a link, not yours or larger than $AB_LR_MAX bytes)"; return 1; }
    if [ -s "$tmp" ] && [ "$(LC_ALL=C tr -d '\000' <"$tmp" | wc -c)" != "$(wc -c <"$tmp")" ]; then
      cerr "$n: $f is a binary file, it cannot be reviewed"; return 1
    fi
  done <<<"$files"
  c=$(ab_lr_commit "$base" "$info") && [[ $c =~ ^[0-9a-f]{40,64}$ ]] || { cerr "$n: could not copy the recipe"; return 1; }
  ab_kill_all || { cerr "processes of $AB_USER survived, nothing was recorded"; return 1; }
  facts=$(ab_facts "$base") || { cerr "$n: could not inspect the recipe files"; return 1; }
  if ! checked=$(ab_lr_srcinfo "$base" 2>"$err") || [ -z "$checked" ]; then
    why=$(head -n 1 -- "$err" | news_clean)
    cerr "$n: could not validate the recipe${why:+ ($why)}"
    return 1
  fi
  ab_kill_all || { cerr "processes of $AB_USER survived, nothing was recorded"; return 1; }
  if [ "$checked" != "$info" ] || ! why=$(ab_facts "$base") || [ "$why" != "$facts" ]; then
    cerr "$n: the recipe or its metadata changed during validation"
    return 1
  fi
  AB_COLOR=0; if ab_tty && [ -z "${NO_COLOR:-}" ]; then AB_COLOR=1; fi
  old=$AB_STATE/.lcopy-$n
  : >"$AB_VIEW/diff"   # the changes alone, for d at the question
  {
    ab_head "$n: local recipe from $(ab_clean "$dir")"
    echo "The service will build exactly these files. The source code they download is NOT reviewed."
    while IFS= read -r f; do
      ab_run cat -- "$AB_DIR/src/$base/$f" </dev/null >"$tmp" 2>/dev/null || bad=$f
      [ "$(sha256sum <"$tmp" | cut -d' ' -f1)" = "$(awk -F: -v f="$f" '$1 == "p" && $2 == f { print $3 }' <<<"$facts")" ] || bad=$f
      o=$old/$f; [ -f "$o" ] || o=/dev/null   # a file that is new since the review
      if [ -d "$old" ] && { [ "$o" = /dev/null ] || ! cmp -s -- "$o" "$tmp"; }; then
        ab_head "=== $f: changes since your last review ==="
        diff -u --label "$f (accepted)" --label "$f (now)" -- "$o" "$tmp" | ab_text | ab_color_diff | tee -a "$AB_VIEW/diff"
      fi
      ab_head "--- $f ---"
      ab_text <"$tmp" | ab_paint "$f"
    done <<<"$files"
    for o in "$old"/* "$old"/.[!.]*; do   # files that the recipe no longer uses
      [ -f "$o" ] && ! grep -qxF -- "${o##*/}" <<<"$files" || continue
      diff -u --label "${o##*/} (accepted)" --label "${o##*/} (no longer used)" -- "$o" /dev/null |
        ab_text | ab_color_diff | tee -a "$AB_VIEW/diff"
    done
    if awk '{ sub(/^[[:space:]]+/, "") } /^[a-z0-9]+sums(_[a-z0-9_]+)? = SKIP$/ { f = 1 } END { exit !f }' <<<"$info"; then
      printf '\nNote: some sources have no checksum (SKIP).\n'
    fi
  } >"$full"
  [ -z "$bad" ] || { cerr "$n: could not show $bad"; return 1; }
  show=$full
  if [ "${AB_LR_GATE:-0}" = 1 ]; then
    ask="Accept the local recipe of %s and build it?"
    if [ -s "$AB_VIEW/diff" ]; then
      show=$AB_VIEW/short
      { ab_head "$n: changes since your last review"
        echo "The source code the recipe downloads is NOT reviewed."
        cat -- "$AB_VIEW/diff"; } >"$show"
    fi
  fi
  ab_page "$show"
  local keys=""
  if ab_tty; then keys=" (p = whole recipe$([ ! -s "$AB_VIEW/diff" ] || printf ', d = diff'))"; fi
  while :; do
    printf "\n$ask [y/N]%s " "$n" "$keys"
    IFS= read -r answer || { printf '\n'; cerr "review ended before a response was entered"; return 1; }
    case "${answer,,}" in
      y|yes) break ;;
      p) ab_page "$full" ;;
      d) if [ -s "$AB_VIEW/diff" ]; then ab_page "$AB_VIEW/diff"; else echo "(no diff for this recipe)"; fi ;;
      *) cinfo "Skipped local recipe: $n"; [ "${AB_LR_GATE:-0}" = 1 ] && return 3; return 0 ;;
    esac
  done
  why=$(ab_facts "$base") && [ "$why" = "$facts" ] || { cerr "$n: the files changed during the review"; return 1; }
  rm -rf -- "${old:?}" && install -d -m 700 -- "$old" || { cerr "$n: could not record the review"; return 1; }
  while IFS= read -r f; do
    ab_run cat -- "$AB_DIR/src/$base/$f" </dev/null >"$old/$f" 2>/dev/null
  done <<<"$files"
  ab_rec_put ".local-$n" "$c" "$dir" <<<"$facts" || { cerr "$n: could not record the review"; return 1; }
  rm -f -- "$AB_STATE/.fail-$base"
  printf 'local %s\n' "$n" > "$AB_VIEW/seen"; aur_seen_add "$AB_VIEW/seen"   # the first record of a name stays
  # with --gate you build it yourself right now: the row must not wait for the service ("" = the local state shows)
  why="recipe accepted: waits for the service"
  [ "${AB_LR_GATE:-0}" = 0 ] || why=""
  ab_status_mark "$base" "$why"
  cinfo "Accepted local recipe: $n"
}

ab_accept_aur() {
  if [ "${1:-}" = --no-color ]; then shift; local NO_COLOR=1; fi
  # --pending (aau-config): of the named packages, ask only about those that are not accepted as they are now
  local only_new=0
  if [ "${1:-}" = --pending ]; then shift; only_new=1; fi
  # --gate (aau --local-update): you see the changes alone, and a "no" is exit code 3: nothing is to be built
  local AB_LR_GATE=0
  if [ "${1:-}" = --gate ]; then shift; AB_LR_GATE=1; fi
  local AAU_AB_MODE=strict pending="" foreign n inst base aver maint rows batch c f vs info recipe answer
  local offset rc=0 accepted=0 review_ended=0 bad skipped=0 verdict before
  local -A AB_SEEN=()
  local -a candidates=()
  local -A installed=() selected=() found=() shown=()
  [ -d "$AB_DIR" ] && [ -d "$AB_STATE" ] && getent passwd "$AB_USER" >/dev/null ||
    { cerr "AUR build user or directories missing (run: aau --install)"; return 1; }

  foreign=$(pacman -Qm) || { [ -z "$foreign" ] || return 1; }
  while read -r n inst; do
    [[ $n =~ $AB_NAME_RE && $inst =~ $AB_VER_RE ]] && installed[$n]=$inst
  done <<<"$foreign"
  # local packages with a folder have their own review. Without names: those that need one
  local -a locals=() others=()
  if [ "$#" -gt 0 ]; then
    for n in "$@"; do
      if [[ $n =~ $AB_NAME_RE ]] && [ -n "${installed[$n]-}" ] && ab_lr_has "$n"; then locals+=("$n"); else others+=("$n"); fi
    done
  else
    for n in "${!installed[@]}"; do
      ab_lr_want "$n" || continue
      ab_home_reset || return 1
      ab_lr_stage "$n" "$(ab_base_of "$n")"; [ $? != 1 ] || locals+=("$n")
    done
  fi
  if [ "${#locals[@]}" -gt 0 ]; then
    AB_VIEW=$(mktemp -d) || { cerr "could not create a temporary directory"; return 1; }
    for n in "${locals[@]}"; do
      if [ "$only_new" = 1 ]; then
        ab_home_reset || return 1
        if ab_lr_stage "$n" "$(ab_base_of "$n")"; then
          ab_hint_put ".local-$n"
          [ "$AB_LR_GATE" = 0 ] || ab_status_mark "$(ab_base_of "$n")" ""   # an older "waits for the service"
          cinfo "$n: already accepted"; continue
        fi
      fi
      ab_lr_accept "$n" || rc=$?
    done
    rm -rf -- "$AB_VIEW"; AB_VIEW=""; AB_COLOR=0
    ab_home_reset || { cerr "could not reset the AUR build directory"; rc=1; }
    if [ "$#" -gt 0 ]; then
      [ "${#others[@]}" -gt 0 ] || return "$rc"
      set -- "${others[@]}"
    fi
  fi
  if [ "$#" -gt 0 ]; then
    for n in "$@"; do
      if [[ ! $n =~ $AB_NAME_RE ]] || [ -z "${installed[$n]-}" ]; then
        cerr "expected an installed foreign package: $(ab_clean "$n")"
        return 1
      fi
      selected[$n]=1
    done
  else
    have_user || { cerr "run aau --accept-aur as your normal user"; return 1; }
    pending=$(aur_update_list --devel) || { cerr "could not check for AUR updates (paru -Qua --devel)"; return 1; }
    while read -r n _; do
      [[ $n =~ $AB_NAME_RE ]] && [ -n "${installed[$n]-}" ] && selected[$n]=1
    done <<<"$pending"
  fi
  for n in "${!installed[@]}"; do
    ! ab_lr_has "$n" || continue
    if [ -n "${selected[$n]-}" ] || { [ "$#" = 0 ] && [[ $n == *-git ]] && ab_handles "$n"; }; then
      candidates+=("$n")
    fi
  done
  [ "${#candidates[@]}" -gt 0 ] || { cinfo "No pending AUR updates to review"; return 0; }

  AB_VIEW=$(mktemp -d) || { cerr "could not create a temporary directory"; return 1; }
  rows=""
  for ((offset = 0; offset < ${#candidates[@]}; offset += 50)); do
    batch=$(ab_rpc_info "${candidates[@]:offset:50}") || { rm -rf -- "$AB_VIEW"; cerr "could not read AUR package metadata"; return 1; }
    rows+="$batch"$'\n'
  done
  while IFS=$'\t' read -r -u 3 n base aver maint; do
    [[ $n =~ $AB_NAME_RE && $base =~ $AB_NAME_RE && $aver =~ $AB_VER_RE ]] || continue
    [ -n "${installed[$n]-}" ] || continue
    found[$n]=1
    [ -z "${shown[$base]-}" ] || continue
    [[ $maint =~ ^[A-Za-z0-9._-]+$ ]] || maint="?"
    ab_home_reset || { cerr "could not reset the AUR build directory"; return 1; }
    if ! c=$(ab_sync "$base") || [[ ! $c =~ ^[0-9a-f]{40,64}$ ]]; then
      cerr "$base: could not fetch the AUR recipe"
      rc=1
      continue
    fi
    if [ -z "${selected[$n]-}" ]; then
      # Discover updates outside paru's devel database without sourcing an unreviewed PKGBUILD.
      if ! info=$(ab_run git -C "$AB_DIR/src/$base" show "$c:.SRCINFO" </dev/null 2>/dev/null); then
        cerr "$n: could not read the committed .SRCINFO"
        rc=1
        continue
      fi
      ab_vcs_compare "${installed[$n]}" "$(vercmp "$aver" "${installed[$n]}")" "$info"; vs=$?
      [ "$vs" != 1 ] || continue
      if [ "$vs" = 2 ]; then
        cerr "$n: $AB_WHY"
        rc=1
        continue
      fi
    fi
    # without names: nothing to ask when this very commit is recorded and passes all gates
    # normal mode needs a first baseline only: later changes are the business of its gates
    if [ "$only_new" = 1 ] && ab_rec_get "$base" >/dev/null && ! ( ab_mode_set "$n"; [ "$AAU_AB_MODE" = strict ] ); then
      ab_hint_put "$base"; cinfo "$base: already has a baseline"
      shown[$base]=1; skipped=$((skipped + 1))
      continue
    fi
    if { [ "$#" = 0 ] || [ "$only_new" = 1 ]; } && ab_already_accepted "$base" "$maint" "$c"; then
      ab_hint_put "$base"
      cinfo "$base: the AUR recipe is already accepted ($c)"
      shown[$base]=1; skipped=$((skipped + 1))
      continue
    fi
    if ! before=$(ab_facts "$base"); then
      cerr "$base: could not inspect the tracked recipe files"
      rc=1
      continue
    fi
    if ! recipe=$(
      ab_run sh -c '[ -f "$1" ] && [ ! -L "$1" ] && cat -- "$1"' _ "$AB_DIR/src/$base/PKGBUILD" </dev/null 2>/dev/null &&
        printf x
    ); then
      cerr "$base: could not read the PKGBUILD"
      rc=1
      continue
    fi
    shown[$base]=1
    ab_review "$base" "$c" "${recipe%x}" "$maint" "$before"; verdict=$?
    case "$verdict" in
      0) ;;
      1) cinfo "Skipped AUR recipe: $base"; continue ;;
      2)
        printf '\n'
        cerr "review ended before a response was entered"
        rc=1
        review_ended=1
        break ;;
      *)
        cerr "$base: could not show all files of the recipe"
        rc=1
        continue ;;
    esac
    f=$(ab_facts "$base") || f=""
    if [ "$f" != "$before" ]; then
      cerr "$base: tracked recipe files changed during review"
      rc=1
    elif [ -n "$f" ] && ! bad=$(ab_facts_shown "$f"); then
      cerr "$base: not recorded, not shown as they are now: $(ab_clean "$bad")"
      rc=1
    elif [ -n "$f" ] && ab_rec_put "$base" "$c" "$maint" <<<"$f"; then
      accepted=$((accepted + 1))
      ab_install_ok_put "$base" "$f" || { cerr "$base: could not record the install script"; rc=1; }
      rm -f -- "$AB_STATE/.fail-$base"   # a build refused before this review must not wait 6 h
      cinfo "Accepted AUR recipe: $base ($c)"
      ab_status_mark "$base" "recipe accepted: waits for the service"
    else
      cerr "$base: could not record the AUR recipe"
      rc=1
    fi
  done 3<<<"$rows"
  rm -rf -- "$AB_VIEW"; AB_VIEW=""; AB_COLOR=0
  ab_home_reset || { cerr "could not reset the AUR build directory"; rc=1; }
  for n in "${!selected[@]}"; do
    [ "$review_ended" = 0 ] || break
    if [ -z "${found[$n]-}" ]; then cerr "$n: package not found in AUR"; rc=1; fi
  done
  if [ "$accepted" -gt 0 ]; then
    cinfo "Accepted $accepted AUR recipe(s)"
  elif [ "$rc" -ne 0 ]; then
    cinfo "No AUR recipes were saved"
  elif [ "${#shown[@]}" -gt "$skipped" ]; then
    cinfo "No AUR recipes accepted. All displayed recipes were skipped."
  elif [ "$skipped" -gt 0 ]; then
    cinfo "Nothing new to accept"
  else
    cinfo "No pending AUR updates to review"
  fi
  return "$rc"
}

# failed systemd units (system), sorted, one per line
failed_units() { systemctl --failed --plain --no-legend 2>/dev/null | awk 'NF { print $1 }' | tr -cd 'A-Za-z0-9@._:\n-' | sort -u; }

# units that failed since the run started
step_failed() {
  local now new
  now=$(failed_units)
  new=$(comm -13 <(printf '%s\n' "${FAILED_BEFORE:-}") <(printf '%s\n' "$now") | grep . | paste -sd' ' -)
  [ -z "$new" ] || { cinfo "Service(s) that failed during the update: $new"; st_keep failed_units "$new"; }
  return 0
}

# foreign (AUR) packages linked against libraries that changed or disappeared (needs rebuild-detector)
step_rebuild() {
  command -v checkrebuild >/dev/null 2>&1 || return 0
  local out n names
  out=$(ab_rebuild_names) || true
  RB_PENDING=""
  n=$(count "$out"); [ "$n" -gt 0 ] || return 0
  names=$(printf '%s\n' "$out" | paste -sd' ' -)
  RB_PENDING=$names
  cinfo "Package(s) linked against changed or missing libraries (rebuild them: paru -S ...): $names"
  cinfo "-> do not restart before they are rebuilt: they may not start"
  st rebuild "$n"; st rebuild_names "$names"
  return 0
}

# a run with nothing to update still reminds about decisions that are waiting (read-only, never asks)
step_remind() {
  local f o n
  if [ "${AAU_PACNEW:-}" != no ] && command -v pacdiff >/dev/null 2>&1; then
    f=$(probe_root pacdiff -o 2>/dev/null) || true
    n=$(count "$f"); [ "$n" -gt 0 ] && { st pacnew "$n"; cinfo "Pacnew / pacsave file(s) waiting: $n"; }
  fi
  if [ "${AAU_ORPHANS:-}" != no ]; then
    o=$(pacman -Qdtq 2>/dev/null) || true
    n=$(count "$o"); [ "$n" -gt 0 ] && { st orphans "$n"; cinfo "Orphan package(s) waiting: $n"; }
  fi
  step_rebuild
  return 0
}

# a run with nothing to update: what the service is set to do on its own (orphans = yes in the Service column) still happens
step_idle() {
  if [ "${AAU_ORPHANS:-}" = yes ]; then step_orphans; fi
  step_remind
  step_failed
  remind_stale
  st_found
  return 0
}

# after a run with updates. A waiting reboot restarts everything anyway: then only list the services (no question,
# nothing restarted), so the notification about the reboot says what runs on old code until you do it
step_stale() {
  if reboot_pending; then remind_stale; else step_services; fi
}

remind_stale() {
  local list
  list=$(probe_root bash -c "$STALE_SH" 2>/dev/null) || true
  [ -n "$list" ] || return 0
  list=$(printf '%s\n' "$list" | paste -sd' ' -)
  cinfo "Service(s) still running old code: $list"
  st stale "$list"
}

# a run that was cut off between "pacman -Sy" and the upgrade: put the databases back, unless packages changed
db_sync_abort() {
  [ -n "${DB_PENDING:-}" ] || return 0
  if [ "$(pacman -Q 2>/dev/null)" = "$DB_PKGS" ]; then db_sync_restore "$DB_PENDING"; else db_sync_drop "$DB_PENDING"; fi
  DB_PENDING=""
}

# a finished manual run answers the "needs you" of the service (tray icon)
service_ack() {
  local id rc epoch rest tmp f="$SVC_STATE/last-run"
  [ "${AAU_PART:-all}" = all ] && [ "${AAU_AUTO:-0}" != 1 ] || return 0
  case "$1" in 0|2) ;; *) return 0 ;; esac
  [ -r "$f" ] && read -r id rc epoch rest < "$f" || return 0
  [ "$rc" = 3 ] || return 0
  tmp=$(mktemp) || return 0
  printf '%s %s %s\n' "$id" "$1" "$epoch" > "$tmp" && as_root cp -- "$tmp" "$f"
  rm -f -- "$tmp"
  return 0
}

core_main_run() {
  set -u
  DB_PENDING=""; DB_PKGS=""; RUN_COMPLETE=0
  trap 'db_sync_abort; hm_clean' EXIT; trap 'exit 130' INT; trap 'exit 143' TERM; trap 'exit 129' HUP
  STATE_DIR=$(state_dir)
  ( umask 077; mkdir -p "$STATE_DIR" ) 2>/dev/null
  commit_end   # a flag left by a killed run
  ab_building_clear   # a marker left by a killed run
  # AAU_PART: root = repo update + housekeeping (aau-run.service, root)
  #           user = AUR + Flatpak + AppImage (the agent, normal user)
  #           all  = everything (a manual run)
  local part=${AAU_PART:-all} do_root=1 do_user=1 _try
  case "$part" in root) do_user=0 ;; user) do_root=0 ;; esac
  local repo="" aur="" fp="" ai="" ai_run=run ai_chk=1 nrepo naur nfp nai rc=0 final=0 aur_ok=1 aur_why=""
  local -a devel=()
  [ "${AAU_DEVEL:-0}" = 1 ] && devel=(--devel)
  local vheld="" skip="" HV_KEEP="" HV_SKIP=""
  local -a pign=()
  local held="" hb repo_done ndone rb busy=0 plan chaotic dbbak=""
  local -a upgrade=(-Syu)

  if [ "$do_root" = 1 ]; then
    command -v checkupdates >/dev/null 2>&1 || { cerr "checkupdates not found (package: pacman-contrib)"; return 127; }
  fi
  if [ "$(id -u)" != 0 ] && ! command -v sudo >/dev/null 2>&1; then
    cerr "sudo not found (and aau is not running as root)"; return 127
  fi
  if [ "$do_user" = 1 ]; then
    if [ "$(id -u)" = 0 ] && [ -z "$RUSER" ]; then
      aur_ok=0; aur_why="running as root without a normal user (use sudo, or set AAU_AUR_USER)"
    fi
    command -v paru >/dev/null 2>&1 || { aur_ok=0; aur_why="paru not installed"; }
    if [ "${AAU_AUR_ON:-1}" = 0 ]; then aur_ok=0; aur_why=""; fi   # AUR switched off in the config: silent
  fi

  if [ "$do_root" = 1 ]; then
    ck_dropped_remind
    hm_before; hb=$?
    [ "$hb" -eq 0 ] || { [ "$hb" -eq 2 ] && return 0; return 1; }
  fi
  cinfo "Checking for updates..."
  FAILED_BEFORE=""
  if [ "$do_root" = 1 ]; then
    if [ -f "$STATE_DIR/failed.before" ]; then FAILED_BEFORE=$(cat -- "$STATE_DIR/failed.before")
    else FAILED_BEFORE=$(failed_units); printf '%s\n' "$FAILED_BEFORE" > "$STATE_DIR/failed.before"; fi
  fi
  if [ "$do_root" = 1 ]; then
    repo=$(as_user checkupdates 2>/dev/null); rc=$?
    if [ "$rc" -ne 0 ] && [ "$rc" -ne 2 ] && [ "${AAU_AUTO:-0}" = 1 ]; then
      for _try in 1 2 3; do
        cinfo "-> checkupdates failed (code $rc), retry $_try/3 in 20s"
        sleep 20
        repo=$(as_user checkupdates 2>/dev/null); rc=$?
        if [ "$rc" -eq 0 ] || [ "$rc" -eq 2 ]; then break; fi
      done
    fi
    case "$rc" in
      0) ;;
      2) repo="" ;;
      *) cerr "checkupdates failed (code $rc) - no network?"; st net_fail 1; return 1 ;;
    esac
    health_check
    held_prune
    held_split "$repo"; repo=$HV_KEEP; vheld=$HV_SKIP
  fi
  # Arch news first, also with nothing to update: the user has time to read them before an update comes. Only after
  # checkupdates, which waits for the network: offline the news could not be checked (au.newsfail = stop)
  if [ "$do_root" = 1 ]; then step_news || return 1; fi
  if [ "$do_user" = 1 ]; then
    if [ "$aur_ok" = 1 ]; then
      if ! aur=$(aur_update_list "${devel[@]}"); then
        cinfo "Could not check for AUR updates (paru -Qua)"
        st warn "Could not check for AUR updates (paru -Qua)"
        final=1
        cinfo "-> AUR: check failed"
      else
        held_split "$aur"; aur=$HV_KEEP
        [ -z "$HV_SKIP" ] || pign=(--ignore "${HV_SKIP// /,}")
        src_state AUR "$aur"
      fi
    else
      case "$aur_why" in
        "") cinfo "-> AUR: off" ;;
        "paru not installed") cinfo "-> AUR: not installed" ;;
        *) cinfo "-> AUR: skipped ($aur_why)" ;;
      esac
    fi
    if [ "${AAU_FLATPAK:-1}" = 1 ] && have_user && command -v flatpak >/dev/null 2>&1; then
      if ! fp=$(as_user flatpak remote-ls --updates --columns=application 2>/dev/null); then
        fp=""
        cinfo "Could not check for Flatpak updates (flatpak remote-ls)"
        st warn "Could not check for Flatpak updates (flatpak remote-ls)"
        final=1
        cinfo "-> Flatpak: check failed"
      else
        src_state Flatpak "$fp"
      fi
    elif [ "${AAU_FLATPAK:-1}" != 1 ]; then cinfo "-> Flatpak: off"
    elif ! have_user; then cinfo "-> Flatpak: skipped (no normal user)"
    else cinfo "-> Flatpak: not installed"
    fi
    if ! ai=$(ai_pending); then
      ai=""; ai_chk=0
      cinfo "-> AppImage: check failed (the update step still runs)"
    elif [ -n "$ai" ]; then src_state AppImage "$ai"
    elif [ "${AAU_APPIMAGE:-0}" != 1 ]; then cinfo "-> AppImage: off"
    elif ! have_user; then cinfo "-> AppImage: skipped (no normal user)"
    else
      ai_backend
      if [ -n "$AI_TOOL" ]; then cinfo "-> AppImage: up to date ($AI_TOOL)"; else cinfo "-> AppImage: not installed"; fi
    fi
  fi
  if [ -n "$aur" ] && [ "$part" = all ] && ! step_aurck 1 0; then
    if aurck_keep "$aur"; then
      if [ -n "$HOLD_AUR" ]; then
        cinfo "AUR: held back by the AUR check, the other updates go on: $HOLD_AUR"
        pign+=(--ignore "${HOLD_AUR// /,}")
        aur=$(printf '%s\n' "$aur" | awk -v h=" $HOLD_AUR " 'NF && index(h, " " $1 " ") == 0')
      fi
    else
      cinfo "AUR updates skipped because the AUR check failed"
      aur=""
      final=1
    fi
  fi
  [ "$do_root" != 1 ] || libs_remind
  # a kept build is decided on its own diff (below), paru would install the new config without asking
  local held_builds="" hb
  if [ "${AAU_AUTO:-0}" != 1 ] && [ "$do_root" = 1 ]; then
    for hb in $(ab_held_list); do
      [[ " ${HOLD_AUR:-} " != *" $hb "* ]] || continue
      held_builds+="${held_builds:+ }$hb"
      pign+=(--ignore "$hb")
      aur=$(printf '%s\n' "$aur" | awk -v h="$hb" 'NF && $1 != h')
    done
  fi
  # repository updates are held back by preflight; this covers what does not go through it
  if [ "$do_user" = 1 ] && up_power_wait; then
    cinfo "-> Flatpak and AppImage updates postponed: $POWER_WHY"
    fp=""; ai=""; ai_chk=1
  fi
  nrepo=$(count "$repo"); naur=$(count "$aur"); nfp=$(count "$fp"); nai=$(count "$ai")
  # like Flatpak: nothing pending = no call; a failed check does not say, so then the step still runs
  if [ "$nai" -gt 0 ] || [ "$ai_chk" = 0 ]; then ai_run=run; else ai_run=skip; fi

  if [ $((nrepo + naur + nfp + nai)) -eq 0 ]; then
    [ "$final" = 0 ] && cinfo "No update available"
    if [ "${AAU_AUTO:-0}" = 1 ] && [ "${AAU_AUTO_HOUSEKEEPING:-0}" != 1 ]; then
      if [ "$do_root" = 1 ]; then
        step_autobuild; rc=$?
        [ "$rc" != 4 ] || return 4
        [ "$rc" = 0 ] || final=1
      fi
      hm_clean
      if [ "$do_root" = 1 ]; then step_idle; fi
      if [ "$do_root" = 1 ] && reboot_pending; then step_reboot; fi
      if [ "$do_user" = 1 ] && [ "$ai_run" = run ]; then step_appimage || final=1; fi
      return $final
    fi
  else
    [ "$nrepo" -gt 0 ] && { cinfo "Packages ($nrepo):"; sed 's/^/  /' <<<"$repo"; }
    [ "$naur" -gt 0 ] && { cinfo "AUR ($naur):"; sed 's/^/  /' <<<"$aur"; }
    [ "$nfp" -gt 0 ] && { cinfo "Flatpak ($nfp):"; sed 's/^/  /' <<<"$fp"; }
    [ "$nai" -gt 0 ] && { cinfo "AppImage ($nai):"; printf '\002'; awk 'NF { v = $NF; $NF = ""; sub(/ +$/, ""); printf "  %s -> %s\n", $0, v }' <<<"$ai"; printf '\003'; }
    if [ "$do_root" = 1 ]; then
      # manual runs only: the service never asks (au.update has no effect there)
      if [ "${AAU_AUTO:-0}" != 1 ]; then
        ask_yn "Proceed with update?" || { cinfo "Update cancelled"; return 0; }
      fi
    fi

    if [ "$nrepo" -gt 0 ]; then
      update_preflight || return $?
      [ -z "${AAU_RULES:-}" ] || printf '\004begin\004\n'
      if [ "${AAU_AURCK:-1}" != 0 ] && [ "$(aurck_flag ck.chaotic)" = 1 ]; then
        # Inspect the transaction against the same sync databases used for installation.
        dbbak=$(db_sync_save)
        DB_PENDING=$dbbak; DB_PKGS=$(pacman -Q 2>/dev/null)
        pm_run pacman -Sy || { db_sync_restore "$dbbak"; [ -z "${AAU_RULES:-}" ] || printf '\004failed\004\n'; return 1; }
        upgrade=(-Su)
        if ! plan=$(pacman -Sup --noconfirm --print-format '%r %n'); then
          cerr "Could not determine which repository packages would be installed (nothing was upgraded)"
          db_sync_restore "$dbbak"
          [ -z "${AAU_RULES:-}" ] || printf '\004failed\004\n'; return 1
        fi
        chaotic=$(awk -v repo="${ATOLL_CHAOTIC_REPO:-chaotic-aur}" '$1 == repo {print $2}' <<<"$plan")
        if [ -n "$chaotic" ] && ! step_aurck 0 1; then
          if [ "$AURCK_INFRA" = 1 ]; then
            cerr "Could not check the pending chaotic-aur updates (nothing was upgraded)"
            db_sync_restore "$dbbak"
            [ -z "${AAU_RULES:-}" ] || printf '\004failed\004\n'; return 1
          fi
          held=$(awk -v bad=" $AURCK_BAD " 'NF && index(bad, " " $1 " ") {printf "%s%s", sep, $1; sep=" "}' <<<"$chaotic")
        fi
      fi
      skip="${held:+$held }$vheld"; skip=${skip% }
      if ! step_libs "$skip"; then
        [ "${upgrade[0]}" != -Su ] || { db_sync_restore "$dbbak"; DB_PENDING=""; }
        [ -z "${AAU_RULES:-}" ] || printf '\004failed\004\n'
        if [ "${AAU_AUTO:-0}" = 1 ]; then cinfo "-> stopped by the library check, nothing was upgraded"; return 1; fi
        cinfo "Update cancelled"; return 0
      fi
      if [ -n "$held" ]; then
        cinfo "Held back (the AUR check found a problem with them): $held"
        cinfo "-> partial upgrade: packages that depend on the held ones may break until those are updated"
        st held "$held"
      fi
      if [ -n "$skip" ]; then
        pm_run pacman "${upgrade[@]}" --ignore "${skip// /,}"; rc=$?
      else
        pm_run pacman "${upgrade[@]}"; rc=$?
      fi
      # -Sy was done on its own: when -Su did not happen (conflict, bad signature, "n"), put the old databases back,
      # or the next "pacman -S pkg" is a partial upgrade. Changed packages = it did happen (partly): keep them.
      if [ "$rc" -ne 0 ] && [ "${upgrade[0]}" = -Su ] && [ "$(pacman -Q 2>/dev/null)" = "$DB_PKGS" ]; then
        db_sync_restore "$dbbak"
      else
        db_sync_drop "$dbbak"
      fi
      DB_PENDING=""
      if [ -n "${AAU_RULES:-}" ]; then
        if [ "$rc" -eq 0 ]; then printf '\004ok\004\n'
        else printf '\004failed\004\n'; fi
      fi
      if [ "$rc" -ne 0 ]; then cinfo "-> pacman stopped (code $rc), nothing else was done"; st_found; return 1; fi
      health_arm
      AB_DB_FRESH=1   # this run refreshed the sync database and completed the upgrade
      repo_done=$(printf '%s\n' "$repo" | awk -v h=" $held " 'NF && index(h, " " $1 " ") == 0')
      ndone=$(count "$repo_done")
      if [ "$ndone" -gt 0 ]; then st repo_updated "$ndone"; st repo_names "$(names_of "$repo_done")"; fi
      rb=$(printf '%s\n' "$repo_done" | awk '$1 ~ /^(systemd|glibc|linux-firmware|intel-ucode|amd-ucode)$/ { printf "%s ", $1 }')
      [ -z "$rb" ] || st_keep reboot_hint "${rb% }"
      st_found   # at once: a stop later in this run must not leave the state from before the upgrade
    fi
    if [ "$naur" -gt 0 ] && [ "$aur_ok" = 1 ]; then
      if [ "${AAU_AUTO:-0}" = 1 ]; then
        # the service never builds AUR through paru (needs your sudo and your review). What the auto-build handles
        # is NOT "waiting for you": the root part builds it itself, after the cooldown; what it cannot build or
        # refuses is reported separately (ab_refuse / aur_note), so nothing gets lost.
        local an="" am="" nm_ nman=0
        while read -r nm_ _; do
          [[ $nm_ =~ $AB_NAME_RE ]] || continue
          if ab_handles "$nm_"; then an+="${an:+ }$nm_"; else am+="${am:+ }$nm_"; nman=$((nman + 1)); fi
        done <<<"$aur"
        if [ "$nman" -gt 0 ]; then
          cinfo "AUR: $nman update(s) left for a manual run (the service never builds AUR through paru: run aau)"
          st aur_pending "$nman"
          st aur_pending_names "$am"
        fi
        [ -z "$an" ] || cinfo "AUR: left to the auto-build of the service (cooldown / next round): $an"
      else
        local review=--review   # both flags override SkipReview in paru.conf
        [ "${AAU_NOREVIEW:-0}" != 1 ] || review=--skipreview
        keep_user_ticket
        paru_src_args
        cinfo "AUR source: $(ab_src)"
        [ "$(paru_conf_url)" = "$(ab_url)" ] || cinfo "-> paru.conf says $(paru_conf_url): aau uses $(ab_url) (setting: Source of AUR packages)"
        paru_fix_clones
        as_user_tty paru "${PARU_SRC[@]}" -Sua "$review" "${devel[@]}" "${pign[@]}"; rc=$?
        if [ "$rc" -ne 0 ]; then cinfo "-> paru stopped (code $rc)"; final=1; else st aur_updated "$naur"; st aur_names "$(names_of "$aur")"; ab_mark_reviewed "$aur"; fi
        stop_user_ticket
      fi
    fi
    if [ "$nfp" -gt 0 ]; then
      as_user flatpak update -y; rc=$?
      if [ "$rc" -ne 0 ]; then cinfo "-> flatpak stopped (code $rc)"; final=1; else st flatpak_updated "$nfp"; st flatpak_names "$(names_of "$fp")"; fi
    fi
  fi

  # The client can offer these once its update lock has been released.
  [ -z "$held_builds" ] || st kept_builds "$held_builds"

  # services on old code; also with nothing to update (a stopped run may have upgraded)
  if [ "$do_root" = 1 ]; then step_stale; fi

  if [ "$do_root" = 1 ]; then
    step_autobuild; rc=$?
    case "$rc" in
      0) ;;
      4) # after pacman -Syu the run is not "postponed": only the auto-build is
         [ "${AB_DB_FRESH:-0}" = 1 ] || return 4
         st aur_note "AUR auto-build postponed: $(st_get postpone_reason)"
         if pm_busy; then busy=1; fi ;;
      *) final=1 ;;
    esac
  fi
  # only now: paru and the auto-build (its dependencies) still download. Before the .pacnew step and a restart.
  hm_clean
  if [ "$do_root" = 1 ]; then
    step_rebuild; step_failed
    # another package manager is running: no removals, no merges, no reboot
    if [ "$busy" = 0 ]; then step_orphans; step_cache; step_pacnew; fi
  fi
  if [ "$do_user" = 1 ]; then up_power_wait || step_flatpak_unused; [ "$ai_run" != run ] || step_appimage || final=1; fi
  if [ "$do_root" = 1 ]; then
    st_found
    if [ "$busy" = 0 ]; then step_reboot; elif reboot_pending; then st reboot 1; fi
  fi
  RUN_COMPLETE=1
  return $final
}

# $STATE_DIR/running exists while a run is in progress: a run that is cut off (restart, kill) leaves it behind.
# The next run says so, and the agent does not wait for the whole interval after it (agent_root_interrupted).
core_main() {
  local rc sd
  sd=$(state_dir)
  ( umask 077; mkdir -p "$sd" ) 2>/dev/null
  if [ -e "$sd/running" ]; then
    cinfo "-> the previous run did not finish (restart or kill?): carrying on now"
  fi
  ( umask 077; : > "$sd/running" ) 2>/dev/null
  core_main_run; rc=$?
  hm_clean   # every way out of the run, before a requested restart
  rm -f -- "$sd/running" "$sd/failed.before"
  [ "${RUN_COMPLETE:-0}" != 1 ] || service_ack "$rc"
  rb_after_go "$rc"
  return "$rc"
}

# run status written by the steps (core) and by expect: key=value lines
st_get() { [ -f "${AAU_STATUS:-}" ] && grep -a "^$1=" "$AAU_STATUS" | tail -1 | cut -d= -f2-; return 0; }
st_all() { [ -f "${AAU_STATUS:-}" ] && grep -a "^$1=" "$AAU_STATUS" | cut -d= -f2-; return 0; }

# ================================================================= run mode

read -r -d '' EXPECT_SCRIPT <<'EOF'
set lf [open $env(AAU_LOG) a]
fconfigure $lf -buffering line
log_file -open $lf
if {[info exists env(AAU_DEBUG_FILE)]} { exp_internal -f $env(AAU_DEBUG_FILE) 1 }
set timeout 90
match_max 100000
set hold_line ""
set next_kind yn
set warn_re {(?:^|[\r\n])(?:\x1b\[[0-9;]*m)*==> (?:ERROR|WARNING):[^\r\n]*}
# soft warnings (pacman's "warning:"): reported, but they never set auto_warned (see scan_warn)
set soft_re "\u0001never\u0001"
set download_error_re "\u0001never\u0001"
set nostop_re "\u0001never\u0001"
set repo_upgrade 0
set download_errors {}
# the first HARD warning of the run (named in abort_auto)
set auto_why ""
set squeeze $env(AAU_SQUEEZE)
set at_start 1
set pending_enter 0

# ---- --auto mode (the service) ----
# auto        1 = stop instead of asking you
# auto_warned 1 = a warning/error was seen: from now on no question is answered
# last_out    time of the last output (silence watchdog)
set auto [expr {$env(AAU_AUTO) eq "1"}]
set auto_warned 0
set last_out [clock seconds]
set last_evt [clock seconds]

# ---- rules (generated by aau from the config) ----
set yn_rules {}
set list_rules {}
set list_pats {}
set fh [open $env(AAU_RULES) r]
foreach row [split [read $fh] "\n"] {
    if {$row eq ""} continue
    lassign [split $row "\t"] action kind re
    if {$kind eq "warn"} { set warn_re $re; continue }
    if {$kind eq "download_error"} { set download_error_re $re; continue }
    if {$kind eq "softwarn"} { set soft_re $re; continue }
    if {$kind eq "nostop"} { set nostop_re $re; continue }
    if {$kind eq "list"} {
        lappend list_rules [list $action $re]
        lappend list_pats $re
    } else {
        lappend yn_rules [list $action $re]
    }
}
close $fh

if {[llength $list_pats]} {
    set list_re "(?:[join $list_pats |])"
} else {
    set list_re "\u0001never\u0001"
}

# what may still follow a question on its line: blanks, CR and terminal control sequences. pacman switches the
# cursor back on (ESC[?25h) after "[Y/n] ", just before it reads the answer.
set tail_re {[ \t\r]|\x1b\[[0-9;?]*[A-Za-z]|\x1b[()][A-Za-z0-9]|\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)}
set multi_re "\\\[\[A-Za-z\](?:/\[A-Za-z\]){2,}\\\](?:$tail_re)*\$"
# paru writes "[Y/n]:", its Chinese translation a full-width colon. That one is spelled both as the character and as
# its UTF-8 bytes (what arrives under LC_ALL=C), in ASCII, so the encoding Tcl reads this script in does not matter.
set colon_re {(?::|\uff1a|\u00ef\u00bc\u009a)}
set yn_re "\\\[\[A-Za-z\]/\[A-Za-z\]\\\]$colon_re?(?:$tail_re)*\$"

# manual run: a question without [x/y] that aau does not know, e.g. "Enter a selection (default=all): "
if {$auto} {
    set ask_re "\u0001never\u0001"
} else {
    set ask_re "\\):(?:$tail_re)*\$"
}

# ---- output ----

# prints program output, dropping empty lines when squeeze is on
# (a line made only of spaces, tabs and color codes counts as empty)
proc show {s} {
    scan_warn $s
    emit $s
}

# like show, but the text is NOT scanned for warnings (untrusted text, see raw_block)
proc emit {s} {
    global squeeze at_start
    if {$s eq ""} return
    set ::last_out [clock seconds]
    set ::last_evt [clock seconds]
    if {!$squeeze} {
        send_user -- $s
        return
    }
    if {$at_start} { set s "\n$s" }
    regsub -all {\n(?:(?:[ \t]|\x1b\[[0-9;]*m)*\r?\n)+} $s "\n\033\[0m" s
    if {$at_start} { set s [string range $s 1 end] }
    if {$s eq ""} return
    send_user -- $s
    # is the cursor at the start of a line? (ignore trailing color codes)
    regsub -all {(?:\x1b\[[0-9;]*m)+$} $s "" t
    if {$t ne ""} { set at_start [expr {[string index $t end] eq "\n"}] }
}

# prints whatever is still waiting in expect's buffer (e.g. a prompt without a newline)
proc flush_buf {} {
    global expect_out
    expect -timeout 0 -re {.+} { show $expect_out(buffer) }
}

# returns (without printing) whatever is still waiting in expect's buffer
proc peek_buf {} {
    global expect_out
    set buf ""
    expect -timeout 0 -re {.+} { set buf $expect_out(buffer) }
    return $buf
}

# untrusted text (Arch news) arrives between \x02 and \x03 (printed by step_news). It is shown and logged,
# but matched against NO rule and not scanned for warnings: it can neither answer a question nor stop the run.
proc raw_block {} {
    global expect_out
    expect {
        -re {([^\x03]*)\x03} { emit $expect_out(1,string) }
        -re {[^\x03]+}       { emit $expect_out(0,string); exp_continue }
        timeout {}
        eof { finish_run "" }
    }
}

# ---- helpers ----

# one-line event trace (AAU_TRACE file, written by aau)
proc tlog {m} {
    global env
    if {![info exists env(AAU_TRACE)]} return
    if {[catch {open $env(AAU_TRACE) a} fh]} return
    puts $fh "[clock format [clock seconds] -format %H:%M:%S] $m"
    close $fh
}
proc clean {s} {
    regsub -all {\x1b\[[0-9;?]*[A-Za-z]|\x1b[()][A-Za-z0-9]|\r} $s "" s
    return [string trim $s]
}

proc lastline {buf} {
    return [clean [lindex [split $buf "\n"] end]]
}

# run status for the notification: key=value lines (read by aau after expect ends)
proc status {k v} {
    global env
    if {![info exists env(AAU_STATUS)]} return
    if {[catch {open $env(AAU_STATUS) a} fh]} return
    puts $fh "$k=[string map [list "\n" " " "\r" ""] $v]"
    close $fh
}

# --auto: stop cleanly. Ctrl-C goes to the program through the pty (it is sitting at a
# question, so nothing is half-done); if it is still alive after 10 s it gets SIGTERM.
proc abort_auto {why} {
    global env proc_id
    finish_repo_upgrade failed
    tlog "abort_auto: $why"
    status stop $why
    flush_buf
    send_user "\r\n⛔ aau --auto: stopped - $why\r\n"
    catch {send -i $proc_id -- "\003"}
    expect -i $proc_id -timeout 10 eof {} -re {.+} { exp_continue -continue_timer } timeout {
        catch {exec kill [exp_pid -i $proc_id]}
    }
    catch {wait}
    foreach l $::warn_lines { status warn $l }
    print_summary
    send_user "   log: $env(AAU_LOG)\r\n"
    exit 3
}

# --auto: called before every automatic answer; refuses once a warning/error was seen
proc auto_gate {line} {
    if {!$::auto} return
    if {!$::auto_warned && [llength $::download_errors]} {
        abort_auto "unresolved download error ([lindex $::download_errors 0]) - not answering: $line"
    }
    if {!$::auto_warned} return
    abort_auto "earlier warning/error ($::auto_why) - not answering: $line"
}

# you answer, then act on the question the keyboard session ended on
proc manual_act {{why ""}} {
    global next_kind
    if {$::auto} { abort_auto "a question needs you: $why" }
    set l [manual]
    if {$l ne ""} { act $l $next_kind }
    send_pending
}

# keyboard stays yours (pager, diff, pacdiff) until the next [x/y] or list prompt
# or Ctrl-]; the text of that prompt is stored in hold_line / next_kind
# NOTE: after -o only ONE pattern may follow (a second -re gives "cannot use -o more than once").

# no output for a while: give the keyboard WITHOUT sending anything to the program.
# Returns when the program prints a line (your answer's echo or its own output) or on Ctrl-].
proc passthrough {} {
    global at_start
    tlog "passthrough: enter (timeout)"
    log_user 1
    interact \
        "\035" { return } \
        -o -nobuffer -re {[\r\n]} { return } \
        eof { finish_run "" }
    log_user 0
    set at_start 1
}

proc send_pending {} {
    if {!$::pending_enter} return
    set ::pending_enter 0
    tlog "press-enter: send from main"
    send "\r"
}

proc match {re line} {
    return [expr {![catch {regexp -nocase -- $re $line} m] && $m}]
}

# yes = first letter in the bracket, no = second ([Y/n] [T/n] [y/N] [t/N] ...)
proc reply {line idx} {
    if {[regexp {\[([A-Za-z])/([A-Za-z])\][^\[]*$} $line -> y n]} {
        if {$idx == 1} { set c $y } else { set c $n }
        send "[string tolower $c]\r"
    } else {
        manual_act $line
    }
}

proc dispatch {line} {
    global yn_rules hold_line
    auto_gate $line
    set action ask
    foreach r $yn_rules {
        lassign $r a re
        if {[match $re $line]} { set action $a; break }
    }
    tlog "dispatch: action=$action"
    if {$::auto && [lsearch -exact {ask hold ah} $action] >= 0} {
        abort_auto "a question needs you ($action): $line"
    }
    switch -- $action {
        yes     { reply $line 1 }
        no      { reply $line 2 }
        hold    { return [hold] }
        ah      { manual; if {$::pending_enter} { return "" }; if {$hold_line ne ""} { return $hold_line }; return [hold] }
        default { return [manual] }
    }
    return ""
}

proc act {line {kind yn}} {
    global next_kind
    tlog "act: [string range $line 0 70]"
    set next_kind $kind
    while {$line ne ""} {
        if {$next_kind eq "list"} { set next_kind yn; dispatch_list $line; send_pending; return }
        set line [dispatch $line]
    }
    send_pending
}

proc dispatch_list {line} {
    global list_rules
    auto_gate $line
    set action ask
    foreach r $list_rules {
        lassign $r a re
        if {[match $re $line]} { set action $a; break }
    }
    tlog "list: action=$action line=[string range $line 0 70]"
    if {$::auto && $action eq "ask"} { abort_auto "a choice needs you: $line" }
    if {$action eq "skip"} { send "\r" } elseif {$action eq "all"} { send "0\r" } else { manual_act $line }
}

# own loop instead of interact: keyboard <-> program, prompt detection
# mode=manual: leave on Enter or on a prompt; mode=hold: on Ctrl-] or on a prompt
proc proxy {mode} {
    global proc_id user_spawn_id at_start hold_line next_kind pending_enter list_re
    if {$::auto} { abort_auto "the keyboard would be needed ($mode)" }
    set hold_line ""
    tlog "$mode: enter"
    flush_buf
    send_user "\r\n🤔\r\n"
    set tail ""
    set done 0
    stty raw -echo
    while {!$done} {
        expect {
            -i $user_spawn_id -re {.+} {
                set b $expect_out(buffer)
                set k [string first "\035" $b]
                if {$k >= 0} {
                    if {$k > 0} { send -i $proc_id -- [string range $b 0 [expr {$k - 1}]] }
                    tlog "$mode: exit (Ctrl-])"
                    set done 1
                } else {
                    send -i $proc_id -- $b
                    if {$mode eq "manual" && [string first "\r" $b] >= 0} {
                        tlog "manual: exit (Enter)"
                        set done 1
                    }
                }
            }
            -i $proc_id -re {.+} {
                set b $expect_out(buffer)
                send_user -- $b
                scan_warn $b
                append tail $b
                if {[string length $tail] > 4000} { set tail [string range $tail end-2000 end] }
                set line [lastline $tail]
                if {[regexp {Press "enter" to (?:quit|continue)} [clean $tail]]} {
                    tlog "$mode: press-enter -> auto"
                    set pending_enter 1
                    set hold_line ""
                    set done 1
                } elseif {[regexp -- $::yn_re $line]} {
                    set hold_line $line
                    set next_kind yn
                    tlog "$mode: exit by prompt: [string range $line 0 70]"
                    set done 1
                } elseif {[match $list_re $line]} {
                    set hold_line $line
                    set next_kind list
                    tlog "$mode: exit by list: [string range $line 0 70]"
                    set done 1
                }
            }
            -i $proc_id eof {
                catch {stty -raw echo}
                finish_run $expect_out(buffer)
            }
            timeout { }
        }
    }
    catch {stty -raw echo}
    set at_start 1
    return $hold_line
}

# you answer, Enter = back to automatic mode
proc manual {} { return [proxy manual] }

# keyboard stays yours (pager, diff, pacdiff) until the next prompt or Ctrl-]
proc hold {} { return [proxy hold] }

# ---- summary of warnings/errors ----
set warn_lines {}
proc record_error {line} {
    if {$::auto} {
        set ::auto_warned 1
        if {$::auto_why eq ""} { set ::auto_why $line }
    }
    if {[lsearch -exact $::warn_lines $line] < 0} { lappend ::warn_lines $line }
}

proc finish_repo_upgrade {result} {
    if {$result ne "ok"} {
        if {[llength $::download_errors]} { status net_fail 1 }
        foreach line $::download_errors { record_error $line }
    }
    set ::download_errors {}
    set ::repo_upgrade 0
}

# patterns for string match (only * is special); the file counts only when root alone can change it
proc load_nostop {path} {
    if {[catch {file lstat $path st}]} { return {} }
    if {$st(type) ne "file" || $st(uid) != 0 || ($st(mode) & 022)} { return {} }
    if {[catch {open $path r} fh]} { return {} }
    fconfigure $fh -encoding utf-8
    set pats {}
    foreach row [split [read $fh] "\n"] {
        set row [string trim $row]
        if {![string match "==> *" $row]} continue
        if {[string length [regsub -all {[*\s]} [regsub {^==> [^:]*:} $row ""] ""]] < 8} continue
        lappend pats [string map [list \\ \\\\ ? \\? \[ \\\[ \] \\\]] $row]
    }
    close $fh
    return $pats
}
set nostop_pats [load_nostop [expr {[info exists env(AAU_NOSTOP_FILE)] ? $env(AAU_NOSTOP_FILE) : "/etc/aau/warn-nostop"}]]

proc no_stop {line} {
    if {![regexp -- $::nostop_re $line]} { return 0 }
    foreach p $::nostop_pats {
        if {[string match $p $line]} { return 1 }
    }
    return 0
}

proc scan_warn {s} {
    global warn_re soft_re warn_lines
    if {![catch {regexp -all -inline -- $warn_re $s} found]} {
        foreach m $found {
            set t [clean $m]
            if {$t eq ""} continue
            if {$::repo_upgrade && [regexp -- $::download_error_re $t]} {
                lappend ::download_errors $t
            } elseif {[no_stop $t]} {
                if {[lsearch -exact $warn_lines $t] < 0} { lappend warn_lines $t }
            } else {
                record_error $t
            }
        }
    }
    # soft level: recorded, but the service keeps answering
    if {![catch {regexp -all -inline -- $soft_re $s} found]} {
        foreach m $found {
            set t [clean $m]
            if {$t ne "" && [lsearch -exact $warn_lines $t] < 0} { lappend warn_lines $t }
        }
    }
}

proc print_summary {} {
    global env warn_lines
    if {$env(AAU_SUMMARY) ne "1"} return
    if {![llength $warn_lines]} return
    if {$env(AAU_SQUEEZE) ne "1"} { send_user "\r\n" }
    send_user "── Summary ──\r\n"
    send_user "[llength $warn_lines] warning(s)/error(s):\r\n"
    foreach l $warn_lines { send_user -- "  $l\r\n" }
}

# password prompt (sudo/polkit): print it, give the keyboard, Enter = continue automatically
proc secret {} {
    global at_start
    tlog "secret: enter"
    log_user 1
    interact {
        \r { send "\r"; return }
        -o eof { finish_run "" }
    }
    log_user 0
    set at_start 1
}

# the program has ended: report and exit with its code. Also called from the keyboard loops: once they have seen
# the end, the spawn id is closed and the main loop must not be entered again
proc finish_run {out} {
    global env warn_lines
    show $out
    finish_repo_upgrade failed
    tlog "eof"
    foreach l $warn_lines { status warn $l }
    print_summary
    set rc 255
    if {![catch {wait} res] && [llength $res] == 4} {
        lassign $res wpid wsid oserr wval
        if {$oserr == 0} { set rc $wval }
    }
    if {$rc == 4} {
        send_user "Update postponed.\r\n"
        exit 4
    }
    if {$rc != 0} {
        send_user "❌ exit code $rc (see $env(AAU_LOG))\r\n"
        exit $rc
    }
    if {[llength $warn_lines]} {
        send_user "⚠️  Finished, but warnings or errors were reported (see $env(AAU_LOG))\r\n"
        exit 2
    }
    send_user "✅ Update completed successfully\r\n"
    exit 0
}

# ---- run ----
log_user 0
# the service has no real terminal: give its pty room for pacman's package table
if {$auto} { set stty_init "columns 100" }
spawn -noecho $env(AAU_BIN) --core
set proc_id $spawn_id

expect {
    # untrusted text (Arch news): see raw_block. Must stay the FIRST pattern (patterns are tried in order).
    -re {\x02} {
        show [string range $expect_out(buffer) 0 end-1]
        raw_block
        exp_continue
    }
    # PAM emits OSC 3008 session metadata. Consume the whole sequence before
    # dispatching prompts or displaying output, including when it spans reads.
    -indices -re {\x1b\]3008;[^\x07\x1b\r\n]*(?:\x07|\x1b\\)} {
        show [string range $expect_out(buffer) 0 [expr {$expect_out(0,start) - 1}]]
        exp_continue
    }
    # Core reports the result of pacman itself before restoring mirrors.
    -re {\x04(begin|ok|failed)\x04\r?\n} {
        set result $expect_out(1,string)
        set prefix [string range $expect_out(buffer) 0 [expr {[string length $expect_out(buffer)] - [string length $expect_out(0,string)] - 1}]]
        show $prefix
        if {$result eq "begin"} { set repo_upgrade 1 } else { finish_repo_upgrade $result }
        exp_continue
    }
    # plain "Press "enter" to quit/continue" (capital P; list prompts use lowercase)
    -re {Press "enter" to (quit|continue)} {
        show $expect_out(buffer)
        send "\r"
        exp_continue
    }
    # password prompts (sudo after fingerprint timeout): no newline, so they must be matched explicitly
    -re {(?i)(?:\[sudo\]|password|hasło)[^\r\n]*:\s*$} {
        show $expect_out(buffer)
        if {$auto} { abort_auto "a password is asked (sudo ticket expired?)" }
        secret
        exp_continue
    }
    # list prompts (news, services, pacman provider choice)
    -re $list_re {
        show $expect_out(buffer)
        dispatch_list [lastline $expect_out(buffer)]
        exp_continue
    }
    # multi-choice prompts such as pacdiff's [v/s/r/o/q]: always yours
    -re $multi_re {
        show $expect_out(buffer)
        manual_act [lastline $expect_out(buffer)]
        exp_continue
    }
    # every [Y/n] / [y/N] / [T/n] / [t/N] prompt
    -re $yn_re {
        show $expect_out(buffer)
        act [lastline $expect_out(buffer)]
        exp_continue
    }
    # manual run only, after all known prompts: the output stops at "): " = yours at once
    -re $ask_re {
        show $expect_out(buffer)
        manual_act
        exp_continue
    }
    # everything else: print complete lines (a partial last line stays buffered,
    # so a prompt split across reads is never cut in half)
    -re {.*[\r\n]} {
        show $expect_out(buffer)
        exp_continue
    }
    timeout {
        if {$auto} {
            # never stop an update just because it is quiet (a build or mkinitcpio can be);
            # stop only when the unfinished last line looks like a question,
            # or when it has been silent for AAU_AUTO_IDLE seconds
            set buf [peek_buf]
            show $buf
            set l [lastline $buf]
            set committing [file exists "$env(AAU_STATE_DIR)/commit.flag"]
            if {!$committing && ([regexp {(?:\?|:)\s*$} $l] || [regexp -- $yn_re $l])} {
                abort_auto "waiting for something aau does not know: $l"
            }
            # a gap far longer than the timeout = the computer was suspended: that is not silence
            set now [clock seconds]
            if {$now - $last_evt > 3 * $timeout} { set last_out $now }
            set last_evt $now
            set idle_max $env(AAU_AUTO_IDLE)
            if {$committing} { set idle_max [expr {$idle_max * 6}] }
            if {[clock seconds] - $last_out > $idle_max} {
                abort_auto "no output for ${idle_max}s"
            }
            exp_continue
        }
        # a long silent step, or a question aau does not know: never send anything here
        flush_buf
        send_user "\r\n🤔 no output for ${timeout}s - the keyboard is yours (Ctrl-] = back to automatic)\r\n"
        passthrough
        exp_continue
    }
    eof { finish_run $expect_out(buffer) }
}
EOF

# The N-th newest COMPLETED pacman transaction that changed packages; pacman.log on stdin. Output: the timestamp,
# then "op<TAB>name<TAB>old<TAB>new" per package (new is empty for installed / removed). Used by aau --rollback.
rollback_tx() { # N or exact transaction start timestamp
  LC_ALL=C awk -v want="$1" '
    /^\[[^]]*\] \[ALPM\] transaction started/ { buf = ""; ts = substr($0, 2, index($0, "]") - 2); inx = 1; next }
    /^\[[^]]*\] \[ALPM\] transaction (completed|interrupted|failed)/ {
      if (inx && buf != "" && $0 ~ /completed/) { n++; BUF[n] = buf; TS[n] = ts }
      inx = 0; next }
    inx && match($0, /\] \[ALPM\] (installed|upgraded|downgraded|reinstalled|removed) [^ ]+ \(/) {
      split(substr($0, RSTART + 9, RLENGTH - 11), p, " ")
      rest = $0; sub(/^[^(]*\(/, "", rest); sub(/\)[ \t]*$/, "", rest)
      o = rest; nw = ""; k = index(rest, " -> ")
      if (k > 0) { o = substr(rest, 1, k - 1); nw = substr(rest, k + 4) }
      buf = buf p[1] "\t" p[2] "\t" o "\t" nw "\n"
    }
    END {
      if (want ~ /^[0-9]+$/) i = n - want + 1
      else {
        for (j = 1; j <= n; j++) {
          if (TS[j] != want) continue
          if (i) exit 2
          i = j
        }
      }
      if (i >= 1 && i <= n) printf "%s\n%s", TS[i], BUF[i]
    }'
}

# ============================================================ logs: history / warnings / viewer
# history.log   one line per run: date mode exit repo aur flatpak warnings stop logfile postpone-reason appimage
#               (TAB, no empty fields; lines written before the AppImage column end after postpone-reason = 0 AppImages)
# warnings.log  one line per warning/error/stop: date mode exit logfile text
# keep/         links to the logs of runs with a warning/error/exit != 0 (the 30 newest)
# All written at the end of a run into the state dir (service: /var/lib/aau, manual: ~/.local/state/aau).

record_history() {
  local rc=$1 mode=manual d lg nw stop prev r a fp ai w f reason old_news=0
  case "${AAU_PART:-all}" in root) mode=service ;; user) mode=agent ;; *) ;; esac
  [ -n "${STATE_DIR:-}" ] && [ -d "$STATE_DIR" ] || return 0
  d=$(date '+%F %T'); lg=${LOG##*/}
  r=$(st_get repo_updated); a=$(st_get aur_updated); fp=$(st_get flatpak_updated); ai=$(st_get appimage_updated)
  [[ $ai =~ ^[0-9]+$ ]] || ai=0
  nw=$(st_all warn | grep -c .)
  stop=$(st_get stop); stop=${stop//$'\t'/ }; stop=${stop:0:200}; stop=${stop:--}
  reason=$(st_get postpone_reason)
  [ "$rc" = 4 ] || reason=""
  prev=$(tail -n 1 -- "$STATE_DIR/history.log" 2>/dev/null | cut -f8)
  # au.news = warn repeats its warning in every round until the news are read. A run that changed nothing and has
  # only that warning, with titles that are logged already, is not interesting: it must not push logs out of keep/.
  # Looked up before this run is appended to warnings.log
  w=$(st_all warn)
  if [ "$rc" = 0 ] && [ "$stop" = - ] && [ "$nw" = 1 ] && [[ $w == "Unread Arch news (aau news): "* ]] \
      && [ "${r:-0}/${a:-0}/${fp:-0}/$ai" = 0/0/0/0 ] \
      && W=${w//$'\t'/ } awk -F'\t' '$5 == ENVIRON["W"] { f = 1 } END { exit !f }' "$STATE_DIR/warnings.log" 2>/dev/null; then
    old_news=1
  fi
  (
    umask "${HIST_UMASK:-077}"
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$d" "$mode" "$rc" "${r:-0}" "${a:-0}" "${fp:-0}" \
      "$nw" "$stop" "$lg" "${reason:--}" "$ai" >> "$STATE_DIR/history.log"
    {
      while IFS= read -r w; do
        [ -n "$w" ] && printf '%s\t%s\t%s\t%s\t%s\n' "$d" "$mode" "$rc" "$lg" "${w//$'\t'/ }"
      done < <(st_all warn)
      [ "$stop" != - ] && printf '%s\t%s\t%s\t%s\tSTOP: %s\n' "$d" "$mode" "$rc" "$lg" "$stop"
      [ "$rc" != 0 ] && [ "$rc" != 4 ] && [ "$nw" = 0 ] && [ "$stop" = - ] \
        && printf '%s\t%s\t%s\t%s\texit code %s (see the log)\n' "$d" "$mode" "$rc" "$lg" "$rc"
    } >> "$STATE_DIR/warnings.log"
  )
  for f in history.log warnings.log; do
    if [ "$(wc -l < "$STATE_DIR/$f")" -gt 1200 ]; then
      ( umask "${HIST_UMASK:-077}"; tail -n 1000 -- "$STATE_DIR/$f" > "$STATE_DIR/$f.tmp" && mv -f -- "$STATE_DIR/$f.tmp" "$STATE_DIR/$f" )
    fi
  done
  # keep the log of an interesting run (a service stuck on the same question every hour is kept once)
  if [ "$old_news" = 0 ] && { { [ "$rc" != 0 ] && [ "$rc" != 4 ]; } || [ "$nw" -gt 0 ]; } && ! { { [ "$rc" = 3 ] || [ "$rc" = 1 ]; } && [ "$stop" != - ] && [ "$stop" = "$prev" ]; }; then
    ( umask "${HIST_UMASK:-077}"; mkdir -p -- "$STATE_DIR/keep"
      ln -f -- "$LOG" "$STATE_DIR/keep/$lg" 2>/dev/null || cp -p -- "$LOG" "$STATE_DIR/keep/$lg" )
    ls -1t "$STATE_DIR"/keep/aau-*.log 2>/dev/null | tail -n +31 | xargs -r rm -f --
  fi
  return 0
}

