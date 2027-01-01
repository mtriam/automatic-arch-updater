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
  LP_CONF=$TMPD/no-local
  rows() { status_data | tr '\t' '|'; }

  printf '1234567890123 0 4000\n' > "$SVC_STATE/last-run"
  status_can_root() { return 1; }
  as_user() { case "$1" in mktemp) echo "$TMPD/nd" ;; python3) return 10 ;; *) "$@" ;; esac; }   # no unread news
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
news-state|read
done|news
kernel|6.0|0
stale-state|noroot
done|restart
libs|foo|libgone.so.1|wait for a rebuild on your mirror
done|libs
rebuild|bar
done|rebuild
done|local
end
== root
stale|dbus.service|1
stale|sshd.service|0
== news
auto-block|the last run stopped and needs you: a choice needs you: -> Select the news to read (e.g. 1) (u = run aau)
news|2026-01-02|Manual step'
eq "status data" "$want" "$(cat "$TMPD/status-result")"
(
  command() { return 1; }   # no checkrebuild
  aur_master() { echo yes; }; status_rebuild
  aur_master() { echo no; }; status_rebuild
) | tr '\t' '|' > "$TMPD/status-rebuild"
eq "status: rebuild-detector is not missed without AUR / local support" 'rebuild-state|missing
rebuild-state|off' "$(cat "$TMPD/status-rebuild")"
unset -f srow status_can_root status_auto status_news status_held status_ignored status_restart status_pacnew \
  status_rebuild status_libs status_orphans status_local status_data

# AUR tab: every package of a split package gets a line; r clears a "failed" row also after the pause
(
  STATE_DIR=$TMPD/ab-st; AB_DIR=$TMPD/ab-d; AB_STATE=$TMPD/ab-s; AB_PKGS=$TMPD/ab-p; AB_USER=$(id -un)
  mkdir -p "$STATE_DIR" "$AB_DIR" "$AB_STATE" "$AB_PKGS"
  AB_NAME_RE='^[A-Za-z0-9@_+][A-Za-z0-9@._+-]*$'; AB_VER_RE='^[A-Za-z0-9._+:~-]+$'
  declare -A AB_ST=() AB_UNTIL=() AB_TAKEN=(); AB_CAND=()
  AAU_PART=root; AAU_AB=1; AAU_AUR_ON=1; AAU_AB_PKGS='foo foo-docs'; AAU_AB_SCAN=0; AAU_AB_MIN_FREE_MB=0
  for f in ab_note ab_snapshot step_autobuild_run ab_status_mark ab_retry; do
    eval "$(sed -n "/^$f() *{/,/^}/p" src/engine.sh)"
  done
  eval "$(grep '^ab_st()' src/engine.sh)"
  for f in cinfo cerr st ab_cleanup ab_local_mark update_preflight ab_home_reset ab_refresh rb_after_ask ab_status \
      git curl jq makepkg fakeroot systemd-run runuser timeout pkill pgrep nice ionice chrt; do eval "$f() { :; }"; done
  vercmp() { [ "$1" = "$2" ] && echo 0 || echo 1; }
  pacman() { case "$1" in -Qm) printf 'foo 1-1\nfoo-docs 1-1\n' ;; -Q) echo "$3 1-1" ;; esac; }
  ab_clean() { printf '%s' "$1"; }; ab_base_of() { echo foo; }; ab_listed() { return 0; }
  ab_known_local() { return 1; }; ab_vaur() { return 1; }; ab_src() { echo AUR; }
  ab_rebuild_names() { :; }; ab_rpc_info() { printf 'foo\tfoo\t1-1\tm\nfoo-docs\tfoo\t1-1\tm\n'; }
  step_autobuild_run; ab_snapshot; cut -f1,5 "$STATE_DIR/ab-status.tsv"
  printf 'foo\tfoo\t1\t1-1\tnote\tbuild failed (log ab-foo.log)\n' > "$STATE_DIR/ab-status.tsv"
  ab_retry foo; cut -f1,6 "$STATE_DIR/ab-status.tsv"
) > "$TMPD/split-result" 2>&1
eq "AUR: split package and retry" $'foo\tok\nfoo-docs\tok\nfoo\tretry allowed: waits for the service' \
  "$(cat "$TMPD/split-result")"

# ---- a stop at the services question is over after a restart of the computer
(
  eval "$(sed -n '/^stop_expired() {/,/^}/p' src/client.sh)"
  SVC_STATE=$TMPD/expired; mkdir -p "$SVC_STATE"
  AAU_UPTIME_FILE=$SVC_STATE/uptime; echo '100.5 1' > "$AAU_UPTIME_FILE"
  echo 'stop=a choice needs you: -> Select the service(s) to restart (e.g. 1)' > "$SVC_STATE/last.status"
  stop_expired 1000; printf '%s ' "$?"
  stop_expired "$(date +%s)"; printf '%s ' "$?"
  echo 'stop=a choice needs you: -> Select the news to read (e.g. 1)' > "$SVC_STATE/last.status"
  stop_expired 1000; echo "$?"
) > "$TMPD/expired-result"
eq "services stop: over after a boot, other stops stay" "0 1 1" "$(cat "$TMPD/expired-result")"

# ---- a waiting reboot: the services on old code are only listed, nothing is asked or restarted
stale_step() ( # reboot-pending(0 = yes) -> what ran
  eval "reboot_pending() { return $1; }"
  probe_root() { printf 'sshd.service\nnginx.service\n'; }
  step_services() { echo asked; }
  st() { echo "$1=$2"; }
  cinfo() { :; }
  step_stale | j
)
eq "services: listed while a reboot waits" "stale=sshd.service nginx.service" "$(stale_step 0)"
eq "services: the usual question without a waiting reboot" "asked" "$(stale_step 1)"
