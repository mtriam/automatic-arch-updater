# tests/core.sh - sourced by tests/run.sh: merge_rc, and core_main when the auto-build is postponed
eval "$(sed -n '/^merge_rc() {/,/^}/p' src/client.sh)"
for c in "0 0 0" "2 0 2" "3 1 3" "0 255 1" "2 127 1" "255 0 1"; do
  read -r a b want <<<"$c"
  eq "merge_rc $a $b" "$want" "$(merge_rc "$a" "$b")"
done

core_run() ( # pending-repo-updates(may be empty) package-manager-busy(0/1)
  mock_repo=$1; mock_busy=$2; mock_chaotic=${3:-0}
  AAU_PART=root; AAU_AUTO=1; AAU_HM=0
  AAU_STATE_DIR="$TMPD/core"; AAU_STATUS="$TMPD/core.status"
  : > "$AAU_STATUS"; : > "$TMPD/core.calls"
  call() { printf '%s\n' "$1" >> "$TMPD/core.calls"; }
  sudo() { :; }
  checkupdates() { :; }
  as_user() { [ -n "$mock_repo" ] || return 2; printf '%s\n' "$mock_repo"; }
  failed_units() { :; }
  step_news() { [ -z "${NEWS_CALL:-}" ] || call news; }
  update_preflight() { return 0; }
  held_back() { :; }
  hm_before() { HM_DIRTY=1; call hm; }
  hm_clean() { [ "${HM_DIRTY:-0}" = 1 ] || return 0; HM_DIRTY=0; call clean; }
  aurck_flag() { echo "$mock_chaotic"; }
  step_aurck() { call "aurck $*"; }
  pacman() { printf '%s\n' 'core foo' 'chaotic-aur late-package'; }
  pm_run() {
    [ "$mock_chaotic" = 0 ] || call "$*"
    return 0
  }
  pm_busy() { [ "$mock_busy" = 1 ]; }
  reboot_pending() { return 1; }
  step_services() { :; }
  step_autobuild() { call autobuild; return 4; }
  step_rebuild() { call rebuild; }
  step_failed() { call failed; }
  step_orphans() { call orphans; }
  step_cache() { call cache; }
  step_pacnew() { call pacnew; }
  step_reboot() { call reboot; }
  core_main >"$TMPD/core.out" 2>&1
)

core_run 'foo 1 -> 2' 0
eq "postponed auto-build after an upgrade: not a postponed run" 0 "$?"
eq "postponed auto-build after an upgrade: housekeeping runs" "hm autobuild clean rebuild failed orphans cache pacnew reboot" "$(j < "$TMPD/core.calls")"
eq "postponed auto-build after an upgrade: update is recorded" 1 "$(AAU_STATUS="$TMPD/core.status" st_get repo_updated)"
core_run 'foo 1 -> 2' 1
eq "busy package manager after an upgrade: not a postponed run" 0 "$?"
eq "busy package manager after an upgrade: nothing is changed" "hm autobuild clean rebuild failed" "$(j < "$TMPD/core.calls")"
core_run '' 0
eq "postponed auto-build with nothing upgraded: postponed run" 4 "$?"
eq "postponed run: the mirror lists are restored on the way out" "hm autobuild clean" "$(j < "$TMPD/core.calls")"

core_run '' 0 1
eq "no repository updates: mirrors checked first, chaotic check skipped" "hm autobuild clean" "$(j < "$TMPD/core.calls")"
core_run 'foo 1 -> 2' 0 1
eq "new chaotic update is checked against the synchronized databases" \
  "hm pacman -Sy aurck 0 1 pacman -Su autobuild clean rebuild failed orphans cache pacnew reboot" "$(j < "$TMPD/core.calls")"

NEWS_CALL=1 core_run '' 0
eq "Arch news are asked first, also with no repository update" "hm news autobuild clean" "$(j < "$TMPD/core.calls")"

# ---- the run marker: left behind by a run that was cut off, reported by the next one
eq "core_main: marker removed after a finished run" "no" "$([ -e "$TMPD/core/running" ] && echo yes || echo no)"
: > "$TMPD/core/running"
core_run '' 0
case "$(cat "$TMPD/core.out")" in *"previous run did not finish"*) ok ;; *) bad "core_main: a leftover marker is reported" "contains 'previous run did not finish'" "$(cat "$TMPD/core.out")" ;; esac
eq "core_main: marker removed again after the next run" "no" "$([ -e "$TMPD/core/running" ] && echo yes || echo no)"
core_run '' 0
case "$(cat "$TMPD/core.out")" in *"previous run did not finish"*) bad "core_main: no leftover marker, no report" "no such line" "$(cat "$TMPD/core.out")" ;; *) ok ;; esac

eval "$(sed -n '/^agent_root_interrupted() {/,/^}/p' src/client.sh)"
SVC_STATE="$TMPD/svc"; mkdir -p "$SVC_STATE"
AAU_LOCK="$TMPD/none.lock"   # never the real /run/aau.lock of the machine the tests run on
rc_is "agent: no marker, the run was not cut off" 1 agent_root_interrupted
: > "$SVC_STATE/running"
rc_is "agent: marker left behind and no lock file: cut off" 0 agent_root_interrupted
AAU_LOCK="$TMPD/free.lock"; : > "$AAU_LOCK"
rc_is "agent: marker left behind and nobody holds the lock: cut off" 0 agent_root_interrupted
if command -v flock >/dev/null 2>&1; then
  flock "$AAU_LOCK" sleep 5 & lkpid=$!
  sleep 0.5
  rc_is "agent: marker left behind but a run holds the lock: not cut off" 1 agent_root_interrupted
  kill "$lkpid" 2>/dev/null; wait "$lkpid" 2>/dev/null
fi
rm -f "$SVC_STATE/running"

# ---- restart warnings: step_rebuild names what is still broken, step_reboot warns and the service waits for its own rebuild
rb_out() { # RB_PENDING auto -> output of step_reboot
  (
    RB_PENDING=$1; AAU_AUTO=$2
    reboot_pending() { return 0; }
    ab_handles() { [ "$1" = foo-git ]; }
    reboot_auto() { echo AUTO-REBOOT; }
    ask_yn() { echo ASKED; return 1; }
    step_reboot
  )
}
o=$(rb_out "foo-git" 1)
case "$o" in *"WARNING: a restart now leaves foo-git"*"automatic restart postponed: foo-git"*) ok ;; *) bad "step_reboot: service waits for its own rebuild" "warning + postponed" "$o" ;; esac
case "$o" in *AUTO-REBOOT*) bad "step_reboot: no automatic restart while the auto-build must rebuild" "no restart" "$o" ;; *) ok ;; esac
o=$(rb_out "manual-pkg" 1)
case "$o" in *"WARNING: a restart now leaves manual-pkg"*AUTO-REBOOT*) ok ;; *) bad "step_reboot: a package only you can rebuild does not hold the restart back" "warning + restart" "$o" ;; esac
o=$(rb_out "" 1)
case "$o" in *WARNING*) bad "step_reboot: nothing pending, no warning" "no warning" "$o" ;; *AUTO-REBOOT*) ok ;; *) bad "step_reboot: nothing pending, restart goes on" "AUTO-REBOOT" "$o" ;; esac
o=$(rb_out "foo-git" 0)
case "$o" in *"WARNING: a restart now leaves foo-git"*ASKED*) ok ;; *) bad "step_reboot: manual run is warned before it is asked" "warning, then the question" "$o" ;; esac

o=$(
  checkrebuild() { :; }
  probe_root() { printf 'foreign\tumbriel-git\n'; }
  step_rebuild; echo "PENDING=$RB_PENDING"
)
case "$o" in *"do not restart before they are rebuilt"*"PENDING=umbriel-git"*) ok ;; *) bad "step_rebuild: names the pending packages and warns" "warning + PENDING=umbriel-git" "$o" ;; esac

# ---- "Restart when done": the button in the notification, the restart when the run has finished
rbd=$TMPD/rb; mkdir -p "$rbd"
rb_go() { # run-code pending-names busy(0/1) part -> what the end of the run does
  (
    STATE_DIR=$rbd; AAU_PART=${4:-root}; RB_PENDING=$2; rb_busy=$3
    pm_busy() { [ "$rb_busy" = 1 ]; }
    ab_handles() { [ "$1" = foo-git ]; }
    as_root() { echo "AS_ROOT $*"; }
    rb_after_go "$1"
  )
}
rm -f "$rbd/reboot.after"
o=$(rb_go 0 "" 0); eq "restart when done: no button pressed, nothing happens" "" "$o"
date +%s > "$rbd/reboot.after"
o=$(rb_go 0 "" 0)
case "$o" in *"AS_ROOT systemd-run"*"systemctl reboot"*) ok ;; *) bad "restart when done: finished run restarts" "systemd-run ... reboot" "$o" ;; esac
eq "restart when done: the flag is used up" "no" "$([ -e "$rbd/reboot.after" ] && echo yes || echo no)"
date +%s > "$rbd/reboot.after"
o=$(rb_go 0 "foo-git" 0)
case "$o" in *"foo-git still need a rebuild"*) case "$o" in *AS_ROOT*) bad "restart when done: waits for the rebuild of the service" "no restart" "$o" ;; *) ok ;; esac ;; *) bad "restart when done: waits for the rebuild of the service" "still need a rebuild" "$o" ;; esac
eq "restart when done: the flag stays while a rebuild is left" "yes" "$([ -e "$rbd/reboot.after" ] && echo yes || echo no)"
o=$(rb_go 0 "manual-pkg" 0)
case "$o" in *AS_ROOT*) ok ;; *) bad "restart when done: a package only you can rebuild does not hold it back" "restart" "$o" ;; esac
date +%s > "$rbd/reboot.after"
o=$(rb_go 4 "" 0)
case "$o" in *AS_ROOT*) bad "restart when done: a postponed run does not restart" "no restart" "$o" ;; *"ended with code 4"*) ok ;; *) bad "restart when done: a postponed run says why" "ended with code 4" "$o" ;; esac
o=$(rb_go 0 "" 1)
case "$o" in *AS_ROOT*) bad "restart when done: busy package manager, no restart" "no restart" "$o" ;; *"another package manager"*) ok ;; *) bad "restart when done: busy package manager says why" "another package manager" "$o" ;; esac
o=$(rb_go 0 "" 0 user); eq "restart when done: only the root part restarts" "" "$o"
echo $(( $(date +%s) - 30000 )) > "$rbd/reboot.after"
o=$(rb_go 0 "" 0)
eq "restart when done: an old press (over 6 h) is dropped" "|no" "$o|$([ -e "$rbd/reboot.after" ] && echo yes || echo no)"

# the notification: a shim for runuser and notify-send answers like a daemon would
mkdir -p "$TMPD/rbbin"
printf '%s\n' '#!/bin/sh' 'while [ "$1" != -- ]; do shift; done; shift; exec "$@"' > "$TMPD/rbbin/runuser"
printf '%s\n' '#!/bin/sh' 'echo "$@" > "$RB_ARGS"; printf "%s\n" "$RB_ANSWER"' > "$TMPD/rbbin/notify-send"
chmod +x "$TMPD/rbbin/runuser" "$TMPD/rbbin/notify-send"
rb_notify() { # answer of the notification daemon
  ( PATH="$TMPD/rbbin:$PATH"; STATE_DIR=$rbd; RUSER=tester; RHOME=$TMPD; RUID=1000
    RB_ANSWER=$1; RB_ARGS=$TMPD/rb.args; export RB_ANSWER RB_ARGS
    rb_after_notify foo-git ) >/dev/null 2>&1
}
rm -f "$rbd/reboot.after"
rb_notify after
eq "restart when done: the button leaves a time stamp" "yes" "$([ -s "$rbd/reboot.after" ] && echo yes || echo no)"
case "$(cat "$TMPD/rb.args")" in *"-A after=Restart when done"*"foo-git"*) ok ;; *) bad "restart when done: notification has the button and names the package" "-A after=... foo-git" "$(cat "$TMPD/rb.args")" ;; esac
rm -f "$rbd/reboot.after"; rb_notify ""
eq "restart when done: dismissed, no time stamp" "no" "$([ -e "$rbd/reboot.after" ] && echo yes || echo no)"
rb_notify "something else"
eq "restart when done: another answer, no time stamp" "no" "$([ -e "$rbd/reboot.after" ] && echo yes || echo no)"

date +%s > "$rbd/reboot.after"
o=$( STATE_DIR=$rbd; RUSER=""; rb_after_ask foo-git; echo "pid=[$RB_ASK_PID]" )
case "$o" in *"already requested"*"pid=[]"*) ok ;; *) bad "restart when done: button already pressed, no second notification" "already requested, no job" "$o" ;; esac
rm -f "$rbd/reboot.after"
o=$( STATE_DIR=$rbd; RUSER=""; rb_after_ask foo-git; echo "pid=[$RB_ASK_PID]" )
eq "restart when done: no user session, no notification, no job" "pid=[]" "$o"

# the auto-build keeps its exit code and the notification is stopped when it ends
o=$( STATE_DIR=$rbd; step_autobuild_run() { sleep 1 & RB_ASK_PID=$!; echo "$RB_ASK_PID" > "$TMPD/rb.pid"; return 4; }
     step_autobuild; echo "rc=$?" )
eq "step_autobuild: exit code of the build is kept" "rc=4" "$o"
if kill -0 "$(cat "$TMPD/rb.pid")" 2>/dev/null; then bad "step_autobuild: the notification job is stopped" "not running" "still running"; kill "$(cat "$TMPD/rb.pid")" 2>/dev/null; else ok; fi

# svc.bootdelay: no service round right after the system started
eval "$(sed -n '/^conf_bootdelay() {/,/^}/p;/^boot_wait() {/,/^}/p' src/client.sh)"
(
  CONF="$TMPD/boot.conf"; AAU_UPTIME_FILE="$TMPD/uptime"
  conf_trusted() { return 0; }
  bw() { echo "$1.50 0.00" > "$AAU_UPTIME_FILE"; printf '%b' "$2" > "$CONF"; if boot_wait; then echo "wait $BOOT_LEFT"; else echo go; fi; }
  printf '%s|%s|%s|%s|%s' "$(bw 60 '')" "$(bw 300 '')" "$(bw 60 '0\tsvc.bootdelay\n')" "$(bw 400 '10m\tsvc.bootdelay\n')" "$(bw 60 'bad\tsvc.bootdelay\n')"
) > "$TMPD/boot.out"
eq "boot delay: default, elapsed, off, custom, invalid" "wait 240|go|go|wait 200|wait 240" "$(cat "$TMPD/boot.out")"

# ---------------------------------------------------------------- command groups (aau aur status = aau --ab-status)
eval "$(sed -n '/^usage() {/,/^}/p;/^group_usage() /p;/^words_to_options() {/,/^}/p' src/client.sh)"
w2o() { words_to_options "$@" >/dev/null 2>&1 || { echo "rc=$?"; return; }; printf '%s ' "${WORDS[@]}" | sed 's/ $//'; }
eq "words: aur status"      "--ab-status foo"        "$(w2o aur status foo)"
eq "words: local remove"    "--local-remove foo"     "$(w2o local remove foo)"
eq "words: config set"      "--set a=1 b=2"          "$(w2o config set a=1 b=2)"
eq "words: config alone"    "--config"               "$(w2o config)"
eq "words: log with a number and a switch" "--log -s 3" "$(w2o log -s 3)"
eq "words: log alone"         "--log"                  "$(w2o log)"
eq "words: log show is text"  "--log 1"                "$(w2o log show)"
eq "words: log show -f"       "--log -f"               "$(w2o log show -f)"
eval "$(sed -n '/^log_cmd() {/,/^}/p' src/client.sh)"
printf '#!/bin/sh\necho logs\n' >"$TMPD/logs-bin"; chmod +x "$TMPD/logs-bin"
export LOGS_BIN=$TMPD/logs-bin
view_log() { echo "text $*"; }
export -f log_cmd view_log
eq "log: bare on a terminal opens aau-logs" "logs" "$(SHELL=/bin/bash script -qec 'bash -c log_cmd' /dev/null </dev/null | tr -d '\r')"
eq "log: with an argument it is text" "text 1" "$(SHELL=/bin/bash script -qec 'bash -c "log_cmd 1"' /dev/null </dev/null | tr -d '\r')"
eq "log: without a terminal it is text" "text " "$(log_cmd </dev/null)"
unset -f log_cmd view_log; unset LOGS_BIN
eq "words: log history"     "--history -q"           "$(w2o log history -q)"
eq "words: restart"         "--restart-services"     "$(w2o restart)"
eq "words: an option is left alone" "--ab-status x"  "$(w2o --ab-status x)"
eq "words: an unknown word is left to the usage error" "bogus" "$(w2o bogus)"
eq "words: a group alone only lists" "rc=3"          "$(w2o aur)"
eq "words: help never runs the command" "rc=3"       "$(w2o service remove --help)"
eq "words: unknown verb"    "rc=1"                   "$(w2o aur bogus)"
# every command line of --help translates to the option named beside it
while read -r _ group verb rest; do
  opt=$(grep -oE -- '--[a-z-]+( \(the menu\))? *$' <<<"$verb $rest" | cut -d' ' -f1)
  case $verb in --*|\[*) verb="" ;; esac
  case $group in aur|local|config|log|notify|service) ;; *) verb="" ;; esac
  got=$(w2o "$group" ${verb:+"$verb"}); eq "words: --help line $group $verb" "$opt" "$got"
done < <(usage | grep -E '^aau [a-z]')

# ---------------------------------------------------------------- Tab completion offers what --help lists
eval "$(cat data/completions/aau.bash)"
comp() { local COMP_WORDS=(aau "$@") COMP_CWORD=$# COMPREPLY=(); _aau; printf '%s\n' ${COMPREPLY[@]+"${COMPREPLY[@]}"} | sort | j; }
for g in aur local config log notify service; do
  want=$(usage | awk -v g="$g" '$1 == "aau" && $2 == g && $3 ~ /^[a-z[]/ { gsub(/[][]/, "", $3); print $3 }' | sort | j)
  eq "completion: actions of $g" "$want" "$(comp "$g" "")"
done
want=$(usage | awk '$1 == "aau" && $2 ~ /^[a-z]/ && / --[a-z]/ { print $2 }' | sort -u | j)
eq "completion: the first word" "$want" "$(comp "")"
for o in $(comp --); do eq "completion: $o is in --help or the dispatcher" 1 "$(grep -qE -- "(^|[ |])$o([ |)]|$)" src/client.sh && echo 1)"; done
eq "completion: no keys right after =" "" "$(comp config set pm.install =)"
eq "completion: no keys as the value"  "" "$(comp config set pm.install = n)"
eq "completion: no keys as the value of --set" "" "$(comp --set pm.install = n)"
eq "completion: aau news new" "new" "$(comp news "")"
for f in _aau aau.bash aau.fish; do eq "completion: PKGBUILD installs $f" 1 "$(grep -c "data/completions/$f " packaging/PKGBUILD)"; done
pkg_funcs() { sed -n '/^package() {/,/^}/p' "$1"; }
eq "packaging-git: package() as in packaging" "$(pkg_funcs packaging/PKGBUILD)" "$(pkg_funcs packaging-git/PKGBUILD)"
rc_is "packaging-git: the same install script" 0 cmp -s packaging/aau.install packaging-git/aau.install
