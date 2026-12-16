# tests/deps.sh - sourced by tests/run.sh: ab_deps installs build dependencies only from a current database
# with nothing left to upgrade
save_fn ab_missing_deps; save_fn pm_run; save_fn as_user
ab_missing_deps() { printf 'libfoo\n'; }
pm_run() { MOCK_PM+="$* ; "; return "${MOCK_PM_RC:-0}"; }
as_user() { return "${MOCK_CU_RC:-2}"; }
timeout() { shift; "$@"; }
pacman() { case "$1" in -Qu) printf '%s' "${MOCK_QU:-}" ;; esac; return 0; }
AB_STATE="$TMPD/state"; AAU_AB_DEPS=1

dc() { # label db-fresh(1/0) pacman-Qu-output checkupdates-rc want-rc want-in-pm-calls (empty = pacman not called)
  local rc
  MOCK_PM=""; MOCK_QU=$3; MOCK_CU_RC=$4; AB_DB_FRESH=$2; AB_WHY=""
  ab_deps pkg >/dev/null 2>&1; rc=$?
  eq "ab_deps $1: rc" "$5" "$rc"
  if [ -z "$6" ]; then eq "ab_deps $1: pacman not called" "" "$MOCK_PM"
  else case "$MOCK_PM" in *"$6"*) ok ;; *) bad "ab_deps $1: pacman call" "contains [$6]" "$MOCK_PM" ;; esac; fi
}
dc "fresh database, nothing to upgrade" 1 "" 2 0 "pacman -S --needed --asdeps"
dc "fresh database, an update is left" 1 $'foo 1 -> 2\n' 2 1 ""
dc "fresh database, only an ignored package is left" 1 $'foo 1 -> 2 [ignored]\n' 2 0 "pacman -S --needed --asdeps"
dc "stale database, updates are pending" 0 "" 0 1 ""
dc "stale database, checkupdates failed" 0 "" 1 1 ""
dc "stale database, nothing pending: refreshed first" 0 "" 2 0 "pacman -Sy"

unset -f timeout pacman
restore_fn ab_missing_deps; restore_fn pm_run; restore_fn as_user
unset AAU_AB_DEPS AB_DB_FRESH MOCK_PM MOCK_QU MOCK_CU_RC
