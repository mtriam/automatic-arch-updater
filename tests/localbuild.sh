# tests/localbuild.sh - sourced by tests/run.sh: local packages in the auto-build (strict). Real files and git, no root.
(
  eval "$(sed -n '/^aur_seen_file() {/p;/^aur_seen_read() {$/,/^}/p;/^aur_seen_add() {$/,/^}/p' src/aurck.sh)"
  d=$TMPD/lr; mkdir -p "$d/pkg" "$d/state" "$d/log" "$d/pkgs" "$d/bin"
  AB_DIR=$d/build; AB_STATE=$d/state; STATE_DIR=$d/log; AB_PKGS=$d/pkgs; AB_LOCAL_CONF=$d/list
  AUR_SEEN_SHARED=$d/seen; export AAU_STATE_DIR=$d/user
  printf 'mine %s\n' "$d/pkg" > "$AB_LOCAL_CONF"
  # a stand-in for makepkg --printsrcinfo; "ran" shows that the PKGBUILD was executed
  cat > "$d/bin/makepkg" <<'SH'
#!/usr/bin/env bash
source ./PKGBUILD
if [ "${MAKEPKG_LINT_PKGBUILD:-1}" != 0 ]; then
  for file in "${install:-}" "${changelog:-}"; do
    [ -z "$file" ] || [ -f "$file" ] || { echo "missing $file" >&2; exit 12; }
  done
fi
printf 'pkgbase = mine\n\tpkgver = %s\n\tpkgrel = %s\n' "$pkgver" "$pkgrel"
[ -z "${install:-}" ] || printf '\tinstall = %s\n' "$install"
[ -z "${changelog:-}" ] || printf '\tchangelog = %s\n' "$changelog"
for s in ${source[@]+"${source[@]}"}; do printf '\tsource = %s\n' "$s"; done
printf '\npkgname = mine\n'
SH
  chmod +x "$d/bin/makepkg"; PATH=$d/bin:$PATH
  ab_run() { [ "${1:-}" = -n ] && shift; "$@"; }
  ab_home_reset() { rm -rf -- "${AB_DIR:?}"; mkdir -p "$AB_DIR/src"; }
  ab_kill_all() { :; }
  ab_base_of() { printf '%s' "$1"; }
  ab_page() { cat -- "$1"; }
  ab_tty() { return 1; }
  RUSER=${RUSER:-$(id -un)}
  AAU_AB_PKGS=mine:strict
  recipe() { # pkgrel [extra line]
    printf 'pkgname=mine\npkgver=1.0\npkgrel=%s\ninstall=mine.install\nsource=(fix.patch)\ntouch "%s/ran"\n%s\n' \
      "$1" "$d" "${2:-}" > "$d/pkg/PKGBUILD"
  }
  recipe 1; echo 'post_install() { :; }' > "$d/pkg/mine.install"; echo patch > "$d/pkg/fix.patch"
  echo private > "$d/pkg/notes.txt"
  st() { AB_WHY=""; rm -f "$d/ran"; ab_home_reset; AAU_AB_MODE=strict ab_lr_stage mine mine; echo "$? $([ -f "$d/ran" ] && echo ran || echo not-run)"; }
  acc() { AB_VIEW=$(mktemp -d); printf '%s\n' "$1" | ab_lr_accept mine > "$d/shown" 2>&1; echo $?; rm -rf "$AB_VIEW"; AB_VIEW=""; }

  echo "want $(ab_lr_want mine && echo yes)"
  echo "relaxed $(AAU_AB_PKGS=mine; ab_lr_want mine || echo no)"
  echo "aur $(echo 'aur mine' > "$d/seen"; ab_lr_want mine || echo no)"; rm "$d/seen"
  echo "unreviewed $(st)"
  recipe 1 'changelog=mine.changes'
  echo "missing changelog $(acc y) $(grep -c 'cannot read mine.changes' "$d/shown")"
  echo history > "$d/pkg/mine.changes"
  echo "declined $(acc n) $([ -f "$AB_STATE/.local-mine" ] || echo no-record)"
  echo "accepted $(acc y) $([ -f "$AB_STATE/.local-mine" ] && echo record) $(grep -c 'post_install' "$d/shown") $(cat "$d/user/aur-seen")"
  echo "files $(sed -n 's/^p:\([^:]*\):.*/\1/p' "$AB_STATE/.local-mine" | LC_ALL=C sort | paste -sd' ' -)"
  echo "unchanged $(st)"
  # --gate (aau --local-update): the changes alone, a new file among them, and a "no" is exit code 3
  (
    cp -r "$d/pkg" "$d/before-gate"
    recipe 1 'changelog=mine.gate'; echo gatenews > "$d/pkg/mine.gate"
    AB_LR_GATE=1
    echo "gate $(acc n) $(grep -c '^+gatenews' "$d/shown") $(grep -c 'The service will build' "$d/shown") $(grep -c 'no longer used' "$d/shown")"
    rm -rf "$d/pkg"; mv "$d/before-gate" "$d/pkg"
    # accepted in --local-update: the row of the AUR tab does not say that it waits for the service
    cp -a "$AB_STATE" "$d/state2"; AB_STATE=$d/state2   # a record of its own: the tests below need the first one
    STATE_DIR=$d/st; mkdir -p "$STATE_DIR"
    printf 'mine\tmine\t\t1\tnote\trecipe accepted: waits for the service\n' > "$STATE_DIR/ab-status.tsv"
    cp "$d/pkg/PKGBUILD" "$d/keep-gate"; recipe 2; acc y >/dev/null
    echo "mark [$(cut -f5,6 "$STATE_DIR/ab-status.tsv" | tr '\t' ' ')]"
    cp "$d/keep-gate" "$d/pkg/PKGBUILD"
  )
  for f in PKGBUILD fix.patch mine.install; do
    cp "$d/pkg/$f" "$d/keep"; echo '# x' >> "$d/pkg/$f"
    echo "changed $f $(st)"; cp "$d/keep" "$d/pkg/$f"
  done
  mv "$d/pkg/fix.patch" "$d/real"; ln -s "$d/real" "$d/pkg/fix.patch"
  echo "link $(st)"; rm "$d/pkg/fix.patch"; mv "$d/real" "$d/pkg/fix.patch"
  cp -r "$d/pkg" "$d/pkg2"; printf 'mine %s\n' "$d/pkg2" > "$AB_LOCAL_CONF"
  echo "moved $(st)"; printf 'mine %s\n' "$d/pkg" > "$AB_LOCAL_CONF"
  for bad in 'source=(/etc/passwd)' 'source=(../x)' 'source=(http://h/x)' 'source=(git+file:///tmp/x)' \
             'source=(git+https://h/a git+https://h/b)' 'install=../x'; do
    cp "$d/pkg/PKGBUILD" "$d/keep"; recipe 1 "$bad"; before=$(cat "$AB_STATE/.local-mine")
    echo "refused $bad $(acc y) $([ "$(cat "$AB_STATE/.local-mine")" = "$before" ] && echo kept)"; cp "$d/keep" "$d/pkg/PKGBUILD"
  done

  # ---- the service round: when is something built?
  pacman() { case "$1" in -Q) echo "mine ${INST:-1.0-1}" ;; esac; }
  vercmp() { if [ "$1" = "$2" ]; then echo 0; elif [ "$(printf '%s\n' "$1" "$2" | sort -V | head -n 1)" = "$1" ]; then echo -1; else echo 1; fi; }
  held_match() { return 1; }; held_commit() { return 1; }; ab_held_ok() { return 1; }
  ab_gate_wait() { return 1; }; update_preflight() { :; }; ab_deps() { :; }; ab_showlog() { :; }
  ab_build() { echo "build rebuild=$AB_REBUILD" >> "$d/built"; return 0; }
  ab_collect() { echo "collect $2 rebuild=$AB_REBUILD" >> "$d/built"; AB_FILES+=(f); }
  ab_refuse() { echo "REFUSED $1" >> "$d/built"; }
  cinfo() { :; }
  AAU_AB_SCAN=0
  round() {
    local -A seen=() NEEDRB=(); local -a AB_FILES=(); local AB_NOTE=""
    [ -z "${1:-}" ] || NEEDRB[mine]=1
    rm -f "$d/built"; ab_lr_round mine >/dev/null; [ -f "$d/built" ] && paste -sd' ' "$d/built" || echo nothing
  }
  echo "current: $(round)"
  echo "libs: $(round libs)"
  INST=0.9-1; echo "newer: $(round)"; INST=1.0-1
  recipe 2; echo "edited, not reviewed: $(round)"
  acc y >/dev/null; echo "reviewed: $(round)"

  # a changed recipe with nothing to build waits for the review; anything uncertain is still refused
  cp "$d/pkg/PKGBUILD" "$d/keep"; INST=1.0-2
  note() { local -A seen=() NEEDRB=(); local -a AB_FILES=(); local AB_NOTE=""; rm -f "$d/built"
    ab_lr_round mine >/dev/null; [ -f "$d/built" ] && paste -sd' ' "$d/built" || echo "${AB_NOTE%% (*}"; }
  echo '# x' >> "$d/pkg/PKGBUILD"; echo "idle: $(note)"
  echo "idle, libs: $(round libs)"
  for bad in 'pkgver() { :; }' 'pkgrel=$((1 + 2))' 'true; pkgrel=3' 'source+=(git+https://example.org/x)'; do
    cp "$d/keep" "$d/pkg/PKGBUILD"; echo "$bad" >> "$d/pkg/PKGBUILD"; echo "uncertain: $(round)"
  done
  cp "$d/keep" "$d/pkg/PKGBUILD"; INST=1.0-1

  # a git source: a new commit builds, the installed one does not
  recipe 2 'source+=(git+https://example.org/x)'; acc y >/dev/null
  HEAD1=1111111111111111111111111111111111111111
  ab_vcs_compare() { AB_UPHEAD=$HEAD1; AB_UPURL=https://example.org/x; AB_UPREF=HEAD; return 0; }
  ab_vcs_age() { :; }
  INST=1.0-2; echo "commit unknown: $(round)"
  ab_lr_done mine; echo "installed: $(round)"
  HEAD1=2222222222222222222222222222222222222222; echo "new commit: $(round)"
  date +%s > "$AB_STATE/.fail-mine"; echo "after a failure: $(round)"

  # aur-scan: a finding refuses the package, a timeout only postpones it
  rm -f "$AB_STATE/.fail-mine"; HEAD1=3333333333333333333333333333333333333333
  AAU_AB_SCAN=1; STATE_DIR=$d/state; ab_scan_ignored() { return 1; }
  aur-scan() { :; }   # installed; the calls themselves go through the mocked ab_run
  save() { ab_run() { case " $* " in *" aur-scan "*) return "$SCAN_RC" ;; esac; saved_ab_run "$@"; }; }
  eval "$(declare -f ab_run | sed '1s/^ab_run /saved_ab_run /')"; save
  SCAN_RC=1; echo "finding: $(round)"
  SCAN_RC=124; echo "timeout: $(round)"

  # what makepkg writes after pkgver() needs no new review; anything more does
  vrec() { recipe 1 'pkgver() { :; }'; }
  bump() { sed -i "s/^pkgver=[^ ]*/pkgver=$1/" "$d/pkg/PKGBUILD"; }
  vrec; acc y >/dev/null; bump r2.gabc; echo "pkgver written: $(st)"; echo "recorded: $(st)"
  bump r3.gdef; echo '# x' >> "$d/pkg/PKGBUILD"; echo "pkgver and an edit: $(st)"
  vrec; bump r2.gabc; sed -i 's/^pkgrel=.*/pkgrel=2/' "$d/pkg/PKGBUILD"; echo "pkgver and pkgrel: $(st)"
  vrec; bump '$(id)'; echo "pkgver with a command: $(st)"
  recipe 1; acc y >/dev/null; bump 2.0; echo "no pkgver(): $(st)"; recipe 1; acc y >/dev/null

  # the install script of the accepted recipe is what the built package may bring
  AAU_AB_SCAN=0
  h=$(sha256sum < "$d/pkg/mine.install" | cut -d' ' -f1)
  echo "install: $([ "$(ab_lr_install mine 'install = mine.install')" = "$h " ] && echo reviewed)"
) > "$TMPD/localbuild-result" 2>&1
eq "local build: review, comparison, triggers" 'want yes
relaxed no
aur no
unreviewed 1 not-run
missing changelog 1 1
declined 0 no-record
accepted 0 record 1 local mine
files .SRCINFO PKGBUILD fix.patch mine.changes mine.install
unchanged 0 ran
gate 3 1 0 1
mark [note ]
changed PKGBUILD 1 not-run
changed fix.patch 1 not-run
changed mine.install 1 not-run
link 1 not-run
moved 1 not-run
refused source=(/etc/passwd) 1 kept
refused source=(../x) 1 kept
refused source=(http://h/x) 1 kept
refused source=(git+file:///tmp/x) 1 kept
refused source=(git+https://h/a git+https://h/b) 1 kept
refused install=../x 1 kept
current: nothing
libs: build rebuild=0 collect 1.0-1 rebuild=1
newer: build rebuild=0 collect 1.0-1 rebuild=0
edited, not reviewed: REFUSED mine
reviewed: build rebuild=0 collect 1.0-2 rebuild=0
idle: mine: local recipe changed since your review: PKGBUILD
idle, libs: REFUSED mine
uncertain: REFUSED mine
uncertain: REFUSED mine
uncertain: REFUSED mine
uncertain: REFUSED mine
commit unknown: build rebuild=0 collect 1.0-2 rebuild=1
installed: nothing
new commit: build rebuild=0 collect 1.0-2 rebuild=1
after a failure: nothing
finding: REFUSED mine
timeout: nothing
pkgver written: 0 ran
recorded: 0 ran
pkgver and an edit: 1 not-run
pkgver and pkgrel: 1 not-run
pkgver with a command: 1 not-run
no pkgver(): 1 not-run
install: reviewed' "$(cat "$TMPD/localbuild-result")"

# the hints aau-config reads, and what it then asks about
eval "$(sed -n '/^# ---- what of "Packages to build" waits/,/^# path_tab TEXT:/p' src/config.sh)"
(
  d=$TMPD/rv; mkdir -p "$d/state/aur" "$d/pkg"
  unset KIDX; declare -A KIDX=()
  AB_STATE=$d/state/aur; AAU_REVIEWED_DIR=$d/state/reviewed; AAU_LOCAL_CONF=$d/list; AAU_AUR_SEEN=$d/seen
  ab_base_of() { printf '%s' "$1"; }
  printf 'mine %s\n' "$d/pkg" > "$d/list"; echo one > "$d/pkg/PKGBUILD"
  q() { review_state "$@"; echo "${RV:-ok}"; }
  echo "$(q mine strict) $(q mine normal) $(q other strict) $(q other relaxed)"
  h=$(sha256sum < "$d/pkg/PKGBUILD" | cut -d' ' -f1)
  printf 'z:recipe-static-v1\np:PKGBUILD:%s\n' "$h" | ab_rec_put .local-mine abc "$d/pkg"
  echo "abc" | ab_rec_put other c0ffee alice
  echo "$(q mine strict) $(q other strict)"
  printf 'z:recipe-static-v1\n' | ab_rec_put other c0ffee alice
  echo "no paths: $(grep -c "$d" "$d/state/reviewed/.local-mine")"
  echo two > "$d/pkg/PKGBUILD"; echo "$(q mine strict)"
  timeout() { printf 'beef\tHEAD\n'; }; echo "$(q other strict online) $(q other normal online)"
  timeout() { printf 'c0ffee\tHEAD\n'; }; echo "$(q other strict online)"
  printf 'c c0ffee\n' > "$d/state/reviewed/other"; ab_hint_sync
  echo "migrated $(q other strict)"
  ls -A "$d/state/reviewed" | LC_ALL=C sort | paste -sd' ' -
) > "$TMPD/review-result" 2>&1
# online, strict: a new commit that only bumps the version is not worth a question
(
  d=$TMPD/rvb; mkdir -p "$d/state/aur" "$d/url/bump.git"
  unset KIDX; declare -A KIDX=()
  AB_STATE=$d/state/aur; AAU_REVIEWED_DIR=$d/state/reviewed; AAU_LOCAL_CONF=$d/none; AAU_AUR_SEEN=$d/seen
  AAU_REVIEW_URL=$d/url
  ab_base_of() { printf '%s' "$1"; }
  r=$d/url/bump.git
  g() { git -C "$r" -c user.name=t -c user.email=t@t "$@"; }
  put() { # pkgver [extra line]
    printf 'pkgname=bump\npkgver=%s\npkgrel=1\n%s\n' "$1" "${2:-}" > "$r/PKGBUILD"
    printf 'pkgbase = bump\n\tpkgver = %s\n\tpkgrel = 1\n\npkgname = bump\n' "$1" > "$r/.SRCINFO"
    g add . && g commit -qm "$1"
  }
  g init -q; put 1.0
  { echo "z:recipe-static-v1"; (umask 022; python3 -I -c "$AB_RECIPE_PY" "$r" "" | grep -v '^z:'); } |
    ab_rec_put bump "$(g rev-parse HEAD)" alice
  q() { review_state bump strict online; echo "${RV:-ok}"; }
  put 1.1; one=$(q)
  put 1.2 'build() { true; }'; echo "$one $(q)"
) > "$TMPD/review-bump" 2>&1
eq "aau-config: a version bump is not offered for review" "ok changed" "$(cat "$TMPD/review-bump")"
eq "aau-config: which recipes need a review" 'new ok new ok
ok new
no paths: 0
changed
changed ok
ok
migrated ok
.local-mine other' "$(cat "$TMPD/review-result")"
