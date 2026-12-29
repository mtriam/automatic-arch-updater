#!/usr/bin/env bash
# build.sh              assemble, check and test; optionally shellcheck in parallel; nothing is installed
# build.sh package      assemble, check and test without shellcheck (for package builds)
# build.sh install       build if needed; otherwise run only ShellCheck when available
# build.sh quick         assemble and check, no tests and no ShellCheck (install.sh); writes no build/.ok
# build.sh lint         shellcheck of the assembled files (builds first if needed); exit 1 on findings
#
# Installing is done by install.sh (package from this tree + pacman -U); package builds do not require shellcheck.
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

# what build/ was made from: hash of every source, test, data and translation file, and this script.
# Keep this independent of Git metadata so install.sh can verify the marker in its source archive.
source_key() {
  find src tests data po build.sh -type f -not -path '*/__pycache__/*' -print0 \
    | LC_ALL=C sort -z | xargs -0 sha256sum | sha256sum | cut -c1-16
}

# Compile all gettext catalogs: po/<language>.po (domain aau: the tray) and po/notify/<language>.po
# (domain aau-notify: notifications of the service). Adding a language: add the file; for the tray catalogs also
# list it in tests/i18n.py (the set of expected languages and the expected translation).
build_locale() {
  local po lang domain
  mkdir -p build/locale
  for po in po/*.po po/notify/*.po; do
    [ -f "$po" ] || continue
    domain=aau
    case "$po" in po/notify/*) domain=aau-notify ;; esac
    lang=${po##*/}; lang=${lang%.po}
    [[ $lang =~ ^[a-z]{2,3}(_[A-Z]{2})?(@[a-z]+)?$ ]] || {
      echo "build: invalid language code in $po" >&2; return 1;
    }
    command -v msgfmt >/dev/null 2>&1 || {
      echo "build: msgfmt is missing (install gettext to build translations)" >&2; return 1;
    }
    mkdir -p "build/locale/$lang/LC_MESSAGES"
    msgfmt -c -o "build/locale/$lang/LC_MESSAGES/$domain.mo" "$po" || {
      echo "build: invalid gettext catalog: $po" >&2; return 1;
    }
  done
}

do_build() {
  local key g h VER bad f rc tests_rc=0 lint_rc=0 lint_pid=
  local lint_log= test_summary= lint_status='not run' tests_pass tests_fail tests_total
  local run_lint=${1:-optional}
  key=$(source_key)
  rm -rf build; mkdir -m 700 build   # always a clean build (no stale aau-hm from an earlier run)

  # the two guards below pipe into grep -q, which closes the pipe at the first hit: with pipefail the pipeline
  # would then report SIGPIPE from cat and the guard would miss the violation
  set +o pipefail
  # guard: common.sh (shared with root) must not call a function that exists only in client.sh
  bad=0
  for f in $(grep -ohE '^[A-Za-z_][A-Za-z0-9_]*\(\)' src/client.sh src/notify.sh src/conflib.sh src/config.sh | tr -d '()'); do
    if cat src/common.sh src/engine.sh src/aurck.sh src/root-main.sh | grep -vE '^[[:space:]]*#' |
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
  h=$(cat build/aau build/aau-root build/aau-config src/aau-logs src/aau-tray src/aau-terminal \
        $([ -f src/aau-hm ] && echo src/aau-hm) src/aau_warnings.py src/warn-ignore.txt | sha256sum | cut -c1-8)
  VER="$g.$h.$(date +%Y%m%d)"
  sed -i "s|@VERSION@|$VER|" build/aau build/aau-root build/aau-config
  for f in build/aau build/aau-root build/aau-config; do
    grep -qx "AAU_VERSION=\"$VER\"   # stamped by build.sh" "$f" || { echo "build: version stamp missing in $f" >&2; exit 1; }
  done
  bash -n build/aau
  bash -n build/aau-root
  bash -n build/aau-config

  local check_output
  rc=0; check_output=$(LC_ALL=C bash build/aau-config --check --catalog 2>&1) || rc=$?
  # 2 = no grep -P on this machine: the self-test cannot run, which is not a problem of the catalog
  if [ "$rc" != 0 ] && [ "$rc" != 2 ]; then
    printf 'build: aau-config --check --catalog failed:\n%s\n' "$check_output" >&2
    exit 1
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

  # aau_warnings.py: shared by aau, aau-logs and aau-tray
  cp -f src/aau_warnings.py build/aau_warnings.py
  sed -i "s|@VERSION@|$VER|" build/aau_warnings.py
  grep -qx "__version__ = \"$VER\"   # stamped by build.sh" build/aau_warnings.py || { echo "build: version stamp missing in build/aau_warnings.py" >&2; exit 1; }
  python3 -c 'import ast, sys; ast.parse(open(sys.argv[1], encoding="utf-8").read(), sys.argv[1])' build/aau_warnings.py

  # aau-hm (optional): a vendored copy of the hm script; root runs THIS copy, never your ~/bin/hm
  if [ -f src/aau-hm ]; then
    bash -n src/aau-hm
    cp -f src/aau-hm build/aau-hm
    sed -i "1a # shellcheck disable=SC2034" build/aau-hm
    sed -i "2a AAU_VERSION=\"$VER\"   # stamped by build.sh" build/aau-hm
    if p=$(command -v hm 2>/dev/null) && [ -f "$p" ] && ! cmp -s "$p" src/aau-hm; then
      echo "build: note: src/aau-hm differs from $p (copy it again if you changed hm)" >&2
    fi
  fi

  build_locale

  # Tests and optional lint share the build output, so start lint before running tests.
  if [ "$run_lint" = optional ]; then
    test_summary=$(mktemp)
    if command -v shellcheck >/dev/null 2>&1; then
      lint_log=$(mktemp)
      run_shellcheck_parallel >"$lint_log" 2>&1 &
      lint_pid=$!
      lint_status=running
    else
      lint_status='skipped (not installed)'
    fi
  fi

  # tests (pure functions, no root): a broken regex or catalog must not end up in a package
  if [ "$run_lint" != notests ] && [ -f tests/run.sh ]; then
    if [ -n "$test_summary" ]; then
      AAU_TEST_SUMMARY_FILE=$test_summary bash tests/run.sh || tests_rc=$?
    else
      bash tests/run.sh || tests_rc=$?
    fi
  fi

  if [ -n "$lint_pid" ]; then
    if wait "$lint_pid"; then
      lint_status=clean
    else
      lint_rc=$?
      lint_status=failed
      cat "$lint_log" >&2
    fi
  fi

  if [ -n "$test_summary" ] && [ -s "$test_summary" ]; then
    read -r tests_pass tests_fail tests_total < "$test_summary"
    printf 'Tests: %s/%s | ShellCheck: %s\n' "$((tests_pass + tests_fail))" "$tests_total" "$lint_status"
  fi
  [ -n "$test_summary" ] && rm -f -- "$test_summary"
  [ -n "$lint_log" ] && rm -f -- "$lint_log"

  [ "$tests_rc" = 0 ] || { echo "build: tests failed" >&2; exit 1; }
  [ "$lint_rc" = 0 ] || { echo "build: shellcheck reports problems" >&2; exit 1; }

  # an untested build gets no success marker: a later "package" or "install" must run the tests
  if [ "$run_lint" = notests ]; then
    echo "built, tests skipped: build/ (nothing installed), version: $VER"
    return 0
  fi

  printf '%s\n%s\n%s\n%s\n' "$key" "$VER" "$lint_status" "$(outputs_key)" > build/.ok
  echo "built and tested: build/ (nothing installed), version: $VER"
}

# What is in build/ right now (the files that get installed, and that root runs). build/.ok binds the sources to the
# result of the build; this binds the result itself, so a build/ that was edited afterwards (a stale or tampered
# build/aau-root next to a valid .ok) is rebuilt instead of being packaged.
outputs_key() {
  ( cd build 2>/dev/null && find . -type f ! -name '.ok' ! -name '.ok.tmp' -print0 \
      | LC_ALL=C sort -z | xargs -0 -r sha256sum | sha256sum | cut -d' ' -f1 )
}

# build only when the sources changed since the last successful build
BUILD_REBUILT=0
ensure_built() {
  local key f po lang domain ok=1
  key=$(source_key)
  for f in aau aau-root aau-config aau-logs aau-tray aau-terminal aau_warnings.py; do [ -f "build/$f" ] || ok=0; done
  [ -d build/locale ] || ok=0
  for po in po/*.po po/notify/*.po; do
    [ -f "$po" ] || continue
    domain=aau
    case "$po" in po/notify/*) domain=aau-notify ;; esac
    lang=${po##*/}; lang=${lang%.po}
    [ -f "build/locale/$lang/LC_MESSAGES/$domain.mo" ] || ok=0
  done
  if [ "$ok" = 1 ] && [ -f build/.ok ] && [ "$(sed -n 1p build/.ok)" = "$key" ] \
     && [ "$(sed -n 4p build/.ok)" = "$(outputs_key)" ]; then
    echo "build/ is current ($(sed -n 2p build/.ok)): checks and tests skipped"
  else
    BUILD_REBUILT=1
    do_build "${1:-optional}"
  fi
}

run_shellcheck_parallel() {
  local f i rc=0 logdir
  local -a files=() pids=()

  command -v shellcheck >/dev/null 2>&1 || {
    echo "build: shellcheck is not installed" >&2
    return 1
  }
  for f in build/aau build/aau-root build/aau-config build/aau-hm; do
    [ -f "$f" ] && files+=("$f")
  done
  logdir=$(mktemp -d) || { echo "build: cannot create ShellCheck log directory" >&2; return 1; }

  for i in "${!files[@]}"; do
    shellcheck --severity=warning -s bash -f gcc "${files[i]}" >"$logdir/$i.log" 2>&1 &
    pids[i]=$!
  done
  for i in "${!pids[@]}"; do
    if ! wait "${pids[i]}"; then
      cat "$logdir/$i.log" >&2
      rc=1
    fi
  done
  rm -rf -- "$logdir"

  if [ "$rc" != 0 ]; then echo "build: shellcheck reports problems" >&2; fi
  return "$rc"
}

do_lint() {
  ensure_built package   # no second ShellCheck run inside the build
  run_shellcheck_parallel
  echo "shellcheck: clean"
}

do_install() {
  ensure_built optional
  if [ "$BUILD_REBUILT" = 0 ] && [ "$(sed -n 3p build/.ok)" = clean ]; then
    echo "ShellCheck already passed for this build"
  elif [ "$BUILD_REBUILT" = 0 ] && command -v shellcheck >/dev/null 2>&1; then
    run_shellcheck_parallel
    { sed -n '1,2p' build/.ok; printf '%s\n' clean; sed -n '4p' build/.ok; } > build/.ok.tmp
    mv -f build/.ok.tmp build/.ok
    echo "shellcheck: clean"
  fi
}

case "${1:-build}" in
  build)   do_build ;;
  package) ensure_built package ;;
  quick)   ensure_built notests ;;
  install) do_install ;;
  lint)  do_lint ;;
  *) echo "usage: build.sh [build|package|install|quick|lint]" >&2; exit 1 ;;
esac
exit 0
