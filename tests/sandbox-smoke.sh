#!/usr/bin/env bash
# tests/sandbox-smoke.sh - as root, on a system with systemd and the user aau-build: the real ab_run and a real makepkg
cd "$(dirname "$0")/.." || exit 1
export HOME=/root   # as in root-main.sh
source src/common.sh; source src/engine.sh
AB_USER=aau-build; AAU_AB_NET=0; AB_LOW=0; AAU_AUTO=0
AB_DIR=$(mktemp -d /var/cache/aau-smoke.XXXXXX) || exit 1
srv=""; trap 'kill $srv 2>/dev/null; rm -rf -- "$AB_DIR"' EXIT
chmod 700 "$AB_DIR"; chown "$AB_USER:" "$AB_DIR"
bad=0
check() { if [ "$2" = "$3" ]; then echo "ok    $1"; else echo "FAIL  $1: expected [$2] got [$3]"; bad=1; fi; }
sb() { ab_run -n bash -c "$1" </dev/null 2>&1; }

check "runs as aau-build" aau-build "$(sb 'id -un')"
check "arguments arrive unchanged" 'a b $HOME %h' "$(ab_run -n printf '%s %s %s %s' a b '$HOME' '%h' </dev/null)"
ab_run -n timeout 1 sleep 5 </dev/null; check "exit code of timeout" 124 "$?"
check "/home is hidden" "" "$(sb 'ls -A /home 2>/dev/null')"
check "/var/lib/aau is hidden" hidden "$(sb 'ls /var/lib/aau >/dev/null 2>&1 || echo hidden')"
check "no D-Bus socket" none "$(sb '[ -e /run/dbus/system_bus_socket ] || echo none')"
check "/etc is read-only" ro "$(sb 'touch /etc/aau-smoke 2>/dev/null || echo ro')"
check "no capabilities, no new privileges" "0000000000000000 1" \
  "$(sb 'echo $(awk "/^CapBnd|^NoNewPrivs/{print \$2}" /proc/self/status)')"
check "root processes are invisible" no "$(sb '[ -r /proc/1/status ] && echo yes || echo no')"
check "no network with -n (only lo)" lo "$(sb 'awk -F: "NR>2{gsub(/ /,\"\");print \$1}" /proc/net/dev')"
check "loopback works with -n" ok "$(sb 'python3 -c "import socket;s=socket.socket();s.bind((\"127.0.0.1\",0));s.listen();socket.create_connection(s.getsockname(),2);print(\"ok\")"')"

python3 -u -m http.server 0 --bind 127.0.0.1 -d "$AB_DIR" > "$AB_DIR/.port" 2>&1 & srv=$!
sleep 1; port=$(grep -oE 'port [0-9]+' "$AB_DIR/.port" | cut -d' ' -f2)
check "host service answers" 200 "$(curl -s -o /dev/null -w '%{http_code}' -m 3 "http://127.0.0.1:$port/")"
check "localhost blocked in the download phase" 000 "$(ab_run curl -s -o /dev/null -w '%{http_code}' -m 3 "http://127.0.0.1:$port/" </dev/null)"
url=${SMOKE_URL:-https://aur.archlinux.org/}
ab_run curl -sS -o /dev/null -m 20 "$url" </dev/null; check "internet and DNS work ($url)" 0 "$?"

p="$AB_DIR/src"; o="$AB_DIR/out"
install -d -o "$AB_USER" -g "$AB_USER" "$p" "$o"
echo hello > "$p/hello.txt"
cat > "$p/PKGBUILD" <<'P'
pkgname=aausmoke
pkgver=1
pkgrel=1
arch=(any)
source=(hello.txt)
sha256sums=(SKIP)
prepare() { cp hello.txt prepared.txt; }
build() { tr a-z A-Z < prepared.txt > built.txt; }
package() { install -Dm644 "$srcdir/built.txt" "$pkgdir/etc/aausmoke.conf"; }
P
chown -R "$AB_USER:" "$p"
check "printsrcinfo" 1 "$(ab_run -n bash -c 'cd "$1" && makepkg --printsrcinfo' _ "$p" </dev/null 2>&1 | grep -c '^pkgname = aausmoke')"
AB_LOW=1
ab_run bash -c 'cd "$1" && export BUILDDIR="$1" SRCDEST="$1" PKGDEST="$1" && exec timeout 120 makepkg -d --nobuild -f --noconfirm' _ "$p" </dev/null >"$AB_DIR/.log" 2>&1
check "download and prepare()" 0 "$?"
ab_run -n bash -c 'cd "$1" && export BUILDDIR="$1" SRCDEST="$1" PKGDEST="$2" && exec timeout 120 makepkg -d --noprepare --noextract -f --noconfirm' _ "$p" "$o" </dev/null >>"$AB_DIR/.log" 2>&1
check "build and package (fakeroot)" 0 "$?"
AB_LOW=0
pkg=$(ls "$o"/aausmoke-*.pkg.tar.* 2>/dev/null | head -n 1)
check "config file read directly from package" ./etc/aausmoke.conf "$(
  ab_run -n bsdtar -cf - --format=pax "@$pkg" </dev/null |
    ab_run -n python3 -I -c "$AB_PACKAGE_PY" archive | cut -f2 | grep '^./etc/aausmoke.conf$'
)"
[ "$bad" = 0 ] || tail -n 20 "$AB_DIR/.log"
exit "$bad"
