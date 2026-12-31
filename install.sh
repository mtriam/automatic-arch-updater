#!/usr/bin/env bash
# install.sh - build the aau package from the CURRENT working tree (uncommitted changes included) and install
# it with pacman. This is the only way aau is installed: the programs live in /usr and belong to pacman.
# By default no tests and no ShellCheck run here (./build.sh does that); the syntax checks and guards of
# build.sh always run.
#   ./install.sh              build without tests + pacman -U
#   ./install.sh --test       build with tests and ShellCheck (skipped if this tree already passed) + pacman -U
#   ./install.sh --units      as ./install.sh, then "aau --install" (reloads the systemd units and the polkit rule)
#   ./install.sh --uninstall  pacman -R aau: stops and removes the service and the programs;
#                             the config (/etc/aau) and the state (/var/lib/aau, your logs) stay
set -euo pipefail
cd "$(dirname "$0")"
[ "$(id -u)" != 0 ] || { echo "install.sh: run it as a normal user (makepkg refuses root)" >&2; exit 1; }

usage() { echo "usage: install.sh [--test] [--units] | --uninstall" >&2; exit 1; }

UNITS=0
MODE=quick
if [ "${1:-}" = --uninstall ]; then
  [ "$#" = 1 ] || usage
  pacman -Qq aau >/dev/null 2>&1 || { echo "install.sh: aau is not installed" >&2; exit 1; }
  sudo pacman -R aau
  echo "your own logs stay in ~/.local/state/aau"
  exit 0
fi
for arg in "$@"; do
  case "$arg" in
    --test)  MODE='test' ;;
    --units) UNITS=1 ;;
    *)       usage ;;
  esac
done

# Leftovers of the old install into /usr/local (the former deploy.sh): /usr/local/bin comes first in PATH, so they
# would shadow the package, and an unowned /etc/xdg/autostart/aau-tray.desktop would clash with the package file.
# Only programs, launchers and icons are listed: the config, the state and the aau-build user are never touched.
legacy_list() {
  local n f
  local -a c=()
  for n in aau aau-config aau-logs aau-tray aau-terminal; do c+=("/usr/local/bin/$n" "/usr/local/bin/$n.prev"); done
  for n in aau aau-config aau-logs aau-update aau-tray-config aau-tray-logs aau-tray-notifications; do
    c+=("/usr/local/share/applications/$n.desktop")
  done
  for n in aau-config aau-logs aau-tray-enabled aau-tray-disabled aau-tray-running aau-tray-attention aau-tray-failed aau-tray-unknown; do
    c+=("/usr/local/share/icons/hicolor/scalable/apps/$n.svg")
  done
  c+=(/usr/local/lib/aau /usr/local/share/aau)
  for f in "${c[@]}"; do
    # a hidden launcher written by aau-config itself (desk.* = no) is not a leftover of the old install
    if grep -qsx -- 'X-AAU-Override=true' "$f" 2>/dev/null; then continue; fi
    if [ -e "$f" ] || [ -L "$f" ]; then echo "$f"; fi
  done
  f=/etc/xdg/autostart/aau-tray.desktop
  if [ -e "$f" ] && ! pacman -Qqo -- "$f" >/dev/null 2>&1; then echo "$f"; fi
  return 0
}

REMOVE_LEGACY=0
mapfile -t LEGACY < <(legacy_list)
if [ "${#LEGACY[@]}" -gt 0 ]; then
  echo "Found files of the old /usr/local install (outside pacman):"
  printf '  %s\n' "${LEGACY[@]}"
  echo "They would shadow the package in PATH and clash with its autostart file."
  read -r -p "Remove them after the package is built, and install the package instead? [y/N] " a || a=""
  case "$a" in [yY]*) ;; *) echo "install.sh: nothing done" >&2; exit 1 ;; esac
  REMOVE_LEGACY=1
  UNITS=1   # the systemd units still point to /usr/local: they must be rewritten
fi

getv() { sed -n "s/^$1=//p" packaging/PKGBUILD | head -n 1 | tr -d "'\""; }
pkgname=$(getv pkgname); pkgver=$(getv pkgver); pkgrel=$(getv pkgrel)
stamp=$(date +%Y%m%d%H%M%S)

# build directory outside the repository: git describe in build.sh does not find a foreign repo, nothing is littered
work=$(mktemp -d "${TMPDIR:-/tmp}/aau-local.XXXXXX")
trap 'rm -rf "$work"' EXIT

# tarball of the working tree: tracked + new unignored files (deleted but still tracked ones are left out, else tar
# warns about each of them)
{
  git ls-files -z --cached --others --exclude-standard | while IFS= read -r -d '' f; do
    if [ -e "$f" ] || [ -L "$f" ]; then printf '%s\0' "$f"; fi
  done
  # Include build outputs and their success marker; build.sh verifies the marker against source content.
  if [ -d build ]; then find build -type f -print0; fi
} | tar --null --no-recursion --ignore-failed-read \
        --transform "s|^|automatic-arch-updater-$pkgver/|" -czf "$work/$pkgname-$pkgver.tar.gz" -T -

# local pkgrel with a timestamp: every build is newer than the previous one, so pacman upgrades,
# and "aau --version" shows which build this is
cp packaging/PKGBUILD packaging/aau.install "$work/"
sed -i "s|^pkgrel=.*|pkgrel=$pkgrel.$stamp|" "$work/PKGBUILD"

( cd "$work" && AAU_INSTALL_MODE=$MODE makepkg -sf --skipchecksums --noprogressbar )

pkgfile=$(find "$work" -maxdepth 1 -name '*.pkg.tar.*' ! -name '*.sig' | head -n 1)
[ -n "$pkgfile" ] || { echo "install.sh: makepkg left no package" >&2; exit 1; }

# the old files must be out of the way for pacman -U, but they are deleted only once the package is installed
backup=""
legacy_restore() {
  local f
  [ -n "$backup" ] || return 0
  for f in "${LEGACY[@]}"; do
    if sudo test -e "$backup$f" || sudo test -L "$backup$f"; then
      sudo mv -- "$backup$f" "$f" || { echo "install.sh: could not restore $f, the old files are in $backup" >&2; return 0; }
    fi
  done
  sudo rm -rf -- "$backup"; backup=""
  echo "install.sh: the old /usr/local install was put back" >&2
}
if [ "$REMOVE_LEGACY" = 1 ]; then
  backup=$(sudo mktemp -d /var/tmp/aau-legacy.XXXXXX)
  trap 'legacy_restore; rm -rf "$work"' EXIT
  for f in "${LEGACY[@]}"; do
    sudo mkdir -p -- "$backup${f%/*}"
    sudo mv -- "$f" "$backup$f"
  done
fi
sudo pacman -U --noconfirm "$pkgfile"
if [ -n "$backup" ]; then sudo rm -rf -- "$backup"; backup=""; fi

hash -r
if [ "$(command -v aau)" != /usr/bin/aau ]; then
  echo "warning: $(command -v aau) shadows /usr/bin/aau (a leftover install outside pacman?)" >&2
fi
if [ "$UNITS" = 1 ]; then /usr/bin/aau --install; fi
/usr/bin/aau --version
