# tests/hm.sh - sourced by tests/run.sh: hm_before and preflight with stubs
AAU_STATUS="$TMPD/hst"; STATE_DIR="$TMPD/hsd"; mkdir -p "$STATE_DIR"
save_fn as_root; save_fn ask_yn; save_fn hm_trusted
hm_trusted() { return 0; }
as_root() { printf '%s\n' "mirror preview"; [ -z "${MOCK_HM_OUT:-}" ] || printf '%s\n' "$MOCK_HM_OUT" >&2; return "${MOCK_HM_RC:-0}"; }
ask_yn() { MOCK_ASKED=1; return "${MOCK_ASK_RC:-0}"; }

hmcase() { # label want-rc want-warnings want-asked
  : > "$AAU_STATUS"; MOCK_ASKED=0
  hm_before >/dev/null 2>&1; local rc=$?
  eq "hm_before $1: rc" "$2" "$rc"
  eq "hm_before $1: warnings recorded" "$3" "$(st_all warn | grep -c .)"
  eq "hm_before $1: question asked" "$4" "$MOCK_ASKED"
}
NONE="hm: no mirror list was updated"
AAU_HM=1 MOCK_HM_RC=0 AAU_AUTO=0 hmcase "healthy" 0 0 0
out=$(AAU_HM=1 MOCK_HM_OUT='hm: warning: stale status' hm_before)
eq "hm hides routine output and displays diagnostics" $'Checking the mirrors ...\nhm: warning: stale status' "$out"

AAU_HM=0 MOCK_HM_RC=1 AAU_AUTO=0 hmcase "switched off" 0 0 0
AAU_HM=1 MOCK_HM_RC=1 MOCK_HM_OUT=$NONE AAU_HM_NONE=ask AAU_AUTO=0 MOCK_ASK_RC=0 hmcase "no healthy mirror, you say yes" 0 0 1
AAU_HM=1 MOCK_HM_RC=1 MOCK_HM_OUT=$NONE AAU_HM_NONE=ask AAU_AUTO=0 MOCK_ASK_RC=1 hmcase "no healthy mirror, you say no" 2 0 1
AAU_HM=1 MOCK_HM_RC=1 MOCK_HM_OUT=$NONE AAU_HM_NONE=ask AAU_AUTO=1 hmcase "no healthy mirror, service (ask = stop)" 1 1 1
AAU_HM=1 MOCK_HM_RC=1 MOCK_HM_OUT=$NONE AAU_HM_NONE=go AAU_AUTO=0 hmcase "no healthy mirror, go" 0 0 0
AAU_HM=1 MOCK_HM_RC=1 MOCK_HM_OUT="boom" AAU_AUTO=0 hmcase "hm itself failed" 1 0 0
AAU_HM=1 MOCK_HM_RC=2 AAU_HM_PARTIAL=warn AAU_AUTO=0 hmcase "partial, warn" 0 1 0
AAU_HM=1 MOCK_HM_RC=2 AAU_HM_PARTIAL=go AAU_AUTO=0 hmcase "partial, go" 0 0 0
AAU_HM=1 MOCK_HM_RC=2 AAU_HM_PARTIAL=stop AAU_AUTO=0 hmcase "partial, stop" 1 0 0
AAU_HM=1 MOCK_HM_RC=3 AAU_HM_API=warn AAU_AUTO=0 hmcase "status unavailable, warn" 0 1 0
AAU_HM=1 MOCK_HM_RC=3 AAU_HM_API=stop AAU_AUTO=0 hmcase "status unavailable, stop" 1 0 0
R="none of the mirrors listed by the API is healthy (no active mirror would be left)"
: > "$AAU_STATUS"
AAU_HM=1 MOCK_HM_RC=2 MOCK_HM_OUT="WARNING: left unchanged: cachyos-v4: $R" AAU_HM_PARTIAL=warn AAU_AUTO=0 hm_before >/dev/null 2>&1
eq "hm: the warning names the reason" "hm: mirror lists left unchanged (exit 2): cachyos-v4: $R" "$(st_get warn)"
: > "$AAU_STATUS"
restore_fn as_root; restore_fn ask_yn; restore_fn hm_trusted

# ---- aau-hm itself, on a temporary pacman.conf with a stub curl
HMT="$TMPD/hmrun"; mkdir -p "$HMT/bin"
printf '[core]\nInclude = %s/mirrorlist\n' "$HMT" > "$HMT/pacman.conf"
sed "s#/etc/pacman.conf#$HMT/pacman.conf#g" src/aau-hm > "$HMT/hm"
printf '%s\n' '{"urls":[{"url":"https://good/","protocol":"https","active":true,"last_sync":"x","completion_pct":1.0,"delay":1}]}' > "$HMT/api"
printf '#!/bin/sh\nwhile [ $# -gt 0 ]; do [ "$1" != -o ] || { cp "%s/api" "$2"; exit 0; }; shift; done\n' "$HMT" > "$HMT/bin/curl"
# hm writes through sudo: never the real one in a test
printf '#!/bin/sh\n[ "$1" = -v ] && exit 0\nexec "$@"\n' > "$HMT/bin/sudo"
chmod +x "$HMT/bin/curl" "$HMT/bin/sudo"
hmrun() { printf '%s\n' "$@" > "$HMT/mirrorlist"; PATH="$HMT/bin:$PATH" HM_NOTIFY=never bash "$HMT/hm" >/dev/null 2>&1; echo $?; }
if command -v jq >/dev/null 2>&1; then
  eq "aau-hm: run with a disabled mirror the API dropped" 0 "$(hmrun 'Server = https://good/$repo' '#UH#Server = https://gone/$repo')"
  eq "aau-hm: that mirror stays disabled" '#UH#Server = https://gone/$repo' "$(tail -n 1 "$HMT/mirrorlist")"
  eq "aau-hm: Server=URL is not an empty list" 0 "$(hmrun 'Server=https://good/$repo')"
  printf '%s\n' '{"urls":[{"url":"https://good/","protocol":"https","active":true,"last_sync":"x","completion_pct":1.0,"delay":1},{"url":"https://bad/","protocol":"https","active":false,"last_sync":"x","completion_pct":1.0,"delay":1}]}' > "$HMT/api"
  eq "aau-hm: run with an unhealthy Server=URL mirror" 0 "$(hmrun 'Server=https://good/$repo' 'Server=https://bad/$repo')"
  eq "aau-hm: that mirror is disabled" '#UH#Server=https://bad/$repo' "$(tail -n 1 "$HMT/mirrorlist")"
  PATH="$HMT/bin:$PATH" bash "$HMT/hm" --clean >/dev/null 2>&1
  eq "aau-hm: --clean enables it again" 'Server=https://bad/$repo' "$(tail -n 1 "$HMT/mirrorlist")"
fi

# ---- preflight (df, mountpoint, pgrep, pacman-conf, fstab and the battery directory are stubs or temp files)
df() { printf 'Filesystem 1M-blocks Used Available Use%% Mounted on\nx 9999 1 %s 1%% /\n' "${MOCK_FREE:-9000}"; }
mountpoint() { return "${MOCK_MP:-0}"; }
pgrep() { return "${MOCK_PGREP:-1}"; }
pacman-conf() { echo "$TMPD/pdb/"; }
mkdir -p "$TMPD/pdb" "$TMPD/pw/BAT0"; : > "$TMPD/fstab"
AAU_FSTAB="$TMPD/fstab"; AAU_POWER_DIR="$TMPD/pw"
pf() { preflight >/dev/null 2>&1; echo $?; }

eq "preflight: all fine" 0 "$(pf)"
eq "preflight: not enough free space on /" 1 "$(MOCK_FREE=100 pf)"
printf 'UUID=x /boot vfat defaults 0 2\n' > "$TMPD/fstab"
eq "preflight: /boot in fstab but not mounted" 1 "$(MOCK_MP=1 pf)"
eq "preflight: /boot in fstab and mounted" 0 "$(MOCK_MP=0 pf)"
: > "$TMPD/fstab"
: > "$TMPD/pdb/db.lck"
eq "preflight: pacman lock + a package manager running = postpone" 2 "$(MOCK_PGREP=0 pf)"
MOCK_PGREP=0 rc_is "update_preflight: busy package manager postpones" 4 update_preflight
eq "update_preflight: busy package manager reason" "another package manager is running" "$(st_get postpone_reason)"
eq "preflight: stale pacman lock = error" 1 "$(MOCK_PGREP=1 pf)"
rm -f "$TMPD/pdb/db.lck"
printf 'Discharging\n' > "$TMPD/pw/BAT0/status"; echo 10 > "$TMPD/pw/BAT0/capacity"
eq "preflight: low battery, service = postpone" 2 "$(AAU_AUTO=1 pf)"
AAU_AUTO=1 rc_is "update_preflight: low battery reports a postponed round" 4 update_preflight
eq "update_preflight: records postponement" 1 "$(st_get postponed)"
eq "update_preflight: low battery reason" "low battery (10%, limit 30%)" "$(st_get postpone_reason)"
LOG="$STATE_DIR/aau-20260101-100000-1.log" record_history 4
eq "history preserves the reason for postponement" "low battery (10%, limit 30%)" "$(cut -f10 "$STATE_DIR/history.log")"
eq "history: no AppImage update = 0 in the 11th field" 0 "$(cut -f11 "$STATE_DIR/history.log")"
st appimage_updated 2
LOG="$STATE_DIR/aau-20260101-110000-2.log" record_history 0
eq "history: AppImage updates are the 11th field" 2 "$(tail -n 1 "$STATE_DIR/history.log" | cut -f11)"
eq "history: the reason stays the 10th field" "-" "$(tail -n 1 "$STATE_DIR/history.log" | cut -f10)"
# aau --history: AI column; a line from before the column counts as 0 and -q still hides it
printf '2026-01-01 12:00:00\tmanual\t0\t0\t0\t0\t0\t-\taau-20260101-120000-3.log\t-\n' >> "$STATE_DIR/history.log"
eval "$(sed -n '/^show_history() {/,/^}/p' src/client.sh)"
read_state_file() { cat -- "$STATE_DIR/$1"; }
HIST=$(show_history 2>&1 | sed 's/\x1b\[[0-9;]*m//g')
case "$HIST" in *"REPO  AUR   FP   AI  WARN"*) ok ;; *) bad "history view: AI column in the header" "REPO AUR FP AI WARN" "$HIST" ;; esac
case "$HIST" in *"   0    0    0    2     0"*) ok ;; *) bad "history view: AppImage count in its column" "0 0 0 2 0" "$HIST" ;; esac
case "$HIST" in *"2026-01-01 12:00:00"*) ok ;; *) bad "history view: an old line is still listed" "listed" "$HIST" ;; esac
HISTQ=$(show_history -q 2>&1 | sed 's/\x1b\[[0-9;]*m//g')
case "$HISTQ" in *"   0    0    0    2     0"*) ok ;; *) bad "history -q: a run that updated an AppImage is kept" "kept" "$HISTQ" ;; esac
case "$HISTQ" in *"2026-01-01 12:00:00"*) bad "history -q: an old line with nothing done is hidden" "hidden" "$HISTQ" ;; *) ok ;; esac
unset -f show_history read_state_file
eq "preflight: low battery, manual run goes on" 0 "$(AAU_AUTO=0 pf)"
echo 80 > "$TMPD/pw/BAT0/capacity"
eq "preflight: battery fine" 0 "$(AAU_AUTO=1 pf)"
printf 'Charging\n' > "$TMPD/pw/BAT0/status"; echo 10 > "$TMPD/pw/BAT0/capacity"
eq "preflight: low but charging" 0 "$(AAU_AUTO=1 pf)"
unset -f df mountpoint pgrep pacman-conf
