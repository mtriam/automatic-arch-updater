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
  vercmp() { if [ "$1" = "$2" ]; then echo 0; else echo 1; fi; }
  s() { lp_state mine "${1:-}" | cut -f2; }
  echo "first $(s)"
  echo "rebuild $(s mine)"
  ver=2; echo "newer $(s)"; ver=1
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
eq "local packages: states, consent before pull, build" 'first ok
rebuild rebuild
newer newer
built build -siCf ok
after a commit commits
repository remote
refused 1 untouched 0
pulled 0 moved ok
removed []' "$(cat "$TMPD/localpkg-result")"
