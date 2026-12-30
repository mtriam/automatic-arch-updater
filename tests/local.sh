# tests/local.sh - sourced by tests/run.sh: local packages in aurck (mocked pacman, curl, git, aur-scan)
if command -v jq >/dev/null 2>&1; then
  source src/aurck.sh
  LB=$TMPD/localbin; mkdir -p "$LB"
  cat > "$LB/pacman" <<'M'
#!/bin/sh
case $1 in -Qm) echo "mine 1-1";; -Qmq) echo mine;; -Q) echo "mine 1-1";; -Si) exit 1;; esac
M
  cat > "$LB/curl" <<'M'
#!/bin/sh
case "$*" in
  *aur.test*) [ "$MOCK_AUR" = down ] && exit 22
    if [ "$MOCK_AUR" = yes ]; then echo '{"type":"multiinfo","results":[{"Name":"mine"}]}'
    elif [ "$MOCK_AUR" = error ]; then echo '{"type":"error","results":[],"error":"x"}'
    else echo '{"type":"multiinfo","results":[]}'; fi ;;
  *) echo '{"results":[]}' ;;
esac
M
  printf '#!/bin/sh\nexit 0\n' > "$LB/git"
  printf '#!/bin/sh\necho "$*" >> "%s/scanned"\n' "$TMPD" > "$LB/aur-scan"
  chmod +x "$LB"/*
  lrun() { # aur answer, history
    rm -f "$TMPD/scanned" "$TMPD/new"
    LOUT=$(PATH="$LB:$PATH" MOCK_AUR=$1 AURCK_SEEN=$2 AURCK_SEEN_FD=1 AURCK_AUR_URL=http://aur.test \
      ATOLL_CHAOTIC=0 ATOLL_IGNORE=/dev/null NO_COLOR=1 bash -c "$AURCK_SH" aurck 3>"$TMPD/new" 2>&1); LRC=$?
  }
  lrun no ""
  eq "local: unknown everywhere passes" 0 "$LRC"
  eq "local: FROM is local, ATOLL is -" "✔ local -" "$(awk '$2 == "mine" {print $1, $3, $4}' <<<"$LOUT")"
  eq "local: reported as new" 1 "$(grep -c '^warning: new local packages.*mine' <<<"$LOUT")"
  eq "local: recorded" "local mine" "$(cat "$TMPD/new")"
  eq "local: not scanned" "" "$(cat "$TMPD/scanned" 2>/dev/null)"
  AURCK_OWN=mine lrun no ""
  eq "local: one with a directory is recorded, not reported" "0 0 local mine" \
    "$LRC $(grep -c '^warning' <<<"$LOUT") $(cat "$TMPD/new")"
  mkdir -p "$TMPD/mine/src"; echo x > "$TMPD/mine/PKGBUILD"; echo y > "$TMPD/mine/src/left"
  AURCK_DIRS="mine $TMPD/mine" lrun no "local mine"
  eq "local: the recipe in the directory is scanned" "0 1 ok" \
    "$LRC $(grep -c -- '--local .*/local/mine$' "$TMPD/scanned") $(awk '$2 == "mine" {print $NF}' <<<"$LOUT")"
  # which files reach the scanner: the recipe, and everything when that cannot be told
  printf '#!/bin/sh\nfor d; do :; done\nls "$d" | tr "\\n" " " > "%s/scanned"\n' "$TMPD" > "$LB/aur-scan"
  mkdir -p "$TMPD/rec"; for f in mine.install fix.patch README.md test.sh; do echo y > "$TMPD/rec/$f"; done
  printf '%s\n' '_n=mine' 'url=https://x.test/m' 'install="$_n.install"' 'source=("git+$url.git" # (main)' \
    '        fix.patch)' 'package() { install -Dm644 README.md "$pkgdir/r"; }' > "$TMPD/rec/PKGBUILD"
  AURCK_DIRS="mine $TMPD/rec" lrun no "local mine"
  eq "local: only the recipe files are scanned" "PKGBUILD fix.patch mine.install" "$(j <"$TMPD/scanned")"
  for l in 'source=("$pkgname.sh")' '. ./test.sh' 'build() { sh "$startdir/test.sh"; }'; do
    printf '%s\n' "$l" > "$TMPD/rec/PKGBUILD"
    AURCK_DIRS="mine $TMPD/rec" lrun no "local mine"
    eq "local: everything is scanned for: $l" "PKGBUILD README.md fix.patch mine.install test.sh" "$(j <"$TMPD/scanned")"
  done
  printf '#!/bin/sh\necho "[CRITICAL] x"; exit 1\n' > "$LB/aur-scan"
  AURCK_DIRS="mine $TMPD/mine" lrun no "local mine"
  eq "local: a finding is shown and holds nothing back" "0 ! FAIL(1) 1 0" \
    "$LRC $(awk '$2 == "mine" {print $1, $NF}' <<<"$LOUT") $(grep -c -- '--- local scan: mine' <<<"$LOUT") $(grep -c -- '--- aur-scan: ' <<<"$LOUT")"
  AAU_AURCK_IGNORE=mine:scan AURCK_DIRS="mine $TMPD/mine" lrun no "local mine"
  eq "local: ':scan' skips it" "0 skip" "$LRC $(awk '$2 == "mine" {print $NF}' <<<"$LOUT")"
  printf '#!/bin/sh\necho "$*" >> "%s/scanned"\n' "$TMPD" > "$LB/aur-scan"
  lrun no "local mine"
  eq "local: known one passes quietly" "0 0" "$LRC $(grep -c '^warning' <<<"$LOUT")"
  lrun no "aur mine"
  eq "local: gone from the AUR is a problem" "1 1" "$LRC $(grep -c 'now gone' <<<"$LOUT")"
  lrun yes "local mine"
  eq "local: name taken in the AUR is a problem" "1 1" "$LRC $(grep -c 'was local' <<<"$LOUT")"
  lrun yes ""
  eq "local: in the AUR but not on Atoll is a problem" "1 aur mine" "$LRC $(cat "$TMPD/new")"
  for a in down error; do
    lrun "$a" "local mine"
    eq "local: AUR $a = problem as before" 1 "$LRC"
  done
  unset -f lrun
fi

( AAU_STATE_DIR=$TMPD/seen; AUR_SEEN_SHARED=$TMPD/seen-shared
  source src/aurck.sh; AUR_SEEN_SHARED=$TMPD/seen-shared
  printf 'local a\nbad line here\n' > "$TMPD/s1"; aur_seen_add "$TMPD/s1"
  printf 'aur a\naur b\n' > "$TMPD/s2"; aur_seen_add "$TMPD/s2"
  j < "$TMPD/seen/aur-seen" > "$TMPD/seen-result" )
eq "local: history keeps the first kind, drops junk" "local a aur b" "$(cat "$TMPD/seen-result")"
