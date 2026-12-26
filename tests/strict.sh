# tests/strict.sh - sourced by tests/run.sh: strict mode, the recipe fingerprint and its gate (real bash, no root)
save_fn ab_run
ab_run() { [ "${1:-}" = -n ] && shift; "$@"; }
AB_DIR="$TMPD/strict"; mkdir -p "$AB_DIR/src/pkg"
PKG="$AB_DIR/src/pkg/PKGBUILD"
shas() { case "$2" in *"$3"*) ok ;; *) bad "$1" "contains [$3]" "$2" ;; esac; }

write_pkg() {
  cat > "$PKG" <<EOF
pkgname=pkg
pkgver=${PV:-1.2.3}
pkgrel=1
pkgdesc="${DESC:-a package}"
depends=(glibc ${DEP:-})
source=("https://x.org/pkg-\$pkgver.tar.gz" fix.patch)
sha256sums=(aaa bbb)
build() {
  cd "pkg-\$pkgver"
  make ${MAKEARG:-}
}
package() {
  install -Dm755 pkg "\$pkgdir/usr/bin/pkg"
}
__helper() { echo "${HELPARG:-one}"; }
${TOP:-}
EOF
}
mkinfo() {
  printf 'pkgbase = pkg\n\tpkgver = %s\n\tpkgrel = 1\n\tsource = https://x.org/pkg-%s.tar.gz\n\tsource = fix.patch\n\tsha256sums = %s\n\tsha256sums = bbb\n%s' \
    "${PV:-1.2.3}" "${PV:-1.2.3}" "${SUM:-aaa}" "${XSRC:-}"
}
gr() { local why rc; why=$(ab_gate_recipe "$1" "$2"); rc=$?; printf '%s|%s' "$rc" "$why"; }

printf 'patch1' > "$AB_DIR/src/pkg/fix.patch"
write_pkg
R1=$(ab_recipe_facts pkg "$(mkinfo)"); rc=$?
eq "recipe: the fingerprint is made" 0 "$rc"
shas "recipe: marker" "$R1" "z:recipe"
shas "recipe: build()" "$R1" "f:build:"
shas "recipe: package()" "$R1" "f:package:"
shas "recipe: dependencies" "$R1" "r:depends:"
shas "recipe: top-level commands" "$R1" "t:"
shas "recipe: local patch" "$R1" "p:fix.patch:"
shas "recipe: version" "$R1" "n:0:1.2.3"
shas "recipe: source with the version normalized" "$R1" "u::https://x.org/pkg-%V.tar.gz"
shas "recipe: checksum of that source" "$R1" "k:pkg-%V.tar.gz:sha256sums:aaa"
eq "recipe: version, pkgdesc and checksums are not variables of the fingerprint" 0 \
   "$(grep -cE '^r:(pkgver|pkgdesc|pkgrel|source|sha256sums):' <<<"$R1")"

rc_is "gate_recipe: identical" 0 ab_gate_recipe "$R1" "$R1"
rc_is "gate_recipe: a baseline without a recipe record" 2 ab_gate_recipe $'c:abc\nm:x' "$R1"
eq "gate_recipe: facts without a fingerprint" "1|the recipe could not be fingerprinted" "$(gr "$R1" "")"

MAKEARG=-j1 write_pkg; R=$(ab_recipe_facts pkg "$(mkinfo)")
eq "gate_recipe: changed build()" "1|recipe function changed: build" "$(gr "$R1" "$R")"
DEP=curl write_pkg; R=$(ab_recipe_facts pkg "$(mkinfo)")
eq "gate_recipe: new dependency" "1|recipe variable changed: depends" "$(gr "$R1" "$R")"
TOP='echo hello' write_pkg; R=$(ab_recipe_facts pkg "$(mkinfo)")
eq "gate_recipe: a new top-level command" "1|top-level commands of the PKGBUILD changed" "$(gr "$R1" "$R")"
HELPARG=two write_pkg; R=$(ab_recipe_facts pkg "$(mkinfo)")
eq "gate_recipe: a changed helper function named with __" "1|recipe function changed: __helper" "$(gr "$R1" "$R")"
TOP='PATH=/opt/x:$PATH' write_pkg; R=$(ab_recipe_facts pkg "$(mkinfo)")
eq "gate_recipe: an override of an existing variable (PATH)" "1|top-level commands of the PKGBUILD changed" "$(gr "$R1" "$R")"
TOP='newvar=1' write_pkg; R=$(ab_recipe_facts pkg "$(mkinfo)")
eq "gate_recipe: a new variable" "1|recipe variable changed: newvar" "$(gr "$R1" "$R")"
eq "recipe: the internal helpers are not part of the fingerprint" 0 "$(grep -c '__aau' <<<"$R1")"
DESC=other write_pkg; R=$(ab_recipe_facts pkg "$(mkinfo)")
eq "gate_recipe: pkgdesc may change" "0|" "$(gr "$R1" "$R")"
PV=1.2.4 write_pkg; R=$(ab_recipe_facts pkg "$(PV=1.2.4 SUM=ccc mkinfo)")
eq "gate_recipe: a new version with new checksums" "0|" "$(gr "$R1" "$R")"
TOP='_commit=1111111111111111111111111111111111111111' write_pkg; RA=$(ab_recipe_facts pkg "$(mkinfo)")
TOP='_commit=2222222222222222222222222222222222222222' write_pkg; RB=$(ab_recipe_facts pkg "$(mkinfo)")
shas "recipe: a commit hash in a variable is reported separately" "$RA" "x:"
eq "gate_recipe: a changed _commit without a version change" \
   "1|commit hash in the recipe (variable, function or command) changed without a version change" "$(gr "$RA" "$RB")"
PV=1.2.4 TOP='_commit=2222222222222222222222222222222222222222' write_pkg; RB=$(ab_recipe_facts pkg "$(PV=1.2.4 SUM=ccc mkinfo)")
eq "gate_recipe: a changed _commit together with a new version" "0|" "$(gr "$RA" "$RB")"

write_pkg
R=$(ab_recipe_facts pkg "$(SUM=zzz mkinfo)")
eq "gate_recipe: other checksum, same version" "1|checksum changed without a version change: pkg-%V.tar.gz" "$(gr "$R1" "$R")"
R=$(ab_recipe_facts pkg "$(XSRC=$'\tsource = https://evil.example/x.tar.gz\n' mkinfo)")
eq "gate_recipe: an additional source" "1|source list changed: https://evil.example/x.tar.gz" "$(gr "$R1" "$R")"
printf 'patch2' > "$AB_DIR/src/pkg/fix.patch"
R=$(ab_recipe_facts pkg "$(mkinfo)")
eq "gate_recipe: a changed patch" "1|local source file (patch) changed: fix.patch" "$(gr "$R1" "$R")"
rm -- "$AB_DIR/src/pkg/fix.patch"
rc_is "recipe: a missing local patch fails closed" 1 ab_recipe_facts pkg "$(mkinfo)"
printf 'patch1' > "$AB_DIR/src/pkg/fix.patch"

printf 'exit 1\n' > "$PKG"
ab_recipe_facts pkg "$(mkinfo)" >/dev/null 2>&1; rc=$?
eq "recipe: a PKGBUILD that does not run fails closed" 1 "$rc"

# the baseline comparison of normal mode ignores the recipe lines
AB_STATE="$TMPD/strict-state"; mkdir -p "$AB_STATE"
printf 'c:abc\nm:alice\n' > "$AB_STATE/pkg2"
rc_is "ab_gate: recipe lines are not install-script facts" 0 ab_gate pkg2 alice "$R1"
AB_STATE="$TMPD/state"

# ---- strict: a state you installed by hand (manual aau, reviewed in paru) replaces the baseline
save_fn ab_sync; save_fn ab_facts; save_fn ab_refuse; save_fn as_root; save_fn ab_paru_fp; save_fn ab_base_of
AB_STATE="$TMPD/strict-rev"; rm -rf "$AB_STATE"; mkdir -p "$AB_STATE"
RH1=$(printf '1%.0s' $(seq 1 40)); RH2=$(printf '2%.0s' $(seq 1 40))
pacman() { case "$1" in -Q) printf 'pkg %s\n' "$MOCK_INST" ;; esac; }
TREE=$'100644 blob 1111\tPKGBUILD'
ab_run() { case "$*" in *ls-remote*) printf '%s\tHEAD\n' "$MOCK_HEAD" ;; *ls-tree*) printf '%s\n' "$TREE" ;; esac; return 0; }
FP=$(ab_tree_fp <<<"$TREE")
eq "recipe hash: .SRCINFO does not count" "$FP" "$(ab_tree_fp <<<"$TREE"$'\n100644 blob 2222\t.SRCINFO')"
rc_is "recipe hash: an empty tree fails" 1 ab_tree_fp </dev/null
ab_paru_fp() { printf '%s' "$FP"; }
ab_base_of() { printf '%s' "$1"; }
ab_sync() { printf '%s\n' "$MOCK_HEAD"; }
ab_facts() { printf 'z:recipe\nf:build:%064d\n' "$MOCK_FACT"; }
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

printf 'c:%s\nm:alice\nz:recipe\nf:build:%064d\n' "$RH1" 1 > "$AB_STATE/pkg"
MOCK_HEAD=$RH2; MOCK_FACT=2; MOCK_REFUSED=0
ab_refresh pkg alice pkg >/dev/null 2>&1
eq "ab_refresh strict: a changed recipe without a marker is refused, baseline stays" "1 $RH1" \
   "$MOCK_REFUSED $(sed -n 's/^c://p' "$AB_STATE/pkg")"
case "$MOCK_WHY" in
  *"sudo rm"*) bad "ab_refresh: the hint does not delete the baseline" "no 'sudo rm'" "$MOCK_WHY" ;;
  *"aau --accept-aur pkg; aau-logs: AUR tab, a)") ok ;;
  *) bad "ab_refresh: the hint names --accept-aur and the AUR tab" "aau --accept-aur pkg" "$MOCK_WHY" ;;
esac

printf '1.0-1 %s %s\n' "$(date +%s)" "$FP" > "$AB_STATE/.reviewed-pkg"
ab_refresh pkg alice pkg >/dev/null 2>&1
eq "ab_refresh strict: a reviewed state replaces the baseline" "$RH2 1 no" \
   "$(sed -n 's/^c://p' "$AB_STATE/pkg") $MOCK_REFUSED $([ -e "$AB_STATE/.reviewed-pkg" ] && echo yes || echo no)"
eq "ab_refresh strict: the new recipe is recorded" 1 "$(grep -c -- "$(printf 'f:build:%064d' 2)" "$AB_STATE/pkg")"

printf '1.0-1 %s %s\n' "$(date +%s)" "$FP" > "$AB_STATE/.reviewed-pkg"
ab_refresh pkg alice pkg >/dev/null 2>&1
eq "ab_refresh strict: an unchanged commit consumes the marker" "$RH2 no" \
   "$(sed -n 's/^c://p' "$AB_STATE/pkg") $([ -e "$AB_STATE/.reviewed-pkg" ] && echo yes || echo no)"

printf '1.0-1 %s %s\n' "$(date +%s)" "$FP" > "$AB_STATE/.reviewed-pkg"
MOCK_INST=2.0-1; MOCK_HEAD=$RH1; MOCK_FACT=3
ab_refresh pkg alice pkg >/dev/null 2>&1
eq "ab_refresh strict: a marker of another version does not count" "2 $RH2" \
   "$MOCK_REFUSED $(sed -n 's/^c://p' "$AB_STATE/pkg")"
rm -f "$AB_STATE/.reviewed-pkg"

MOCK_INST=1.0-1; MOCK_REFUSED=0
printf '1.0-1 %s %064d\n' "$(date +%s)" 9 > "$AB_STATE/.reviewed-pkg"
ab_refresh pkg alice pkg >/dev/null 2>&1
eq "ab_refresh strict: a recipe changed after the review is refused" "1 $RH2 no" \
   "$MOCK_REFUSED $(sed -n 's/^c://p' "$AB_STATE/pkg") $([ -e "$AB_STATE/.reviewed-pkg" ] && echo yes || echo no)"
touch "$AB_STATE/.fail-pkg"
ab_retry pkg >/dev/null 2>&1
eq "ab_retry: drops the pause" no "$([ -e "$AB_STATE/.fail-pkg" ] && echo yes || echo no)"
rc_is "ab_retry: needs a name" 1 ab_retry
rc_is "ab_retry: refuses a path" 1 ab_retry ../x

AAU_AB=1; AAU_AB_ALLOW=pkg; AAU_AB_VCS=""; MOCK_INST=2.0-1
ab_mark_reviewed $'pkg 1.0-1 -> 2.0-1\nother 1-1 -> 2-1' >/dev/null 2>&1
eq "ab_mark_reviewed: an updated package of the allowlist is marked" "2.0-1 no" \
   "$(cut -d' ' -f1 "$AB_STATE/.reviewed-pkg") $([ -e "$AB_STATE/.reviewed-other" ] && echo yes || echo no)"
rm -f "$AB_STATE/.reviewed-pkg"
AAU_NOREVIEW=1 ab_mark_reviewed 'pkg 1.0-1 -> 2.0-1' >/dev/null 2>&1
eq "ab_mark_reviewed: built without review is not marked" no "$([ -e "$AB_STATE/.reviewed-pkg" ] && echo yes || echo no)"
MOCK_INST=1.0-1
ab_mark_reviewed 'pkg 1.0-1 -> 2.0-1' >/dev/null 2>&1
eq "ab_mark_reviewed: a package that was not updated is not marked" no "$([ -e "$AB_STATE/.reviewed-pkg" ] && echo yes || echo no)"
AAU_AB_VCS="pkg-git"; MOCK_INST=r5.abc1234-1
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
AAU_AB_VCS="*-git"; MOCK_HEAD=$RH2; MOCK_FACT=3
out=$(ab_accept_aur <<< $'y\ny'); rc=$?
eq "accept-aur: pending and independently detected updates succeed" 0 "$rc"
shas "accept-aur: displays the PKGBUILD before the prompt" "$out" $'# Reviewed recipe\npkgver=2\n\nAccept the AUR recipe'
shas "accept-aur: split packages count once, the up-to-date package is skipped" "$out" "Accepted 2 AUR recipe(s)"
eq "accept-aur: regular and VCS baselines are saved" $'pkg-git\nshared' "$(ls "$AB_STATE")"
out=$(ab_accept_aur current-git <<< ""); rc=$?
eq "accept-aur: empty answer skips the recipe" 0 "$rc"
shas "accept-aur: reports skipped recipes" "$out" "All displayed recipes were skipped."
eq "accept-aur: reports no review when tracked Git packages are current" "No pending AUR updates to review" \
   "$(AAU_AB_VCS=current-git MOCK_AUR_CURRENT=1 ab_accept_aur </dev/null)"
rc_is "accept-aur: EOF ends the review" 1 ab_accept_aur current-git </dev/null
eq "accept-aur: an unconfirmed recipe leaves no baseline" no "$([ -e "$AB_STATE/current-git" ] && echo yes || echo no)"
rc_is "accept-aur: explicit current package is accepted with confirmation" 0 ab_accept_aur current-git <<< "yes"
eq "accept-aur: records the selected AUR commit and fingerprint" "$RH2 1" \
   "$(sed -n 's/^c://p' "$AB_STATE/current-git") $(grep -cx 'z:recipe' "$AB_STATE/current-git")"
out=$(AAU_AB_VCS=pkg-git MOCK_AUR_CURRENT=1 ab_accept_aur </dev/null); rc=$?
eq "accept-aur: without names an accepted commit is not asked again" 0 "$rc"
shas "accept-aur: says it is already accepted" "$out" "already accepted"
rc_is "accept-aur: refuses an unknown installed package name" 1 ab_accept_aur missing
AB_DIR=$ab_saved_dir
unset ab_saved_dir
unset -f getent vercmp
restore_fn ab_rpc_info; restore_fn ab_home_reset; restore_fn have_user; restore_fn aur_update_list

unset -f pacman
unset AAU_AB AAU_AB_ALLOW AAU_AB_VCS AAU_AB_MODE MOCK_INST MOCK_HEAD MOCK_FACT MOCK_REFUSED RH1 RH2
restore_fn ab_sync; restore_fn ab_facts; restore_fn ab_refuse; restore_fn as_root; restore_fn ab_paru_fp; restore_fn ab_base_of
unset TREE FP
AB_STATE="$TMPD/state"

restore_fn ab_run
