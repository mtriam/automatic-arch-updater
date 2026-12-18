# tests/core.sh - sourced by tests/run.sh: merge_rc, and core_main when the auto-build is postponed
eval "$(sed -n '/^merge_rc() {/,/^}/p' src/client.sh)"
for c in "0 0 0" "2 0 2" "3 1 3" "0 255 1" "2 127 1" "255 0 1"; do
  read -r a b want <<<"$c"
  eq "merge_rc $a $b" "$want" "$(merge_rc "$a" "$b")"
done

core_run() ( # pending-repo-updates(may be empty) package-manager-busy(0/1)
  mock_repo=$1; mock_busy=$2; mock_chaotic=${3:-0}
  AAU_PART=root; AAU_AUTO=1; AAU_HM=0
  AAU_STATE_DIR="$TMPD/core"; AAU_STATUS="$TMPD/core.status"
  : > "$AAU_STATUS"; : > "$TMPD/core.calls"
  call() { printf '%s\n' "$1" >> "$TMPD/core.calls"; }
  sudo() { :; }
  checkupdates() { :; }
  as_user() { [ -n "$mock_repo" ] || return 2; printf '%s\n' "$mock_repo"; }
  failed_units() { :; }
  step_news() { :; }
  update_preflight() { return 0; }
  held_back() { :; }
  hm_before() { [ "$*" != --dry-run ] || call "hm $*"; }
  hm_clean() { :; }
  aurck_flag() { echo "$mock_chaotic"; }
  step_aurck() { call "aurck $*"; }
  pacman() { printf '%s\n' 'core foo' 'chaotic-aur late-package'; }
  pm_run() {
    [ "$mock_chaotic" = 0 ] || call "$*"
    return 0
  }
  pm_busy() { [ "$mock_busy" = 1 ]; }
  reboot_pending() { return 1; }
  step_services() { :; }
  step_autobuild() { return 4; }
  step_rebuild() { call rebuild; }
  step_failed() { call failed; }
  step_orphans() { call orphans; }
  step_cache() { call cache; }
  step_pacnew() { call pacnew; }
  step_reboot() { call reboot; }
  core_main >/dev/null 2>&1
)

core_run 'foo 1 -> 2' 0
eq "postponed auto-build after an upgrade: not a postponed run" 0 "$?"
eq "postponed auto-build after an upgrade: housekeeping runs" "rebuild failed orphans cache pacnew reboot" "$(j < "$TMPD/core.calls")"
eq "postponed auto-build after an upgrade: update is recorded" 1 "$(AAU_STATUS="$TMPD/core.status" st_get repo_updated)"
core_run 'foo 1 -> 2' 1
eq "busy package manager after an upgrade: not a postponed run" 0 "$?"
eq "busy package manager after an upgrade: nothing is changed" "rebuild failed" "$(j < "$TMPD/core.calls")"
core_run '' 0
eq "postponed auto-build with nothing upgraded: postponed run" 4 "$?"

core_run '' 0 1
eq "no repository updates only preview mirror changes and skip the chaotic check" "hm --dry-run" "$(j < "$TMPD/core.calls")"
core_run 'foo 1 -> 2' 0 1
eq "new chaotic update is checked against the synchronized databases" \
  "pacman -Sy aurck 0 1 pacman -Su rebuild failed orphans cache pacnew reboot" "$(j < "$TMPD/core.calls")"
