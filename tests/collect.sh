# tests/collect.sh - sourced by tests/run.sh: ab_collect with stubs (no root, no network, no real packages)
AB_DIR="$TMPD/abdir"; AB_PKGS="$TMPD/abpkgs"; STATE_DIR="$TMPD/csd"; AAU_STATUS="$TMPD/cst"
mkdir -p "$AB_DIR/out/pkg" "$AB_PKGS" "$STATE_DIR"

save_fn ab_pkg_gate; save_fn ab_run; save_fn ab_base_of
ab_base_of() { echo "$MOCK_BASE"; }
ab_run() { [ "${1:-}" = -n ] && shift; "$@"; }
vercmp() {
  case "$1:$2" in
    0.8-1:1.0-1|0.9-1:1.0-1) echo -1 ;;
    1.0-1:0.8-1|1.0-1:0.9-1|2.0-1:1.0-1) echo 1 ;;
    1.0-1:2.0-1) echo -1 ;;
    1.0-1:1.0-1) echo 0 ;;
    *) echo "unexpected test version comparison: $1 vs $2" >&2; return 2 ;;
  esac
}
pacman() {
  case "$1" in
    -Qp)  printf '%s\n' "$MOCK_PKGINFO" ;;
    -Qq)  [ -n "$MOCK_INSTALLED" ] ;;
    -Q)   echo "foo ${MOCK_INSTVER:-0.9-1}" ;;
    -Qmq) printf '%s' "$MOCK_FOREIGN" ;;
  esac
}
install() { # install -m 644 -o root -g root -- SRC DST: as a normal user it is only a copy
  cp -- "${@: -2:1}" "${@: -1}"
  [ "${MOCK_CORRUPT:-0}" = 1 ] && printf 'x' >> "${@: -1}"
  return 0
}
ab_pkg_gate() { AB_WHY=$MOCK_GATE_WHY; [ -z "$MOCK_GATE_WHY" ]; }

defaults() {
  MOCK_PKGINFO="foo 1.0-1"; MOCK_INSTALLED=1; MOCK_FOREIGN=$'foo\n'; MOCK_GATE_WHY=""; MOCK_CORRUPT=0; MOCK_INSTVER=0.9-1
  MOCK_BASE=pkg; MOCK_OUTPUTS=foo
  AAU_AB_PKGS=foo
}
col() { # label want-accepted want-refused
  rm -rf "$AB_DIR/out/pkg" "${AB_PKGS:?}"/*; mkdir -p "$AB_DIR/out/pkg"
  printf 'data' > "$AB_DIR/out/pkg/foo-1.0-1-x86_64.pkg.tar.zst"
  AB_FILES=(); AB_NAMES=(); AB_NOTE=""; AB_ISVCS=0; : > "$AAU_STATUS"
  ab_collect pkg 1.0-1 "$MOCK_OUTPUTS" >/dev/null 2>&1
  eq "ab_collect $1: packages accepted" "$2" "${#AB_FILES[@]}"
  eq "ab_collect $1: refused flag" "$3" "$AB_REFUSED"
}
refused_with() { # label text
  case "$(st_get ab_refused)" in *"$2"*) ok ;; *) bad "ab_collect $1: refusal reported" "contains [$2]" "$(st_get ab_refused)" ;; esac
}

defaults; col "clean package" 1 0
eq "ab_collect: nothing reported as refused" "" "$(st_get ab_refused)"
defaults; MOCK_FOREIGN=""; col "not a foreign package" 0 1; refused_with "not a foreign package" "not a foreign"
defaults; MOCK_PKGINFO="foo 2.0-1"; col "newer than expected (clone newer than the RPC)" 1 0
defaults; MOCK_PKGINFO="foo 0.8-1"; col "older than expected" 0 0
eq "ab_collect older than expected: reason reported (not a security refusal)" 1 "$AB_REPORTED"
defaults; MOCK_INSTVER=1.0-1; col "not newer than installed" 0 0
eq "ab_collect not newer than installed: reason reported" 1 "$AB_REPORTED"
defaults; AAU_AB_PKGS=other; col "not on the allowlist" 0 0
defaults; MOCK_BASE=other; col "installed package belongs to another base" 0 1
defaults; MOCK_OUTPUTS=bar; col "output is absent from the source metadata" 0 1
defaults; AAU_AB_PKGS=foo:strict; AAU_AB_MODE=normal; col "build mode is weaker than required" 0 1; unset AAU_AB_MODE
defaults; MOCK_INSTALLED=""; col "not installed" 0 0
defaults; MOCK_GATE_WHY="new setuid/setgid file usr/bin/x"; col "package gate refuses" 0 1
refused_with "package gate refuses" "new setuid/setgid file usr/bin/x"
if grep -q 'new setuid/setgid file usr/bin/x' "$STATE_DIR/ab-refused.log" 2>/dev/null; then ok; else bad "ab_collect: refusal logged in ab-refused.log" "logged" "missing"; fi
defaults; MOCK_CORRUPT=1; col "file changed while checked" 0 1; refused_with "file changed while checked" "changed while it was checked"

defaults; MOCK_GATE_WHY="new setuid/setgid file usr/bin/x"; AAU_AB_PKGS=foo:relaxed
AAU_AB_MODE=relaxed; col "relaxed skips the package gate" 1 0; unset AAU_AB_MODE
defaults; MOCK_FOREIGN=""; AAU_AB_PKGS=foo:relaxed; AAU_AB_MODE=relaxed
col "relaxed still refuses a non-foreign package" 0 1; unset AAU_AB_MODE
defaults; MOCK_CORRUPT=1; AAU_AB_PKGS=foo:relaxed; AAU_AB_MODE=relaxed
col "relaxed still checks integrity" 0 1; unset AAU_AB_MODE

# rebuild against changed libraries (AB_REBUILD=1): the installed version may be built again, never an older one
defaults; MOCK_INSTVER=1.0-1; AB_REBUILD=1; col "rebuild: same version as installed" 1 0; AB_REBUILD=0
defaults; MOCK_INSTVER=2.0-1; AB_REBUILD=1; col "rebuild: older than installed" 0 0; AB_REBUILD=0
eq "ab_collect rebuild older than installed: reason reported" 1 "$AB_REPORTED"
defaults; MOCK_INSTVER=1.0-1; AB_REBUILD=0; col "no rebuild flag: same version stays refused" 0 0

# ab_rebuild_names: names from checkrebuild (last column), unsafe characters dropped
save_fn probe_root
checkrebuild() { :; }
probe_root() { printf 'foreign\tumbriel-git\nforeign\tfoo$(id)\n\n'; }
eq "ab_rebuild_names: names only, unsafe characters dropped" "umbriel-git fooid" "$(ab_rebuild_names | j)"
unset -f checkrebuild; restore_fn probe_root

unset -f pacman install vercmp
restore_fn ab_pkg_gate; restore_fn ab_run; restore_fn ab_base_of
