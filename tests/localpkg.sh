# tests/localpkg.sh - sourced by tests/run.sh: aau --local-*, on real git repositories
eval "$(sed -n '/^# =* local packages/,/^# =* aau --plan/p' src/client.sh)"
(
  d=$TMPD/lp; mkdir -p "$d"; export AAU_STATE_DIR=$d/state
  LP_CONF=$d/list
  g() { git -c user.name=t -c user.email=t@t "$@" >/dev/null 2>&1; }
  g init "$d/src"; g -C "$d/src" commit --allow-empty -m one
  g init "$d/up"; echo 'pkgname=mine' > "$d/up/PKGBUILD"; g -C "$d/up" add PKGBUILD; g -C "$d/up" commit -m one
  g clone "$d/up" "$d/pkg"
  printf 'mine %s\n' "$d/pkg" > "$LP_CONF"
  ver=1
  makepkg() {
    case "$1" in
      --printsrcinfo) printf 'pkgbase = mine\n\tpkgver = %s\n\tpkgrel = 1\n\tsource = x::git+file://%s\n\npkgname = mine\n' "$ver" "$d/src" ;;
      *) echo "build $1" >> "$d/built" ;;
    esac
  }
  pacman() { echo "mine 1-1"; }
  vercmp() {
    if [ "$1" = "$2" ]; then echo 0
    elif [ "$(printf '%s\n' "$1" "$2" | sort -V | head -n 1)" = "$1" ]; then echo -1
    else echo 1; fi
  }
  s() { lp_state mine "${1:-}" | cut -f2; }
  echo "first $(s)"
  echo "rebuild $(s mine)"
  pacman() { echo "mine 1-1.20261227172040"; }; echo "stamped $(s) / $(s mine)"; pacman() { echo "mine 1-1"; }
  echo 'pkgver() { :; }' >> "$d/pkg/PKGBUILD"
  sha=$(git -C "$d/src" rev-parse HEAD)
  pacman() { echo "mine r1.g${sha:0:7}-1"; }; echo "hash of the head $(s)"
  pacman() { echo "mine r1.${sha:0:7}-1"; }; echo "hash without g $(s)"
  pacman() { echo "mine r1.g0000000-1"; }; echo "another hash $(s)"
  pacman() { echo "mine 1-1"; }; g -C "$d/pkg" checkout PKGBUILD
  ver=2; echo "newer $(s)"; ver=1
  ver=0; echo "older $(s) / $(s mine)"
  printf 'n\n' | lp_update mine >/dev/null 2>&1; echo "declined $? $([ -f "$d/built" ] || echo nothing built)"
  printf 'y\n' | lp_update mine >/dev/null 2>&1; echo "confirmed $? $(cat "$d/built")"
  echo 'pkgver() { :; }' >> "$d/pkg/PKGBUILD"; echo "with pkgver() $(s)"
  g -C "$d/pkg" checkout PKGBUILD; rm "$d/built"; ver=1
  lp_update mine >/dev/null 2>&1; echo "built $(cat "$d/built") $(s)"
  g -C "$d/src" commit --allow-empty -m two; echo "after a commit $(s)"
  g -C "$d/up" commit --allow-empty -m two; echo "repository $(s)"
  before=$(git -C "$d/pkg" rev-parse HEAD); : > "$d/built"
  printf 'n\nn\n' | lp_update mine >/dev/null 2>&1
  echo "refused $? $([ "$(git -C "$d/pkg" rev-parse HEAD)" = "$before" ] && echo untouched) $(wc -l < "$d/built")"
  printf 'y\n' | lp_update mine >/dev/null 2>&1
  echo "pulled $? $([ "$(git -C "$d/pkg" rev-parse HEAD)" = "$before" ] || echo moved) $(s)"
  lp_write mine; echo "removed [$(lp_names)]"
) > "$TMPD/localpkg-result" 2>&1
eq "local packages: states, consent before pull, build" 'first unknown
rebuild rebuild
stamped unknown / rebuild
hash of the head ok
hash without g ok
another hash commits
newer newer
older older / older
declined 1 nothing built
confirmed 0 build -siCf
with pkgver() ok
built build -siCf ok
after a commit commits
repository remote
refused 1 untouched 0
pulled 0 moved ok
removed []' "$(cat "$TMPD/localpkg-result")"

(
  d=$TMPD/vc; mkdir -p "$d"; export AAU_STATE_DIR=$d/state LP_CONF=$d/list
  export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0="url.file://$d/.insteadOf" GIT_CONFIG_VALUE_0=https://t/
  g() { git -c user.name=t -c user.email=t@t "$@" >/dev/null 2>&1; }
  g init "$d/src"; g -C "$d/src" commit --allow-empty -m one
  g init "$d/x-git.git"; printf 'pkgbase = x-git\n\tsource = git+https://t/src\n' > "$d/x-git.git/.SRCINFO"
  g -C "$d/x-git.git" add .SRCINFO; g -C "$d/x-git.git" commit -m one
  sha=$(git -C "$d/src" rev-parse HEAD)
  ab_url() { echo https://t; }; ab_src() { echo AUR; }; ab_vaur() { true; }
  git() { case " $* " in *" fetch "*--depth*) return 128 ;; esac; command git "$@"; }   # as dumb HTTP does
  timeout() { shift; "$@"; }   # so that lp_git reaches the stub above
  s() { vc_state x-git x-git "$1" | cut -f2; }
  echo "head $(s "r1.g${sha:0:9}-1")"
  echo "old $(s r1.g0000000-1)"
  echo "plain $(s 1.0-1)"
  echo "unlisted $(vc_state x-git - 1-1 | cut -f2)"
) > "$TMPD/vc-result" 2>&1
eq "AUR -git packages: new commits" 'head ok
old commits
plain unknown
unlisted unknown' "$(cat "$TMPD/vc-result")"
