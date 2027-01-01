# tests/audit.sh - sourced by tests/run.sh: --accept-aur shows what it records; agent and held lock
acc() ( # facts-kind file
  AB_DIR="$TMPD/acc"; AB_STATE="$TMPD/accstate"; d="$AB_DIR/src/pkg"; rm -rf "$AB_DIR"
  mkdir -p "$d" "$AB_STATE"; rm -f "$TMPD/acc.put"
  echo 'pkgname=pkg' > "$d/PKGBUILD"; echo 'post_install() { echo HELLO-INSTALL; }' > "$d/pkg.install"
  printf 'a\0b' > "$d/blob"; ln -s pkg.install "$d/link"
  git -C "$d" init -q; git -C "$d" add .
  echo 'echo untracked' > "$d/extra.install"
  ab_run() { "$@"; }; getent() { :; }; pacman() { echo 'pkg 1-1'; }; ab_home_reset() { :; }
  ab_sync() { printf '%040d\n' 1; }; ab_rpc_info() { printf 'pkg\tpkg\t2-1\talice\n'; }
  sum() { sha256sum < "$d/$1" | cut -d' ' -f1; }
  ab_facts() {
    [ "$mock" != changed ] || echo 'evil' >> "$d/pkg.install"
    case "$mock" in
      changed) printf 'i:pkg.install:%s\n' "$(sum pkg.install)" ;;
      *) printf '%s:%s:%s\n' "$mock" "$file" "$(sum "$file")" ;;
    esac
  }
  ab_rec_put() { cat > "$TMPD/acc.put"; }
  mock=$1; file=$2
  ab_accept_aur pkg <<<y > "$TMPD/acc.out" 2>&1
)
put() { [ -e "$TMPD/acc.put" ] && echo yes || echo no; }
acc i pkg.install
eq "accept-aur: the .install is on the screen" 1 "$(grep -c HELLO-INSTALL "$TMPD/acc.out")"
eq "accept-aur: a shown .install is recorded" yes "$(put)"
h=$(sha256sum < "$TMPD/acc/src/pkg/pkg.install" | cut -d' ' -f1)
( AB_STATE=$TMPD/accstate
  echo "$(ab_install_ok pkg "i:pkg.install:$h")|$(ab_install_ok pkg "i:pkg.install:$(printf x | sha256sum | cut -d' ' -f1)")|$(ab_install_ok other "i:pkg.install:$h")" ) > "$TMPD/iok"
eq "accept-aur: the shown script may be installed, a later change not" "$h ||" "$(cat "$TMPD/iok")"
acc changed pkg.install
eq "accept-aur: .install changed after it was shown: not recorded" no "$(put)"
acc i extra.install
eq "accept-aur: a file that was not shown: not recorded" no "$(put)"
acc i blob
eq "accept-aur: a binary .install: not recorded" no "$(put)"
acc p blob
eq "accept-aur: a binary local source listed with its hash: recorded" yes "$(put)"
acc i link
eq "accept-aur: a symlinked .install: not recorded" no "$(put)"

brief() ( # a review that shows only the changes: the unchanged install script must be on the screen
  AB_DIR="$TMPD/brief"; AB_STATE="$TMPD/briefstate"; AB_VIEW="$TMPD/briefview"; d="$AB_DIR/src/pkg"
  mkdir -p "$d" "$AB_STATE" "$AB_VIEW"; declare -A AB_SEEN=()
  g() { git -C "$d" -c user.name=t -c user.email=t@t -c commit.gpgsign=false "$@"; }
  echo 'pkgrel=1' > "$d/PKGBUILD"; echo 'post_install() { echo HELLO-BRIEF; }' > "$d/pkg.install"
  g init -q; g add .; g commit -qm 1; printf 'c:%s\n' "$(g rev-parse HEAD)" > "$AB_STATE/pkg"
  echo 'pkgrel=2' > "$d/PKGBUILD"; g commit -qam 2
  ab_run() { "$@"; }; ab_tty() { :; }; ab_page() { cat -- "$1"; }; ab_maint_line() { echo alice; }
  NO_COLOR=1
  ab_review pkg "$(g rev-parse HEAD)" 'pkgrel=2' alice "i:pkg.install:x" <<<y 2>&1 | grep -c HELLO-BRIEF
)
eq "accept-aur: the install script is on the screen with the changes only" 1 "$(brief)"

cycle() ( # held(0/1)
  AAU_STATE_DIR="$TMPD/cyc"; SVC_STATE="$TMPD/cycsvc"; AAU_LOCK="$TMPD/cyc.lock"; : > "$AAU_LOCK"
  held=$1; notify_load_config() { :; }; systemctl() { :; }; flock() { [ "$held" = 0 ]; }
  service_failure_notify() { :; }; stale_watch() { echo "stale $1" > "$TMPD/cyc.calls"; }
  : > "$TMPD/cyc.calls"
  eval "$(sed -n '/^last_run_read() {/,/^}/p;/^agent_cycle() {/,/^}/p' src/client.sh)"
  agent_cycle > /dev/null 2>&1
  echo "rc $?" >> "$TMPD/cyc.calls"
)
cycle 1
eq "agent: a held lock feeds the stale warning" "stale 1 rc 0" "$(j < "$TMPD/cyc.calls")"
agent_user_part() ( # stop-line -> 1 = the user part ran after a root run that stopped there
  AAU_STATE_DIR="$TMPD/nc"; SVC_STATE="$TMPD/ncsvc"; mkdir -p "$SVC_STATE"; rm -f "$TMPD/nc.ran"
  printf '#!/bin/sh\ntouch "%s"\n' "$TMPD/nc.ran" > "$TMPD/nc.bin"; chmod +x "$TMPD/nc.bin"; BIN="$TMPD/nc.bin"
  printf 'stop=%s\n' "$1" > "$SVC_STATE/last.status"; echo "111111111111 0 1" > "$SVC_STATE/last-run"
  notify_load_config() { :; }; systemctl() { echo "222222222222 3 2" > "$SVC_STATE/last-run"; }
  agent_sync_devel() { :; }; auto_notify() { :; }; stale_watch() { :; }
  eval "$(sed -n '/^merge_rc() {/,/^}/p;/^last_run_read() {/,/^}/p;/^agent_cycle() {/,/^}/p' src/client.sh)"
  agent_cycle > /dev/null 2>&1
  [ -f "$TMPD/nc.ran" ] && echo 1 || echo 0
)
eq "agent: unread news do not hold Flatpak and AppImage" 1 \
  "$(agent_user_part 'a choice needs you: -> Select the news to read (e.g. 1 3 5):')"
eq "agent: another stop ends the round" 0 "$(agent_user_part 'a question needs you (ask): :: Proceed? [Y/n]')"
eq "agent: a warning before the news ends the round" 0 \
  "$(agent_user_part 'earlier warning/error (x) - not answering: -> Select the news to read')"

eq "agent unit restarts after any exit" 1 "$(grep -cx 'Restart=always' src/client.sh)"
