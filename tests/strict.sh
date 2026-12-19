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

restore_fn ab_run
