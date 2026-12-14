# tests/hm.sh - sourced by tests/run.sh: hm_before and preflight with stubs
UPD_STATUS="$TMPD/hst"; STATE_DIR="$TMPD/hsd"; mkdir -p "$STATE_DIR"
save_fn as_root; save_fn ask_yn; save_fn hm_trusted
hm_trusted() { return 0; }
as_root() { printf '%s\n' "${MOCK_HM_OUT:-}"; return "${MOCK_HM_RC:-0}"; }
ask_yn() { MOCK_ASKED=1; return "${MOCK_ASK_RC:-0}"; }

hmcase() { # label want-rc want-warnings want-asked
  : > "$UPD_STATUS"; MOCK_ASKED=0
  hm_before >/dev/null 2>&1; local rc=$?
  eq "hm_before $1: rc" "$2" "$rc"
  eq "hm_before $1: warnings recorded" "$3" "$(st_all warn | grep -c .)"
  eq "hm_before $1: question asked" "$4" "$MOCK_ASKED"
}
NONE="hm: no mirror list was updated"
UPD_HM=1 MOCK_HM_RC=0 UPD_AUTO=0 hmcase "healthy" 0 0 0
UPD_HM=0 MOCK_HM_RC=1 UPD_AUTO=0 hmcase "switched off" 0 0 0
UPD_HM=1 MOCK_HM_RC=1 MOCK_HM_OUT=$NONE UPD_HM_NONE=ask UPD_AUTO=0 MOCK_ASK_RC=0 hmcase "no healthy mirror, you say yes" 0 0 1
UPD_HM=1 MOCK_HM_RC=1 MOCK_HM_OUT=$NONE UPD_HM_NONE=ask UPD_AUTO=0 MOCK_ASK_RC=1 hmcase "no healthy mirror, you say no" 2 0 1
UPD_HM=1 MOCK_HM_RC=1 MOCK_HM_OUT=$NONE UPD_HM_NONE=ask UPD_AUTO=1 hmcase "no healthy mirror, service (ask = stop)" 1 0 1
UPD_HM=1 MOCK_HM_RC=1 MOCK_HM_OUT=$NONE UPD_HM_NONE=go UPD_AUTO=0 hmcase "no healthy mirror, go" 0 0 0
UPD_HM=1 MOCK_HM_RC=1 MOCK_HM_OUT="boom" UPD_AUTO=0 hmcase "hm itself failed" 1 0 0
UPD_HM=1 MOCK_HM_RC=2 UPD_HM_PARTIAL=warn UPD_AUTO=0 hmcase "partial, warn" 0 1 0
UPD_HM=1 MOCK_HM_RC=2 UPD_HM_PARTIAL=go UPD_AUTO=0 hmcase "partial, go" 0 0 0
UPD_HM=1 MOCK_HM_RC=2 UPD_HM_PARTIAL=stop UPD_AUTO=0 hmcase "partial, stop" 1 0 0
UPD_HM=1 MOCK_HM_RC=3 UPD_HM_API=warn UPD_AUTO=0 hmcase "status unavailable, warn" 0 1 0
UPD_HM=1 MOCK_HM_RC=3 UPD_HM_API=stop UPD_AUTO=0 hmcase "status unavailable, stop" 1 0 0
restore_fn as_root; restore_fn ask_yn; restore_fn hm_trusted

# ---- preflight (df, mountpoint, pgrep, pacman-conf, fstab and the battery directory are stubs or temp files)
df() { printf 'Filesystem 1M-blocks Used Available Use%% Mounted on\nx 9999 1 %s 1%% /\n' "${MOCK_FREE:-9000}"; }
mountpoint() { return "${MOCK_MP:-0}"; }
pgrep() { return "${MOCK_PGREP:-1}"; }
pacman-conf() { echo "$TMPD/pdb/"; }
mkdir -p "$TMPD/pdb" "$TMPD/pw/BAT0"; : > "$TMPD/fstab"
UPD_FSTAB="$TMPD/fstab"; UPD_POWER_DIR="$TMPD/pw"
pf() { preflight >/dev/null 2>&1; echo $?; }

eq "preflight: all fine" 0 "$(pf)"
eq "preflight: not enough free space on /" 1 "$(MOCK_FREE=100 pf)"
printf 'UUID=x /boot vfat defaults 0 2\n' > "$TMPD/fstab"
eq "preflight: /boot in fstab but not mounted" 1 "$(MOCK_MP=1 pf)"
eq "preflight: /boot in fstab and mounted" 0 "$(MOCK_MP=0 pf)"
: > "$TMPD/fstab"
: > "$TMPD/pdb/db.lck"
eq "preflight: pacman lock + a package manager running = postpone" 2 "$(MOCK_PGREP=0 pf)"
eq "preflight: stale pacman lock = error" 1 "$(MOCK_PGREP=1 pf)"
rm -f "$TMPD/pdb/db.lck"
printf 'Discharging\n' > "$TMPD/pw/BAT0/status"; echo 10 > "$TMPD/pw/BAT0/capacity"
eq "preflight: low battery, service = postpone" 2 "$(UPD_AUTO=1 pf)"
eq "preflight: low battery, manual run goes on" 0 "$(UPD_AUTO=0 pf)"
echo 80 > "$TMPD/pw/BAT0/capacity"
eq "preflight: battery fine" 0 "$(UPD_AUTO=1 pf)"
printf 'Charging\n' > "$TMPD/pw/BAT0/status"; echo 10 > "$TMPD/pw/BAT0/capacity"
eq "preflight: low but charging" 0 "$(UPD_AUTO=1 pf)"
unset -f df mountpoint pgrep pacman-conf
