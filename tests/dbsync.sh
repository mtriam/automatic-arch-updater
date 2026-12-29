# tests/dbsync.sh - sourced by tests/run.sh: a restored copy of the sync databases is not restored a second time
mkdir -p "$TMPD/dbs/db/sync" "$TMPD/dbs/copy"; : > "$TMPD/dbs/copy/core.db"
out=$(
  as_root() { "$@"; }
  pacman-conf() { echo "$TMPD/dbs/db/"; }
  DB_PENDING="$TMPD/dbs/copy"; DB_PKGS=$(pacman -Q 2>/dev/null)
  db_sync_restore "$DB_PENDING"; db_sync_abort
)
eq "db sync: restored once, no false warning from the EXIT trap" 0 "$(grep -c 'could not put' <<<"$out")"

out=$(
  systemd-inhibit() { echo "Failed to inhibit: The operation inhibition has been requested for is already running" >&2; return 1; }
  probe_root() { "$@"; }
  preflight() { return 0; }
  st() { :; }; cinfo() { :; }
  update_preflight; echo "$?"
  systemd-inhibit() { echo "Failed to inhibit: Access denied" >&2; return 1; }
  update_preflight; echo "$?"
)
eq "preflight: suspend in progress postpones, another inhibitor error does not" $'4\n0' "$out"

# ---- a kept build: only for the installed version it was built for, only for a week
AB_HELD="$TMPD/held-db"; mkdir -p "$AB_HELD/kept-git"
AAU_AB_PKGS=kept-git
: > "$AB_HELD/kept-git/kept-git-2-1-x86_64.pkg.tar.zst"
held_meta() {
  printf '%s\n' file=kept-git-2-1-x86_64.pkg.tar.zst "time=$1" "installed=$2" base=kept-git build-mode=normal \
    > "$AB_HELD/kept-git/meta"
}
pacman() { if [ "$1" = -Qmq ]; then echo kept-git; else echo "kept-git 1-1"; fi; }
held_meta "$(date +%s)" 1-1;                    eq "kept build: listed" kept-git "$(ab_held_list)"
held_meta "$(date +%s)" 0-1;                    eq "kept build: installed version changed" "" "$(ab_held_list)"
held_meta "$(( $(date +%s) - 8 * 86400 ))" 1-1; eq "kept build: too old" "" "$(ab_held_list)"
unset AAU_AB_PKGS
unset -f pacman held_meta
