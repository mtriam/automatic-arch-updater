#!/usr/bin/env bash
# Run as root in a disposable Arch container, from a checkout of this project.
# Bootstrapping dependencies: pacman -Syu --noconfirm --needed base-devel git sudo
set -euo pipefail
export LC_ALL=C
test_user=aau-package-test
if [ "${1:-}" != --disposable ] || [ "$(id -u)" != 0 ] ||
   [ -d /run/systemd/system ] || [ -e /etc/aau ] ||
   [ -e /usr/local/bin/systemctl ] || pacman -Q aau >/dev/null 2>&1; then
  echo "Use --disposable as root in a clean Arch container without a running systemd." >&2
  exit 1
fi

cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
git -c safe.directory="$PWD" ls-files -z --cached --others --exclude-standard |
  tar --null --no-recursion --ignore-failed-read -cf "$work/source.tar" -T -
mkdir "$work/checkout"
tar -xf "$work/source.tar" -C "$work/checkout"
useradd --create-home "$test_user"
chown -R "$test_user:$test_user" "$work"
install -d /etc/sudoers.d /usr/local/bin
printf '%s ALL=(root) NOPASSWD: ALL\nDefaults:%s secure_path="/usr/local/bin:/usr/bin"\n' "$test_user" "$test_user" \
  > /etc/sudoers.d/aau-package-test
chmod 440 /etc/sudoers.d/aau-package-test
srcinfo=$(cd "$work/checkout/packaging" && runuser -u "$test_user" -- makepkg --printsrcinfo)
mapfile -t dependencies < <(awk '$1 == "depends" { print $3 }' <<<"$srcinfo" | sort -u)
[ "${#dependencies[@]}" -gt 0 ]
pacman -S --noconfirm --needed -- "${dependencies[@]}"

# Generate the real unit files in the container, with service starts simulated.
cat > /usr/local/bin/systemctl <<'STUB'
#!/usr/bin/bash
case "$*" in
  daemon-reload|'enable aau-agent.service'|'restart aau-agent.service') exit 0 ;;
  'is-active --quiet aau-agent.service'|'is-active --quiet aau-run.service') exit 3 ;;
  *) printf 'Unexpected systemctl invocation: %s\n' "$*" >&2; exit 1 ;;
esac
STUB
chmod 755 /usr/local/bin/systemctl
runuser -u "$test_user" -- bash -ec '
  cd "$1"
  git init -q
  git add --all
  bash ./install.sh --units
' _ "$work/checkout"

pacman -Qk aau
version=$(pacman -Q aau | cut -d ' ' -f2)
declare -a programs=(/usr/bin/aau /usr/lib/aau/aau-root /usr/bin/aau-config
                    /usr/bin/aau-logs /usr/bin/aau-tray /usr/bin/aau-terminal)
if [ -f src/aau-hm ]; then programs+=(/usr/lib/aau/aau-hm); fi
for program in "${programs[@]}"; do
  [ -x "$program" ]
  [ "$(pacman -Qqo -- "$program")" = aau ]
done
# a module that the programs import, not a program: installed without the execute bit
[ -f /usr/lib/aau/aau_warnings.py ]
[ "$(pacman -Qqo -- /usr/lib/aau/aau_warnings.py)" = aau ]
diff -u <(printf '%s\n' "$version") <(/usr/bin/aau --version)

for artifact in /etc/xdg/autostart/aau-tray.desktop /usr/share/applications/aau-logs.desktop \
                /usr/share/icons/hicolor/scalable/apps/aau-tray-paused.svg /usr/share/licenses/aau/LICENSE; do
  [ -f "$artifact" ]
  [ "$(pacman -Qqo -- "$artifact")" = aau ]
done
# the archlinux container image does not extract translations (NoExtract): look for them in the package's file list
files=$(pacman -Qlq aau)
for artifact in /usr/share/locale/pl/LC_MESSAGES/aau.mo /usr/share/locale/pl/LC_MESSAGES/aau-notify.mo; do
  grep -Fxq -- "$artifact" <<<"$files"
done
grep -Fx 'ExecStart=/usr/lib/aau/aau-root --auto --once' /etc/systemd/system/aau-run.service
grep -Eq '^ExecStart=/usr/bin/aau --agent --every [^ ]+$' /etc/systemd/system/aau-agent.service
/usr/bin/systemd-analyze verify /etc/systemd/system/aau-run.service /etc/systemd/system/aau-agent.service
printf '%s\n' "Arch package smoke test passed ($version)"
