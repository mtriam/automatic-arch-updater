# tests/strict.sh - sourced by tests/run.sh: strict mode, the recipe fingerprint and its gate (real bash, no root)
save_fn ab_run
ab_run() { [ "${1:-}" = -n ] && shift; "$@"; }
AB_DIR="$TMPD/strict"; mkdir -p "$AB_DIR/src/pkg"
PKG="$AB_DIR/src/pkg/PKGBUILD"
shas() { case "$2" in *"$3"*) ok ;; *) bad "$1" "contains [$3]" "$2" ;; esac; }

strict_facts() { AAU_AB_MODE=strict ab_facts pkg; }
env_prepared() { AB_FACTS_NET=1 ab_recipe_facts pkg; }
gstrict() { git -C "$AB_DIR/src/pkg" -c user.name=t -c user.email=t@t "$@"; }
printf 'pkgname=pkg\npkgver=1.2.3\npkgrel=1\n' > "$PKG"
printf 'pkgbase = pkg\n\tpkgver = 1.2.3\n' > "$AB_DIR/src/pkg/.SRCINFO"
printf 'patch1' > "$AB_DIR/src/pkg/fix.patch"
gstrict init -q; gstrict add .; gstrict commit -qm recipe
R1=$(ab_recipe_facts pkg); rc=$?
eq "recipe: the fingerprint is made" 0 "$rc"
shas "recipe: marker" "$R1" "z:recipe-static-v1"
shas "recipe: local patch" "$R1" "p:fix.patch:"
shas "recipe: static metadata" "$R1" "p:.SRCINFO:"
shas "recipe: file permissions" "$R1" "q:PKGBUILD:"

rc_is "gate_recipe: identical" 0 ab_gate_recipe "$R1" "$R1"
rc_is "gate_recipe: a legacy approval needs a new review" 2 ab_gate_recipe $'z:recipe\nf:build:old' "$R1"
rc_is "gate_recipe: facts without a fingerprint" 1 ab_gate_recipe "$R1" ""

# Reading files must work independently of whether the recipe can run in Bash.
printf 'exit 1\n' >> "$PKG"
gstrict add PKGBUILD; gstrict commit -qm changed
R2=$(ab_recipe_facts pkg); rc=$?
eq "recipe: read as data without running top-level commands" 0 "$rc"
rc_is "strict facts use static metadata even when the recipe exits" 0 strict_facts
rc_is "gate_recipe: changed recipe requires approval" 1 ab_gate_recipe "$R1" "$R2"

printf 'patch2' > "$AB_DIR/src/pkg/fix.patch"
rc_is "recipe: an uncommitted change fails closed" 1 ab_recipe_facts pkg
gstrict restore fix.patch
printf 'temporary' > "$AB_DIR/src/pkg/generated"
rc_is "recipe: untracked input before the build fails closed" 1 ab_recipe_facts pkg
rc_is "recipe: generated data can exist after preparation" 0 env_prepared
rm "$AB_DIR/src/pkg/generated"

AB_COMMIT=$(gstrict rev-parse HEAD)
AB_ISVCS=1
sed -i 's/^pkgver=.*/pkgver=2.0.0/' "$PKG"
R3=$(AB_FACTS_NET=1 ab_recipe_facts pkg); rc=$?
eq "recipe: makepkg VCS version update is recognized after preparation" 0 "$rc"
eq "recipe: VCS facts still identify the approved inputs" "$R2" "$R3"
printf '# changed during prepare\n' >> "$PKG"
rc_is "recipe: other edits during preparation fail closed" 1 env_prepared
AB_ISVCS=0; AB_COMMIT=""
gstrict restore PKGBUILD
rm "$AB_DIR/src/pkg/fix.patch"
rc_is "recipe: a missing tracked file fails closed" 1 ab_recipe_facts pkg

# ---- a plain version bump needs no new review
BD="$AB_DIR/src/bump"; mkdir -p "$BD"
gbump() { git -C "$BD" -c user.name=t -c user.email=t@t "$@"; }
h1=$(printf '%064d' 1); h2=$(printf '%064d' 2)
bump() { # pkgver pkgrel sum [extra PKGBUILD line] [dependency]
  printf 'pkgname=bump\npkgver=%s\npkgrel=%s\nsource=("https://example.org/bump-$pkgver.tar.gz")\nsha256sums=(%s)\n%s\n' \
    "$1" "$2" "'$3'" "${4:-}" > "$BD/PKGBUILD"
  printf 'pkgbase = bump\n\tpkgver = %s\n\tpkgrel = %s\n\tprovides = x=%s\n\tdepends = %s\n\tsource = https://example.org/bump-%s.tar.gz\n\tsha256sums = %s\n\npkgname = bump\n' \
    "$1" "$2" "$1" "${5:-glibc}" "$1" "$3" > "$BD/.SRCINFO"
  gbump add . && gbump commit -qm "$1-$2" --allow-empty
}
gbump init -q
bump 1.0 1 "$h1"; B1=$(ab_recipe_facts bump)
bump 1.1 1 "$h2"; rc_is "bump: new version and checksum pass" 0 ab_gate_recipe "$B1" "$(ab_recipe_facts bump)"
bump 1.0 2 "$h1"; rc_is "bump: new pkgrel passes" 0 ab_gate_recipe "$B1" "$(ab_recipe_facts bump)"
bump 1.0 1 "$h2"; rc_is "bump: a checksum without a new version is refused" 1 ab_gate_recipe "$B1" "$(ab_recipe_facts bump)"
bump 1.1 1 SKIP; rc_is "bump: a checksum replaced by SKIP is refused" 1 ab_gate_recipe "$B1" "$(ab_recipe_facts bump)"
bump 1.1 1 "$h2" 'build() { true; }'; rc_is "bump: another PKGBUILD edit is refused" 1 ab_gate_recipe "$B1" "$(ab_recipe_facts bump)"
bump 1.1 1 "$h2" '' curl; rc_is "bump: another .SRCINFO edit is refused" 1 ab_gate_recipe "$B1" "$(ab_recipe_facts bump)"
bump '1.1$(id)' 1 "$h2"; rc_is "bump: a pkgver that is not literal is refused" 1 ab_gate_recipe "$B1" "$(ab_recipe_facts bump)"
bump 1.0 1 "$h1" 'pkgver=$(echo 1)'; B2=$(ab_recipe_facts bump)
bump 1.0 1 "$h1" 'pkgver=$(id)'; rc_is "bump: a second pkgver line is never masked" 1 ab_gate_recipe "$B2" "$(ab_recipe_facts bump)"

AB_STATE="$TMPD/strict-state"; mkdir -p "$AB_STATE"
printf 'c:abc\nm:alice\n' > "$AB_STATE/pkg2"
rc_is "ab_gate: recipe lines are not install-script facts" 0 ab_gate pkg2 alice "$R1"
rc_is "ab_gate: version-bump lines are not install-script facts" 0 ab_gate pkg2 alice "$B1"
# a record without the version-bump lines gets them while its commit is still the current one
bump 1.0 1 "$h1"; BC=$(gbump rev-parse HEAD)
OLD=$(printf 'c:%s\nm:alice\n' "$BC"; ab_recipe_facts bump | grep -Ev '^(n|w|k):')
save_fn ab_sync; save_fn ab_facts
ab_sync() { echo "$BC"; }; ab_facts() { ab_recipe_facts "$1"; }
printf '%s\n' "$OLD" > "$AB_STATE/bump"; ab_rec_upgrade bump "$OLD"
eq "upgrade: the version-bump lines are added" 2 "$(grep -c '^w:' "$AB_STATE/bump")"
ab_sync() { echo x >> "$TMPD/synced"; echo "$h1"; }
rm -f "$AB_STATE/.upgrade-bump" "$TMPD/synced"
printf '%s\n' "$OLD" > "$AB_STATE/bump"; ab_rec_upgrade bump "$OLD"; ab_rec_upgrade bump "$OLD"
eq "upgrade: not from another commit" 0 "$(grep -c '^w:' "$AB_STATE/bump")"
eq "upgrade: one clone for each accepted commit, not one a round" 1 "$(grep -c x "$TMPD/synced")"
restore_fn ab_sync; restore_fn ab_facts
AB_STATE="$TMPD/state"

# ---- strict: a state you installed by hand (manual aau, reviewed in paru) replaces the baseline
save_fn ab_sync; save_fn ab_facts; save_fn ab_refuse; save_fn as_root; save_fn ab_paru_fp; save_fn ab_base_of
AB_STATE="$TMPD/strict-rev"; rm -rf "$AB_STATE"; mkdir -p "$AB_STATE"
RH1=$(printf '1%.0s' $(seq 1 40)); RH2=$(printf '2%.0s' $(seq 1 40))
pacman() { case "$1" in -Q) printf 'pkg %s\n' "$MOCK_INST" ;; esac; }
TREE=$'100644 blob 1111\tPKGBUILD'
ab_run() { case "$*" in *ls-remote*) printf '%s\tHEAD\n' "$MOCK_HEAD" ;; *ls-tree*) printf '%s\n' "$TREE" ;; esac; return 0; }
FP=$(ab_tree_fp <<<"$TREE")
[ "$FP" != "$(ab_tree_fp <<<"$TREE"$'\n100644 blob 2222\t.SRCINFO')" ] && ok || bad "recipe hash includes .SRCINFO" "different hashes" "equal hashes"
rc_is "recipe hash: an empty tree fails" 1 ab_tree_fp </dev/null
ab_paru_fp() { printf '%s' "$FP"; }
ab_base_of() { printf '%s' "$1"; }
ab_sync() { printf '%s\n' "$MOCK_HEAD"; }
ab_facts() { printf 'z:recipe-static-v1\np:PKGBUILD:%064d\n' "$MOCK_FACT"; }
ab_refuse() { MOCK_REFUSED=$((MOCK_REFUSED + 1)); MOCK_WHY=$2; }
as_root() { "$@"; }
AAU_AB_MODE=strict; MOCK_INST=1.0-1

printf '1.0-1 %s %s\n' "$(date +%s)" "$FP" > "$AB_STATE/.reviewed-pkg"
rc_is "reviewed: fresh marker, same version" 0 ab_reviewed_ok pkg
MOCK_INST=2.0-1
rc_is "reviewed: another version is installed" 1 ab_reviewed_ok pkg
MOCK_INST=1.0-1
printf '1.0-1 %s %s\n' "$(( $(date +%s) - 999999 ))" "$FP" > "$AB_STATE/.reviewed-pkg"
rc_is "reviewed: expired marker" 1 ab_reviewed_ok pkg
rc_is "reviewed: no marker" 1 ab_reviewed_ok other
printf '1.0-1 %s\n' "$(date +%s)" > "$AB_STATE/.reviewed-pkg"
rc_is "reviewed: a marker without a recipe hash does not count" 1 ab_reviewed_ok pkg
rm -f "$AB_STATE/.reviewed-pkg"

printf 'c:%s\nm:alice\nz:recipe-static-v1\np:PKGBUILD:%064d\n' "$RH1" 1 > "$AB_STATE/pkg"
MOCK_HEAD=$RH2; MOCK_FACT=2; MOCK_REFUSED=0
ab_refresh pkg alice pkg >/dev/null 2>&1
eq "ab_refresh strict: a changed recipe without a marker is refused, baseline stays" "0 $RH1" \
   "$MOCK_REFUSED $(sed -n 's/^c://p' "$AB_STATE/pkg")"
printf '1.0-1 %s %s\n' "$(date +%s)" "$FP" > "$AB_STATE/.reviewed-pkg"
ab_refresh pkg alice pkg >/dev/null 2>&1
eq "ab_refresh strict: a reviewed state replaces the baseline" "$RH2 0 no" \
   "$(sed -n 's/^c://p' "$AB_STATE/pkg") $MOCK_REFUSED $([ -e "$AB_STATE/.reviewed-pkg" ] && echo yes || echo no)"
eq "ab_refresh strict: the new recipe is recorded" 1 "$(grep -c -- "$(printf 'p:PKGBUILD:%064d' 2)" "$AB_STATE/pkg")"

printf '1.0-1 %s %s\n' "$(date +%s)" "$FP" > "$AB_STATE/.reviewed-pkg"
ab_refresh pkg alice pkg >/dev/null 2>&1
eq "ab_refresh strict: an unchanged commit consumes the marker" "$RH2 no" \
   "$(sed -n 's/^c://p' "$AB_STATE/pkg") $([ -e "$AB_STATE/.reviewed-pkg" ] && echo yes || echo no)"

printf '1.0-1 %s %s\n' "$(date +%s)" "$FP" > "$AB_STATE/.reviewed-pkg"
MOCK_INST=2.0-1; MOCK_HEAD=$RH1; MOCK_FACT=3
ab_refresh pkg alice pkg >/dev/null 2>&1
eq "ab_refresh strict: a marker of another version does not count" "0 $RH2" \
   "$MOCK_REFUSED $(sed -n 's/^c://p' "$AB_STATE/pkg")"
rm -f "$AB_STATE/.reviewed-pkg"

MOCK_INST=1.0-1; MOCK_REFUSED=0
printf '1.0-1 %s %064d\n' "$(date +%s)" 9 > "$AB_STATE/.reviewed-pkg"
ab_refresh pkg alice pkg >/dev/null 2>&1
eq "ab_refresh strict: a recipe changed after the review is refused" "0 $RH2 no" \
   "$MOCK_REFUSED $(sed -n 's/^c://p' "$AB_STATE/pkg") $([ -e "$AB_STATE/.reviewed-pkg" ] && echo yes || echo no)"
touch "$AB_STATE/.fail-pkg"
ab_retry pkg >/dev/null 2>&1
eq "ab_retry: drops the pause" no "$([ -e "$AB_STATE/.fail-pkg" ] && echo yes || echo no)"
rc_is "ab_retry: needs a name" 1 ab_retry
rc_is "ab_retry: refuses a path" 1 ab_retry ../x

AAU_AB=1; AAU_AB_PKGS=pkg:strict; MOCK_INST=2.0-1
ab_mark_reviewed $'pkg 1.0-1 -> 2.0-1\nother 1-1 -> 2-1' >/dev/null 2>&1
eq "ab_mark_reviewed: an updated package of the allowlist is marked" "2.0-1 no" \
   "$(cut -d' ' -f1 "$AB_STATE/.reviewed-pkg") $([ -e "$AB_STATE/.reviewed-other" ] && echo yes || echo no)"
rm -f "$AB_STATE/.reviewed-pkg"
AAU_NOREVIEW=1 ab_mark_reviewed 'pkg 1.0-1 -> 2.0-1' >/dev/null 2>&1
eq "ab_mark_reviewed: built without review is not marked" no "$([ -e "$AB_STATE/.reviewed-pkg" ] && echo yes || echo no)"
MOCK_INST=1.0-1
ab_mark_reviewed 'pkg 1.0-1 -> 2.0-1' >/dev/null 2>&1
eq "ab_mark_reviewed: a package that was not updated is not marked" no "$([ -e "$AB_STATE/.reviewed-pkg" ] && echo yes || echo no)"
AAU_AB_PKGS="pkg-git:strict"; MOCK_INST=r5.abc1234-1
ab_mark_reviewed 'pkg-git r4.1111111-1 -> latest-commit' >/dev/null 2>&1
eq "ab_mark_reviewed: a -git package (latest-commit) is marked" "r5.abc1234-1" "$(cut -d' ' -f1 "$AB_STATE/.reviewed-pkg-git" 2>/dev/null)"
rm -f "$AB_STATE/.reviewed-pkg-git"
ab_mark_reviewed 'pkg-git r4.1111111-1 -> r4.1111111-2' >/dev/null 2>&1
eq "ab_mark_reviewed: paru's printed VCS version can differ from pkgver()" "r5.abc1234-1" \
   "$(cut -d' ' -f1 "$AB_STATE/.reviewed-pkg-git" 2>/dev/null)"

save_fn ab_rpc_info; save_fn ab_home_reset; save_fn have_user; save_fn aur_update_list
ab_saved_dir=$AB_DIR
AB_DIR="$TMPD"; AB_STATE="$TMPD/accept-aur"; mkdir -p "$AB_STATE"
getent() { return 0; }
have_user() { return 0; }
pacman() { [ "$1" = -Qm ] && printf '%s\n' 'pkg 1-1' 'split 1-1' 'pkg-git r1.g1111111-1' 'current-git r1.g2222222-1'; }
aur_update_list() {
  [ "$*" = --devel ] || return 1
  if [ "${MOCK_AUR_CURRENT:-0}" = 0 ]; then printf '%s\n' 'pkg 1-1 -> 2-1' 'split 1-1 -> 2-1'; fi
}
ab_rpc_info() {
  local name
  for name in "$@"; do
    case "$name" in
      pkg|split) printf '%s\tshared\t2-1\talice\n' "$name" ;;
      *-git) printf '%s\t%s\t1-1\talice\n' "$name" "$name" ;;
    esac
  done
}
ab_home_reset() { return 0; }
ab_run() {
  case "$*" in
    *:.SRCINFO) printf '%s\n' 'source = git+https://example.org/upstream.git' ;;
    *ls-remote*) printf '%s\tHEAD\n' "$MOCK_HEAD" ;;
    *ls-files*) ;;
    */PKGBUILD) printf '%s\n' '# Reviewed recipe' 'pkgver=2' ;;
    *) return 1 ;;
  esac
}
vercmp() { printf '%s\n' -1; }
ab_facts() {
  printf 'z:recipe-static-v1\np:PKGBUILD:%s\n' "$(printf '%s\n' '# Reviewed recipe' 'pkgver=2' | sha256sum | cut -d' ' -f1)"
}
AAU_AB_PKGS="current-git:strict pkg-git:strict"; MOCK_HEAD=$RH2; MOCK_FACT=3
out=$(ab_accept_aur <<< $'y\ny'); rc=$?
eq "accept-aur: pending and independently detected updates succeed" 0 "$rc"
shas "accept-aur: displays the PKGBUILD before the prompt" "$out" $'# Reviewed recipe\npkgver=2\n\nAccept the AUR recipe'
shas "accept-aur: split packages count once, the up-to-date package is skipped" "$out" "Accepted 2 AUR recipe(s)"
eq "accept-aur: regular and VCS baselines are saved" $'pkg-git\nshared' "$(ls "$AB_STATE")"
out=$(ab_accept_aur current-git <<< ""); rc=$?
eq "accept-aur: empty answer skips the recipe" 0 "$rc"
shas "accept-aur: reports skipped recipes" "$out" "All displayed recipes were skipped."
eq "accept-aur: reports no review when tracked Git packages are current" "No pending AUR updates to review" \
   "$(AAU_AB_PKGS=current-git MOCK_AUR_CURRENT=1 ab_accept_aur </dev/null)"
rc_is "accept-aur: EOF ends the review" 1 ab_accept_aur current-git </dev/null
eq "accept-aur: an unconfirmed recipe leaves no baseline" no "$([ -e "$AB_STATE/current-git" ] && echo yes || echo no)"
rc_is "accept-aur: explicit current package is accepted with confirmation" 0 ab_accept_aur current-git <<< "yes"
eq "accept-aur: records the selected AUR commit and fingerprint" "$RH2 1" \
   "$(sed -n 's/^c://p' "$AB_STATE/current-git") $(grep -cx 'z:recipe-static-v1' "$AB_STATE/current-git")"
out=$(AAU_AB_PKGS=pkg-git MOCK_AUR_CURRENT=1 ab_accept_aur </dev/null); rc=$?
eq "accept-aur: without names an accepted commit is not asked again" 0 "$rc"
shas "accept-aur: says it is already accepted" "$out" "already accepted"
rc_is "accept-aur: refuses an unknown installed package name" 1 ab_accept_aur missing
AB_DIR=$ab_saved_dir
unset ab_saved_dir
unset -f getent vercmp
restore_fn ab_rpc_info; restore_fn ab_home_reset; restore_fn have_user; restore_fn aur_update_list

unset -f pacman
unset AAU_AB AAU_AB_PKGS AAU_AB_MODE MOCK_INST MOCK_HEAD MOCK_FACT MOCK_REFUSED RH1 RH2
restore_fn ab_sync; restore_fn ab_facts; restore_fn ab_refuse; restore_fn as_root; restore_fn ab_paru_fp; restore_fn ab_base_of
unset TREE FP
AB_STATE="$TMPD/state"

restore_fn ab_run
