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
