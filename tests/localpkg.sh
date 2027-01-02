# tests/localpkg.sh - sourced by tests/run.sh: aau --local-*, on real git repositories
eval "$(sed -n '/^# =* local packages/,/^# =* aau --plan/p' src/client.sh)"
(
  d=$TMPD/lp; mkdir -p "$d"; export AAU_STATE_DIR=$d/state
  LP_CONF=$d/list
  AAU_AURCK=0   # never the aur-scan of this machine; the scan has its own test below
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
  lp_install() { :; }   # installing has its own test below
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
  echo '# two' >> "$d/up/PKGBUILD"; g -C "$d/up" commit -am two; echo "repository $(s)"
  before=$(git -C "$d/pkg" rev-parse HEAD); : > "$d/built"
  printf 'n\nn\n' | lp_update mine >/dev/null 2>&1
  echo "refused $? $([ "$(git -C "$d/pkg" rev-parse HEAD)" = "$before" ] && echo untouched) $(wc -l < "$d/built")"
  printf 'y\n' | lp_update mine >/dev/null 2>&1
  echo "pulled $? $([ "$(git -C "$d/pkg" rev-parse HEAD)" = "$before" ] || echo moved) $(s)"
  mkdir "$d/up/sub"; git -C "$d/up" mv PKGBUILD sub/PKGBUILD >/dev/null; g -C "$d/up" commit -m sub
  g clone "$d/up" "$d/mono"; printf 'mine %s\n' "$d/mono/sub" > "$LP_CONF"
  g -C "$d/up" commit --allow-empty -m empty; echo x > "$d/up/README"; g -C "$d/up" add README; g -C "$d/up" commit -m readme
  echo "elsewhere $(s)"
  echo '# new' >> "$d/up/sub/PKGBUILD"; g -C "$d/up" commit -am recipe; echo "in the directory $(s)"
  out=$(printf 'n\nn\n' | lp_update mine 2>&1)
  [[ $out == *"Also changed outside this directory"*README* ]] && echo "outside listed"
  pacman() { return 1; }; echo "uninstalled $(s)"
  pacman() { echo "mine-git 1-1"; }; echo "only provided $(s)"
  [ "$(lp_check mine "$d/mono/sub" 2>&1)" = "$d/mono/sub" ] && echo "check ok"
  lp_check mine "$d/nowhere" >/dev/null 2>&1; echo "check $? [$(lp_dir mine)]" | sed "s|$d|D|"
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
confirmed 0 build -sCf
with pkgver() ok
built build -sCf ok
after a commit commits
repository remote
refused 1 untouched 0
pulled 0 moved ok
elsewhere ok
in the directory remote
outside listed
uninstalled gone
only provided gone
check ok
check 1 [D/mono/sub]
removed []' "$(cat "$TMPD/localpkg-result")"

(
  eval "$(sed -n '/^# =* local packages/,/^# =* aau --plan/p' src/client.sh)"
  LP_CONF=$TMPD/lp-fresh/etc/local-packages
  # sudo of a fresh system: only "install -d" may create the directory
  sudo() { if [ "$1" = install ]; then mkdir -p -- "${!#}"; else "$@"; fi; }
  lp_write mine /some/dir >/dev/null 2>&1; echo "$? $(lp_dir mine)"
) > "$TMPD/localpkg-fresh" 2>&1
eq "local packages: directory saved before /etc/aau exists" '0 /some/dir' "$(cat "$TMPD/localpkg-fresh")"

(
  d=$TMPD/vc; mkdir -p "$d"; export AAU_STATE_DIR=$d/state LP_CONF=$d/list
  export GIT_CONFIG_COUNT=2 GIT_CONFIG_KEY_0="url.file://$d/.insteadOf" GIT_CONFIG_VALUE_0=https://t/
  # the cached recipe is a bare repository: it must work when git does not discover those
  export GIT_CONFIG_KEY_1=safe.bareRepository GIT_CONFIG_VALUE_1=explicit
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
  printf 'pkgbase = x-git\n\tsource = x::git+ssh://h/r::git+https://t/src\n' > "$d/x-git.git/.SRCINFO"
  g -C "$d/x-git.git" commit -am two
  lp_heads() { echo asked >> "$d/asked"; }
  echo "two names $(vc_state x-git x-git 1-1 | cut -f3)$([ ! -f "$d/asked" ] || echo ', asked')"
) > "$TMPD/vc-result" 2>&1
eq "AUR -git packages: new commits" 'head ok
old commits
plain unknown
unlisted unknown
two names a git source is not https: not asked' "$(cat "$TMPD/vc-result")"

(
  d=$TMPD/split; mkdir -p "$d"
  # mine-data is needed by mine, mine-docs is new and needed by nothing, mine-extra is installed already
  makepkg() { local p; for p in mine mine-data mine-docs mine-extra mine-debug; do echo "$d/$p"; done; }
  : > "$d/mine"; : > "$d/mine-data"; : > "$d/mine-docs"; : > "$d/mine-extra"   # no debug package was built
  bsdtar() { case "${2##*/}" in mine) echo 'depend = data-files>=1' ;; mine-data) echo 'provides = data-files=1' ;; esac; }
  declined=0
  pacman() {
    case "$1" in
      -Qp) echo "${3##*/} 1-1" ;;
      # mine-docs is not installed, but another package provides it
      -Q) case "$3" in mine | mine-extra) echo "$3 1-1" ;; mine-docs) echo "other 1-1" ;; *) return 1 ;; esac ;;
      -T) return 127 ;;
      -Qip) echo 'Build Date      : new' ;;
      -Qi) if [ "$declined" = 1 ]; then echo 'Build Date      : old'; else echo 'Build Date      : new'; fi ;;
    esac
  }
  sudo() { shift 3; printf '%s\n' "$@" | sed 's|.*/||' | sort | paste -sd ' ' > "$d/installed"; }
  lp_install "$d" mine | sort
  echo "rc ${PIPESTATUS[0]}: $(cat "$d/installed")"
  declined=1; lp_install "$d" mine >/dev/null 2>&1; echo "declined $?"
) > "$TMPD/split-result" 2>&1
eq "local split package: only what you have and what it needs" 'aau: adding mine-data: mine needs data-files>=1
aau: not installed, skipped: mine-docs
rc 0: mine mine-data mine-extra
declined 1' "$(cat "$TMPD/split-result")"

# the review of --local-update: .gitattributes of the repository cannot hide a change, terminal codes are removed
(
  d=$TMPD/hide; mkdir -p "$d"
  g() { git -c user.name=t -c user.email=t@t "$@"; }
  g init -q "$d/up"; echo 'pkgver=1' > "$d/up/PKGBUILD"; g -C "$d/up" add .; g -C "$d/up" commit -qm one
  g clone -q "$d/up" "$d/pkg" 2>/dev/null
  printf 'pkgver=2\n# hidden-line \033[8m\n' > "$d/up/PKGBUILD"; echo 'PKGBUILD -diff' > "$d/up/.gitattributes"
  g -C "$d/up" add .; g -C "$d/up" commit -qm two
  printf 'mine %s\n' "$d/pkg" > "$d/list"; LP_CONF=$d/list
  AAU_AURCK=0
  out=$(printf 'n\nn\n' | lp_update mine 2>/dev/null)
  grep -c '^+# hidden-line \[8m$' <<<"$out"
) > "$TMPD/hide-result" 2>&1
eq "local update: a change cannot be hidden from the review" 1 "$(cat "$TMPD/hide-result")"

# --local-update pulls over the pkgver() bump that makepkg left, and over nothing else
(
  d=$TMPD/bump; mkdir -p "$d/up/sub"
  g() { git -c user.name=t -c user.email=t@t "$@"; }
  g init -q "$d/up"; printf 'pkgver=1.1\npkgrel=2\npkgver() { :; }\n' > "$d/up/sub/PKGBUILD"
  g -C "$d/up" add .; g -C "$d/up" commit -qm one
  g clone -q "$d/up" "$d/pkg" 2>/dev/null
  echo '# two' >> "$d/up/sub/PKGBUILD"; g -C "$d/up" commit -qam two
  printf 'mine %s\n' "$d/pkg/sub" > "$d/list"; LP_CONF=$d/list; export AAU_STATE_DIR=$d/state
  AAU_AURCK=0
  makepkg() {
    case "$1" in
      --printsrcinfo) printf 'pkgbase = mine\n\tpkgver = 1\n\tpkgrel = 1\n\npkgname = mine\n' ;;
      *) : ;;
    esac
  }
  lp_install() { :; }; pacman() { return 1; }
  run() { printf 'y\n' | lp_update mine >/dev/null 2>&1; echo "$? $(tr '\n' ' ' < "$d/pkg/sub/PKGBUILD")"; }
  printf 'pkgver=1.1.r3.gabc1234\npkgrel=1\npkgver() { :; }\n# mine\n' > "$d/pkg/sub/PKGBUILD"; run
  printf 'pkgver=1.1.r3.gabc1234\npkgrel=1\npkgver() { :; }\n' > "$d/pkg/sub/PKGBUILD"; run
) > "$TMPD/bump-result" 2>&1
eq "local update: the pkgver() bump does not stop the pull, your edit does" \
  $'1 pkgver=1.1.r3.gabc1234 pkgrel=1 pkgver() { :; } # mine \n0 pkgver=1.1 pkgrel=2 pkgver() { :; } # two ' \
  "$(cat "$TMPD/bump-result")"

# --local-update: the review of the auto-build is asked for, only for a package it handles
(
  d=$TMPD/lprev; mkdir -p "$d/pkg"; echo 'pkgname=mine' > "$d/pkg/PKGBUILD"
  LP_CONF=$d/list; printf 'mine %s\n' "$d/pkg" > "$LP_CONF"; export AAU_STATE_DIR=$d/state
  AAU_AURCK=0; ROOT_BIN=$d/root; : > "$ROOT_BIN"; chmod +x "$ROOT_BIN"; unset NO_COLOR
  makepkg() {
    case "$1" in
      --printsrcinfo) printf 'pkgbase = mine\n\tpkgver = 1\n\tpkgrel = 1\n\npkgname = mine\n' ;;
      *) return "${BUILD_RC:-0}" ;;
    esac
  }
  lp_install() { :; }; pacman() { [ "$1" = -Qmq ]; }   # not installed before the build, foreign after it
  ab_lr_want() { [ "${WANT:-1}" = 1 ]; }
  as_root() { shift; echo "root $*"; return "${REV_RC:-0}"; }
  run() { lp_update mine 2>&1 | grep -E '^(root |aau: mine is installed)'; echo "rc ${PIPESTATUS[0]}"; }
  AAU_AB=1; run
  REV_RC=1; run; REV_RC=0
  NO_COLOR=1; run; unset NO_COLOR
  WANT=0; run; WANT=1
  AAU_AB=0; run; AAU_AB=1
  BUILD_RC=1; run
) > "$TMPD/lprev-result" 2>&1
eq "local update: asks for the review of the auto-build" 'root --accept-aur --pending mine
rc 0
root --accept-aur --pending mine
aau: mine is installed, but its recipe was not reviewed: aau --accept-aur mine
rc 0
root --accept-aur --no-color --pending mine
rc 0
rc 0
rc 0
rc 1' "$(cat "$TMPD/lprev-result")"

# --local-update with auto-build: one question, the review, before the build; a "no" builds nothing and undoes the pull
(
  d=$TMPD/lpgate; mkdir -p "$d/up"
  g() { git -c user.name=t -c user.email=t@t "$@"; }
  g init -q "$d/up"; echo 'pkgname=mine' > "$d/up/PKGBUILD"; g -C "$d/up" add .; g -C "$d/up" commit -qm one
  g clone -q "$d/up" "$d/pkg" 2>/dev/null
  echo '# two' >> "$d/up/PKGBUILD"; g -C "$d/up" commit -qam two
  LP_CONF=$d/list; printf 'mine %s\n' "$d/pkg" > "$LP_CONF"; export AAU_STATE_DIR=$d/state
  AAU_AURCK=0; AAU_AB=1; ROOT_BIN=$d/root; : > "$ROOT_BIN"; chmod +x "$ROOT_BIN"; unset NO_COLOR
  makepkg() {
    case "$1" in
      --printsrcinfo) printf 'pkgbase = mine\n\tpkgver = 1\n\tpkgrel = 1\n\npkgname = mine\n' ;;
      *) echo build ;;
    esac
  }
  lp_install() { echo install; }; ab_lr_want() { :; }; as_root() { echo "review $*"; return "${REV_RC:-0}"; }
  run() { lp_update mine 2>/dev/null </dev/null | grep -E '^(review|build|install)' | sed 's/^review.*--pending /review /' |
    tr '\n' ' '; echo "$(wc -l < "$d/pkg/PKGBUILD")"; }
  pacman() { echo "mine 1-1"; }
  REV_RC=3; run
  REV_RC=0; run
  pacman() { [ "$1" = -Qmq ]; }; run
  pacman() { echo "mine 1-1"; }; echo x > "$d/up/fix.patch"; g -C "$d/up" add .; g -C "$d/up" commit -qm patch
  run
  # the recipe and code in one commit: still one question; a version bump with code: the pull is asked
  g -C "$d/pkg" merge -q --ff-only '@{u}'
  echo '# three' >> "$d/up/PKGBUILD"; echo y >> "$d/up/fix.patch"; g -C "$d/up" commit -qam both
  run
  printf 'pkgver=1\npkgrel=1\npkgver() { :; }\n' >> "$d/up/PKGBUILD"; g -C "$d/up" commit -qam base
  g -C "$d/pkg" pull -q
  sed -i 's/^pkgver=1$/pkgver=2/' "$d/up/PKGBUILD"; echo z >> "$d/up/fix.patch"; g -C "$d/up" commit -qam bump
  run
  # only a local file that the recipe names: the pull is asked (with its diff); no "no" is a yes
  makepkg() {
    case "$1" in
      --printsrcinfo) printf 'pkgbase = mine\n\tpkgver = 1\n\tpkgrel = 1\n\tsource = fix.patch\n\npkgname = mine\n' ;;
      *) echo build ;;
    esac
  }
  g -C "$d/pkg" pull -q; echo w >> "$d/up/fix.patch"; g -C "$d/up" commit -qam patch2
  run
  # only the install script: the review asks, not the pull
  g -C "$d/pkg" pull -q; echo i > "$d/up/mine.install"; g -C "$d/up" add .; g -C "$d/up" commit -qm inst
  run
) > "$TMPD/lpgate-result" 2>&1
eq "local update: one question, before the build" \
  $'review --gate mine 1\nreview --gate mine build install 2\nbuild install review mine 2\n2\nreview --gate mine build install 3\n6\n6\nreview --gate mine build install 6' "$(cat "$TMPD/lpgate-result")"

# --local-update holds the lock of the aau runs while it builds and installs; the build gets no copy of it
(
  d=$TMPD/lplock; mkdir -p "$d/pkg"; echo 'pkgname=mine' > "$d/pkg/PKGBUILD"
  LP_CONF=$d/list; printf 'mine %s\n' "$d/pkg" > "$LP_CONF"; export AAU_STATE_DIR=$d/state
  AAU_AURCK=0; AAU_AB=1; ROOT_BIN=$d/root; : > "$ROOT_BIN"; chmod +x "$ROOT_BIN"; AAU_LOCK=$d/lock; : > "$AAU_LOCK"
  state() {
    local fd=closed; [ ! -e "/proc/$BASHPID/fd/8" ] || fd=open
    if flock -n "$AAU_LOCK" true; then echo "$1 free $fd"; else echo "$1 held $fd"; fi
  }
  makepkg() {
    case "$1" in
      --printsrcinfo) printf 'pkgbase = mine\n\tpkgver = 1\n\tpkgrel = 1\n\npkgname = mine\n' ;;
      *) state build ;;
    esac
  }
  lp_install() { state install; }; ab_lr_want() { :; }; as_root() { state review; }; pacman() { echo "mine 1-1"; }
  lp_update mine 2>/dev/null </dev/null | grep -E '^(review|build|install) ' | tr '\n' ';'
) > "$TMPD/lplock-result" 2>&1
eq "local update: the service waits during the build" \
  'review free closed;build held closed;install held closed;' "$(cat "$TMPD/lplock-result")"

# --local-update scans before anything of the recipe runs
(
  d=$TMPD/lpscan; mkdir -p "$d/pkg"; echo 'pkgname=mine' > "$d/pkg/PKGBUILD"
  LP_CONF=$d/list; printf 'mine %s\n' "$d/pkg" > "$LP_CONF"; export AAU_STATE_DIR=$d/state
  aurck_flag() { echo 1; }; aurck_ignore_value() { printf '%s' "${IGN:-}"; }
  timeout() { shift; "$@"; }
  aur-scan() { echo scan >> "$d/log"; return "${SCAN_RC:-0}"; }
  makepkg() {
    case "$1" in
      --printsrcinfo) echo srcinfo >> "$d/log"; printf 'pkgbase = mine\n\tpkgver = 1\n\tpkgrel = 1\n\npkgname = mine\n' ;;
      *) echo build >> "$d/log" ;;
    esac
  }
  lp_install() { :; }; pacman() { return 1; }
  run() { : > "$d/log"; printf '%s\n' "$1" | lp_update mine >/dev/null 2>&1; echo "$? $(tr '\n' ' ' < "$d/log")"; }
  SCAN_RC=0; run n
  SCAN_RC=1; run n
  SCAN_RC=1; run y
  IGN=mine:scan run n
) > "$TMPD/lpscan-result" 2>&1
eq "local update: aur-scan runs first, a finding needs your yes" \
  $'0 scan srcinfo build \n1 scan \n0 scan srcinfo build \n0 srcinfo build ' "$(cat "$TMPD/lpscan-result")"

# --local-update with auto-build and new commits: scan, then the review, then makepkg; a finding that you refuse
# records nothing and undoes the pull
(
  d=$TMPD/lporder; mkdir -p "$d/up"
  g() { git -c user.name=t -c user.email=t@t "$@"; }
  g init -q "$d/up"; echo 'pkgname=mine' > "$d/up/PKGBUILD"; g -C "$d/up" add .; g -C "$d/up" commit -qm one
  g clone -q "$d/up" "$d/pkg" 2>/dev/null
  echo '# two' >> "$d/up/PKGBUILD"; g -C "$d/up" commit -qam two
  LP_CONF=$d/list; printf 'mine %s\n' "$d/pkg" > "$LP_CONF"; export AAU_STATE_DIR=$d/state
  AAU_AB=1; ROOT_BIN=$d/root; : > "$ROOT_BIN"; chmod +x "$ROOT_BIN"; unset NO_COLOR
  aurck_flag() { echo 1; }; aurck_ignore_value() { :; }; ab_lr_want() { :; }
  timeout() { shift; "$@"; }
  aur-scan() { echo scan >> "$d/log"; return "${SCAN_RC:-0}"; }
  as_root() { echo review >> "$d/log"; }
  makepkg() {
    case "$1" in
      --printsrcinfo) echo srcinfo >> "$d/log"; printf 'pkgbase = mine\n\tpkgver = 1\n\tpkgrel = 1\n\npkgname = mine\n' ;;
      *) echo build >> "$d/log" ;;
    esac
  }
  lp_install() { :; }; pacman() { echo "mine 1-1"; }
  run() { : > "$d/log"; printf 'n\n' | lp_update mine >/dev/null 2>&1; echo "$? $(tr '\n' ' ' < "$d/log")$(wc -l < "$d/pkg/PKGBUILD")"; }
  SCAN_RC=1; run
  SCAN_RC=0; run
) > "$TMPD/lporder-result" 2>&1
eq "local update: scan, review, then makepkg; a refused finding records nothing" \
  $'1 scan 1\n0 scan review srcinfo build 2' "$(cat "$TMPD/lporder-result")"

# an install script makes the review the one question only when no other file changes, in the directory or outside it:
# the review does not know a script that the recipe does not name
(
  d=$TMPD/lpinst; mkdir -p "$d/up/pkg"
  g() { git -c user.name=t -c user.email=t@t "$@"; }
  g init -q "$d/up"; echo 'pkgname=mine' > "$d/up/pkg/PKGBUILD"; echo c > "$d/up/code"; echo c > "$d/up/pkg/code"
  g -C "$d/up" add .; g -C "$d/up" commit -qm one; g clone -q "$d/up" "$d/clone" 2>/dev/null
  try() { # files to change
    local f
    g -C "$d/clone" pull -q
    for f; do echo x >> "$d/up/$f"; done
    g -C "$d/up" add .; g -C "$d/up" commit -qm next; g -C "$d/clone" fetch -q
    lp_recipe_changed "$d/clone/pkg" '@{u}'; printf '%s' "$?"
  }
  try pkg/mine.install
  try pkg/mine.install pkg/.SRCINFO
  try pkg/mine.install pkg/code
  try pkg/mine.install code
) > "$TMPD/lpinst-result" 2>&1
eq "local update: an install script with code asks about the pull" 0011 "$(cat "$TMPD/lpinst-result")"

# --local-update: a name that a repository has too is built (no review before it); after an accepted review
# Ctrl+C no longer takes the pull back
(
  d=$TMPD/lpfix; mkdir -p "$d/up"
  g() { git -c user.name=t -c user.email=t@t "$@"; }
  g init -q "$d/up"; echo 'pkgname=mine' > "$d/up/PKGBUILD"; g -C "$d/up" add .; g -C "$d/up" commit -qm one
  g clone -q "$d/up" "$d/pkg" 2>/dev/null
  LP_CONF=$d/list; printf 'mine %s\n' "$d/pkg" > "$LP_CONF"; export AAU_STATE_DIR=$d/state
  AAU_AURCK=0; AAU_AB=1; ROOT_BIN=$d/root; : > "$ROOT_BIN"; chmod +x "$ROOT_BIN"
  ab_lr_want() { :; }; lp_install() { :; }
  as_root() { case " $* " in *" --gate "*) echo gate >> "$d/log" ;; *) echo review >> "$d/log" ;; esac; }
  makepkg() {
    case "$1" in
      --printsrcinfo) printf 'pkgbase = mine\n\tpkgver = 1\n\tpkgrel = 1\n\npkgname = mine\n' ;;
      *) echo build >> "$d/log" ;;
    esac
  }
  run() { : > "$d/log"; lp_update mine >/dev/null 2>&1 </dev/null; echo "$? $(tr '\n' ' ' < "$d/log")"; }
  pacman() { [ "$1" != -Qmq ] || return 1; echo "mine 1-1"; }
  run
  pacman() { echo "mine 1-1"; }
  echo '# two' >> "$d/up/PKGBUILD"; g -C "$d/up" commit -qam two
  lp_lock() { echo "unpull traps: $(trap -p INT TERM HUP | grep -c lp_unpull)" >> "$d/log"; }
  run
) > "$TMPD/lpfix-result" 2>&1
eq "local update: a repo name is built; no unpull after the yes" \
  $'0 build \n0 gate unpull traps: 0 build ' "$(cat "$TMPD/lpfix-result")"

# a name that a repository has too: says why there is no review
(
  ab_lr_want() { :; }; AAU_AB=1; ROOT_BIN=$TMPD/lprepo-root; : > "$ROOT_BIN"; chmod +x "$ROOT_BIN"
  pacman() { return 1; }; as_root() { echo review; }
  lp_review mine; echo "$?"
) > "$TMPD/lprepo-result" 2>&1
eq "local update: a repo name is not sent to the review" \
  $'aau: mine is also in a repository: the service does not build it, so there is no recipe to review\n0' \
  "$(cat "$TMPD/lprepo-result")"
