# tests/devel.sh - sourced by tests/run.sh: vcs_log_add, paru_devel_sync (devel.toml of paru 2.x), devel_sync_pending
H1=1111111111111111111111111111111111111111
H2=2222222222222222222222222222222222222222
O1=0000000000000000000000000000000000000001
O2=0000000000000000000000000000000000000002
U=https://github.com/a/foo
has() { case "$2" in *"$3"*) ok ;; *) bad "$1" "contains [$3]" "$2" ;; esac; }

# the root log: line format and trimming
VCS_LOG="$TMPD/vlog"; rm -f "$VCS_LOG"
vcs_log_add "foo-git $U $H1"
eq "vcs_log_add: line format" "foo-git $U $H1" "$(cut -d' ' -f2- "$VCS_LOG")"
for _i in $(seq 1 100); do vcs_log_add "foo-git $U $H1"; done
eq "vcs_log_add: the log is trimmed to 50 lines" 50 "$(wc -l < "$VCS_LOG")"

if command -v python3 >/dev/null 2>&1 && python3 -c 'import tomllib' 2>/dev/null; then
  dj="$TMPD/devel.toml"
  cat > "$dj" <<EOT
# keep this comment
[[foo-git]]
url = "https://github.com/a/foo.git"
branch = "main"
commit = "$O1"

[[bar-git]]
url = "https://github.com/a/foo"
branch = "main"
commit = "$O2"
EOT
  getf() { python3 -c 'import tomllib,sys;print(tomllib.load(open(sys.argv[1],"rb"))[sys.argv[2]][0]["commit"])' "$1" "$2"; }
  rc_is "devel: sync (url with and without .git)" 0 paru_devel_sync "$dj" foo-git "$U" "$H1"
  eq "devel: the package got the new commit" "$H1" "$(getf "$dj" foo-git)"
  eq "devel: another package with the same url is untouched" "$O2" "$(getf "$dj" bar-git)"
  if grep -q '^# keep this comment$' "$dj"; then ok; else bad "devel: comment kept" "present" "lost"; fi
  if [ -f "$dj.upd-bak" ]; then ok; else bad "devel: backup made" "exists" "missing"; fi
  rc_is "devel: already in sync" 0 paru_devel_sync "$dj" foo-git "$U" "$H1"
  rc_is "devel: unknown package" 10 paru_devel_sync "$dj" nope-git "$U" "$H1"
  rc_is "devel: other url (nothing recognised)" 10 paru_devel_sync "$dj" foo-git https://github.com/a/other "$H1"
  printf '[[[ not toml' > "$dj"
  rc_is "devel: unreadable file" 12 paru_devel_sync "$dj" foo-git "$U" "$H1"

  # the agent side: newest entry wins, handled keys are remembered, a missing file is retried
  dl="$TMPD/vcs-done"; dn="$TMPD/vcs-synced"; dv="$TMPD/devel2.toml"
  cat > "$dv" <<EOT
[[foo-git]]
url = "https://github.com/a/foo.git"
branch = "main"
commit = "$O1"
EOT
  : > "$dn"
  printf '1 foo-git %s %s\n2 foo-git %s %s\n' "$U" "$O2" "$U" "$H1" > "$dl"
  has "pending: reported" "$(devel_sync_pending "$dl" "$dn" "$dv")" "foo-git is in sync"
  eq "pending: the newest entry of a package wins" "$H1" "$(getf "$dv" foo-git)"
  eq "pending: the handled key is remembered" "foo-git $H1" "$(cat "$dn")"
  eq "pending: a handled entry is not repeated" "" "$(devel_sync_pending "$dl" "$dn" "$dv")"
  printf '3 foo-git %s %s\n' "$U" "$H2" >> "$dl"
  mv "$dv" "$dv.x"
  has "pending: a missing devel.toml is reported" "$(devel_sync_pending "$dl" "$dn" "$dv")" "not found"
  eq "pending: a missing file does not mark the entry handled" 1 "$(wc -l < "$dn")"
  mv "$dv.x" "$dv"
  has "pending: retried when the file is back" "$(devel_sync_pending "$dl" "$dn" "$dv")" "foo-git is in sync"
  eq "pending: the new hash was written" "$H2" "$(getf "$dv" foo-git)"
  printf '4 nope-git %s %s\nbad line\n5 x-git %s nothex\n' "$U" "$H1" "$U" >> "$dl"
  has "pending: a package without an entry" "$(devel_sync_pending "$dl" "$dn" "$dv")" "no entry for nope-git"
  eq "pending: ... is reported once, junk lines are ignored" "" "$(devel_sync_pending "$dl" "$dn" "$dv")"
  eq "pending: no log, no output" "" "$(devel_sync_pending "$TMPD/none" "$dn" "$dv")"
else
  echo "skipping the paru_devel_sync tests (no python3 with tomllib)"
fi
