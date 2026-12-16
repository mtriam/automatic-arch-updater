#!/usr/bin/env bash
# build.sh              assemble, check and run the tests into build/ (no shellcheck); nothing is installed
# build.sh lint         shellcheck of the assembled files (builds first if needed); exit 1 on findings
#
# Installing is done by install.sh (package from this tree + pacman -U); packaging/PKGBUILD runs this script
# from build().
set -euo pipefail
cd "$(dirname "$0")"

# WARN_IGNORE: one list (src/warn-ignore.txt) for the bash engine and for aau-logs; rewrites the marked line
sync_warn_ignore() { # file
  python3 - "$1" <<'PY'
import re, sys
path = sys.argv[1]
pats = [l.rstrip("\n") for l in open("src/warn-ignore.txt", encoding="utf-8") if l.strip() and not l.lstrip().startswith("#")]
if not pats:
    sys.exit("build: src/warn-ignore.txt is empty")
unsafe = set('"\\$`') | {chr(39)}
for p in pats:
    if any(c in unsafe for c in p):
        sys.exit("build: unsafe character in src/warn-ignore.txt: " + p)
t = open(path, encoding="utf-8").read()
tail = "# @WARN_IGNORE@ synced by build.sh from src/warn-ignore.txt"
def repl(m):
    ind = re.match(r"\s*", m.group(0)).group(0)
    if path.endswith("aau-logs"):
        return ind + "WARN_IGNORE = (" + ", ".join('"%s"' % p for p in pats) + ",)  " + tail
    return ind + "WARN_IGNORE=(" + " ".join('"%s"' % p for p in pats) + ")   " + tail
t, n = re.subn(r"^.*# @WARN_IGNORE@.*$", repl, t, flags=re.M)
if n != 1:
    sys.exit("build: expected exactly one @WARN_IGNORE@ line in %s, found %d" % (path, n))
open(path, "w", encoding="utf-8").write(t)
PY
}

# what build/ was made from: git state + hash of every source, test, data file (tests read data/) and this script
source_key() {
  local g h
  g=$(git describe --tags --always --dirty 2>/dev/null || echo nogit)
  h=$(find src tests data build.sh -type f -not -path '*/__pycache__/*' -print0 | LC_ALL=C sort -z | xargs -0 sha256sum | sha256sum | cut -c1-16)
  printf '%s %s' "$g" "$h"
}

do_build() {
  local key g h VER bad f rc out
  key=$(source_key)
  rm -rf build; mkdir -m 700 build   # always a clean build (no stale aau-hm from an earlier run)

  # the two guards below pipe into grep -q, which closes the pipe at the first hit: with pipefail the pipeline
  # would then report SIGPIPE from cat and the guard would miss the violation
  set +o pipefail
  # guard: common.sh (shared with root) must not call a function that exists only in client.sh
  bad=0
  for f in $(grep -ohE '^[A-Za-z_][A-Za-z0-9_]*\(\)' src/client.sh src/notify.sh src/conflib.sh src/config.sh | tr -d '()'); do
    if cat src/common.sh src/engine.sh src/root-main.sh | grep -vE '^[[:space:]]*#' |
       grep -qE "(^|[;&|({!]|\\\$\\(|\\b(then|do|else|if|elif|while|until))[[:space:]]*$f([[:space:]]|;|\\)|\$)"; then
      echo "build: common.sh calls the client-only function: $f" >&2; bad=1
    fi
  done
  [ "$bad" = 0 ] || { echo "build: move that function to common.sh (or stop calling it there)" >&2; exit 1; }

  # guard: aau-config has no engine.sh, so what it is built from must not call a function that lives only there
  bad=0
  for f in $(grep -ohE '^[A-Za-z_][A-Za-z0-9_]*\(\)' src/engine.sh | tr -d '()'); do
    if cat src/common.sh src/conflib.sh src/config.sh src/config-main.sh | grep -vE '^[[:space:]]*#' |
       grep -qE "(^|[;&|({!]|\\\$\\(|\\b(then|do|else|if|elif|while|until))[[:space:]]*$f([[:space:]]|;|\\)|\$)"; then
      echo "build: aau-config (common/conflib/config) calls the engine-only function: $f" >&2; bad=1
    fi
  done
  [ "$bad" = 0 ] || { echo "build: move that function to common.sh (or stop calling it there)" >&2; exit 1; }
  set -o pipefail

  cat src/client-head.sh src/common.sh src/engine.sh src/aurck.sh src/conflib.sh src/notify.sh src/client.sh > build/aau
  cat src/config-head.sh src/common.sh src/conflib.sh src/config.sh src/config-main.sh > build/aau-config
  cat src/root-head.sh   src/common.sh src/engine.sh src/aurck.sh src/root-main.sh > build/aau-root
  sync_warn_ignore build/aau
  sync_warn_ignore build/aau-root

  # version stamp: git describe (if any) + hash of the assembled content + date, written into AAU_VERSION
  g=$(git describe --tags --always --dirty 2>/dev/null || echo nogit)
  h=$(cat build/aau build/aau-root build/aau-config src/aau-logs src/warn-ignore.txt | sha256sum | cut -c1-8)
  VER="$g.$h.$(date +%Y%m%d)"
  sed -i "s|@VERSION@|$VER|" build/aau build/aau-root build/aau-config
  for f in build/aau build/aau-root build/aau-config; do
    grep -qx "AAU_VERSION=\"$VER\"   # stamped by build.sh" "$f" || { echo "build: version stamp missing in $f" >&2; exit 1; }
  done
  bash -n build/aau
  bash -n build/aau-root
  bash -n build/aau-config

  rc=0; bash build/aau-config --check >/dev/null 2>&1 || rc=$?
  # 2 = no grep -P on this machine: the self-test cannot run, which is not a problem of the catalog
  if [ "$rc" != 0 ] && [ "$rc" != 2 ]; then
    echo "build: aau-config --check reports problems (run: bash build/aau-config --check)" >&2; exit 1
  fi
  bash build/aau-config --undescribed --catalog >/dev/null 2>&1 || {
    echo "build: some catalog questions have no description (run: bash build/aau-config --undescribed --catalog)" >&2; exit 1
  }

  # aau-logs (python): syntax check without writing __pycache__
  [ -f src/aau-logs ] || { echo "build: src/aau-logs is missing" >&2; exit 1; }
  python3 -c 'import ast, sys; ast.parse(open(sys.argv[1], encoding="utf-8").read(), sys.argv[1])' src/aau-logs
  cp -f src/aau-logs build/aau-logs
  sync_warn_ignore build/aau-logs
  sed -i "s|@VERSION@|$VER|" build/aau-logs
  grep -qx "__version__ = \"$VER\"   # stamped by build.sh" build/aau-logs || { echo "build: version stamp missing in build/aau-logs" >&2; exit 1; }
  python3 -c 'import ast, sys; ast.parse(open(sys.argv[1], encoding="utf-8").read(), sys.argv[1])' build/aau-logs

  # aau-tray (Python/GTK): keep state parsing testable without importing GUI bindings
  [ -f src/aau-tray ] || { echo "build: src/aau-tray is missing" >&2; exit 1; }
  python3 -c 'import ast, sys; ast.parse(open(sys.argv[1], encoding="utf-8").read(), sys.argv[1])' src/aau-tray
  cp -f src/aau-tray build/aau-tray
  chmod 755 build/aau-tray
  sed -i "s|@VERSION@|$VER|" build/aau-tray
  grep -qx "__version__ = \"$VER\"   # stamped by build.sh" build/aau-tray || { echo "build: version stamp missing in build/aau-tray" >&2; exit 1; }
  python3 -c 'import ast, sys; ast.parse(open(sys.argv[1], encoding="utf-8").read(), sys.argv[1])' build/aau-tray

  # aau-terminal (Python): select a terminal without relying on desktop-environment defaults
  [ -f src/aau-terminal ] || { echo "build: src/aau-terminal is missing" >&2; exit 1; }
  python3 -c 'import ast, sys; ast.parse(open(sys.argv[1], encoding="utf-8").read(), sys.argv[1])' src/aau-terminal
  cp -f src/aau-terminal build/aau-terminal
  chmod 755 build/aau-terminal
  sed -i "s|@VERSION@|$VER|" build/aau-terminal
  grep -qx "__version__ = \"$VER\"   # stamped by build.sh" build/aau-terminal || { echo "build: version stamp missing in build/aau-terminal" >&2; exit 1; }
  python3 -c 'import ast, sys; ast.parse(open(sys.argv[1], encoding="utf-8").read(), sys.argv[1])' build/aau-terminal

  # aau-hm (optional): a vendored copy of the hm script; root runs THIS copy, never your ~/bin/hm
  if [ -f src/aau-hm ]; then
    bash -n src/aau-hm
    cp -f src/aau-hm build/aau-hm
    sed -i "1a AAU_VERSION=\"$VER\"   # stamped by build.sh" build/aau-hm
    if p=$(command -v hm 2>/dev/null) && [ -f "$p" ] && ! cmp -s "$p" src/aau-hm; then
      echo "build: note: src/aau-hm differs from $p (copy it again if you changed hm)" >&2
    fi
  fi

  # tests (pure functions, no root): a broken regex or catalog must not end up in a package
  if [ -f tests/run.sh ]; then
    if ! out=$(bash tests/run.sh 2>&1); then
      printf '%s\n' "$out" >&2
      echo "build: tests failed" >&2
      exit 1
    fi
  fi

  printf '%s\n%s\n' "$key" "$VER" > build/.ok   # proof that THIS state of the sources passed
  echo "built and tested: build/ (nothing installed), version: $VER"
}

# build only when the sources changed since the last successful build
ensure_built() {
  local key f ok=1
  key=$(source_key)
  for f in aau aau-root aau-config aau-logs aau-tray aau-terminal; do [ -f "build/$f" ] || ok=0; done
  if [ "$ok" = 1 ] && [ -f build/.ok ] && [ "$(sed -n 1p build/.ok)" = "$key" ]; then
    echo "build/ is current ($(sed -n 2p build/.ok)): checks and tests skipped"
  else
    do_build
  fi
}

do_lint() {
  local rc=0 f
  command -v shellcheck >/dev/null 2>&1 || { echo "build: shellcheck is not installed" >&2; return 1; }
  ensure_built
  # line numbers are those of the assembled file
  for f in build/aau build/aau-root build/aau-config; do
    shellcheck -s bash -f gcc "$f" >&2 || rc=1
  done
  if [ "$rc" = 0 ]; then echo "shellcheck: clean"; else echo "build: shellcheck reports problems" >&2; fi
  return "$rc"
}

case "${1:-build}" in
  build) do_build ;;
  lint)  do_lint ;;
  *) echo "usage: build.sh [build|lint]" >&2; exit 1 ;;
esac
exit 0
