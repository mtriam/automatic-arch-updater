# shellcheck shell=bash disable=SC2034,SC2329
# aau --status-data: the facts for tab Status of aau logs (sourced by tests/run.sh; system commands are stubbed)
# only the functions of that section: client.sh as a whole is a program
eval "$(sed -n '/^# =* aau --status-data/,/^# =* aau --plan/p' src/client.sh)"
(
  SVC_STATE=$TMPD/svc; AGENT_UNIT=$TMPD/agent.service; NEWS_LAST=$TMPD/news-last; AAU_LOCK=$TMPD/no-lock
  AAU_HELD_FILE=$TMPD/held3; printf 'foo 2-1 100 why\tnot\n' > "$AAU_HELD_FILE"
  mkdir -p "$SVC_STATE"; : > "$AGENT_UNIT"
  date() { echo 5000; }
  systemctl() { case "$1" in is-enabled) return 0 ;; is-active) echo active ;; esac; }
  pacman-conf() { case "$1" in IgnorePkg) printf 'linux\nnv*\n' ;; DBPath) echo "$TMPD/db/" ;; esac; }
  pacman() { case "$1" in -Q) echo "foo 1-1" ;; -Qdt) echo "lonely 1.0-1" ;; esac; }
  paused_until() { PAUSE_UNTIL=""; return 1; }
  conf_every() { CONF_EVERY=1h; }
  boot_wait() { return 1; }
  agent_hold() { return 1; }
  reboot_pending() { return 1; }
  uname() { echo 6.0; }
  pacdiff() { echo /etc/a.pacnew; }
  checkrebuild() { printf 'foreign\tbar\n'; }
  AAU_STATE_DIR=$TMPD/nouser; AAU_LIBS=warn
  printf 'foo: libgone.so.1\nfixed: libback.so.2\n' > "$SVC_STATE/libs.broken"
  libs_ready() { return 0; }
  libs_still() { [ "$1" = foo ]; }
  libs_hint() { echo 'wait for a rebuild on your mirror'; }
  probe_root() { "$@"; }
  svc_keep() { [ "$1" = dbus.service ]; }
  bash() { printf 'dbus.service\nsshd.service\n'; }
  rows() { status_data | tr '\t' '|'; }

  printf '1234567890123 0 4000\n' > "$SVC_STATE/last-run"
  status_can_root() { return 1; }
  echo "== no root"; rows
  status_can_root() { return 0; }
  echo "== root"; rows | grep '^stale'
  printf '1234567890123 3 4000\n' > "$SVC_STATE/last-run"
  printf 'stop=a choice needs you: -> Select the news to read (e.g. 1)\n' > "$SVC_STATE/last.status"
  as_user() { case "$1" in mktemp) echo "$TMPD/nd" ;; python3) printf '  1) [NEW] 2026-01-02  Manual step\n  2)       2026-01-01  Old\n' ;; checkrebuild) checkrebuild ;; esac; }
  echo "== news"; rows | grep -E '^(auto-block|news)'
) > "$TMPD/status-result" 2>&1
want='== no root
auto|on|
auto-last|4000|0
auto-next|7600|1h
done|auto
held|foo|2-1|100|why not|1-1
done|held
ignore|IgnorePkg|linux
ignore|IgnorePkg|nv*
done|ignored
orphan|lonely|1.0-1
done|orphans
pacnew-state|partial
pacnew|/etc/a.pacnew
done|pacnew
done|news
kernel|6.0|0
stale-state|noroot
done|restart
libs|foo|libgone.so.1|wait for a rebuild on your mirror
done|libs
rebuild|bar
done|rebuild
end
== root
stale|dbus.service|1
stale|sshd.service|0
== news
auto-block|the last run stopped and needs you: a choice needs you: -> Select the news to read (e.g. 1) (u = run aau)
news|2026-01-02|Manual step'
eq "status data" "$want" "$(cat "$TMPD/status-result")"
unset -f srow status_can_root status_auto status_news status_held status_ignored status_restart status_pacnew \
  status_rebuild status_libs status_orphans status_data
