# tests/vcs.sh - sourced by tests/run.sh: ab_hex_of "any", ab_vcs_verok
eq "hex any: digits only" "1234567" "$(ab_hex_of r100.g1234567-1 any)"
eq "hex without any: digits only" "" "$(ab_hex_of r100.g1234567-1)"
if command -v vercmp >/dev/null 2>&1; then
  pacman() { [ "$1" = -Q ] && echo "foo-git r100.abcdef1-1"; }
  AB_UPHEAD=1234567890abcdef1234567890abcdef12345678
  rc_is "verok: newer, digits-only hash = HEAD" 0 ab_vcs_verok foo-git r101.1234567-1
  rc_is "verok: not newer" 1 ab_vcs_verok foo-git r100.abcdef1-1
  case "$AB_WHY" in *"not newer"*) ok ;; *) bad "verok: reason for 'not newer'" "contains 'not newer'" "$AB_WHY" ;; esac
  AB_UPHEAD=ffffffffffffffffffffffffffffffffffffffff
  rc_is "verok: other HEAD" 1 ab_vcs_verok foo-git r101.1234567-1
  case "$AB_WHY" in *"upstream moved"*) ok ;; *) bad "verok: reason for other HEAD" "contains 'upstream moved'" "$AB_WHY" ;; esac
  AB_UPHEAD=""
  rc_is "verok: pinned source (no HEAD)" 0 ab_vcs_verok foo-git r101.1234567-1
  unset -f pacman
fi

# no baseline: the hint names the package and the command that works for a package paru does not track
AB_STATE="$TMPD/state-empty"; mkdir -p "$AB_STATE"
ab_prepare nobase-pkg maint nobase-pkg-git >/dev/null 2>&1 || true
case "$AB_WHY" in *"paru -S nobase-pkg-git"*) ok ;; *) bad "ab_prepare: no-baseline hint names paru -S" "contains 'paru -S nobase-pkg-git'" "$AB_WHY" ;; esac
AB_STATE="$TMPD/state"

# ---- ab_handles: what the service's auto-build takes care of (so it is not "waiting for a manual run")
AAU_AB=1; AAU_AB_ALLOW="foo bar-*"; AAU_AB_VCS="baz-git"
rc_is "ab_handles: allowlisted package" 0 ab_handles foo
rc_is "ab_handles: allowlisted by glob" 0 ab_handles bar-x
rc_is "ab_handles: not on a list" 1 ab_handles other
rc_is "ab_handles: -git on the VCS list" 0 ab_handles baz-git
rc_is "ab_handles: -git only on the normal list is not handled" 1 ab_handles bar-git
rc_is "ab_handles: -svn is never handled" 1 ab_handles foo-svn
AAU_AB=0
rc_is "ab_handles: auto-build off" 1 ab_handles foo
unset AAU_AB AAU_AB_ALLOW AAU_AB_VCS
