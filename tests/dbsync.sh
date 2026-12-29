# tests/dbsync.sh - sourced by tests/run.sh: a restored copy of the sync databases is not restored a second time
mkdir -p "$TMPD/dbs/db/sync" "$TMPD/dbs/copy"; : > "$TMPD/dbs/copy/core.db"
out=$(
  as_root() { "$@"; }
  pacman-conf() { echo "$TMPD/dbs/db/"; }
  DB_PENDING="$TMPD/dbs/copy"; DB_PKGS=$(pacman -Q 2>/dev/null)
  db_sync_restore "$DB_PENDING"; db_sync_abort
)
eq "db sync: restored once, no false warning from the EXIT trap" 0 "$(grep -c 'could not put' <<<"$out")"
