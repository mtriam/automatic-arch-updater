#!/usr/bin/env bash
# deploy.sh              build (if needed) + install, as before
# deploy.sh build        assemble, check and run the tests into build/ (no shellcheck); nothing is installed
# deploy.sh lint         shellcheck of the assembled files (builds first if needed); exit 1 on findings
# deploy.sh install      install build/ (verifies only when the sources changed since the last build)
# deploy.sh --units      like the default, then "aau --install" (units, polkit rule)
# deploy.sh --uninstall  remove the service and the programs (asks before it removes config, state and the build user)
# (--build-only = build)
set -euo pipefail
cd "$(dirname "$0")"
UNITS=0

if [ "${1:-}" = "--uninstall" ]; then
  confirm() { local a; read -r -p "$1 [y/N] " a || return 1; case "$a" in [yY]*) return 0 ;; *) return 1 ;; esac; }
  confirm "Remove aau (programs, service, polkit rule)?" || { echo "nothing removed"; exit 0; }
  if [ -x /usr/local/bin/aau ]; then
    /usr/local/bin/aau --remove || true
  else
    echo "deploy: /usr/local/bin/aau is missing: removing the units by hand"
    sudo systemctl disable --now aau-agent.service 2>/dev/null || true
    sudo rm -f -- /etc/systemd/system/aau-agent.service /etc/systemd/system/aau-run.service \
      /etc/polkit-1/rules.d/50-aau.rules /etc/tmpfiles.d/aau.conf
    sudo systemctl daemon-reload
  fi
  sudo rm -f -- /usr/local/bin/aau /usr/local/bin/aau-config /usr/local/bin/aau-logs /usr/local/bin/aau-tray /usr/local/bin/aau-terminal \
    /usr/local/bin/aau.prev /usr/local/bin/aau-config.prev /usr/local/bin/aau-logs.prev /usr/local/bin/aau-tray.prev /usr/local/bin/aau-terminal.prev \
    /etc/xdg/autostart/aau-tray.desktop /usr/local/share/applications/aau.desktop \
    /usr/local/share/applications/aau-config.desktop \
    /usr/local/share/applications/aau-logs.desktop /usr/local/share/applications/aau-update.desktop \
    /usr/local/share/applications/aau-tray-config.desktop /usr/local/share/applications/aau-tray-logs.desktop \
    /usr/local/share/applications/aau-tray-notifications.desktop \
    /usr/local/share/icons/hicolor/scalable/apps/aau-config.svg \
    /usr/local/share/icons/hicolor/scalable/apps/aau-logs.svg \
    /usr/local/share/icons/hicolor/scalable/apps/aau-tray-enabled.svg \
    /usr/local/share/icons/hicolor/scalable/apps/aau-tray-disabled.svg \
    /usr/local/share/icons/hicolor/scalable/apps/aau-tray-running.svg \
    /usr/local/share/icons/hicolor/scalable/apps/aau-tray-attention.svg \
    /usr/local/share/icons/hicolor/scalable/apps/aau-tray-failed.svg \
    /usr/local/share/icons/hicolor/scalable/apps/aau-tray-unknown.svg \
    /run/aau.lock
  sudo rm -rf -- /usr/local/lib/aau /usr/local/share/aau/desktop
  echo "removed: the programs and the service"
  if confirm "Also remove the config (/etc/aau)?"; then sudo rm -rf -- /etc/aau; echo "removed: /etc/aau"; fi
  if confirm "Also remove the service state and logs (/var/lib/aau, /var/lib/aau-news-last)?"; then
    sudo rm -rf -- /var/lib/aau /var/lib/aau-news-last; echo "removed: /var/lib/aau"
  fi
  if confirm "Also remove the AUR auto-build user and cache (aau-build)?"; then
    sudo userdel aau-build 2>/dev/null || true
    sudo rm -rf -- /var/cache/aau-build /etc/sysusers.d/aau-build.conf
    echo "removed: user aau-build and /var/cache/aau-build"
  fi
  echo "your own logs stay in ~/.local/state/aau"
  exit 0
fi

# WARN_IGNORE: one list (src/warn-ignore.txt) for the bash engine and for aau-logs; rewrites the marked line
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
    if path.endswith("aau-logs"):
        return ind + "WARN_IGNORE = (" + ", ".join('"%s"' % p for p in pats) + ",)  " + tail
    return ind + "WARN_IGNORE=(" + " ".join('"%s"' % p for p in pats) + ")   " + tail
t, n = re.subn(r"^.*# @WARN_IGNORE@.*$", repl, t, flags=re.M)
if n != 1:
    sys.exit("deploy: expected exactly one @WARN_IGNORE@ line in %s, found %d" % (path, n))
open(path, "w", encoding="utf-8").write(t)
PY
}

# what build/ was made from: git state + hash of every source, test, data file (tests read data/) and this script
source_key() {
  local g h
  g=$(git describe --tags --always --dirty 2>/dev/null || echo nogit)
  h=$(find src tests data deploy.sh -type f -not -path '*/__pycache__/*' -print0 | LC_ALL=C sort -z | xargs -0 sha256sum | sha256sum | cut -c1-16)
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
      echo "deploy: common.sh calls the client-only function: $f" >&2; bad=1
    fi
  done
  [ "$bad" = 0 ] || { echo "deploy: move that function to common.sh (or stop calling it there)" >&2; exit 1; }

  # guard: aau-config has no engine.sh, so what it is built from must not call a function that lives only there
  bad=0
  for f in $(grep -ohE '^[A-Za-z_][A-Za-z0-9_]*\(\)' src/engine.sh | tr -d '()'); do
    if cat src/common.sh src/conflib.sh src/config.sh src/config-main.sh | grep -vE '^[[:space:]]*#' |
       grep -qE "(^|[;&|({!]|\\\$\\(|\\b(then|do|else|if|elif|while|until))[[:space:]]*$f([[:space:]]|;|\\)|\$)"; then
      echo "deploy: aau-config (common/conflib/config) calls the engine-only function: $f" >&2; bad=1
    fi
  done
  [ "$bad" = 0 ] || { echo "deploy: move that function to common.sh (or stop calling it there)" >&2; exit 1; }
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
    grep -qx "AAU_VERSION=\"$VER\"   # stamped by deploy.sh" "$f" || { echo "deploy: version stamp missing in $f" >&2; exit 1; }
  done
  bash -n build/aau
  bash -n build/aau-root
  bash -n build/aau-config

  rc=0; bash build/aau-config --check >/dev/null 2>&1 || rc=$?
  # 2 = no grep -P on this machine: the self-test cannot run, which is not a problem of the catalog
  if [ "$rc" != 0 ] && [ "$rc" != 2 ]; then
    echo "deploy: aau-config --check reports problems (run: bash build/aau-config --check)" >&2; exit 1
  fi
  bash build/aau-config --undescribed --catalog >/dev/null 2>&1 || {
    echo "deploy: some catalog questions have no description (run: bash build/aau-config --undescribed --catalog)" >&2; exit 1
  }

  # aau-logs (python): syntax check without writing __pycache__
  [ -f src/aau-logs ] || { echo "deploy: src/aau-logs is missing" >&2; exit 1; }
  python3 -c 'import ast, sys; ast.parse(open(sys.argv[1], encoding="utf-8").read(), sys.argv[1])' src/aau-logs
  cp -f src/aau-logs build/aau-logs
  sync_warn_ignore build/aau-logs
  sed -i "s|@VERSION@|$VER|" build/aau-logs
  grep -qx "__version__ = \"$VER\"   # stamped by deploy.sh" build/aau-logs || { echo "deploy: version stamp missing in build/aau-logs" >&2; exit 1; }
  python3 -c 'import ast, sys; ast.parse(open(sys.argv[1], encoding="utf-8").read(), sys.argv[1])' build/aau-logs

  # aau-tray (Python/GTK): keep state parsing testable without importing GUI bindings
  [ -f src/aau-tray ] || { echo "deploy: src/aau-tray is missing" >&2; exit 1; }
  python3 -c 'import ast, sys; ast.parse(open(sys.argv[1], encoding="utf-8").read(), sys.argv[1])' src/aau-tray
  cp -f src/aau-tray build/aau-tray
  chmod 755 build/aau-tray
  sed -i "s|@VERSION@|$VER|" build/aau-tray
  grep -qx "__version__ = \"$VER\"   # stamped by deploy.sh" build/aau-tray || { echo "deploy: version stamp missing in build/aau-tray" >&2; exit 1; }
  python3 -c 'import ast, sys; ast.parse(open(sys.argv[1], encoding="utf-8").read(), sys.argv[1])' build/aau-tray

  # aau-terminal (Python): select a terminal without relying on desktop-environment defaults
  [ -f src/aau-terminal ] || { echo "deploy: src/aau-terminal is missing" >&2; exit 1; }
  python3 -c 'import ast, sys; ast.parse(open(sys.argv[1], encoding="utf-8").read(), sys.argv[1])' src/aau-terminal
  cp -f src/aau-terminal build/aau-terminal
  chmod 755 build/aau-terminal
  python3 -c 'import ast, sys; ast.parse(open(sys.argv[1], encoding="utf-8").read(), sys.argv[1])' build/aau-terminal

  # aau-hm (optional): a vendored copy of the hm script; root runs THIS copy, never your ~/bin/hm
  if [ -f src/aau-hm ]; then
    bash -n src/aau-hm
    cp -f src/aau-hm build/aau-hm
    if p=$(command -v hm 2>/dev/null) && [ -f "$p" ] && ! cmp -s "$p" src/aau-hm; then
      echo "deploy: note: src/aau-hm differs from $p (copy it again if you changed hm)" >&2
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
  for f in aau aau-root aau-config aau-logs aau-tray aau-terminal; do [ -f "build/$f" ] || ok=0; done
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
  for f in build/aau build/aau-root build/aau-config; do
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
  # (install(1) alone unlinks the target first: a starting aau-run.service could meet a missing file.)
  STAGED=()
  unstage() { local p; for p in ${STAGED[@]+"${STAGED[@]}"}; do sudo rm -f -- "${p%%:*}"; done; }
  trap unstage EXIT
  stage_file() { # src dst
    local t="${2%/*}/.${2##*/}.new"
    STAGED+=("$t:$2")
    sudo install -m 755 -o root -g root "$1" "$t"
  }
  sudo install -d -m 755 -o root -g root /usr/local/lib/aau
  [ -f build/aau-hm ] && stage_file build/aau-hm /usr/local/lib/aau/aau-hm
  stage_file build/aau-root   /usr/local/lib/aau/aau-root
  stage_file build/aau-config /usr/local/bin/aau-config
  stage_file build/aau        /usr/local/bin/aau
  stage_file build/aau-logs   /usr/local/bin/aau-logs
  stage_file build/aau-tray   /usr/local/bin/aau-tray
  stage_file build/aau-terminal /usr/local/bin/aau-terminal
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
  echo "installed: aau, aau-config, aau-logs, aau-tray, aau-terminal  /usr/local/lib/aau/aau-root"
  echo "restart aau-tray (or sign out and back in) to load tray menu changes"
  [ -f build/aau-hm ] || sudo rm -f -- /usr/local/lib/aau/aau-hm   # no src/aau-hm any more: no stale root-run copy
  sudo install -d -m755 /usr/local/share/aau/desktop
  sudo install -m644 data/aau.desktop data/aau-config.desktop data/aau-logs.desktop \
    data/aau-update.desktop data/aau-tray.desktop data/aau-tray-config.desktop \
    data/aau-tray-logs.desktop data/aau-tray-notifications.desktop -t /usr/local/share/aau/desktop
  /usr/local/bin/aau-config --apply-desktop
  sudo install -Dm644 data/icons/aau-config.svg data/icons/aau-logs.svg data/icons/aau-tray-*.svg \
    -t /usr/local/share/icons/hicolor/scalable/apps
  echo "version:   $VER"
  local started=0
  if [ "$UNITS" = 1 ]; then started=1; /usr/local/bin/aau --install; fi   # --install already restarts the agent
  # the agent is a long-running process: restart it so it runs the new code (not in the middle of a run)
  if [ "$started" = 0 ] && systemctl is-active --quiet aau-agent.service 2>/dev/null; then
    if systemctl is-active --quiet aau-run.service 2>/dev/null; then
      echo "deploy: an update run is in progress - restart later: sudo systemctl restart aau-agent.service"
    else
      sudo systemctl restart aau-agent.service && echo "restarted: aau-agent.service"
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
