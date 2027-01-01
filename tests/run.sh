#!/usr/bin/env bash
# tests/run.sh - tests of the pure functions of aau (no root, no network, no changes to the system)
cd "$(dirname "$0")/.." || exit 1
[ "$(id -u)" != 0 ] || { echo "run it as a normal user" >&2; exit 2; }
umask 022   # fixtures compare file modes
export LC_ALL=C
export PYTHONDONTWRITEBYTECODE=1   # the tests import src/aau-logs: no src/__pycache__
TMPD=$(mktemp -d) || exit 2
export AAU_PAUSE_FILE="$TMPD/pause-until"
export AAU_NOTIFY_HOOK_FILE="$TMPD/notify-hook"   # never the hook of this machine
trap 'rm -rf "$TMPD"' EXIT
TEST_LOG=$TMPD/test-output
exec 3>&1
exec >"$TEST_LOG" 2>&1

# shellcheck disable=SC1091
source src/common.sh
# shellcheck disable=SC1091
source src/engine.sh
# shellcheck disable=SC1091
source src/conflib.sh

PASS=0; FAIL=0
progress() { [ -t 3 ] || return 0; printf '\rTests: %d' "$((PASS + FAIL))" >&3; }
ok()  { PASS=$((PASS + 1)); progress; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL: %s\n  expected: [%s]\n  actual:   [%s]\n' "$1" "$2" "$3"; progress; }
eq()  { if [ "$2" = "$3" ]; then ok; else bad "$1" "$2" "$3"; fi; }
j()   { tr '\n' ' ' | sed 's/ $//'; }
rc_is() { local name=$1 want=$2 got; shift 2; "$@" >/dev/null 2>&1; got=$?; eq "$name (rc)" "$want" "$got"; }
# keep / restore a real function while a test file replaces it with a stub
save_fn()    { eval "$(declare -f "$1" | sed "1s/^$1 /saved_$1 /")"; }
restore_fn() { eval "$(declare -f "saved_$1" | sed "1s/^saved_$1 /$1 /")"; unset -f "saved_$1"; }

# ---------------------------------------------------------------- intervals
eq "parse 90s"   90    "$(parse_interval 90s)"
eq "parse 30m"   1800  "$(parse_interval 30m)"
eq "parse 2h"    7200  "$(parse_interval 2h)"
eq "parse 1d"    86400 "$(parse_interval 1d)"
eq "parse 45"    45    "$(parse_interval 45)"
eq "parse 08m (not octal)" 480 "$(parse_interval 08m)"
for v in "" abc 5x m 1h30m; do
  rc_is "parse '$v' rejected" 1 parse_interval "$v"
done
rc_is "valid 60s"   0 valid_interval 60s
rc_is "valid 1m"    0 valid_interval 1m
rc_is "valid 1d"    0 valid_interval 1d
rc_is "valid 59s"   1 valid_interval 59s
rc_is "valid 0s"    1 valid_interval 0s
rc_is "valid empty" 1 valid_interval ""
rc_is "valid too long" 1 valid_interval 999999d

# ---------------------------------------------------------------- pause
rc_is "pause: no file" 1 paused_until 1000
echo 2000 > "$AAU_PAUSE_FILE"
rc_is "pause: active" 0 paused_until 1000
rc_is "pause: over" 1 paused_until 2000
echo $((1000 + PAUSE_MAX + 1)) > "$AAU_PAUSE_FILE"
rc_is "pause: too far ahead is ignored" 1 paused_until 1000
echo 'x[$(id)]' > "$AAU_PAUSE_FILE"
eq "pause: junk is ignored" "" "$(pause_end)"
head -c 2000000 /dev/zero | tr '\0' 1 > "$AAU_PAUSE_FILE"   # one 2 MB line without a newline: root must not read all of it
eq "pause: an endless line is ignored" "" "$(pause_end)"
printf '%s' "$((1000 + 5))" > "$AAU_PAUSE_FILE"
eq "pause: a value without a newline still works" "1005" "$(pause_end)"
rm -f "$AAU_PAUSE_FILE"

# ---------------------------------------------------------------- pick / count / names_of
eq "pick 1 3"        "1 3"   "$(pick 5 '1 3' | j)"
eq "pick commas"     "1 2"   "$(pick 5 '1,2' | j)"
eq "pick 0 = all"    "1 2 3" "$(pick 3 0 | j)"
eq "pick out of range and junk" "2" "$(pick 3 '4 x 2' | j)"
eq "pick empty"      ""      "$(pick 3 '' | j)"
# the numbers are used in arithmetic afterwards ("${units[i - 1]}"): a typed 08 must not be an octal error (it ended the
# whole run), 010 is ten and not eight
eq "pick 08 is decimal"      "8"  "$(pick 10 08 | j)"
eq "pick 09 is decimal"      "9"  "$(pick 10 09 | j)"
eq "pick 010 is ten"         "10" "$(pick 10 010 | j)"
eq "pick 00 is nothing"      ""   "$(pick 10 00 | j)"
eq "pick absurdly long number" ""  "$(pick 10 99999999999999999999999 | j)"
mkdir -p "$TMPD/pickglob" && : > "$TMPD/pickglob/1" && : > "$TMPD/pickglob/2"
eq "pick: a typed ? or * is not a file name pattern" "" "$(cd "$TMPD/pickglob" && { pick 5 '?'; pick 5 '*'; } | j)"
# the real consumer: every chosen number has to be usable as an array index
units=(u1 u2 u3 u4 u5 u6 u7 u8 u9 u10)
chosen=""; for i in $(pick "${#units[@]}" "08 010 3" | sort -nu); do chosen+="${units[i - 1]} "; done
eq "pick: chosen numbers index the array" "u3 u8 u10 " "$chosen"
unset units chosen i
eq "count empty"     0 "$(count '')"
eq "count 1"         1 "$(count 'a')"
eq "count 2"         2 "$(count $'a\nb')"
eq "names_of"        "foo bar" "$(names_of $'foo 1 -> 2\nbar 3 -> 4')"
eq "names_of cleans characters" "bar" "$(names_of 'ba$r 1 -> 2')"

# ---------------------------------------------------------------- to_re / clean_list
eq "to_re %s"      'Install .*\?' "$(to_re 'Install %s?')"
eq "to_re dot"     'a\.b'         "$(to_re 'a.b')"
eq "to_re parens"  '\(x\)'        "$(to_re '(x)')"
re=$(to_re 'Replace %s with %s/%s?')
if [[ "Replace foo with extra/bar?" =~ ^$re$ ]]; then ok; else bad "to_re match" match "no match ($re)"; fi

eq "clean_list ok"          "foo bar-* lib32-*" "$(clean_list 'foo bar-* lib32-*')"
eq "clean_list drops ;"     "bar"               "$(clean_list 'foo;rm bar')"
eq "clean_list drops \$()"  "b"                 "$(clean_list 'a$(x) b')"
eq "clean_list empty"       ""                  "$(clean_list '')"
ck_find_dropped 'a:scan b:Scan c:scan, d'
eq "ck.ignore dropped entries" "b:Scan c:scan," "$CK_DROPPED"
ck_find_dropped 'foo bar-*:scan,vaur *'
eq "ck.ignore nothing dropped" "" "$CK_DROPPED"
ck_out=$(
  CK_DROPPED='b:Scan' STATE_DIR="$TMPD/ck" AAU_AUTO=1 AAU_STATUS="$TMPD/ck/status"
  mkdir -p "$STATE_DIR"
  ck_dropped_remind >/dev/null; ck_dropped_remind >/dev/null
  CK_DROPPED='x:y'; ck_dropped_remind >/dev/null
  grep -c '^warn=' "$AAU_STATUS"
)
eq "ck.ignore reminder: once per list" 2 "$ck_out"

# ---------------------------------------------------------------- up.hours / up.metered
for v in 0 2-6 22-6 0-24; do rc_is "hours: valid $v" 0 valid_hwin "$v"; done
for v in "" 6 6-6 2-25 24-2 2-0 02:00-06:00 a-b; do rc_is "hours: invalid [$v]" 1 valid_hwin "$v"; done
rc_is "hours: 2-6 at 02" 0 hwin_open 02 2-6
rc_is "hours: 2-6 at 06" 1 hwin_open 06 2-6
rc_is "hours: 22-6 at 23" 0 hwin_open 23 22-6
rc_is "hours: 22-6 at 09 (not octal)" 1 hwin_open 09 22-6
rc_is "hours: any time" 0 hwin_open 12 0
(
  # shellcheck disable=SC1091
  source <(sed -n '/^# one value of the config/,/^root_trusted_file() {/p' src/client.sh | sed '$d')
  CONF=$TMPD/hold.conf; conf_trusted() { return 0; }
  date() { echo 12; }
  busctl() { echo "u $NM"; }
  printf '2-6\tup.hours\n' > "$CONF"; agent_hold; echo "$? $AGENT_HOLD"
  printf 'no\tup.metered\n' > "$CONF"; NM=3; agent_hold; echo "$? $AGENT_HOLD"
  NM=4; agent_hold; echo "$? $AGENT_HOLD"
  printf 'yes\tup.metered\n' > "$CONF"; NM=1; agent_hold; echo "$? $AGENT_HOLD"
) > "$TMPD/hold.out"
eq "agent_hold" "0 outside the hours for automatic updates (2-6)|0 the connection is metered|1 |1 |" "$(tr '\n' '|' < "$TMPD/hold.out")"

# root must not create or chown anything by a path inside the build user's own directory (it can plant symlinks there)
eq "install: nothing is created inside the directory of aau-build" "" "$(grep -E '^[^#]*install -d .*/var/cache/aau-build/' src/client.sh)"

# a lock that cannot be opened is not "another run": say so (the tests never run as root, so chmod 000 works)
(
  eval "$(grep -A4 '^lock_unreadable' src/client.sh | sed '/^$/q')"
  : > "$TMPD/noread.lock"; chmod 000 "$TMPD/noread.lock"
  lock_unreadable "$TMPD/noread.lock"; echo "$?"
  lock_unreadable "$TMPD/missing.lock"; echo "$?"
  chmod 600 "$TMPD/noread.lock"; lock_unreadable "$TMPD/noread.lock"; echo "$?"
) > "$TMPD/lock.out"
eq "lock: only an existing file without read access" "0 1 1" "$(j < "$TMPD/lock.out")"

# aau --log: colors stay, everything else that drives a terminal goes
(
  eval "$(sed -n '/^log_clean() {/,/^}/p' src/client.sh)"
  printf 'a\033[1;32mb\033[0m\n' | log_clean
  printf 'A\033cB\033[>cC\033P1;2q\033\\D\033]0;title\007E\033[2JF\033(0G\016H\302\233I\033[>4;2mJ\tK\n' | log_clean
  printf 'x\033]0;no end\n' | log_clean
  printf 'old\rnew\r\nspawn x --core\n' | log_clean
) > "$TMPD/clean.out"
eq "log_clean" "$(printf 'a\033[1;32mb\033[0m\nABCDEFGHIJ\tK\nx\nnew')" "$(cat "$TMPD/clean.out")"

# ---------------------------------------------------------------- accept-aur: diff against the accepted commit
chg_out=$(
  AB_DIR=$TMPD/chg; AB_STATE=$TMPD/chg/state; mkdir -p "$AB_STATE" "$AB_DIR/src/p"
  ab_run() { "$@"; }
  g() { git -C "$AB_DIR/src/p" -c user.name=t -c user.email=t@t "$@"; }
  g init -q; echo "depends=(a)" > "$AB_DIR/src/p/PKGBUILD"; g add PKGBUILD; g commit -qm 1; o=$(g rev-parse HEAD)
  echo "depends=(a b)" > "$AB_DIR/src/p/PKGBUILD"; g commit -qam 2; n=$(g rev-parse HEAD)
  ab_show_changes p "$n"
  printf 'c:%s\nm:x\n' "$o" > "$AB_STATE/p"; ab_show_changes p "$n"
)
case "$chg_out" in
  *"-depends=(a)"*"+depends=(a b)"*) ok ;;
  *) bad "ab_show_changes" "old and new depends" "$chg_out" ;;
esac

# ---------------------------------------------------------------- svc_norm
for c in "au.reboot yes yes" "au.reboot no warn" "au.reboot ask warn" \
         "pm.install yes yes" "pm.install no stop" "pm.install ask stop" \
         "au.pacnew yes stop" "au.pacnew ask stop" "au.pacnew no no" \
         "au.orphans ask notify" "au.orphans stop notify" "au.orphans yes yes" "au.news skip skip" "au.services smart smart"; do
  read -r k v want <<<"$c"
  eq "svc_norm $k $v" "$want" "$(svc_norm "$k" "$v")"
done

for c in "au.services ask skip" "au.services smart smart" "au.services all all" "au.pacnew ask notify"; do
  read -r k v want <<<"$c"
  eq "svc_default $k $v" "$want" "$(svc_default "$k" "$v")"
  svc_default_v "$k" "$v"; eq "svc_default_v $k $v" "$want" "$SN"
done

# ---------------------------------------------------------------- ab_hex_of
eq "hex git"          "e979638"  "$(ab_hex_of 0.17.4.r2.ge979638-2)"
eq "hex none"         ""         "$(ab_hex_of 1.0-1)"
eq "hex: digits only after .g is a git hash" "1234567" "$(ab_hex_of r100.g1234567-1)"
eq "hex: noctalia (9 digits)" "558209818" "$(ab_hex_of 1:5.8.0.r6669.g558209818-1)"
eq "hex: digits only after a plain dot may be a date" "" "$(ab_hex_of 1.0.20240101-1)"
eq "hex abcdef0"      "abcdef0"  "$(ab_hex_of 20240101.gabcdef0-1)"
eq "hex: digits only after r<count>" "3156055" "$(ab_hex_of 1:1.1.0.r2093.3156055-1)"

# ---------------------------------------------------------------- news_clean
eq "news_clean control chars" "ab (Y/n)" "$(printf 'a\001b [Y/n]\n' | news_clean)"
eq "news_clean y/N"       "(y/N)"    "$(printf '[y/N]\n' | news_clean)"
eq "news_clean multi"     "(v/s/r/o/q)" "$(printf '[v/s/r/o/q]\n' | news_clean)"
eq "news_clean drops C1 controls (CSI/OSC/ST as UTF-8)" "a31m0;xb" "$(printf 'a\xc2\x9b31m\xc2\x9d0;x\xc2\x9cb\n' | news_clean)"
eq "news_clean keeps UTF-8 text (e-acute, em dash)" $'\xc3\xa9 \xe2\x80\x94 ok' "$(printf '\xc3\xa9 \xe2\x80\x94 ok\n' | news_clean)"
eq "news_clean drops the raw-block markers" "ab" "$(printf 'a\002b\003\n' | news_clean)"

# ---------------------------------------------------------------- ab_field
qi=$'Name            : x\nProvides        : libfoo.so=1-64  bar>=2\nDepends On      : None\n'
eq "ab_field Provides" "bar libfoo.so" "$(ab_field Provides <<<"$qi" | j)"
eq "ab_field None"     ""              "$(ab_field 'Depends On' <<<"$qi" | j)"

# ---------------------------------------------------------------- held_back (pacman stubbed)
pacman() {
  [ "$1" = -Si ] || return 1
  case "$3" in
    foo) printf 'Repository      : chaotic-aur\n' ;;
    bar) printf 'Repository      : extra\n' ;;
  esac
}
in_=$'foo 1 -> 2\nbar 1 -> 2\nbaz 1 -> 2'
AAU_HOLD="foo bar";  eq "held_back names"    "foo" "$(held_back "$in_")"
AAU_HOLD='*';        eq "held_back asterisk" "foo" "$(held_back "$in_")"
AAU_HOLD='';         eq "held_back empty"    ""    "$(held_back "$in_")"
AAU_HOLD='../x foo'; eq "held_back bad name" "foo" "$(held_back "$in_")"
unset -f pacman

# ---------------------------------------------------------------- AUR baseline (ab_*)
AB_STATE="$TMPD/state"; mkdir -p "$AB_STATE"
printf 'c:abc\nm:alice\nh:https://github.com\ni:foo.install:deadbeef\n' > "$AB_STATE/pkg"
ok_facts=$'h:https://github.com\ni:foo.install:deadbeef'
rc_is "gate: agrees"          0 ab_gate pkg alice "$ok_facts"
rc_is "gate: no facts"        0 ab_gate pkg alice ""
eq "gate: maintainer"   "maintainer alice -> bob" "$(ab_gate pkg bob "$ok_facts")"
rc_is "gate: maintainer rc"   1 ab_gate pkg bob "$ok_facts"
eq "gate: new host"     "new source host https://evil.com" "$(ab_gate pkg alice 'h:https://evil.com')"
eq "gate: new install script" "new or changed install script foo.install" "$(ab_gate pkg alice 'i:foo.install:cafe')"
eq "gate: no baseline"  "no baseline" "$(ab_gate nopkg alice '')"
ln -s /etc/hostname "$AB_STATE/lnk"
eq "gate: a symlink is no baseline" "no baseline" "$(ab_gate lnk alice '')"
ab_rec_put rt c123 bob <<<"h:https://x"
eq "rec_put content" "c:c123 m:bob h:https://x" "$(cat "$AB_STATE/rt" | j)"
rc_is "gate after rec_put" 0 ab_gate rt bob "h:https://x"
printf 'c:abc\nm:alice\nh:https://github.com\nv:2\n' > "$AB_STATE/pkg2"
printf 'c:abc\nm:alice\nv:2\ns:SKIP\n' > "$AB_STATE/pkg3"
rc_is "gate: SKIP is ignored with an old baseline (no v:2)" 0 ab_gate pkg alice 's:SKIP'
eq "gate: new SKIP with a v:2 baseline" "source without checksum (SKIP) appeared" "$(ab_gate pkg2 alice 's:SKIP')"
rc_is "gate: SKIP already in the baseline" 0 ab_gate pkg3 alice 's:SKIP'
rc_is "gate: v:2 in the facts is not a new fact" 0 ab_gate pkg alice 'v:2'

# ---------------------------------------------------------------- catalog
bad_rows=$(printf '%s\n' "$CATALOG" | awk -F'|' 'NF < 9 { print $1 }' | j)
eq "catalog: 9 fields per row" "" "$bad_rows"
dups=$(printf '%s\n' "$CATALOG" | cut -d'|' -f1 | sort | uniq -d | j)
eq "catalog: unique keys" "" "$dups"
bt=$(printf '%s\n' "$CATALOG" | awk -F'|' '$5 !~ /^(yn|list|opt|text)$/ || $3 !~ /^[ab]$/ { print $1 }' | j)
eq "catalog: valid type and level" "" "$bt"

load_catalog
for ((i = 0; i < ${#K[@]}; i++)); do
  if [ "${T[i]}" = yn ] || [ "${T[i]}" = list ]; then
    [ -n "${IDS[i]}" ] && ok || bad "catalog: ${K[i]} has a question text" "non-empty" ""
  fi
  [ -n "${DE[i]}" ] && ok || bad "catalog: ${K[i]} has a description" "non-empty" ""
  [ "${T[i]}" = text ] && continue
  case " $(opts_of "$i") " in
    *" ${D[i]} "*) ok ;;
    *) bad "default of ${K[i]} is allowed" "one of: $(opts_of "$i")" "${D[i]}" ;;
  esac
  if is_split "$i"; then
    sv=$(svc_norm "${K[i]}" "${D[i]}")
    case " $(sopts_of "$i") " in
      *" $sv "*) ok ;;
      *) bad "service default of ${K[i]} is allowed" "one of: $(sopts_of "$i")" "$sv" ;;
    esac
  fi
done
eq "idx_of missing" -1 "$(idx_of no.such.key)"
[ "$(idx_of pm.install)" -ge 0 ] && ok || bad "idx_of pm.install" ">=0" "$(idx_of pm.install)"
i=$(idx_of au.news); V[i]=ask; VS[i]=stop
AUTO=0; mode_val "$i"; eq "mode_val manual"  ask  "$MV"
AUTO=1; mode_val "$i"; eq "mode_val service" stop "$MV"
AUTO=0

# ---------------------------------------------------------------- root: PATH is reset before the first command runs
# (tests never run as root, so the order is checked in the source: no command substitution may come first)
cm_first=$(grep -nE '\$\(|`' src/common.sh | grep -vE '^[0-9]+:[[:space:]]*#' | head -n 1 | cut -d: -f1)
cm_path=$(grep -n 'export PATH=/usr/local/sbin:/usr/local/bin:/usr/bin' src/common.sh | head -n 1 | cut -d: -f1)
if [ -n "$cm_path" ] && [ -n "$cm_first" ] && [ "$cm_path" -lt "$cm_first" ]; then ok; else bad "common.sh resets PATH as root before the first command substitution" "PATH line < first \$(...) line" "PATH line ${cm_path:-none}, first command at ${cm_first:-none}"; fi
grep -qE 'if \[ "\$\{EUID:-1\}" = 0 \]; then export PATH=' src/common.sh && ok || bad "the early PATH reset uses EUID (no command needed)" "EUID test" "not found"

# ---------------------------------------------------------------- AB_SENS_RE
printf 'x\n' | grep -E "$AB_SENS_RE" >/dev/null 2>&1; r=$?
if [ "$r" -le 1 ]; then ok; else bad "AB_SENS_RE is a valid regex (grep rc)" "0 or 1" "$r"; fi
for p in etc/passwd boot/vmlinuz usr/share/libalpm/hooks/x.hook usr/lib/systemd/system/a.service \
         usr/lib/udev/rules.d/70-x.rules usr/lib/sysusers.d/x.conf usr/share/polkit-1/rules.d/x.rules usr/share/dbus-1/system.d/x.conf usr/share/dbus-1/system-services/x.service \
         usr/lib/python3.13/site-packages/x.pth usr/lib/python3.9/site-packages/sitecustomize.py usr/lib/python3/site-packages/usercustomize.py usr/share/fish/vendor_conf.d/x.fish \
         usr/bin/checkrebuild usr/bin/msgunfmt usr/bin/gettext; do
  printf '%s\n' "$p" | grep -qE "$AB_SENS_RE" && ok || bad "AB_SENS_RE matches: $p" match "no match"
done
for p in usr/bin/foo usr/bin/gettext-helper usr/bin/checkrebuild-x usr/share/doc/etc/x usr/lib/libfoo.so usr/lib/python3.13/site-packages/mod/x.pth usr/lib/python3.13/site-packages/mod.py usr/share/fish/vendor_completions.d/x.fish; do
  printf '%s\n' "$p" | grep -qE "$AB_SENS_RE" && bad "AB_SENS_RE does not match: $p" "no match" match || ok
done

# a command that the root part looks up by name (command -v X) and then runs is a place where a NEW file usr/bin/X in an
# auto-built package would run as root (root's PATH ends in /usr/bin). New files there are refused through AB_SENS_RE,
# unless X cannot be taken over: a hard dependency is installed already (pacman refuses to overwrite the file of another
# package), or it is only ever run as the normal user / the build user. A new "command -v" in the root code fails here
# until it is added to AB_SENS_RE or to the list below with the reason.
#   hard dependencies: checkupdates pacdiff paccache (pacman-contrib), expect, flock (util-linux), systemd-inhibit
#   loginctl (systemd), sudo, python3, getcap (libcap)
#   run as the normal user / build user, never as root: paru flatpak notify-send gdbus aur-scan xdg-terminal-exec
root_cmd_safe=" checkupdates pacdiff paccache expect flock systemd-inhibit systemd-run loginctl sudo python3 getcap paru flatpak notify-send gdbus aur-scan xdg-terminal-exec "
root_cmds=$(grep -hE 'command -v [A-Za-z0-9_.-]+' src/engine.sh src/common.sh src/root-main.sh | grep -vE '^[[:space:]]*#' \
  | grep -oE 'command -v [A-Za-z0-9_.-]+' | awk '{ print $3 }' | sort -u)
eq "the root code looks up some commands by name (the list is not empty)" 1 "$([ -n "$root_cmds" ] && echo 1 || echo 0)"
for c in $root_cmds; do
  case "$root_cmd_safe" in *" $c "*) ok; continue ;; esac
  printf 'usr/bin/%s\n' "$c" | grep -qE "$AB_SENS_RE" && ok \
    || bad "root runs '$c' by name: a new usr/bin/$c must be refused (AB_SENS_RE) or '$c' listed as safe in tests/run.sh" match "no match"
done

# ---------------------------------------------------------------- AB_HASH_RE
for p in usr/share/dbus-1/system.d/x.conf usr/share/polkit-1/rules.d/x.rules usr/lib/sysusers.d/x.conf usr/lib/systemd/system/a.service; do
  printf '%s\n' "$p" | grep -qE "$AB_HASH_RE" && ok || bad "AB_HASH_RE matches: $p" match "no match"
done
for p in etc/passwd usr/bin/foo usr/lib/libfoo.so; do
  printf '%s\n' "$p" | grep -qE "$AB_HASH_RE" && bad "AB_HASH_RE does not match: $p" "no match" match || ok
done

# ---------------------------------------------------------------- ab_clean
eq "ab_clean: newlines and [Y/n]" "a b (Y/n)" "$(ab_clean $'a\nb [Y/n]')"
eq "ab_clean: control characters" "ab" "$(ab_clean $'a\001b')"
x=$(ab_clean "$(printf 'x%.0s' $(seq 1 300))"); eq "ab_clean: length limit" 200 "${#x}"

# ---------------------------------------------------------------- prune_logs
LD="$TMPD/logs"; mkdir -p "$LD"
for n in $(seq 1 12); do touch -d "$((n + 10)) days ago" "$LD/aau-old$n.log"; done
prune_logs "$LD"; eq "prune_logs: the 10 newest old logs stay" 10 "$(ls "$LD" | wc -l)"
for n in $(seq 1 12); do touch "$LD/aau-new$n.log"; done
prune_logs "$LD"; eq "prune_logs: fresh stay, old go" 12 "$(ls "$LD" | wc -l)"

# ---------------------------------------------------------------- warn_regex (what counts as a warning/error line)
if grep -qP x <<<x 2>/dev/null; then
  wre=$(warn_regex)
  tcl_match() { # label regex sample want (0 = match): the same regex run by Tcl, the engine that expect really uses
    command -v expect >/dev/null 2>&1 || return 0
    local r
    RE=$2 SAMPLE=$3 expect -c 'if {[catch {regexp -- $env(RE) $env(SAMPLE)} m]} { puts stderr "tcl: $m"; exit 2 }; exit [expr {$m ? 0 : 1}]'
    r=$?
    eq "$1 (Tcl)" "$4" "$r"
  }
  wm() { printf '%b\n' "$2" | grep -qP -- "$wre"; local r=$?; eq "warn_regex: $1" "$3" "$r"; tcl_match "warn_regex: $1" "$wre" "$(printf '%b\n' "$2")" "$3"; }
  wm "warning marker"               '==> WARNING: something'                     0
  wm "error marker"                 '==> ERROR: boom'                            0
  wm "pacman error"                 'error: failed to commit transaction'        0
  wm "colored marker"               '\e[1;31m==> ERROR: x'                       0
  wm "ignored firmware warning"     '==> WARNING: Possibly missing firmware for module x' 1
  wm "mid-line text is no marker"   'see error: in the middle'                   1
  wm "plain output"                 'upgrading foo...'                           1
  wm "pacman warning is not a hard warning" 'warning: foo is up to date -- reinstalling' 1
  swre=$(soft_warn_regex)
  sm() { printf '%b\n' "$2" | grep -qP -- "$swre"; local r=$?; eq "soft_warn_regex: $1" "$3" "$r"; tcl_match "soft_warn_regex: $1" "$swre" "$(printf '%b\n' "$2")" "$3"; }
  sm "pacman warning"               'warning: foo is up to date -- reinstalling' 0
  sm "colored pacman warning"       '\e[1;33mwarning: foo is up to date'         0
  sm "after other lines"            'upgrading foo...\nwarning: bar'             0
  sm "pacnew is handled elsewhere"  'warning: /etc/x installed as /etc/x.pacnew' 1
  sm "pacsave is handled elsewhere" 'warning: /etc/x saved as /etc/x.pacsave'    1
  sm "pacnew in another language"   'ostrzeżenie: /etc/x zainstalowano jako /etc/x.pacnew' 1
  sm "hook marker is the hard level" '==> WARNING: x'                            1
  sm "mid-line text is no marker"   'see warning: in the middle'                 1
  sm "ignored firmware warning"     'warning: Possibly missing firmware for x'   1
  sm "plain output"                 'upgrading foo...'                           1
  sm "narrow table, with colors"    '\e[1;33mwarning: \e[0minsufficient columns available for table display' 1
  gettext() { printf 'niewystarczająca szerokość okna, aby wyświetlić tabelę\n'; }
  LOC["pacman|warning:"]='ostrzeżenie:'
  swre=$(soft_warn_regex)
  sm "narrow table, translated"     '\e[1;33mostrzeżenie: \e[0mniewystarczająca szerokość okna, aby wyświetlić tabelę' 1
  sm "other translated warning"     '\e[1;33mostrzeżenie: \e[0mcoś innego' 0
  unset -f gettext; unset 'LOC[pacman|warning:]'
  # makepkg and the hooks print their markers translated too (pacman-scripts), paru has its own "error:"
  LOC["pacman-scripts|WARNING:"]='OSTRZEŻENIE:'; LOC["pacman-scripts|ERROR:"]='BŁĄD:'; LOC["paru|error:"]='fehler:'
  wre=$(warn_regex)
  wm "translated makepkg warning"   '==> OSTRZEŻENIE: coś'  0
  wm "translated makepkg error"     '==> BŁĄD: coś'         0
  wm "english marker still matches" '==> WARNING: something' 0
  wm "translated paru error"        'fehler: coś'           0
  unset 'LOC[pacman-scripts|WARNING:]' 'LOC[pacman-scripts|ERROR:]' 'LOC[paru|error:]'
  wre=$(warn_regex)
  wm "no translation loaded, no match" '==> OSTRZEŻENIE: coś' 1
  eq "build_rules: AUR review keeps the keyboard" 1 "$(build_rules | grep -c $'^hold\tyn\t.*(?:Proceed to review')"
  eq "build_rules: accepting is your answer" 1 "$(build_rules | grep -c $'^ask\tyn\t.*(?:Accept changes')"
  LOC["paru|Proceed with installation?"]="Kontynuowac instalacje?"   # paru's wording differs from pacman's
  eq "build_rules: with review no paru install rule" 0 "$(build_rules | grep -c 'Kontynuowac instalacje')"
  i=$(idx_of pr.noreview); V[i]=yes
  eq "build_rules: without review paru's translated install question follows pm.install" 1 "$(build_rules | grep -c $'^yes\tyn\t.*Kontynuowac instalacje')"
  V[i]=no; unset 'LOC[paru|Proceed with installation?]'
  pre=$(paru_regex "Proceed with installation?")
  for s in '[Y/n]' '[Y/n]:' '[Y/n]：'; do
    grep -qP -- "$pre" <<<":: Proceed with installation? $s "; eq "paru_regex: $s" 0 $?
    tcl_match "paru_regex: $s" "$pre" ":: Proceed with installation? $s " 0
  done
  eq "build_rules: has the soft warning rule" 1 "$(build_rules | grep -c $'^soft\tsoftwarn\t')"
  eq "build_rules: nt.pacwarn=no (AAU_SOFTWARN=0) removes it" 0 "$(AAU_SOFTWARN=0 build_rules | grep -c $'^soft\tsoftwarn\t')"
else
  echo "skipping the warn_regex tests (no grep -P)"
fi

# paru uses the same code for an empty result and some failures
save_fn as_user
as_user() {
  printf '%s' "${QUERY_OUT:-}"
  printf '%s' "${QUERY_ERROR:-}" >&2
  return "${QUERY_RC:-1}"
}
rc_is "AUR query accepts a silent exit 1" 0 aur_update_list
QUERY_ERROR="network unavailable" rc_is "AUR query reports an exit 1 with diagnostics" 1 aur_update_list
QUERY_OUT="partial output" QUERY_RC=2 rc_is "AUR query reports other failures" 2 aur_update_list
eq "AUR query passes through a successful package list" "foo 1 -> 2" "$(QUERY_OUT='foo 1 -> 2' QUERY_RC=0 aur_update_list)"
restore_fn as_user

# Smart restart: an exception wins over the protected list.
AAU_SERVICES_PROT='bluetooth.service' AAU_SERVICES_ALLOW='' \
  rc_is "smart restart: no exceptions, Bluetooth stays" 0 svc_keep bluetooth.service
AAU_SERVICES_PROT='bluetooth.service' AAU_SERVICES_ALLOW='bluetooth' \
  rc_is "smart restart: an exception wins" 1 svc_keep bluetooth.service
AAU_SERVICES_PROT='vpn@*.service' AAU_SERVICES_ALLOW='vpn@*' \
  rc_is "smart restart: a wildcard exception wins" 1 svc_keep vpn@office.service
AAU_SERVICES_PROT='bluetooth.service' AAU_SERVICES_ALLOW='printer' \
  rc_is "smart restart: another exception changes nothing" 0 svc_keep bluetooth.service
AAU_SERVICES_PROT='bluetooth.service' AAU_SERVICES_ALLOW='' \
  rc_is "smart restart: an unlisted service restarts" 1 svc_keep example.service

# ---------------------------------------------------------------- rollback_tx
printf '%s\n' \
  "[2026-01-01T10:00:00+0100] [PACMAN] Running 'pacman -Syu'" \
  "[2026-01-01T10:00:01+0100] [ALPM] transaction started" \
  "[2026-01-01T10:00:02+0100] [ALPM] upgraded foo (1.0-1 -> 1.1-1)" \
  "[2026-01-01T10:00:02+0100] [ALPM] installed bar (2.0-1)" \
  "[2026-01-01T10:00:03+0100] [ALPM] transaction completed" \
  "[2026-01-02T10:00:01+0100] [ALPM] transaction started" \
  "[2026-01-02T10:00:02+0100] [ALPM] upgraded baz (1:1-1 -> 1:2-1)" \
  "[2026-01-02T10:00:03+0100] [ALPM] transaction interrupted" \
  "[2026-01-03T10:00:01+0100] [ALPM] transaction started" \
  "[2026-01-03T10:00:02+0100] [ALPM] removed qux (3.0-1)" \
  "[2026-01-03T10:00:03+0100] [ALPM] transaction completed" > "$TMPD/pacman.log"
eq "rollback_tx 1: newest completed transaction" $'2026-01-03T10:00:01+0100\nremoved\tqux\t3.0-1\t' "$(rollback_tx 1 < "$TMPD/pacman.log")"
eq "rollback_tx 2: the interrupted one is skipped" $'2026-01-01T10:00:01+0100\nupgraded\tfoo\t1.0-1\t1.1-1\ninstalled\tbar\t2.0-1\t' "$(rollback_tx 2 < "$TMPD/pacman.log")"
eq "rollback_tx 3: there are only two" "" "$(rollback_tx 3 < "$TMPD/pacman.log")"
eq "rollback_tx: timestamp selects the older transaction" "$(rollback_tx 2 < "$TMPD/pacman.log")" \
  "$(rollback_tx 2026-01-01T10:00:01+0100 < "$TMPD/pacman.log")"
cat "$TMPD/pacman.log" "$TMPD/pacman.log" > "$TMPD/duplicate.log"
rc_is "rollback_tx: ambiguous timestamp is rejected" 2 rollback_tx 2026-01-01T10:00:01+0100 < "$TMPD/duplicate.log"

if [ -f build/aau ]; then
  mkdir -p "$TMPD/rollback-bin" "$TMPD/rollback-cache"
  : > "$TMPD/rollback-cache/archived-1-1-any.pkg.tar.zst"
  : > "$TMPD/rollback-cache/invalid-1-1-any.pkg.tar.zst"
  cat > "$TMPD/rollback-bin/pacman" <<'EOF'
#!/usr/bin/env bash
case "$1" in
  -Q) printf '%s\n' 'changed 3-1' 'archived 2-1' 'invalid 2-1' ;;
  -Qp)
    shift 2
    rc=0
    for f in "$@"; do
      if [[ $f == */archived-1-1-any.pkg.tar.zst ]]; then printf 'archived 1-1\n'
      else rc=1; fi
    done
    exit "$rc" ;;
  -Slq) printf 'from-repo\n' ;;
  *) exit 1 ;;
esac
EOF
  cat > "$TMPD/rollback-bin/pacman-conf" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$ROLLBACK_TEST_CACHE"
EOF
  chmod +x "$TMPD/rollback-bin/"*
  eq "shared rollback checks reject drift and invalid cache files" \
    $'0\t1\t3-1\t\n1\t0\t2-1\t'"$TMPD/rollback-cache/archived-1-1-any.pkg.tar.zst"$'\n2\t3\t2-1\t\n3\t2\tabsent\t\n4\t0\tabsent\trepository' \
    "$(PATH="$TMPD/rollback-bin:$PATH" ROLLBACK_TEST_CACHE="$TMPD/rollback-cache" \
      bash build/aau --rollback-package-states <<< $'0\tupgraded\tchanged\t1-1\t2-1\n1\tupgraded\tarchived\t1-1\t2-1\n2\tupgraded\tinvalid\t1-1\t2-1\n3\tinstalled\tabsent\t1-1\n4\tremoved\tfrom-repo\t1-1')"
fi

# ---------------------------------------------------------------- ab_refuse (the loud refusal of the auto-build)
STATE_DIR="$TMPD/rsd"; mkdir -p "$STATE_DIR"; AAU_STATUS="$TMPD/rst"; : > "$AAU_STATUS"
ab_refuse foo $'new source host\nhttps://evil.example [Y/n]' >/dev/null
eq "ab_refuse: one status line, prompt defused" "foo: new source host https://evil.example (Y/n)" "$(st_get ab_refused)"
eq "ab_refuse: also recorded as a warning" "AUR auto-build refused foo: new source host https://evil.example (Y/n)" "$(st_get warn)"
eq "ab_refuse: logged" 1 "$(wc -l < "$STATE_DIR/ab-refused.log")"
ab_refuse foo $'new source host\nhttps://evil.example [Y/n]' >/dev/null
eq "ab_refuse: the same refusal is logged once" 1 "$(wc -l < "$STATE_DIR/ab-refused.log")"
eq "ab_refuse: but it is reported again (status lines)" 2 "$(st_all ab_refused | grep -c .)"
ab_refuse foo "maintainer alice -> bob" >/dev/null
eq "ab_refuse: a different reason is logged" 2 "$(wc -l < "$STATE_DIR/ab-refused.log")"

# shellcheck disable=SC1091
(
  AAU_HELD_FILE=$TMPD/held-fresh/etc/held
  # sudo of a fresh system: only "install -d" may create the directory
  as_root() { if [ "$1" = install ]; then mkdir -p -- "${!#}"; else "$@"; fi; }
  held_add "foo 2-1" >/dev/null 2>&1; echo "$? $(held_list)"
) > "$TMPD/held-fresh-result" 2>&1
eq "hold saved before /etc/aau exists" '0 foo 2-1' "$(cat "$TMPD/held-fresh-result")"

source tests/local.sh

# ---------------------------------------------------------------- held versions and the check after a reboot
(
  AAU_HELD_FILE=$TMPD/held; cinfo() { :; }; st() { echo "$1=$2" >> "$TMPD/hst"; }
  held_add "foo 2-1" "bar-git 1.r5.7715b58-1"
  held_split $'foo 1-1 -> 2-1\nbaz 1 -> 2'; echo "$HV_SKIP|$HV_KEEP"
  held_split 'foo 1-1 -> 3-1'; echo "$HV_SKIP|$HV_KEEP"
  held_commit bar-git 7715b58aaaa && echo held
  held_commit bar-git 1234567aaaa || echo free
  held_remove foo; held_list
  AAU_HEALTH_FILE=$TMPD/health; FAILED_BEFORE=old.service
  failed_units() { printf 'new.service\nold.service\n'; }
  AAU_BOOT_ID=a; health_arm; health_check; cat "$TMPD/hst" 2>/dev/null
  AAU_BOOT_ID=b; health_check; cat "$TMPD/hst"; [ -e "$TMPD/health" ] || echo gone
) > "$TMPD/held-result" 2>&1
eq "held versions and health after reboot" $'foo|baz 1 -> 2\n|foo 1-1 -> 3-1\nheld\nfree\nbar-git 1.r5.7715b58-1\nafter_boot=new.service\ngone' "$(cat "$TMPD/held-result")"

# ---------------------------------------------------------------- held: when and why
(
  AAU_HELD_FILE=$TMPD/held2
  printf 'old 1-1\n' > "$AAU_HELD_FILE"
  date() { echo 1000; }
  HELD_WHY="undone (transaction x)" held_add "new 2-1"
  date() { echo 2000; }
  HELD_WHY="later" held_add "new 2-1" "third 3-1"
  held_rows; echo --; held_list; echo --
  held_remove third; held_rows; echo --
  pacman() { case "$3" in old) echo "old 9-1" ;; esac; }
  vercmp() { echo 1; }
  held_prune; held_rows
) > "$TMPD/held2-result" 2>&1
eq "held: time and reason are kept by add, remove and prune" \
  $'new 2-1 1000 undone (transaction x)\nold 1-1\nthird 3-1 2000 later\n--\nnew 2-1\nold 1-1\nthird 3-1\n--\nnew 2-1 1000 undone (transaction x)\nold 1-1\n--\nnew 2-1 1000 undone (transaction x)' \
  "$(cat "$TMPD/held2-result")"

# shellcheck disable=SC1091
source tests/status.sh
source tests/localpkg.sh
source tests/localbuild.sh

eval "$(sed -n '/^run_now_file() /p;/^run_now_take() {/,/^}/p' src/client.sh)"
: > "$TMPD/run-now"
eq "run-now: a request is taken once" "0 1" "$(AAU_RUN_NOW_FILE=$TMPD/run-now; run_now_take; a=$?; run_now_take; echo "$a $?")"

# ---------------------------------------------------------------- aurck_verdict (run_aurck stubbed)
# shellcheck disable=SC1091
source src/aurck.sh
aurck_flag() { echo "${MOCK_CHAOTIC:-1}"; }
run_aurck() { printf '%s\n' "$MOCK_OUT"; return "$MOCK_RC"; }
MOCK_CHAOTIC=1
MOCK_RC=1; MOCK_OUT=$' ✘ foo  aur  missing  -\n ✔ bar  aur  ok'
aurck_verdict; eq "aurck_verdict: rc" 1 "$?"
eq "aurck_verdict: the package with a problem" "foo" "${AURCK_BAD% }"
eq "aurck_verdict: hold"  "foo " "$AURCK_HOLD"
eq "aurck_verdict: not infrastructure" 0 "$AURCK_INFRA"
MOCK_RC=3; MOCK_OUT=$' ? foo  aur  ok  no net'
aurck_verdict
eq "aurck_verdict: rc 3 = infrastructure" 1 "$AURCK_INFRA"
eq "aurck_verdict: rc 3 holds everything" "*" "$AURCK_HOLD"
MOCK_CHAOTIC=0; aurck_verdict
eq "aurck_verdict: chaotic switched off = no hold" "" "$AURCK_HOLD"
MOCK_CHAOTIC=1
MOCK_RC=0; MOCK_OUT='warning: aur-scan not found; scan skipped'
aurck_verdict; eq "aurck_verdict: rc 0" 0 "$?"
eq "aurck_verdict: warning of a passing check" "warning: aur-scan not found; scan skipped" "$AURCK_WARN"

eq "aurck_clean: colors survive" $'\e[31mmissing\e[0m' "$(printf '\033[31mmissing\033[0m\n' | aurck_clean)"
eq "aurck_clean: other sequences and controls go" "[2Jab]0;x (Y/n)31m" "$(printf '\033[2Ja\002b\003\033]0;x\007 [Y/n]\03431m\n' | aurck_clean)"

# ---------------------------------------------------------------- stubbed suites
source tests/gate.sh
source tests/dbsync.sh
source tests/collect.sh
source tests/hm.sh
source tests/vcs.sh
source tests/devel.sh
source tests/terminal.sh
source tests/downloads.sh
source tests/pending.sh
source tests/libs.sh
source tests/expect-eof.sh
source tests/rollback.sh
source tests/prompts.sh
source tests/deps.sh
source tests/tclrules.sh
source tests/core.sh
source tests/sandbox.sh
source tests/audit.sh
source tests/review.sh
source tests/stopped.sh
source tests/gaps.sh
source tests/vaur.sh
source tests/source.sh
source tests/strict.sh
source tests/when.sh
# a syntax error would silently drop the rest of a sourced suite
for f in tests/*.sh; do rc_is "syntax $f" 0 bash -n "$f"; done

# ---------------------------------------------------------------- ab_seen (the cooldown counts from the first sighting)
AB_STATE="$TMPD/state"
now_=$(date +%s)
r1=$(ab_seen tseen abc 1000)
if [ "$r1" -ge "$now_" ]; then ok; else bad "ab_seen: an old committer date does not shorten the cooldown" ">= $now_" "$r1"; fi
eq "ab_seen: the same commit keeps the first sighting" "$r1" "$(ab_seen tseen abc 1000)"
r3=$(ab_seen tseen def 1000)
if [ "$r3" -ge "$now_" ]; then ok; else bad "ab_seen: a new commit starts a new cooldown" ">= $now_" "$r3"; fi
fut_=$((now_ + 9999))
eq "ab_seen: a date in the future wins" "$fut_" "$(ab_seen tseen2 abc "$fut_")"

# ---------------------------------------------------------------- config round trip (replaces the catalog arrays: keep it late)
source tests/config.sh
source tests/risk.sh
source tests/onewindow.sh
# shellcheck disable=SC1091
source tests/mouse.sh
source tests/appimage.sh
source tests/notify.sh
source tests/news.sh

# ---------------------------------------------------------------- report of the auto-build (AUR tab)
fg=$(mktemp -d)
forget() { : > "$fg/ab-status.tsv"; : > "$fg/ab-p.status"; (STATE_DIR=$fg AAU_PART=$1 AAU_AB=$2 AAU_AUR_ON=1 AAU_AB_PKGS=$3; ab_forget); ls "$fg" | wc -l; }
eq "ab_forget: kept while the lists hold something" 2 "$(forget root 1 foo)"
eq "ab_forget: empty lists" 0 "$(forget root 1 "")"
eq "ab_forget: auto-build off" 0 "$(forget root 0 foo)"
eq "ab_forget: not in a manual run" 2 "$(forget all 0 "")"
rm -rf -- "$fg"

# ---------------------------------------------------------------- aau-logs (python)
python3 tests/aaulogs.py
eq "aau-logs (python)" 0 "$?"
python3 tests/unread.py
eq "unread warnings (python)" 0 "$?"
python3 tests/onewindow.py
eq "one window for the logs (python)" 0 "$?"
python3 tests/warnrules.py
eq "warning rules (python)" 0 "$?"
python3 tests/aautray.py
eq "aau-tray (python)" 0 "$?"
python3 tests/aaterminal.py
eq "aau-terminal (python)" 0 "$?"
python3 tests/i18n.py
eq "i18n (python)" 0 "$?"

# ---------------------------------------------------------------- version stamps in the assembled files
if [ -f build/aau-logs ]; then
  if grep -qE '^__version__ = "[^@"]+"' build/aau-logs; then ok; else bad "build/aau-logs has __version__" '__version__ = "..."' "missing or @VERSION@ (run ./build.sh)"; fi
fi
for b in aau aau-root aau-config; do
  [ -f "build/$b" ] || continue
  if grep -qE '^AAU_VERSION="[^@"]+"' "build/$b"; then ok; else bad "build/$b has AAU_VERSION" 'AAU_VERSION="..."' "missing or @VERSION@ (run ./build.sh)"; fi
done

# ---------------------------------------------------------------- root service environment
if grep -q '^ProtectHome=' src/client.sh; then bad "aau-run.service must not set ProtectHome" "absent" "present"; else ok; fi
if sed -n '/tee "\$RUN_UNIT"/,/^EOT$/p' src/client.sh | grep -q '^ProtectKernelTunables='; then bad "aau-run.service must not set ProtectKernelTunables" "absent" "present"; else ok; fi
if grep -qx 'export HOME=/root' src/root-main.sh; then ok; else bad "aau-root sets HOME=/root" "present" "missing"; fi
if [ "$(grep -c '^Environment=LC_MESSAGES=C$' src/client.sh)" = 2 ]; then ok; else bad "both service units force English messages (LC_MESSAGES=C)" 2 "$(grep -c '^Environment=LC_MESSAGES=C$' src/client.sh)"; fi

# ---------------------------------------------------------------- consistency
while IFS= read -r p; do
  [ -n "$p" ] || continue
  case $p in \#*) continue ;; esac
  for f in src/engine.sh src/aau-logs; do
    if grep '@WARN_IGNORE@' "$f" | grep -qF -- "\"$p\""; then ok; else bad "WARN_IGNORE '$p' in $f" "present" "missing (sync with src/warn-ignore.txt)"; fi
  done
done < src/warn-ignore.txt

if [ -f build/aau-config ]; then
  if grep -q '^ab_pkg_gate()' build/aau-config; then bad "aau-config has no engine (run ./build.sh)" "no ab_pkg_gate" "found"; else ok; fi
  e=$( { bash build/aau-config --list; bash build/aau-config --undescribed; } 2>&1 >/dev/null )
  case "$e" in
    *"command not found"*|*"unbound variable"*) bad "aau-config --list/--undescribed without errors" "clean" "$e" ;;
    *) ok ;;
  esac
  o=$(bash build/aau-config --check --catalog 2>&1); r=$?
  case "$r" in 0) ok ;; 2) echo "skipping aau-config --check (no grep -P)" ;; *) bad "aau-config --check" "exit 0" "exit $r: $o" ;; esac
else
  echo "note: build/aau-config is missing (run ./build.sh), skipping --check"
fi

echo
if [ -t 3 ]; then printf '\r\033[K' >&3; fi
[ "$FAIL" -eq 0 ] || cat "$TEST_LOG" >&3
if [ -n "${AAU_TEST_SUMMARY_FILE:-}" ]; then
  printf '%s %s %s\n' "$PASS" "$FAIL" "$((PASS + FAIL))" > "$AAU_TEST_SUMMARY_FILE" || {
    echo "tests: cannot write summary to $AAU_TEST_SUMMARY_FILE" >&2
    exit 2
  }
else
  printf 'result: %s ok, %s failures\n' "$PASS" "$FAIL" >&3
fi
[ "$FAIL" -eq 0 ]
