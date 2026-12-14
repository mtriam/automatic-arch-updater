# tests/downloads.sh - sourced by tests/run.sh: stale_downloads, pm_busy, remove_stale_downloads, step_cache
CD="$TMPD/pkgcache"; DBP="$TMPD/dbp"; OUT="$TMPD/dl-outside"
mkdir -p "$DBP" "$OUT"; : > "$OUT/keep"
save_fn as_root; save_fn ask_yn; save_fn cache_count
as_root() { "$@"; }
pacman-conf() { case "$1" in CacheDir) echo "$CD/" ;; DBPath) echo "$DBP/" ;; esac; }
pgrep() { return "${MOCK_PGREP:-1}"; }
ask_yn() { MOCK_ASKED=$((MOCK_ASKED + 1)); return "${MOCK_ASK_RC:-0}"; }
cache_count() { echo "${MOCK_CC:-0}"; }
paccache() { MOCK_PACCACHE=$((MOCK_PACCACHE + 1)); MOCK_PCARGS+="$* "; }
MOCK_ASKED=0; MOCK_PACCACHE=0; MOCK_PCARGS=""

mk_dl() {
  rm -rf "$CD" "$DBP/db.lck"; mkdir -p "$CD"
  mkdir "$CD/download-AbC123" "$CD/download-xyz789" "$CD/download-fresh1" "$CD/download-abc"
  : > "$CD/download-AbC123/foo.pkg.part"; : > "$CD/download-xyz789/bar.pkg.part"
  : > "$CD/foo-1-1-x86_64.pkg.tar.zst"; : > "$CD/download-file12"
  ln -s "$OUT" "$CD/download-link00"
  touch -d '3 days ago' "$CD/download-AbC123" "$CD/download-xyz789" "$CD/download-abc" "$CD/download-file12" \
    "$CD/foo-1-1-x86_64.pkg.tar.zst"
  touch -h -d '3 days ago' "$CD/download-link00"
}
there() { if [ -e "$2" ] || [ -L "$2" ]; then ok; else bad "$1" "exists" "gone: $2"; fi; }
gone()  { if [ -e "$2" ] || [ -L "$2" ]; then bad "$1" "removed" "still there: $2"; else ok; fi; }

mk_dl
eq "stale_downloads: only old directories of the exact name" "$CD/download-AbC123 $CD/download-xyz789" \
   "$(stale_downloads | LC_ALL=C sort | j)"
eq "stale_downloads: an invalid AAU_DL_STALE_MIN falls back to 24 h" "$CD/download-AbC123 $CD/download-xyz789" \
   "$(AAU_DL_STALE_MIN=abc stale_downloads | LC_ALL=C sort | j)"
rc_is "pm_busy: nothing running" 1 pm_busy
MOCK_PGREP=0 rc_is "pm_busy: a package manager is running" 0 pm_busy
: > "$DBP/db.lck"; rc_is "pm_busy: the pacman lock exists" 0 pm_busy; rm -f "$DBP/db.lck"

# busy: nothing is removed
MOCK_PGREP=0; remove_stale_downloads >/dev/null; MOCK_PGREP=1
there "remove (busy): the old directory stays" "$CD/download-AbC123"
: > "$DBP/db.lck"; remove_stale_downloads >/dev/null; rm -f "$DBP/db.lck"
there "remove (lock): the old directory stays" "$CD/download-xyz789"

# idle: only the stale directories go
remove_stale_downloads >/dev/null
gone  "remove: stale directory 1" "$CD/download-AbC123"
gone  "remove: stale directory 2" "$CD/download-xyz789"
there "remove: a fresh directory stays" "$CD/download-fresh1"
there "remove: a name of the wrong length stays" "$CD/download-abc"
there "remove: a file with that name stays" "$CD/download-file12"
there "remove: a package file stays" "$CD/foo-1-1-x86_64.pkg.tar.zst"
there "remove: a symlink stays" "$CD/download-link00"
there "remove: the target of the symlink is untouched" "$OUT/keep"

# step_cache: old package files and stale download dirs are two separate questions
mk_dl; MOCK_ASKED=0; MOCK_PACCACHE=0; MOCK_PCARGS=""; MOCK_CC=0; MOCK_ASK_RC=0
step_cache >/dev/null
eq "step_cache (only directories): one question" 1 "$MOCK_ASKED"
eq "step_cache (only directories): paccache did not run" 0 "$MOCK_PACCACHE"
gone "step_cache (only directories): stale directory removed" "$CD/download-AbC123"
mk_dl; MOCK_ASKED=0; MOCK_PACCACHE=0; MOCK_PCARGS=""; MOCK_CC=2
step_cache >/dev/null
eq "step_cache: packages and directories = two questions" 2 "$MOCK_ASKED"
eq "step_cache: paccache ran twice" 2 "$MOCK_PACCACHE"
eq "step_cache: keeps 3 versions by default" "-rk3 -ruk0 " "$MOCK_PCARGS"
gone "step_cache: stale directory removed too" "$CD/download-AbC123"
mk_dl; MOCK_PCARGS=""
AAU_CACHE_KEEP=5 step_cache >/dev/null
eq "step_cache: AAU_CACHE_KEEP=5" "-rk5 -ruk0 " "$MOCK_PCARGS"
mk_dl; MOCK_PCARGS=""
AAU_CACHE_KEEP=abc step_cache >/dev/null
eq "step_cache: an invalid number falls back to 3" "-rk3 -ruk0 " "$MOCK_PCARGS"
# you say no: nothing changes
mk_dl; MOCK_ASKED=0; MOCK_PACCACHE=0; MOCK_ASK_RC=1
step_cache >/dev/null
eq "step_cache (no): both asked" 2 "$MOCK_ASKED"
eq "step_cache (no): paccache did not run" 0 "$MOCK_PACCACHE"
there "step_cache (no): directory stays" "$CD/download-AbC123"
MOCK_CC=0
# nothing to clean: no question
rm -rf "$CD"; mkdir -p "$CD"; MOCK_ASKED=0; MOCK_ASK_RC=0
step_cache >/dev/null
eq "step_cache: nothing to clean, no question" 0 "$MOCK_ASKED"

unset -f pacman-conf pgrep paccache
restore_fn as_root; restore_fn ask_yn; restore_fn cache_count
