#!/usr/bin/env bash
# deploy.sh              build (if needed) + install, as before
# deploy.sh build        assemble, check and run the tests into build/ (no shellcheck); nothing is installed
# deploy.sh lint         shellcheck of the assembled files (builds first if needed); exit 1 on findings
# deploy.sh install      install build/ (verifies only when the sources changed since the last build)
# deploy.sh --units      like the default, then "upd --install" (units, polkit rule)
# deploy.sh --uninstall  remove the service and the programs (asks before it removes config, state and the build user)
# (--build-only = build)
set -euo pipefail
cd "$(dirname "$0")"
UNITS=0

if [ "${1:-}" = "--uninstall" ]; then
  confirm() { local a; read -r -p "$1 [y/N] " a || return 1; case "$a" in [yY]*) return 0 ;; *) return 1 ;; esac; }
  confirm "Remove upd (programs, service, polkit rule)?" || { echo "nothing removed"; exit 0; }
  if [ -x /usr/local/bin/upd ]; then
    /usr/local/bin/upd --remove || true
  else
    echo "deploy: /usr/local/bin/upd is missing: removing the units by hand"
    sudo systemctl disable --now upd-agent.service 2>/dev/null || true
    sudo rm -f -- /etc/systemd/system/upd-agent.service /etc/systemd/system/upd-run.service \
      /etc/polkit-1/rules.d/50-upd.rules /etc/tmpfiles.d/upd.conf
    sudo systemctl daemon-reload
  fi
  sudo rm -f -- /usr/local/bin/upd /usr/local/bin/upd-config /usr/local/bin/upd-logs \
    /usr/local/bin/upd.prev /usr/local/bin/upd-config.prev /usr/local/bin/upd-logs.prev /run/upd.lock
  sudo rm -rf -- /usr/local/lib/upd
  echo "removed: the programs and the service"
  if confirm "Also remove the config (/etc/upd)?"; then sudo rm -rf -- /etc/upd; echo "removed: /etc/upd"; fi
  if confirm "Also remove the service state and logs (/var/lib/upd, /var/lib/upd-news-last)?"; then
    sudo rm -rf -- /var/lib/upd /var/lib/upd-news-last; echo "removed: /var/lib/upd"
  fi
  if confirm "Also remove the AUR auto-build user and cache (upd-build)?"; then
    sudo userdel upd-build 2>/dev/null || true
    sudo rm -rf -- /var/cache/upd-build /etc/sysusers.d/upd-build.conf
    echo "removed: user upd-build and /var/cache/upd-build"
  fi
  echo "your own logs stay in ~/.local/state/upd"
  exit 0
fi

# WARN_IGNORE: one list (src/warn-ignore.txt) for the bash engine and for upd-logs; rewrites the marked line
sync_warn_ignore() { # file
  python3 - "$1" <<'PY'
import re, sys
path = sys.argv[1]
pats = [l.rstrip("\n") for l in open("src/warn-ignore.txt", encoding="utf-8") if l.strip() and not l.lstrip().startswith("#")]
if not pats:
    sys.exit("deploy: src/warn-ignore.txt is empty")
unsafe = set('"\\$`') | {chr(39)}
for p in pats:
    if any(c in unsafe for c in p):
        sys.exit("deploy: unsafe character in src/warn-ignore.txt: " + p)
t = open(path, encoding="utf-8").read()
tail = "# @WARN_IGNORE@ synced by deploy.sh from src/warn-ignore.txt"
def repl(m):
    ind = re.match(r"\s*", m.group(0)).group(0)
    if path.endswith("upd-logs"):
        return ind + "WARN_IGNORE = (" + ", ".join('"%s"' % p for p in pats) + ",)  " + tail
    return ind + "WARN_IGNORE=(" + " ".join('"%s"' % p for p in pats) + ")   " + tail
t, n = re.subn(r"^.*# @WARN_IGNORE@.*$", repl, t, flags=re.M)
if n != 1:
    sys.exit("deploy: expected exactly one @WARN_IGNORE@ line in %s, found %d" % (path, n))
open(path, "w", encoding="utf-8").write(t)
PY
}

# what build/ was made from: git state + hash of every source, test and this script
source_key() {
  local g h
  g=$(git describe --tags --always --dirty 2>/dev/null || echo nogit)
  h=$(find src tests deploy.sh -type f -not -path '*/__pycache__/*' -print0 | LC_ALL=C sort -z | xargs -0 sha256sum | sha256sum | cut -c1-16)
  printf '%s %s' "$g" "$h"
}

do_build() {
  local key g h VER bad f rc out
  key=$(source_key)
  rm -rf build; mkdir -m 700 build   # always a clean build (no stale upd-hm from an earlier run)

  # the two guards below pipe into grep -q, which closes the pipe at the first hit: with pipefail the pipeline
  # would then report SIGPIPE from cat and the guard would miss the violation
  set +o pipefail
  # guard: common.sh (shared with root) must not call a function that exists only in client.sh
  bad=0
  for f in $(grep -ohE '^[A-Za-z_][A-Za-z0-9_]*\(\)' src/client.sh src/conflib.sh src/config.sh | tr -d '()'); do
    if cat src/common.sh src/engine.sh src/root-main.sh | grep -vE '^[[:space:]]*#' |
       grep -qE "(^|[;&|({!]|\\\$\\(|\\b(then|do|else|if|elif|while|until))[[:space:]]*$f([[:space:]]|;|\\)|\$)"; then
      echo "deploy: common.sh calls the client-only function: $f" >&2; bad=1
    fi
  done
  [ "$bad" = 0 ] || { echo "deploy: move that function to common.sh (or stop calling it there)" >&2; exit 1; }

  # guard: upd-config has no engine.sh, so what it is built from must not call a function that lives only there
  bad=0
  for f in $(grep -ohE '^[A-Za-z_][A-Za-z0-9_]*\(\)' src/engine.sh | tr -d '()'); do
    if cat src/common.sh src/conflib.sh src/config.sh src/config-main.sh | grep -vE '^[[:space:]]*#' |
       grep -qE "(^|[;&|({!]|\\\$\\(|\\b(then|do|else|if|elif|while|until))[[:space:]]*$f([[:space:]]|;|\\)|\$)"; then
      echo "deploy: upd-config (common/conflib/config) calls the engine-only function: $f" >&2; bad=1
    fi
  done
  [ "$bad" = 0 ] || { echo "deploy: move that function to common.sh (or stop calling it there)" >&2; exit 1; }
  set -o pipefail

  cat src/client-head.sh src/common.sh src/engine.sh src/aurck.sh src/conflib.sh src/client.sh > build/upd
  cat src/config-head.sh src/common.sh src/conflib.sh src/config.sh src/config-main.sh > build/upd-config
  cat src/root-head.sh   src/common.sh src/engine.sh src/aurck.sh src/root-main.sh > build/upd-root
  sync_warn_ignore build/upd
  sync_warn_ignore build/upd-root

  # version stamp: git describe (if any) + hash of the assembled content + date, written into UPD_VERSION
  g=$(git describe --tags --always --dirty 2>/dev/null || echo nogit)
  h=$(cat build/upd build/upd-root build/upd-config src/upd-logs src/warn-ignore.txt | sha256sum | cut -c1-8)
  VER="$g.$h.$(date +%Y%m%d)"
  sed -i "s|@VERSION@|$VER|" build/upd build/upd-root build/upd-config
  for f in build/upd build/upd-root build/upd-config; do
    grep -qx "UPD_VERSION=\"$VER\"   # stamped by deploy.sh" "$f" || { echo "deploy: version stamp missing in $f" >&2; exit 1; }
  done
  bash -n build/upd
  bash -n build/upd-root
  bash -n build/upd-config

  rc=0; bash build/upd-config --check >/dev/null 2>&1 || rc=$?
  # 2 = no grep -P on this machine: the self-test cannot run, which is not a problem of the catalog
  if [ "$rc" != 0 ] && [ "$rc" != 2 ]; then
    echo "deploy: upd-config --check reports problems (run: bash build/upd-config --check)" >&2; exit 1
  fi
  bash build/upd-config --undescribed --catalog >/dev/null 2>&1 || {
    echo "deploy: some catalog questions have no description (run: bash build/upd-config --undescribed --catalog)" >&2; exit 1
  }

  # upd-logs (python): syntax check without writing __pycache__
  [ -f src/upd-logs ] || { echo "deploy: src/upd-logs is missing" >&2; exit 1; }
  python3 -c 'import ast, sys; ast.parse(open(sys.argv[1], encoding="utf-8").read(), sys.argv[1])' src/upd-logs
  cp -f src/upd-logs build/upd-logs
  sync_warn_ignore build/upd-logs
  sed -i "s|@VERSION@|$VER|" build/upd-logs
  grep -qx "__version__ = \"$VER\"   # stamped by deploy.sh" build/upd-logs || { echo "deploy: version stamp missing in build/upd-logs" >&2; exit 1; }
  python3 -c 'import ast, sys; ast.parse(open(sys.argv[1], encoding="utf-8").read(), sys.argv[1])' build/upd-logs

  # upd-hm (optional): a vendored copy of the hm script; root runs THIS copy, never your ~/bin/hm
  if [ -f src/upd-hm ]; then
    bash -n src/upd-hm
    cp -f src/upd-hm build/upd-hm
    if p=$(command -v hm 2>/dev/null) && [ -f "$p" ] && ! cmp -s "$p" src/upd-hm; then
      echo "deploy: note: src/upd-hm differs from $p (copy it again if you changed hm)" >&2
    fi
  fi

  # tests (pure functions, no root): a broken regex or catalog must not reach /usr/local/bin
  if [ -f tests/run.sh ]; then
    if ! out=$(bash tests/run.sh 2>&1); then
      printf '%s\n' "$out" >&2
      echo "deploy: tests failed, nothing installed" >&2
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
  for f in upd upd-root upd-config upd-logs; do [ -f "build/$f" ] || ok=0; done
  if [ "$ok" = 1 ] && [ -f build/.ok ] && [ "$(sed -n 1p build/.ok)" = "$key" ]; then
    echo "build/ is current ($(sed -n 2p build/.ok)): checks and tests skipped"
  else
    do_build
  fi
}

do_lint() {
  local rc=0 f
  command -v shellcheck >/dev/null 2>&1 || { echo "deploy: shellcheck is not installed" >&2; return 1; }
  ensure_built
  # line numbers are those of the assembled file
  for f in build/upd build/upd-root build/upd-config; do
    shellcheck -s bash -f gcc "$f" >&2 || rc=1
  done
  if [ "$rc" = 0 ]; then echo "shellcheck: clean"; else echo "deploy: shellcheck reports problems" >&2; fi
  return "$rc"
}

do_install() {
  local VER
  ensure_built
  VER=$(sed -n 2p build/.ok)

  # atomic install: stage every file next to its target (same filesystem), then rename them all in ONE sudo call.
  # (install(1) alone unlinks the target first: a starting upd-run.service could meet a missing file.)
  STAGED=()
  unstage() { local p; for p in ${STAGED[@]+"${STAGED[@]}"}; do sudo rm -f -- "${p%%:*}"; done; }
  trap unstage EXIT
  stage_file() { # src dst
    local t="${2%/*}/.${2##*/}.new"
    STAGED+=("$t:$2")
    sudo install -m 755 -o root -g root "$1" "$t"
  }
  sudo install -d -m 755 -o root -g root /usr/local/lib/upd
  [ -f build/upd-hm ] && stage_file build/upd-hm /usr/local/lib/upd/upd-hm
  stage_file build/upd-root   /usr/local/lib/upd/upd-root
  stage_file build/upd-config /usr/local/bin/upd-config
  stage_file build/upd        /usr/local/bin/upd
  stage_file build/upd-logs   /usr/local/bin/upd-logs
  # The previous versions are kept as *.prev only while the install runs: if a rename fails half-way, the files
  # that were already replaced are put back from them, so a failed deploy never leaves a mix of old and new files.
  # When every file is in place the *.prev files are deleted.
  INSTALL_SH='
for p; do
  t=${p#*:}
  if [ -e "$t" ]; then cp -p -- "$t" "$t.prev" || exit 1; else rm -f -- "$t.prev"; fi
done
moved=()
for p; do
  if ! mv -f -- "${p%%:*}" "${p#*:}"; then
    echo "deploy: could not install ${p#*:}: putting the previous versions back" >&2
    for t in "${moved[@]}"; do
      if [ -e "$t.prev" ]; then mv -f -- "$t.prev" "$t"; else rm -f -- "$t"; fi
    done
    exit 1
  fi
  moved+=("${p#*:}")
done
for p; do rm -f -- "${p#*:}.prev"; done'
  sudo bash -c "$INSTALL_SH" _ "${STAGED[@]}"
  STAGED=()
  echo "installed: /usr/local/bin/upd  /usr/local/bin/upd-config  /usr/local/bin/upd-logs  /usr/local/lib/upd/upd-root"
  [ -f build/upd-hm ] || sudo rm -f -- /usr/local/lib/upd/upd-hm   # no src/upd-hm any more: no stale root-run copy
  echo "version:   $VER"
  local started=0
  if [ "$UNITS" = 1 ]; then started=1; upd --install; fi   # --install already restarts the agent
  # the agent is a long-running process: restart it so it runs the new code (not in the middle of a run)
  if [ "$started" = 0 ] && systemctl is-active --quiet upd-agent.service 2>/dev/null; then
    if systemctl is-active --quiet upd-run.service 2>/dev/null; then
      echo "deploy: an update run is in progress - restart later: sudo systemctl restart upd-agent.service"
    else
      sudo systemctl restart upd-agent.service && echo "restarted: upd-agent.service"
    fi
  fi
}

case "${1:-all}" in
  build|--build-only) do_build ;;
  lint)               do_lint ;;
  install)            do_install ;;
  all)                do_install ;;
  --units)            UNITS=1; do_install ;;
  *) echo "usage: deploy.sh [build|lint|install|--units|--uninstall]" >&2; exit 1 ;;
esac
exit 0
