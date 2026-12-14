
usage() {
  cat <<'EOT'
aau                  run the update yourself (first run: opens the setup menu)
aau --install [30m]  install and start the service: aau-agent.service (you) + aau-run.service (root)
                     (every 1h by default; 90s, 30m, 2h, 1d; min 60s; saved to the config).
                     Run it again with a new interval to change it. ./deploy.sh restarts the agent.
aau --remove         stop and remove the service (the binary and your config stay)
aau --agent          what aau-agent.service runs (user): starts aau-run.service (the root part, it runs the AUR check), AUR/Flatpak, notifies
aau --config         menu: choose what aau answers for every question
aau --defaults       write the recommended defaults, no menu
aau --list           show every question with its current setting
aau --get KEY / --set KEY=VALUE / --diff   read, change or compare the config without the menu (see: aau-config --help)
aau --undescribed    list questions that still have no description (should be none)
aau --log [-s|-m] [-k] [-f] [N]  open the N-th newest run log (default 1) in a pager;
                     -s service, -m manual runs, -k kept logs (runs with problems), -f follow live
aau --history [-q] [N]   one line per run (last 30); -q hides runs where nothing happened
aau --warnings [-a] [N]  short log: last warnings/errors/stops, repeats merged (-a = every one)
aau --refused [N]    what the AUR auto-build refused and why (each refusal also sends its own critical notification)
aau --notify-test    send a test notification with the buttons (show logs, run update)
aau --doctor         check the installation: files, programs, config, service, last runs (alias: --status)
aau --plan [--manual]  what a run would do now: updates, AUR check, where it would stop; installs nothing
aau --rollback [-n] [N]  undo the N-th newest pacman transaction (-n = only show the plan): old versions come back from
                     the package cache, what it installed is removed, what it removed is reinstalled (cache, else repositories)
aau --check          self-test of the rule order only (not of the expect run)
aau --aurck [-v] [pkg]  the built-in AUR check by hand (it also runs before every update; AAU_AURCK=0 skips it)
one run now:         systemctl start aau-run.service (as you; log: aau --log -s)
aau --version        version of aau, aau-root and aau-config as installed (differences = partial install)
aau --help           this text

How the two fit together: there is ONE config (/etc/aau/aau.conf, root-owned; saving it asks for sudo).
         The service installs what the config allows (yes/no/skip/all). The moment it meets
         "ask", a warning/error, or new Arch news it STOPS (exit 3) and notifies you. Then you
         run "aau": the same steps, the same config, and now you answer the "ask" questions.
         The service installs on its own because "Install the packages" (pm.install) defaults to yes.
Actions: yes  answer yes automatically
         no   answer no automatically
         ask  you answer (service: stops and waits for you)
         (pacnew: "yes" = answers yes, then you keep the keyboard (Ctrl-] = back); AUR review: "yes" = you
          answer it and read the diff in the pager. In the service both stop it)
         skip press Enter for you (list questions only)
Output:  empty lines are removed (AAU_SQUEEZE=0 aau keeps them)
Summary: warnings/errors listed again at the end (menu option; AAU_SUMMARY=1 aau)
Logs:    ~/.local/state/aau/ (service: /var/lib/aau/), private, the 10 newest runs plus everything from the last 3 days (AAU_LOG_DAYS)
         Runs with a warning/error/exit != 0 are also kept in keep/ (30 newest). The service logs are
         group-readable (your group); if not, --log/--history/--warnings fall back to sudo.
AUR:     the service never builds AUR packages (paru needs your sudo and your review): it reports
         "N AUR updates waiting": run "aau" to review and build them. pr.review=yy works in manual runs only.
         With nothing to update a run ends at once (AAU_AUTO_HOUSEKEEPING=1 = still check
         orphans / cache / pacnew); silence longer than AAU_AUTO_IDLE seconds (1200) stops it.
         Exception: with "Auto-build AUR updates" = yes the service builds the AUR updates of the allowlisted
         packages itself (user aau-build, no network while compiling, no review by you): see aau --config.
AUR off: "AUR support" = no (General tab of aau --config) switches AUR off completely, in the service and in manual runs: no paru, no auto-build, no AUR check, no "AUR updates waiting" notice, and every AUR entry leaves the menu.
         "AUR updates" (Manual / Service tab) switches AUR off for one mode only. chaotic-aur packages are a
         separate source: they are still checked, see "Check chaotic-aur packages").
Notify:  AAU_NOTIFY=1 (default) tells about updates, notices, stops and errors; =all also "up to
         date"; =0 off. An identical notice is repeated at most every AAU_NOTIFY_REPEAT seconds
         (86400). notify-send goes to the session bus of the user (AAU_AUR_USER / SUDO_USER).
         Buttons (when the notification daemon supports actions): "Show logs" (aau-logs) on every report,
         "Run update" (aau in a terminal) only when something waits for you. Terminal: the first of foot, kitty,
         alacritty, wezterm, konsole, gnome-terminal, xterm, or AAU_TERMINAL="foot --app-id aau".
         AAU_NOTIFY_ACTIONS=0 = no buttons; aau --notify-test sends a test notification.
Security: the service runs as root, so: the config lives in /etc/aau, root-owned (the service refuses it
         otherwise; saving it asks for sudo); PGP key import, HoldPkg, IgnorePkg, corrupt-file delete stop it unless YOU set yes/no in the config; unknown
         questions not in the config always stop it; root ignores the caller's PATH;
         the unit is sandboxed as far as a package manager allows (systemd-analyze security
         aau-run.service). The service never builds AUR packages through paru. The only exception is the opt-in
         AUR auto-build (off by default): it builds allowlisted packages WITHOUT your review, behind the gates
         described under AUR: (maintainer, source host, .install, cooldown, aur-scan, package checks).
Other:   AAU_DEVEL=1 includes AUR -git/-svn packages, AAU_NEWS_NUM=5 sets how many news are
         listed, AAU_DIFFPROG="nvim -d" sets the pacdiff program, AAU_KEEP_SUDO=0 stops the
         ticket refresh when aau runs as root, AAU_DL_STALE_MIN=1440 sets the age (minutes) after
         which a pacman download-XXXXXX directory left in the cache counts as stale
Exit:    0 ok, 1 a step failed, 2 finished with warnings, 3 stopped (needs you)
EOT
}


# the interval from the root-owned config (only if the config is trusted and the value valid):
# sets CONF_EVERY (falls back to $1) and CONF_EVERY_BAD (the invalid value found, else empty)
conf_every() {
  local v
  CONF_EVERY=$1; CONF_EVERY_BAD=""
  conf_trusted || return 0
  v=$(awk -F'\t' '$2 == "svc.every" { print $1 }' "$CONF" 2>/dev/null | tail -n 1)
  v=${v//[[:space:]]/}
  [ -n "$v" ] || return 0
  if valid_interval "$v"; then CONF_EVERY=$v; else CONF_EVERY_BAD=$v; fi
  return 0
}


root_trusted_file() {
  local o m
  o=$(stat -c %u -- "$1" 2>/dev/null) && m=$(stat -c %a -- "$1" 2>/dev/null) || return 1
  [ "$o" = 0 ] && [ $(( 8#$m & 022 )) -eq 0 ]
}

# aau --install [interval]: the split setup
#   /usr/local/bin/aau                   client + agent (normal user)
#   /usr/local/lib/aau/aau-root          the root part (built by deploy.sh)
#   aau-run.service   root, oneshot      aau-agent.service   normal user, long running
#   polkit rule: that user may START aau-run.service, nothing else
install_service() {
  local u g uid every=${EVERY:-${AAU_AUTO_INTERVAL:-1h}} secs pi d
  command -v systemctl >/dev/null 2>&1 || { echo "aau: systemd not found" >&2; return 1; }
  for d in expect checkupdates; do
    command -v "$d" >/dev/null 2>&1 || { echo "aau: '$d' is missing (sudo pacman -S expect pacman-contrib)" >&2; return 1; }
  done
  [ -d /etc/polkit-1/rules.d ] || {
    echo "aau: polkit is missing (sudo pacman -S polkit): the agent needs it to start aau-run.service" >&2
    return 1
  }
  if [ "$(id -u)" = 0 ]; then u=$RUSER; else u=$(id -un); fi
  [ -n "$u" ] && [ "$u" != root ] || {
    echo "aau: the service runs for a normal user: use 'aau --install' as that user (or sudo aau --install)," >&2
    echo "     or set AAU_AUR_USER=name" >&2
    return 1
  }
  uid=$(id -u "$u"); g=${AAU_LOG_GROUP:-$(id -gn "$u")}
  getent group "$g" >/dev/null || { echo "aau: unknown group: $g" >&2; return 1; }
  if [ -n "$(getent group "$g" | cut -d: -f4)" ]; then
    echo "aau: note: group '$g' has other members: they can read the aau logs in /var/lib/aau." >&2
    echo "     a group of its own: sudo groupadd -f aau && sudo usermod -aG aau $u, then: AAU_LOG_GROUP=aau aau --install" >&2
  fi
  secs=$(parse_interval "$every") || { echo "aau: bad interval '$every' (use e.g. 90s, 30m, 2h, 1d)" >&2; return 1; }
  [ "$secs" -ge 60 ] || { echo "aau: the interval must be at least 60s" >&2; return 1; }

  # the config lives in /etc/aau (root-owned)
  load_catalog; collect_extras
  if ! conf_exists; then
    detect_defaults
    save_config || { echo "aau: could not write $CONF" >&2; return 1; }
    echo "Created $CONF with the recommended defaults (change it with: aau --config)"
    [ -z "$DETECTED" ] || echo "  switched on because they were found here: $DETECTED"
  fi
  load_config
  local ei; ei=$(idx_of svc.every)
  if [ "$ei" -ge 0 ]; then
    if [ -n "$EVERY" ]; then
      valid_interval "$EVERY" || { echo "aau: bad interval '$EVERY' (use e.g. 90s, 30m, 2h, 1d; at least 60s)" >&2; return 1; }
      if [ "${V[ei]}" != "$EVERY" ]; then
        V[ei]=$EVERY
        save_config || { echo "aau: could not write $CONF" >&2; return 1; }
        echo "Interval $EVERY saved to $CONF"
      fi
    else
      every=${V[ei]}
    fi
  fi
  pi=$(idx_of pm.install)
  if [ "${V[pi]}" != yes ]; then
    echo "aau: note: 'Install the packages' (pm.install) is '${V[pi]}': the service will stop and notify you" >&2
    echo "     instead of installing. Set it to yes in 'aau --config' if it should install on its own." >&2
  fi

  # what root runs must belong to root and be unwritable for others
  for d in "$INSTALL_BIN" "$ROOT_BIN" "${ROOT_BIN%/*}" /usr/local/bin /usr/local/lib; do
    [ -e "$d" ] && root_trusted_file "$d" || {
      echo "aau: $d must exist, be owned by root and not be writable by others." >&2
      echo "     deploy:  ./deploy.sh   (builds aau-root and installs both files)" >&2
      return 1
    }
  done
  [ -x "$ROOT_BIN" ] || { echo "aau: $ROOT_BIN is not executable" >&2; return 1; }

  # Arch news: on the FIRST install mark everything published so far as seen, so the first round does not stop
  # with "needs you" on news from before aau existed; only newer news stops it. An existing file is never touched.
  if [ ! -e "$NEWS_LAST" ] && [ ! -L "$NEWS_LAST" ]; then
    if date +%s | as_root tee -- "$NEWS_LAST" >/dev/null && as_root chmod 644 -- "$NEWS_LAST"; then
      echo "Arch news published before now are marked as seen (only newer ones will stop the service)"
    else
      echo "aau: could not create $NEWS_LAST: the first round may stop on old Arch news" >&2
    fi
  fi

  # state dir: root writes, the user's group reads (setgid keeps the group on new files)
  as_root install -d -m 2750 -o root -g "$g" /var/lib/aau || return 1
  as_root chgrp -R "$g" /var/lib/aau 2>/dev/null
  as_root chmod -R g+rX /var/lib/aau 2>/dev/null
  as_root chmod 2750 /var/lib/aau

  # AUR auto-build (only used when "Auto-build AUR updates" = yes): unprivileged build user, root-owned state
  as_root install -d -m 755 /etc/sysusers.d || return 1
  printf 'u aau-build - "aau AUR builder" /var/cache/aau-build /usr/bin/nologin\n' \
    | as_root tee /etc/sysusers.d/aau-build.conf >/dev/null || return 1
  as_root systemd-sysusers /etc/sysusers.d/aau-build.conf || return 1
  as_root install -d -m 700 -o aau-build -g aau-build /var/cache/aau-build /var/cache/aau-build/src /var/cache/aau-build/out || return 1
  as_root install -d -m 700 -o root -g root /var/lib/aau/aur /var/lib/aau/pkgs || return 1

  # the old single unit goes
  if [ -f "$UNIT" ]; then
    as_root systemctl disable --now aau.service 2>/dev/null
    as_root rm -f -- "$UNIT"
    echo "Removed the old $UNIT"
  fi

  as_root tee "$RUN_UNIT" >/dev/null <<EOT || return 1
[Unit]
Description=aau root part (one update run, started by aau-agent.service)
Wants=network-online.target
After=network-online.target

[Service]
Type=oneshot
TimeoutStartSec=infinity
Environment=AAU_AUR_USER=$u
Environment=AAU_PART=root
Environment=TERM=dumb
Environment=PATH=/usr/local/sbin:/usr/local/bin:/usr/bin
ExecStart=$ROOT_BIN --auto --once
# exit 2 (warnings) and 3 (stopped, needs you) are reported by aau itself, not as a failed unit
SuccessExitStatus=2 3 75
# hardening (check: systemd-analyze security aau-run.service). If a package hook ever breaks,
# relax with: systemctl edit aau-run.service  ->  [Service] NoNewPrivileges=no / ProtectHome=no
NoNewPrivileges=yes
ProtectHome=yes
PrivateTmp=yes
ProtectHostname=yes
ProtectKernelLogs=yes
LockPersonality=yes
RestrictRealtime=yes
RestrictAddressFamilies=AF_UNIX AF_INET AF_INET6 AF_NETLINK
ProtectKernelTunables=yes
ProtectControlGroups=yes
SystemCallArchitectures=native
UMask=0077
# no RestrictNamespaces: pacman sandboxes hooks (snap-pac...) with unshare(CLONE_NEWNET) and refuses to run them otherwise
CapabilityBoundingSet=~CAP_SYS_TIME CAP_SYS_PACCT CAP_WAKE_ALARM CAP_BLOCK_SUSPEND CAP_SYS_MODULE CAP_BPF CAP_SYS_TTY_CONFIG CAP_NET_ADMIN CAP_NET_RAW CAP_NET_BROADCAST CAP_AUDIT_CONTROL CAP_AUDIT_READ CAP_AUDIT_WRITE CAP_MAC_ADMIN CAP_MAC_OVERRIDE CAP_LEASE CAP_NET_BIND_SERVICE CAP_SYS_BOOT CAP_IPC_LOCK CAP_LINUX_IMMUTABLE
SystemCallFilter=~@clock @cpu-emulation @debug @module @obsolete @raw-io @reboot @swap
SystemCallErrorNumber=EPERM
EOT
  as_root tee "$AGENT_UNIT" >/dev/null <<EOT || return 1
[Unit]
Description=aau agent (AUR/Flatpak, notifications; starts aau-run.service)
Wants=network-online.target
After=network-online.target user@$uid.service

[Service]
Type=simple
User=$u
Environment=XDG_RUNTIME_DIR=/run/user/$uid
Environment=DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/$uid/bus
Environment=TERM=dumb
Environment=PATH=/usr/local/bin:/usr/bin
ExecStart=$INSTALL_BIN --agent --every $every
Restart=on-failure
RestartSec=120
# the agent only runs paru -Qua / flatpak as you (the service never builds AUR): no new privileges needed.
# If something breaks (flatpak/bwrap), remove this line or: systemctl edit aau-agent.service
NoNewPrivileges=yes
PrivateTmp=yes
ProtectHostname=yes
ProtectKernelLogs=yes
LockPersonality=yes
RestrictRealtime=yes
ProtectKernelTunables=yes
ProtectControlGroups=yes
ProtectKernelModules=yes
SystemCallArchitectures=native

[Install]
WantedBy=multi-user.target
EOT
  as_root tee "$RULE_FILE" >/dev/null <<EOT || return 1
// aau: $u may START aau-run.service (nothing else: no stop, no restart, no other unit)
polkit.addRule(function(action, subject) {
    if (action.id == "org.freedesktop.systemd1.manage-units" &&
        action.lookup("unit") == "aau-run.service" &&
        action.lookup("verb") == "start" &&
        subject.user == "$u") {
        return polkit.Result.YES;
    }
});
EOT
  as_root chmod 644 "$RUN_UNIT" "$AGENT_UNIT" "$RULE_FILE"
  # lock file shared by the service and your manual runs (created at boot, readable for everyone)
  printf 'f /run/aau.lock 0640 root %s -\n' "$g" | as_root tee /etc/tmpfiles.d/aau.conf >/dev/null \
    && as_root systemd-tmpfiles --create /etc/tmpfiles.d/aau.conf
  as_root systemctl daemon-reload || return 1
  as_root systemctl enable aau-agent.service || return 1
  as_root systemctl restart aau-agent.service || return 1
  echo "Installed (user: $u, group of the logs: $g, every $every):"
  echo "  $INSTALL_BIN   $ROOT_BIN"
  echo "  $RUN_UNIT   $AGENT_UNIT   $RULE_FILE"
  echo "  status:  systemctl status aau-agent.service     logs: aau --log -s / aau --history"
  echo "  one run by hand:  systemctl start aau-run.service   (as you: polkit allows exactly this)"
  echo "  when it notifies 'needs you': run  aau"
}

# aau --remove: the units and the polkit rule go; the programs, config and logs stay
remove_service() {
  command -v systemctl >/dev/null 2>&1 || { echo "aau: systemd not found" >&2; return 1; }
  as_root systemctl disable --now aau-agent.service 2>/dev/null || true
  as_root systemctl disable --now aau.service 2>/dev/null || true
  as_root systemctl stop aau-run.service 2>/dev/null || true
  as_root rm -f -- "$AGENT_UNIT" "$RUN_UNIT" "$UNIT" "$RULE_FILE" /etc/tmpfiles.d/aau.conf || return 1
  as_root systemctl daemon-reload
  echo "Removed: aau-agent.service, aau-run.service, the polkit rule (kept: $INSTALL_BIN, $ROOT_BIN, $CONF)"
  echo "  remove the programs too:  sudo rm -r $INSTALL_BIN /usr/local/lib/aau"
  echo "  AUR auto-build leftovers: sudo rm /etc/sysusers.d/aau-build.conf; sudo userdel aau-build; sudo rm -r /var/cache/aau-build /var/lib/aau"
}

# notify-send reads markup (<b>, <a href>): text that came from pacman or the network is shown as plain text
esc_markup() { printf '%s' "$1" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g'; }

# notify-send on the session bus of the normal user (the service runs as root).
# 0 = delivered (or no notify-send at all), 1 = no session bus yet / notify-send failed
notify_send() {
  command -v notify-send >/dev/null 2>&1 || return 0
  local rc
  [ -S "/run/user/$RUID/bus" ] || return 1
  if [ "$(id -u)" = 0 ] && [ -n "$RUSER" ]; then
    runuser -u "$RUSER" -- env HOME="$RHOME" XDG_RUNTIME_DIR="/run/user/$RUID" \
      DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$RUID/bus" notify-send "$@" 2>/dev/null
  else
    notify-send "$@" 2>/dev/null
  fi
  rc=$?
  return $rc
}

# "Updated N <what> package(s)" plus the names, when they fit in a notification
# (AAU_NOTIFY_LIST_MAX characters, default 160); too many -> only the count
aau_line() { # count names what
  if [ -n "$2" ] && [ "${#2}" -le "${AAU_NOTIFY_LIST_MAX:-160}" ]; then
    printf 'Updated %s %s package(s): %s' "$1" "$3" "$2"
  else
    printf 'Updated %s %s package(s)' "$1" "$3"
  fi
}

# Does the notification daemon on the user's session bus offer buttons (actions)? 0 = yes.
# Buttons need a normal user (the agent), libnotify with --action and gdbus to ask the daemon.
notify_has_actions() {
  local caps
  [ "$(id -u)" != 0 ] || return 1
  [ "${AAU_NOTIFY_ACTIONS:-1}" != 0 ] || return 1
  command -v gdbus >/dev/null 2>&1 && command -v notify-send >/dev/null 2>&1 || return 1
  caps=$(notify-send --help 2>&1)
  grep -q -- '--action' <<<"$caps" || return 1
  [ -S "/run/user/$RUID/bus" ] || return 1
  caps=$(timeout 5 gdbus call --session --dest org.freedesktop.Notifications \
    --object-path /org/freedesktop/Notifications --method org.freedesktop.Notifications.GetCapabilities \
    2>/dev/null </dev/null) || return 1
  case "$caps" in *"'actions'"*) return 0 ;; esac
  return 1
}

# The graphical session of the user (the agent service does not have it) -> GUI_ENV (NAME=value ...)
gui_env() {
  local v s
  GUI_ENV=()
  while IFS= read -r v; do
    case "$v" in WAYLAND_DISPLAY=*|DISPLAY=*|XDG_SESSION_TYPE=*|XAUTHORITY=*) GUI_ENV+=("$v") ;; esac
  done < <(systemctl --user show-environment 2>/dev/null)
  case " ${GUI_ENV[*]-} " in
    *" WAYLAND_DISPLAY="*) ;;
    *) for s in "/run/user/$RUID"/wayland-[0-9]*; do
         [ -S "$s" ] && { GUI_ENV+=("WAYLAND_DISPLAY=${s##*/}"); break; }
       done ;;
  esac
  return 0
}

# Run a command in a terminal window. It is started by the USER manager (systemd-run --user), not as a child of
# the agent: the agent unit has NoNewPrivileges=yes, which would break sudo inside the window.
launch_gui() { # command...
  local term e
  local -a sargs=()
  term=$(find_terminal) || { printf '%s aau --agent: no terminal emulator found (set AAU_TERMINAL)\n' "$(date '+%F %T')"; return 1; }
  term_argv "$term" "$@"
  gui_env
  for e in "${GUI_ENV[@]}"; do sargs+=(-E "$e"); done
  systemd-run --user --collect --quiet --description="aau: notification button" "${sargs[@]}" -- "${TERM_ARGV[@]}" \
    || printf '%s aau --agent: could not start %s\n' "$(date '+%F %T')" "$term"
  return 0
}

# Shows a notification with buttons and WAITS for the answer, so it runs in the background (notify-send
# prints the name of the pressed button; closing the notification prints nothing). The wait is limited (12 h).
notify_wait_action() { # notify-send options, -A buttons, -- title body
  local out c w=${AAU_NOTIFY_WAIT:-43200}
  [[ $w =~ ^[0-9]+$ ]] || w=43200
  out=$(timeout "$w" notify-send "$@" 2>/dev/null </dev/null)
  c=$(printf '%s\n' "$out" | head -n 1 | tr -cd 'a-z')
  case "$c" in
    logs)   launch_gui /usr/local/bin/aau-logs ;;
    update) launch_gui bash -c '"$1"; printf "\n"; read -r -p "aau finished: Enter closes this window " _' _ "$INSTALL_BIN" ;;
  esac
  return 0
}

# aau --notify-test: a test notification with the same buttons as a real report
notify_test() {
  local -a nargs=(-u normal -a aau -i dialog-information) aa=(-A "logs=Show logs" -A "update=Run update")
  if ! notify_has_actions; then
    echo "aau: no buttons here (daemon without actions, no gdbus, old libnotify, or AAU_NOTIFY_ACTIONS=0): notifications stay plain"
    notify_send "${nargs[@]}" -- "aau: test" "A plain notification: no buttons available."
    return 0
  fi
  echo "aau: test notification sent: press a button (waits up to 5 min)"
  AAU_NOTIFY_WAIT=300 notify_wait_action "${nargs[@]}" "${aa[@]}" -- "aau: test" "Buttons: Show logs, Run update"
}

# after a --auto run: build the message from the status file and send it
auto_notify() {
  local rc=$1 mode=${AAU_NOTIFY:-1} urg=normal title body="" v w stop aau=0 now key lh="" le=0 f
  local -a NL=()
  [ "$mode" = 0 ] && return 0
  refusal_notify
  v=$(st_get repo_updated);    [ -n "$v" ] && { NL+=("$(aau_line "$v" "$(st_get repo_names)" repo)"); aau=1; }
  v=$(st_get aur_updated);     [ -n "$v" ] && { NL+=("$(aau_line "$v" "$(st_get aur_names)" AUR)"); aau=1; }
  v=$(st_get flatpak_updated); [ -n "$v" ] && { NL+=("$(aau_line "$v" "$(st_get flatpak_names)" Flatpak)"); aau=1; }
  v=$(st_get aur_pending);     [ -n "$v" ] && NL+=("$v AUR update(s) waiting: run 'aau' to review and build them")
  v=$(st_get aur_note);        [ -n "$v" ] && NL+=("$v")
  v=$(st_get held);            [ -n "$v" ] && NL+=("Held back, not verified by the AUR check: $v")
  [ "$(st_get reboot)" = 1 ] && NL+=("Reboot needed: a newer kernel is installed")
  v=$(st_get reboot_hint); [ -n "$v" ] && [ "$(st_get reboot)" != 1 ] && NL+=("Reboot recommended: updated $v")
  v=$(st_get restarted);       [ -n "$v" ] && NL+=("Restarted service(s): $v")
  v=$(st_get stale);           [ -n "$v" ] && NL+=("Service(s) still running old code: $v")
  v=$(st_get orphans);         [ -n "$v" ] && NL+=("$v orphan package(s) left: run 'aau' to remove them")
  v=$(st_get pacnew);          [ -n "$v" ] && NL+=("$v .pacnew/.pacsave file(s) to review: run 'aau'")
  v=$(st_get rebuild); [ -n "$v" ] && NL+=("$v AUR package(s) linked against changed libraries, rebuild: $(st_get rebuild_names | cut -c1-120)")
  v=$(st_get failed_units); [ -n "$v" ] && NL+=("Service(s) failed during the update: ${v:0:150}")
  local nw=0 maxw=${AAU_NOTIFY_WARN_MAX:-4}
  while IFS= read -r w; do
    [ -n "$w" ] || continue
    nw=$((nw + 1))
    [ "$nw" -le "$maxw" ] && NL+=("⚠ ${w:0:200}")
  done < <(st_all warn | awk '!seen[$0]++')
  [ "$nw" -gt "$maxw" ] && NL+=("… and $((nw - maxw)) more warning(s): aau --warnings")
  stop=$(st_get stop)
  case "$rc" in
    0) title="aau: system updated"; [ "$aau" = 1 ] || title="aau: notice" ;;
    2) title="aau: updated, with warnings" ;;
    3) title="aau: needs you"; urg=critical
       case "$stop" in
         *"Select the news"*) NL=("New Arch Linux news: read them with 'aau' (updates wait until then)" "${NL[@]}") ;;
         *) NL=("Stopped: ${stop:0:200} - run 'aau'" "${NL[@]}") ;;
       esac ;;
    *) title="aau: failed (exit $rc)"; urg=critical
       [ -n "$stop" ] && NL=("Stopped: ${stop:0:200}" "${NL[@]}") ;;
  esac
  [ "$rc" != 0 ] && NL+=("Details: aau --log")
  if [ "${#NL[@]}" -eq 0 ]; then
    [ "$mode" = all ] || return 0
    title="aau: up to date"; NL=("No updates available")
  fi
  for w in "${NL[@]}"; do body+="${body:+$'\n'}$w"; done
  printf '%s [%s] %s\n%s\n' "$(date '+%F %T')" "$urg" "$title" "$body"
  # an identical notice (not an update report) is not repeated within AAU_NOTIFY_REPEAT seconds
  if [ "$aau" = 0 ]; then
    f="$STATE_DIR/notify.last"; now=$(date +%s)
    key=$(printf '%s\n%s' "$title" "$body" | sha1sum | cut -d' ' -f1)
    [ -f "$f" ] && read -r lh le < "$f"
    if [ "$lh" = "$key" ] && [ $((now - ${le:-0})) -lt "${AAU_NOTIFY_REPEAT:-86400}" ]; then return 0; fi
  fi
  local ico=software-update-available
  case "$rc" in
    0) [ "$aau" = 1 ] || ico=dialog-information
       [ "$(st_get reboot)" = 1 ] && ico=system-reboot
       [ "$title" = "aau: up to date" ] && ico=emblem-default ;;
    2) ico=dialog-warning ;;
    3) ico=dialog-question ;;
    *) ico=dialog-error ;;
  esac
  [ -n "${AAU_NOTIFY_ICON:-}" ] && ico=$AAU_NOTIFY_ICON
  local sent=0 etitle ebody k a need=0
  local -a nargs=(-u "$urg" -a aau) acts=() aa=()
  etitle=$(esc_markup "$title"); ebody=$(esc_markup "$body")
  [ "${AAU_NOTIFY_ICONS:-1}" = 0 ] || nargs+=(-i "$ico")
  # buttons: the logs on every report; a manual run only when something waits for you
  [ "$rc" = 3 ] && need=1
  for k in aur_pending orphans pacnew; do [ -n "$(st_get "$k")" ] && need=1; done
  [ "$title" = "aau: up to date" ] || acts+=("logs=Show logs")
  [ "$need" = 0 ] || acts+=("update=Run update")
  if [ "${#acts[@]}" -gt 0 ] && notify_has_actions; then
    for a in "${acts[@]}"; do aa+=(-A "$a"); done
    notify_wait_action "${nargs[@]}" "${aa[@]}" -- "$etitle" "$ebody" &
    sent=1
  else
    notify_send "${nargs[@]}" -- "$etitle" "$ebody" && sent=1
  fi
  # remember the notice only once it was really delivered (else it is retried next round)
  if [ "$sent" = 1 ] && [ "$aau" = 0 ]; then printf '%s %s\n' "$key" "$now" > "$f"; fi
  [ "$sent" = 1 ] || printf '%s aau: notification not delivered (no session bus yet?)\n' "$(date '+%F %T')"
  return 0
}



# wait until DNS answers (right after a wake-up the network needs a moment); 0 = network is up
wait_net() {
  local max=${1:-120} t=0 host=${AAU_NET_HOST:-archlinux.org}
  while :; do
    getent hosts "$host" >/dev/null 2>&1 && return 0
    [ "$t" -ge "$max" ] && return 1
    sleep 5; t=$((t + 5))
  done
}

# file $1 from the manual state dir and from the service dir (root only: read through sudo)
read_state_file() {
  local d seen=""
  for d in "$USER_STATE" "$SVC_STATE"; do
    [ "$d" = "$seen" ] && continue
    seen=$d
    if [ -r "$d/$1" ]; then cat -- "$d/$1"
    elif [ -d "$d" ] && [ ! -x "$d" ]; then as_root cat -- "$d/$1" 2>/dev/null
    fi
  done
}

# "epoch<TAB>path" of the run logs in $1 (or $1/$2)
list_logs() {
  local base=$1 dir=$1${2:+/$2}
  [ -d "$base" ] || return 0
  if [ -x "$base" ] && [ -r "$base" ]; then
    find "$dir" -maxdepth 1 -name 'aau-*.log' -printf '%T@\t%p\n' 2>/dev/null
  else
    as_root find "$dir" -maxdepth 1 -name 'aau-*.log' -printf '%T@\t%p\n' 2>/dev/null
  fi
}

# terminal output -> readable text: \r overwrites, cursor codes removed, colors (SGR) kept for less -R
log_clean() { LC_ALL=C sed -E 's/\r$//; s/.*\r//; s/\x1b\][^\x07]*(\x07|\x1b\\)//g; s/\x1b\[[0-9;?]*[A-Za-ln-z]//g; /^spawn .* --core$/d'; }

# aau --log [-s|-m] [-k] [-f] [N]
view_log() {
  local src=all keep=0 follow=0 n=1 a sub="" lines="" f
  for a in "$@"; do
    case "$a" in
      -s|--service) src=svc ;;
      -m|--manual)  src=user ;;
      -k|--keep)    keep=1 ;;
      -f|--follow)  follow=1 ;;
      ''|*[!0-9]*)  echo "usage: aau --log [-s|-m] [-k] [-f] [N]" >&2; return 1 ;;
      *)            n=$a ;;
    esac
  done
  [ "$n" -ge 1 ] || n=1
  [ "$keep" = 1 ] && sub=keep
  [ "$src" != svc ] && lines+=$(list_logs "$USER_STATE" "$sub")$'\n'
  [ "$src" != user ] && [ "$SVC_STATE" != "$USER_STATE" ] && lines+=$(list_logs "$SVC_STATE" "$sub")$'\n'
  f=$(printf '%s' "$lines" | grep . | LC_ALL=C sort -t$'\t' -k1,1nr | sed -n "${n}p" | cut -f2-)
  [ -n "$f" ] || { echo "aau: no log found (-k = kept logs; the service logs need sudo)" >&2; return 1; }
  echo "aau: $f" >&2
  if [ "$follow" = 1 ]; then
    if [ -r "$f" ]; then tail -n 60 -f -- "$f"; else as_root tail -n 60 -f -- "$f"; fi | log_clean
    return 0
  fi
  local txt rows
  if [ -r "$f" ]; then txt=$(cat -- "$f"); else txt=$(as_root cat -- "$f"); fi
  txt=$(printf '%s\n' "$txt" | log_clean)
  rows=$(tput lines 2>/dev/null || echo 24)
  if [ -t 1 ] && command -v less >/dev/null 2>&1 \
     && [ "$(printf '%s\n' "$txt" | wc -l)" -ge "$((rows - 1))" ]; then
    printf '%s\n' "$txt" | less -R +G
  else
    printf '%s\n' "$txt"
  fi
}

# aau --history [-q] [N]
show_history() {
  local n=30 quiet=0 a data d m rc r au fp w s l c
  for a in "$@"; do
    case "$a" in
      -q|--quiet) quiet=1 ;;
      ''|*[!0-9]*) echo "usage: aau --history [-q] [N]" >&2; return 1 ;;
      *) n=$a ;;
    esac
  done
  setup_colors
  data=$(read_state_file history.log | LC_ALL=C sort -t$'\t' -k1,1)
  [ "$quiet" = 1 ] && data=$(printf '%s\n' "$data" | awk -F'\t' '!($3==0&&$4==0&&$5==0&&$6==0&&$7==0&&$8=="-")')
  [ -n "$data" ] || { echo "No history yet (it is written at the end of every run)."; return 0; }
  printf '%s%-19s  %-7s  %-4s  %4s %4s %4s  %4s  %s%s\n' "$DIM" DATE MODE EXIT REPO AUR FP WARN "STOPPED / NOTE" "$R"
  while IFS=$'\t' read -r d m rc r au fp w s l; do
    c=$GRN
    if [ "$rc" = 0 ] && [ "$r$au$fp$w" = 0000 ] && [ "$s" = - ]; then c=$DIM
    elif [ "$rc" = 2 ]; then c=$YEL
    elif [ "$rc" != 0 ]; then c=$RED; fi
    [ "$s" = - ] && s=""
    printf '%s%-19s  %-7s  %-4s  %4s %4s %4s  %4s  %s%s\n' "$c" "$d" "$m" "$rc" "$r" "$au" "$fp" "$w" "$s" "$R"
  done < <(printf '%s\n' "$data" | tail -n "$n")
  echo "${DIM}exit: 0 ok · 1 a step failed · 2 finished with warnings · 3 stopped (needs you)   |   details: aau --log [-k]${R}"
}

# aau --warnings [-a] [N]   (identical repeats are merged unless -a)
show_warnings() {
  local n=20 all=0 a data rows d m rc cnt first t c extra
  for a in "$@"; do
    case "$a" in
      -a|--all) all=1 ;;
      ''|*[!0-9]*) echo "usage: aau --warnings [-a] [N]" >&2; return 1 ;;
      *) n=$a ;;
    esac
  done
  setup_colors
  data=$(read_state_file warnings.log | LC_ALL=C sort -t$'\t' -k1,1)
  [ -n "$data" ] || { echo "No warnings or errors recorded. Good."; return 0; }
  if [ "$all" = 1 ]; then
    rows=$(printf '%s\n' "$data" | awk -F'\t' '{ print $1 "\t" $2 "\t" $3 "\t1\t" $1 "\t" $5 }')
  else
    rows=$(printf '%s\n' "$data" | awk -F'\t' '
      { k = $2 "|" $5; if (!(k in c)) first[k] = $1; c[k]++; last[k] = $1; mode[k] = $2; rc[k] = $3; txt[k] = $5 }
      END { for (k in c) printf "%s\t%s\t%s\t%d\t%s\t%s\n", last[k], mode[k], rc[k], c[k], first[k], txt[k] }' \
      | LC_ALL=C sort -t$'\t' -k1,1)
  fi
  while IFS=$'\t' read -r d m rc cnt first t; do
    case "$t" in
      *ERROR*|*[Ee]rror*|*błąd*|STOP:*|"exit code"*) c=$RED ;;
      *) c=$YEL ;;
    esac
    extra=""; [ "$cnt" -gt 1 ] && extra="  ${DIM}(×$cnt, since $first)${R}"
    printf '%s%s  %-7s%s  %s%s%s%s\n' "$DIM" "$d" "$m" "$R" "$c" "$t" "$R" "$extra"
  done < <(printf '%s\n' "$rows" | tail -n "$n")
  echo "${DIM}full log of a run: aau --log -k${R}"
}



# ============================================================ refused AUR auto-builds
# A package the auto-build REFUSED on security grounds is not a routine event: it gets its own critical
# notification that stays on screen (not merged into the round report, not hidden by the "identical notice" rule
# of the main one). While the list is unchanged it is repeated at most every AAU_NOTIFY_REPEAT seconds (86400).
refusal_notify() {
  local f="$STATE_DIR/notify.refused" now key lh="" le=0 body="" n=0 max=${AAU_NOTIFY_WARN_MAX:-4} l
  local -a RL=()
  mapfile -t RL < <(st_all ab_refused | awk '!seen[$0]++')
  [ "${#RL[@]}" -gt 0 ] || return 0
  for l in "${RL[@]}"; do
    n=$((n + 1))
    [ "$n" -le "$max" ] && body+="${body:+$'\n'}⛔ ${l:0:300}"
  done
  [ "$n" -gt "$max" ] && body+=$'\n'"… and $((n - max)) more: aau --refused"
  body+=$'\n'"NOT installed. Review the package, then update it with 'aau' or take it off the allowlist. Details: aau --refused"
  printf '%s [critical] aau: AUR auto-build REFUSED (%s)\n%s\n' "$(date '+%F %T')" "$n" "$body"
  now=$(date +%s)
  key=$(printf '%s' "${RL[*]}" | sha1sum | cut -d' ' -f1)
  [ -f "$f" ] && read -r lh le < "$f"
  if [ "$lh" = "$key" ] && [ $((now - ${le:-0})) -lt "${AAU_NOTIFY_REPEAT:-86400}" ]; then return 0; fi
  if notify_send -u critical -t 0 -a aau -i dialog-warning -- "$(esc_markup "aau: ⛔ AUR auto-build REFUSED ($n)")" "$(esc_markup "$body")"; then
    printf '%s %s\n' "$key" "$now" > "$f"
  else
    printf '%s aau: refusal notification not delivered (no session bus yet?)\n' "$(date '+%F %T')"
  fi
  return 0
}

# aau --refused [N]
show_refused() {
  local n=20 a data d name why
  for a in "$@"; do
    case "$a" in ''|*[!0-9]*) echo "usage: aau --refused [N]" >&2; return 1 ;; *) n=$a ;; esac
  done
  setup_colors
  data=$(read_state_file ab-refused.log | LC_ALL=C sort -t$'\t' -k1,1)
  [ -n "$data" ] || { echo "The AUR auto-build has refused nothing. Good."; return 0; }
  while IFS=$'\t' read -r d name why; do
    printf '%s%s%s  %s%s%s\n      %s\n' "$DIM" "$d" "$R" "$RED$B" "$name" "$R" "$why"
  done < <(printf '%s\n' "$data" | tail -n "$n")
  echo "${DIM}Nothing was installed for these. Review the package (AUR page, diff), then update it with 'aau', or take it off the allowlist (aau --config).${R}"
}

# ============================================================ aau --doctor
DR_OK=0; DR_WARN=0; DR_BAD=0
dr_ok()   { DR_OK=$((DR_OK + 1));     printf '  %s✔%s %s\n' "$GRN" "$R" "$*"; }
dr_warn() { DR_WARN=$((DR_WARN + 1)); printf '  %s!%s %s\n' "$YEL" "$R" "$*"; }
dr_bad()  { DR_BAD=$((DR_BAD + 1));   printf '  %s✘%s %s\n' "$RED" "$R" "$*"; }
dr_head() { printf '\n%s%s%s\n' "$B" "$*" "$R"; }
dr_tool() { # tool req|opt why
  if command -v "$1" >/dev/null 2>&1; then dr_ok "$1"
  elif [ "$2" = req ]; then dr_bad "$1 is missing: $3"
  else dr_warn "$1 is missing: $3"; fi
}
dr_ago() { # seconds -> "40s" / "5 min" / "3 h" / "2 d"
  local s=$1
  if [ "$s" -lt 120 ]; then echo "${s}s"
  elif [ "$s" -lt 7200 ]; then echo "$((s / 60)) min"
  elif [ "$s" -lt 172800 ]; then echo "$((s / 3600)) h"
  else echo "$((s / 86400)) d"; fi
}

aau_doctor() {
  local f v i k t cok=0 aur_on=0 ab=0 now rc ep secs ok_ep lim n cut
  setup_colors
  DR_OK=0; DR_WARN=0; DR_BAD=0
  printf '%saau doctor%s   aau %s\n' "$B" "$R" "$AAU_VERSION"

  dr_head "installed files"
  for f in "$INSTALL_BIN" "$ROOT_BIN" "$CONFIG_BIN" /usr/local/bin/aau-logs; do
    if [ ! -x "$f" ]; then dr_bad "$f is missing (run ./deploy.sh)"
    elif ! root_trusted_file "$f"; then dr_bad "$f is not root-owned, or is writable by others"
    else dr_ok "$f"; fi
  done
  for f in "$ROOT_BIN" "$CONFIG_BIN"; do
    v=$(sed -n 's/^AAU_VERSION="\([^"]*\)".*$/\1/p' "$f" 2>/dev/null | head -n 1)
    [ -z "$v" ] || [ "$v" = "$AAU_VERSION" ] || dr_warn "${f##*/} is version $v, aau is $AAU_VERSION: partial install (run ./deploy.sh)"
  done
  v=$(sed -n 's/^__version__ = "\([^"]*\)".*$/\1/p' /usr/local/bin/aau-logs 2>/dev/null | head -n 1)
  [ -z "$v" ] || [ "$v" = "$AAU_VERSION" ] || dr_warn "aau-logs is version $v, aau is $AAU_VERSION: partial install (run ./deploy.sh)"
  # aau-hm: root-owned copy of hm (src/aau-hm), optional: only the mirror check (opt.hm) uses it
  if [ -e "$HM_BIN" ] || [ -L "$HM_BIN" ]; then
    if hm_trusted; then dr_ok "$HM_BIN"
    else dr_bad "$HM_BIN must be a regular executable file, owned by root and not writable by others (run ./deploy.sh)"; fi
  else
    dr_warn "$HM_BIN is missing (optional: only the mirror check needs it; deploy.sh installs it when src/aau-hm exists)"
  fi

  dr_head "config ($CONF)"
  load_catalog
  if ! conf_exists; then dr_warn "no config yet: run aau --config"
  elif ! conf_trusted; then dr_bad "refused: $CONF and ${CONF%/*} must be regular, root-owned and not writable by others"
  else
    load_config; cok=1
    dr_ok "readable (file version $CONF_VERSION, this aau writes version $CONFIG_VERSION)"
    if [ "$CONF_VERSION" -lt "$CONFIG_VERSION" ]; then dr_warn "written by an older aau: open aau --config and save (w) to bring it up to date"; fi
    if [ "${#CONF_NEW[@]}" -gt 0 ]; then
      t=""
      for k in "${CONF_NEW[@]}"; do i=$(idx_of "$k"); t+="${t:+, }${TI[i]}"; done
      dr_warn "${#CONF_NEW[@]} option(s) not in the file yet (defaults in use): $t"
    fi
    if [ "${#CONF_UNKNOWN[@]}" -gt 0 ]; then
      dr_warn "${#CONF_UNKNOWN[@]} key(s) in the file are unknown to this aau (dropped on the next save, kept in $CONF.bak): ${CONF_UNKNOWN[*]}"
    fi
    aur_on=$(aurck_flag aur.enable)
    i=$(idx_of ab.enable)
    if [ "$i" -ge 0 ] && [ "${V[i]}" = yes ] && [ "$aur_on" = 1 ]; then ab=1; fi
  fi

  dr_head "programs"
  dr_tool expect req "it runs the update"
  dr_tool checkupdates req "package pacman-contrib"
  dr_tool sudo req "saving the config, manual runs"
  dr_tool systemctl req "the service"
  dr_tool python3 opt "Arch news"
  dr_tool flock opt "one aau run at a time"
  dr_tool paccache opt "cache cleanup (pacman-contrib)"
  dr_tool pacdiff opt ".pacnew handling (pacman-contrib)"
  dr_tool msgunfmt opt "localized questions (gettext)"
  dr_tool notify-send opt "notifications (libnotify)"
  # the mirror check (opt.hm) runs aau-hm as root: it needs curl and jq, and the file itself (see "installed files")
  i=$(idx_of opt.hm)
  if [ "$i" -ge 0 ] && [ "${V[i]}" = yes ]; then
    if [ -e "$HM_BIN" ]; then
      dr_tool curl opt "mirror check (hm)"
      dr_tool jq opt "mirror check (hm)"
    else
      dr_bad "the mirror check (opt.hm) is on, but $HM_BIN is missing: every run records a warning (the service stops on it). Add src/aau-hm and run ./deploy.sh, or set opt.hm = no"
    fi
  fi
  if [ "$aur_on" = 1 ]; then dr_tool paru opt "AUR updates"; fi
  if [ "$cok" = 1 ] && [ "${AAU_AURCK:-1}" != 0 ] && aurck_wanted; then
    t=$(aurck_missing)
    if [ -z "$t" ]; then dr_ok "AUR check: curl, jq, git"
    else dr_bad "the AUR check needs '$t' (without it the chaotic-aur updates are held back)"; fi
    if [ "$(aurck_flag ck.scan)" = 1 ]; then dr_tool aur-scan opt "the security scan (skipped without it)"; fi
  fi
  if [ "$ab" = 1 ]; then
    for t in git curl jq makepkg fakeroot bsdtar unshare runuser timeout vercmp pkill pgrep nice ionice chrt; do
      dr_tool "$t" opt "AUR auto-build (it is skipped without it)"
    done
    if getent passwd aau-build >/dev/null 2>&1; then dr_ok "user aau-build"
    else dr_warn "user aau-build is missing (run: aau --install)"; fi
    for f in /var/lib/aau/aur /var/lib/aau/pkgs /var/cache/aau-build; do
      if [ -d "$f" ]; then dr_ok "$f"; else dr_warn "$f is missing (run: aau --install)"; fi
    done
  fi

  dr_head "service"
  if [ ! -f "$AGENT_UNIT" ] && [ ! -f "$RUN_UNIT" ]; then
    dr_warn "the service is not installed (aau --install); manual runs work without it"
  else
    for f in "$RUN_UNIT" "$AGENT_UNIT" "$RULE_FILE"; do
      if [ -f "$f" ]; then dr_ok "$f"
      elif [ "$f" = "$RULE_FILE" ] && [ -d "${f%/*}" ] && [ ! -x "${f%/*}" ]; then
        dr_warn "$f: ${f%/*} is not readable for you, cannot check (check: sudo ls -l $f)"
      else dr_bad "$f is missing (run: aau --install)"; fi
    done
    if command -v systemctl >/dev/null 2>&1; then
      if systemctl is-enabled --quiet aau-agent.service 2>/dev/null; then dr_ok "aau-agent.service is enabled"
      else dr_warn "aau-agent.service is not enabled"; fi
      if systemctl is-active --quiet aau-agent.service 2>/dev/null; then dr_ok "aau-agent.service is running"
      else dr_bad "aau-agent.service is not running (systemctl status aau-agent.service)"; fi
      v=$(systemctl show -p Result --value aau-run.service 2>/dev/null)
      case "$v" in ''|success) ;; *) dr_bad "the last aau-run.service ended with: $v (journalctl -u aau-run.service)" ;; esac
    fi
    if [ -d "$SVC_STATE" ]; then
      if [ -x "$SVC_STATE" ] && [ -r "$SVC_STATE" ]; then dr_ok "$SVC_STATE is readable"
      else dr_warn "$SVC_STATE is not readable for you: the log commands fall back to sudo"; fi
    else dr_bad "$SVC_STATE is missing (run: aau --install)"; fi
  fi

  dr_head "runs"
  now=$(date +%s)
  if [ -r "$SVC_STATE/last-run" ] && read -r _ rc ep < "$SVC_STATE/last-run" && [[ $rc =~ ^[0-9]+$ && $ep =~ ^[0-9]+$ ]]; then
    n="root run $(date -d "@$ep" '+%F %T') ($(dr_ago $((now - ep))) ago), exit $rc"
    case "$rc" in
      0) dr_ok "$n" ;;
      2) dr_warn "$n (warnings: aau --warnings)" ;;
      3) dr_warn "$n (stopped, needs you: run aau)" ;;
      *) dr_bad "$n (failed: aau --log -s)" ;;
    esac
    if [ -f "$AGENT_UNIT" ]; then
      conf_every 1h; secs=$(parse_interval "$CONF_EVERY")
      if [ $((ep + secs)) -gt "$now" ]; then dr_ok "next round about $(date -d "@$((ep + secs))" '+%F %T') (every $CONF_EVERY)"
      else dr_warn "the next round was due $(dr_ago $((now - ep - secs))) ago (every $CONF_EVERY)"; fi
    fi
  else
    dr_warn "no service run recorded yet ($SVC_STATE/last-run)"
  fi
  lim=${AAU_STALE_HOURS:-72}
  if [ -r "$USER_STATE/last-ok" ] && read -r ok_ep < "$USER_STATE/last-ok" && [[ $ok_ep =~ ^[0-9]+$ ]]; then
    n="last successful round $(dr_ago $((now - ok_ep))) ago"
    if [[ $lim =~ ^[0-9]+$ ]] && [ "$lim" -gt 0 ] && [ $((now - ok_ep)) -ge $((lim * 3600)) ]; then dr_bad "$n (limit ${lim} h)"; else dr_ok "$n"; fi
  fi
  cut=$(date -d '7 days ago' '+%F %T')
  n=$(read_state_file ab-refused.log | awk -F'\t' -v c="$cut" '$1 >= c' | wc -l)
  if [ "$n" -gt 0 ]; then dr_warn "$n AUR auto-build refusal(s) in the last 7 days: aau --refused"
  elif [ "$ab" = 1 ]; then dr_ok "the AUR auto-build refused nothing in the last 7 days"; fi

  dr_head "cache"
  n=$(count "$(stale_downloads)")
  if [ "$n" -gt 0 ]; then
    dr_warn "$n stale download-XXXXXX dir(s) in pacman's cache (interrupted downloads, older than ${AAU_DL_STALE_MIN:-1440} min): 'Remove stale download directories' (au.dl) removes them; if new ones keep appearing, something interrupts the downloads"
  else
    dr_ok "no stale download dirs in pacman's cache"
  fi

  printf '\n%s ok · %s warning(s) · %s problem(s)\n' "$DR_OK" "$DR_WARN" "$DR_BAD"
  [ "$DR_BAD" -eq 0 ]
}

# ============================================================ aau --plan
pl_asks() { [ "$1" = ask ] || [ "$1" = stop ]; }
pl_val() { local i; i=$(idx_of "$1"); [ "$i" -ge 0 ] || return 0; mode_val "$i"; printf '%s' "$MV"; }

# What a run would do now, without doing it: pending updates, the AUR check, what would be held back and the
# questions on which the service would stop. Read-only (the AUR check and checkupdates are what aau runs anyway).
aau_plan() {
  local prof=service repo aur fp nrepo naur nfp held t v rc n o names tdir last out lbl
  local -a stops=() notes=() blocked=()
  case "${1:-}" in --manual) prof=manual ;; "") ;; *) echo "usage: aau --plan [--manual]" >&2; return 1 ;; esac
  conf_exists || { echo "aau: $CONF does not exist (create it: aau --config)" >&2; return 1; }
  command -v checkupdates >/dev/null 2>&1 || { echo "aau: 'checkupdates' is missing (sudo pacman -S pacman-contrib)" >&2; return 1; }
  setup_colors
  load_catalog; load_config
  if [ "$prof" = service ]; then AUTO=1; else AUTO=0; fi
  apply_opts
  printf '%saau plan%s   %s profile: nothing is installed, removed or changed\n' "$B" "$R" "$prof"

  repo=$(checkupdates 2>/dev/null); rc=$?
  case "$rc" in 0) ;; 2) repo="" ;; *) echo "aau: checkupdates failed (code $rc) - no network?" >&2; return 1 ;; esac
  aur=""; fp=""
  if [ "${AAU_AUR_ON:-0}" = 1 ] && command -v paru >/dev/null 2>&1; then aur=$(paru -Qua 2>/dev/null) || true; fi
  if [ "${AAU_FLATPAK:-1}" = 1 ] && have_user && command -v flatpak >/dev/null 2>&1; then
    fp=$(flatpak remote-ls --updates --columns=application 2>/dev/null) || true
  fi
  nrepo=$(count "$repo"); naur=$(count "$aur"); nfp=$(count "$fp")
  dr_head "updates"
  printf '  repo %s · AUR %s · Flatpak %s\n' "$nrepo" "$naur" "$nfp"
  [ "$nrepo" -gt 0 ] && sed 's/^/    /' <<<"$repo"
  [ "$naur" -gt 0 ] && sed 's/^/    AUR  /' <<<"$aur"

  dr_head "AUR check"
  AAU_HOLD=""; AAU_HOLD_INFRA=0
  if [ "${AAU_AURCK:-1}" = 0 ] || ! aurck_wanted; then
    echo "  off"
  else
    t=$(aurck_missing)
    if [ -n "$t" ]; then
      echo "  cannot run ('$t' is missing)"
      if [ "$(aurck_flag ck.chaotic)" = 1 ]; then AAU_HOLD='*'; AAU_HOLD_INFRA=1; fi
    elif aurck_verdict; then
      printf '  %spassed%s\n' "$GRN" "$R"
    else
      printf '  %sfailed (exit %s)%s\n' "$RED" "$AURCK_RC" "$R"
      printf '%s\n' "$AURCK_OUT" | sed 's/\x1b\[[0-9;]*m//g; s/^/    /'
      AAU_HOLD=$AURCK_HOLD; AAU_HOLD_INFRA=$AURCK_INFRA
    fi
  fi
  held=$(held_back "$repo")
  if [ -n "$held" ] && [ "$AAU_HOLD_INFRA" = 1 ]; then
    blocked+=("the update would NOT run: the AUR check could not vouch for the pending chaotic-aur updates ($held), no partial upgrade")
  elif [ -n "$held" ]; then
    notes+=("held back from pacman -Syu (partial upgrade): $held")
  fi

  if [ $((nrepo + naur + nfp)) -gt 0 ]; then
    if command -v python3 >/dev/null 2>&1 && tdir=$(mktemp -d); then
      last=0; [ -r "$NEWS_LAST" ] && last=$(<"$NEWS_LAST")
      case "$last" in ''|*[!0-9]*) last=0 ;; esac
      out=$(python3 -I -c "$NEWS_PY" list "${AAU_NEWS_NUM:-5}" "$last" "$tdir/news.json" 2>&1); rc=$?
      rm -rf -- "$tdir"
      case "$rc" in
        0) v=$(pl_val au.news)
           if pl_asks "$v"; then stops+=("new Arch news (Select the news to read = $v)")
           else notes+=("new Arch news would be skipped and marked as seen"); fi ;;
        10) ;;
        *) notes+=("could not read the Arch news: $(printf '%s' "${out##*$'\n'}" | news_clean)") ;;
      esac
    fi
    if [ "$prof" = manual ] && [ "$(pl_val au.update)" = ask ]; then stops+=("Proceed with update?"); fi
    if [ "$nrepo" -gt 0 ]; then
      if [ "${AAU_HM:-0}" = 1 ]; then
        notes+=("mirror check (hm) runs first; lists left unchanged = $AAU_HM_PARTIAL, no healthy mirror = $AAU_HM_NONE, status unavailable = $AAU_HM_API")
      fi
      v=$(pl_val pm.install)
      case "$v" in
        yes) ;;
        no)  notes+=("'Proceed with installation?' is answered no: nothing would be installed") ;;
        *)   stops+=("pacman: Proceed with installation? (pm.install = $v)") ;;
      esac
      notes+=("other pacman questions: PGP key = $(pl_val pm.pgp), replace = $(pl_val pm.replace), remove = $(pl_val pm.remove), delete file = $(pl_val pm.delete), provider = $(pl_val pm.provider)")
    fi
    if [ "$naur" -gt 0 ]; then
      if [ "$prof" = service ]; then
        notes+=("$naur AUR update(s) wait for a manual run (the service never builds through paru)")
        if [ "${AAU_AB:-0}" = 1 ]; then
          names=""
          while read -r n _; do
            [ -n "$n" ] || continue
            if ab_allowed "$n" || ab_allowed_vcs "$n"; then names+="${names:+ }$n"; fi
          done <<<"$aur"
          [ -z "$names" ] || notes+=("auto-build would be tried for: $names (baseline, cooldown, aur-scan and package gates decide at run time)")
        fi
      else
        notes+=("$naur AUR update(s): paru builds them and you review the build files")
      fi
    fi
    notes+=("services left on old code after the update: au.services = $(pl_val au.services)")
  fi

  if [ $((nrepo + naur + nfp)) -gt 0 ] || [ "$prof" = manual ] || [ "${AAU_AUTO_HOUSEKEEPING:-0}" = 1 ]; then
    o=$(pacman -Qdtq 2>/dev/null) || true; n=$(count "$o")
    if [ "$n" -gt 0 ]; then
      v=$(pl_val au.orphans)
      case "$v" in yes) notes+=("$n orphan package(s) would be removed") ;; no) notes+=("$n orphan package(s) left alone") ;;
        *) stops+=("$n orphan package(s): remove them? (au.orphans = $v)") ;; esac
    fi
    n=0
    if command -v paccache >/dev/null 2>&1; then n=$(( $(cache_count -dk"${AAU_CACHE_KEEP:-3}") + $(cache_count -duk0) )); fi
    if [ "$n" -gt 0 ]; then
      v=$(pl_val au.cache)
      case "$v" in
        yes) notes+=("$n cached package file(s) would be removed (the newest ${AAU_CACHE_KEEP:-3} version(s) stay)") ;;
        no)  ;;
        *)   stops+=("$n cached package file(s): remove them? (au.cache = $v)") ;;
      esac
    fi
    t=$(count "$(stale_downloads)")
    if [ "$t" -gt 0 ]; then
      v=$(pl_val au.dl)
      case "$v" in
        yes) notes+=("$t stale download dir(s) would be removed") ;;
        no)  ;;
        *)   stops+=("$t stale download dir(s): remove them? (au.dl = $v)") ;;
      esac
    fi
    if command -v pacdiff >/dev/null 2>&1; then
      t=$(probe_root pacdiff -o 2>/dev/null) || true; n=$(count "$t")
      if [ "$n" -gt 0 ]; then
        v=$(pl_val au.pacnew)
        if [ "$v" = no ]; then notes+=("$n .pacnew/.pacsave file(s) skipped")
        elif [ "$prof" = service ]; then stops+=("$n .pacnew/.pacsave file(s): the pacdiff merge needs you")
        else notes+=("$n .pacnew/.pacsave file(s): you merge them with pacdiff"); fi
      fi
    fi
    if have_user && command -v flatpak >/dev/null 2>&1; then
      t=$(flatpak uninstall --unused --assumeno 2>&1 | grep -E '^ *[0-9]+\.') || true; n=$(count "$t")
      if [ "$n" -gt 0 ]; then
        v=$(pl_val au.flatpak)
        case "$v" in yes) notes+=("$n unused Flatpak package(s) would be removed") ;; no) ;; *) stops+=("$n unused Flatpak package(s): remove them? (au.flatpak = $v)") ;; esac
      fi
    fi
    if reboot_pending; then notes+=("a reboot is needed now (au.reboot = $(pl_val au.reboot))"); fi
  fi

  dr_head "verdict"
  for t in "${blocked[@]}"; do printf '  %s✘ %s%s\n' "$RED" "$t" "$R"; done
  for t in "${notes[@]}"; do printf '  %s· %s%s\n' "$DIM" "$t" "$R"; done
  if [ "${#stops[@]}" -gt 0 ]; then
    if [ "$prof" = service ]; then printf '  %s▶ the service would STOP (exit 3, "needs you" notification) at the first of these:%s\n' "$YEL" "$R"
    else printf '  %s▶ you would be asked:%s\n' "$YEL" "$R"; fi
    n=0
    for t in "${stops[@]}"; do n=$((n + 1)); printf '      %d. %s\n' "$n" "$t"; done
  else
    printf '  %s▶ the run would finish without needing you%s\n' "$GRN" "$R"
  fi
  return 0
}

# ============================================================ aau --rollback
# Undo the N-th newest pacman transaction: the old versions of upgraded / downgraded packages come back from the
# package cache (pacman -U), a removed package from the cache or else from the repositories (pacman -S), and what the
# transaction installed is removed (pacman -R, in the end; it refuses while something needs the package).
# All or nothing: if an old file is missing (and the repositories do not have the package), nothing is changed.
aau_rollback() {
  local n=1 a data ts op name o nw cur f cd found miss=0 re='^[A-Za-z0-9@_+][A-Za-z0-9@._+-]*$' vre='^[A-Za-z0-9._+:~-]+$'
  local -a cdirs=() files=() reinst=() gone=()
  local q=""
  local dry=0
  for a in "$@"; do
    case "$a" in
      -n|--dry-run) dry=1 ;;
      ''|*[!0-9]*)  echo "usage: aau --rollback [-n] [N]   (N-th newest pacman transaction, default 1; -n = only show the plan)" >&2; return 1 ;;
      *)            n=$a ;;
    esac
  done
  [ "$n" -ge 1 ] || n=1
  [ -r /var/log/pacman.log ] || { echo "aau: cannot read /var/log/pacman.log" >&2; return 1; }
  data=$(rollback_tx "$n" < /var/log/pacman.log)
  [ -n "$data" ] || { echo "aau: there is no completed pacman transaction number $n in /var/log/pacman.log" >&2; return 1; }
  ts=$(head -n 1 <<<"$data")
  mapfile -t cdirs < <(pacman-conf CacheDir 2>/dev/null)
  [ "${#cdirs[@]}" -gt 0 ] || cdirs=(/var/cache/pacman/pkg/)
  setup_colors
  printf 'Transaction %s (number %s from the newest). To undo it:\n' "$ts" "$n"
  while IFS=$'\t' read -r op name o nw; do
    [ -n "$op" ] || continue
    case "$op" in
      installed|upgraded|downgraded|removed) ;;
      *) continue ;;
    esac
    [[ $name =~ $re && $o =~ $vre ]] || { printf '  %s? skipping an unusual entry: %s%s\n' "$YEL" "$name" "$R"; continue; }
    cur=$(pacman -Q -- "$name" 2>/dev/null | awk '{print $2}')
    if [ "$op" = installed ]; then
      # what the transaction added goes away again (pacman -R refuses when something still needs the package)
      if [ -z "$cur" ]; then printf '  %s· %s %s: installed by it, already gone%s\n' "$DIM" "$name" "$o" "$R"
      elif [ "$cur" != "$o" ]; then printf '  %s! %s: installed now: %s, that transaction installed %s: left alone%s\n' "$YEL" "$name" "$cur" "$o" "$R"
      else gone+=("$name"); printf '  %s✔ %s %s: remove (it was installed by that transaction)%s\n' "$GRN" "$name" "$o" "$R"; fi
      continue
    fi
    found=""
    for cd in "${cdirs[@]}"; do
      for f in "${cd%/}/$name-$o-"*.pkg.tar.*; do
        [ -f "$f" ] || continue
        case "$f" in *.sig) continue ;; esac
        if [ "$(pacman -Qp -- "$f" 2>/dev/null)" = "$name $o" ]; then found=$f; break 2; fi
      done
    done
    if [ -z "$found" ]; then
      # a removed package that is not in the cache can still come back from the repositories (their current version)
      if [ "$op" = removed ] && pacman -Si -- "$name" >/dev/null 2>&1; then
        reinst+=("$name"); printf '  %s✔ %s %s: not in the package cache, reinstall the repository version%s\n' "$GRN" "$name" "$o" "$R"; continue
      fi
      miss=1; printf '  %s✘ %s %s: not in the package cache%s\n' "$RED" "$name" "$o" "$R"; continue
    fi
    files+=("$found")
    if [ "$op" = removed ]; then printf '  %s✔ %s %s: reinstall%s\n' "$GRN" "$name" "$o" "$R"
    elif [ -n "$cur" ] && [ -n "$nw" ] && [ "$cur" != "$nw" ]; then
      printf '  %s! %s: back to %s (installed now: %s, that transaction installed %s: changed since)%s\n' "$YEL" "$name" "$o" "$cur" "$nw" "$R"
    else printf '  %s✔ %s: %s -> %s%s\n' "$GRN" "$name" "${cur:-?}" "$o" "$R"; fi
  done < <(tail -n +2 <<<"$data")
  if [ "$miss" = 1 ]; then echo "aau: not every old version is in the cache: nothing was changed" >&2; return 1; fi
  [ $(( ${#files[@]} + ${#reinst[@]} + ${#gone[@]} )) -gt 0 ] || { echo "Nothing to restore."; return 0; }
  [ "$dry" = 0 ] || return 0
  if command -v flock >/dev/null 2>&1 && [ -e /run/aau.lock ] && ! flock -n /run/aau.lock true 2>/dev/null; then
    echo "aau: another aau run (the service?) is in progress, try again in a moment" >&2; return 1
  fi
  [ "${#files[@]}" -eq 0 ] || q="restore ${#files[@]} package(s) from the cache"
  [ "${#reinst[@]}" -eq 0 ] || q+="${q:+, }reinstall ${#reinst[@]} from the repositories"
  [ "${#gone[@]}" -eq 0 ] || q+="${q:+, }remove ${#gone[@]}"
  ask_yn "Undo that transaction ($q)?" || { echo "Cancelled."; return 0; }
  # first the old versions come back, then what it added goes (that package may have needed the newer ones)
  if [ "${#files[@]}" -gt 0 ]; then pm_run pacman -U -- "${files[@]}" || return 1; fi
  if [ "${#reinst[@]}" -gt 0 ]; then pm_run pacman -S --needed -- "${reinst[@]}" || return 1; fi
  if [ "${#gone[@]}" -gt 0 ]; then pm_run pacman -R -- "${gone[@]}" || return 1; fi
  echo "Done. The next aau run will update these packages again; to keep the old versions put them in IgnorePkg (/etc/pacman.conf)."
}

# ============================================================ agent (aau-agent.service, normal user)
# worst exit code wins: 3 needs you > 1 failed > 2 warnings > 0
merge_rc() {
  local c
  for c in 3 1 2 0; do
    if [ "$1" = "$c" ] || [ "$2" = "$c" ]; then echo "$c"; return; fi
  done
  echo "$1"
}

# the marker the root run leaves behind: "id rc epoch" (validated; sets LR_ID / LR_RC)
last_run_read() {
  LR_ID=""; LR_RC=""
  local a b c
  [ -r "$SVC_STATE/last-run" ] || return 1
  read -r a b c < "$SVC_STATE/last-run" || return 1
  [[ $a =~ ^[0-9]{10,25}$ ]] && [[ $b =~ ^[0-9]{1,3}$ ]] || return 1
  LR_ID=$a; LR_RC=$b
}

# no successful round for AAU_STALE_HOURS (default 72): say so once a day, whatever the cause
# (the same stop every hour, no network, a failing unit...). $1 = exit code of the round.
stale_watch() {
  local ok="$STATE_DIR/last-ok" nf="$STATE_DIR/stale.notified" last="" sent=0 now lim=${AAU_STALE_HOURS:-72} h
  [[ $lim =~ ^[0-9]+$ ]] && [ "$lim" -gt 0 ] || return 0
  now=$(date +%s)
  case "$1" in 0|2) printf '%s\n' "$now" > "$ok"; rm -f "$nf"; return 0 ;; esac
  [ -f "$ok" ] || { printf '%s\n' "$now" > "$ok"; return 0; }
  read -r last < "$ok"; [[ $last =~ ^[0-9]+$ ]] || return 0
  [ $((now - last)) -ge $((lim * 3600)) ] || return 0
  [ -f "$nf" ] && read -r sent < "$nf"
  [[ $sent =~ ^[0-9]+$ ]] || sent=0
  [ $((now - sent)) -ge 86400 ] || return 0
  h=$(( (now - last) / 3600 ))
  printf '%s aau --agent: no successful update round for %s h\n' "$(date '+%F %T')" "$h"
  notify_send -u critical -a aau -i dialog-warning -- "aau: no successful update for ${h} h" \
    "Last successful round: $(date -d "@$last" '+%F %T'). See: aau --history, aau --warnings" \
    && printf '%s\n' "$now" > "$nf"
  return 0
}

# -git packages that the root part built and installed: tell paru (as you), else it lists them as "latest-commit".
# The root part logs them in /var/lib/aau/vcs-done (it survives later runs); what was handled is kept in $STATE_DIR/vcs-synced.
agent_sync_devel() {
  local dev l
  dev=${XDG_STATE_HOME:-$HOME/.local/state}/paru/devel.toml
  while IFS= read -r l; do
    printf '%s aau --agent: %s\n' "$(date '+%F %T')" "$l"
  done < <(devel_sync_pending "$SVC_STATE/vcs-done" "$STATE_DIR/vcs-synced" "$dev")
  return 0
}

# one round: root part (aau-run.service, it runs the AUR check) -> AUR + Flatpak -> one notification
agent_cycle() {
  local before rc_root rc_user=0 rc tmp
  STATE_DIR=$(state_dir)
  ( umask 077; mkdir -p "$STATE_DIR"; : > "$STATE_DIR/run.status" ) || return 1

  last_run_read; before=$LR_ID
  systemctl --no-ask-password start aau-run.service 2>&1 | sed 's/^/aau --agent: systemctl: /'
  last_run_read
  if [ -z "$LR_ID" ] || [ "$LR_ID" = "$before" ]; then
    # a manual "aau" holds the lock (aau-root waits up to 30 min for it): not a failure, the next round tries again
    if [ -e /run/aau.lock ] && command -v flock >/dev/null 2>&1 && ! flock -n /run/aau.lock true 2>/dev/null; then
      printf '%s aau --agent: another aau run holds the lock, skipping this round\n' "$(date '+%F %T')"
      return 0
    fi
    printf '%s aau --agent: aau-run.service left no result (polkit rule missing? a long manual run holding the lock? journalctl -u aau-run.service)\n' "$(date '+%F %T')"
    notify_send -u critical -a aau -i dialog-error -- "aau: failed" \
      "aau-run.service left no result (polkit rule, or another aau run held the lock). Check: journalctl -u aau-run.service"
    stale_watch 1
    return 1
  fi
  rc_root=$LR_RC
  agent_sync_devel

  # AUR and Flatpak only after a root run that finished (a stop or failure there ends the round)
  case "$rc_root" in
    0|2) "$BIN" --agent-run; rc_user=$? ;;
  esac

  rc=$(merge_rc "$rc_root" "$rc_user")
  tmp=$(mktemp) || return 1
  cat "$SVC_STATE/last.status" "$STATE_DIR/run.status" > "$tmp" 2>/dev/null
  AAU_STATUS=$tmp auto_notify "$rc"
  rm -f "$tmp"
  stale_watch "$rc"
  return "$rc"
}

# what aau-agent.service runs: wall-clock ticks (a resume from sleep is noticed within 30 s).
# The interval is re-read from /etc/aau/aau.conf on every tick; --every / AAU_AUTO_INTERVAL is the fallback.
agent_loop() {
  local base=${EVERY:-${AAU_AUTO_INTERVAL:-1h}} cur="" new secs=3600 last=0 retry=0 prev now rc warned_bad=""
  valid_interval "$base" || { echo "aau: bad interval '$base' (use e.g. 90s, 30m, 2h, 1d; at least 60s)" >&2; return 1; }
  trap 'exit 0' INT TERM
  echo "aau --agent: aau-run.service (with the AUR check) -> AUR/Flatpak -> notification; interval from $CONF (fallback $base)"
  prev=$(date +%s)
  while :; do
    now=$(date +%s)
    conf_every "$base"; new=$CONF_EVERY
    if [ "$CONF_EVERY_BAD" != "$warned_bad" ]; then
      warned_bad=$CONF_EVERY_BAD
      [ -n "$warned_bad" ] && printf '%s aau --agent: invalid svc.every "%s" in %s - using %s\n' "$(date '+%F %T')" "$warned_bad" "$CONF" "$new"
    fi
    if [ "$new" != "$cur" ]; then
      cur=$new; secs=$(parse_interval "$cur")
      printf '%s aau --agent: interval is now %s (%ss)\n' "$(date '+%F %T')" "$cur" "$secs"
    fi
    if [ $((now - prev)) -gt 120 ]; then
      printf '%s aau --agent: wake-up from sleep detected, giving the network a moment\n' "$(date '+%F %T')"
      sleep 15; now=$(date +%s)
    fi
    if [ "$now" -ge $((last + secs)) ] && [ "$now" -ge "$retry" ]; then
      if wait_net 180; then
        ( agent_cycle ); rc=$?
        last=$(date +%s)
        printf '%s aau --agent: round finished (code %s), next in %ss\n' "$(date '+%F %T')" "$rc" "$secs"
      else
        retry=$(( $(date +%s) + 300 ))
        printf '%s aau --agent: no network, trying again in 300s\n' "$(date '+%F %T')"
      fi
    fi
    prev=$(date +%s)
    sleep 30 & wait $!
  done
}

# ===================================================================== main

EVERY=""
case "${1:-}" in
  --core)        STATE_DIR=$(state_dir); core_main; exit $? ;;
  -h|--help)     usage; exit 0 ;;
  -V|--version)  echo "aau $AAU_VERSION"
                 for f in "$ROOT_BIN" "$CONFIG_BIN"; do
                   v=$(sed -n 's/^AAU_VERSION="\([^"]*\)".*$/\1/p' "$f" 2>/dev/null | head -n 1)
                   echo "${f##*/} ${v:-?}"
                 done
                 v=$(sed -n 's/^__version__ = "\([^"]*\)".*$/\1/p' /usr/local/bin/aau-logs 2>/dev/null | head -n 1)
                 echo "aau-logs ${v:-?}"
                 exit 0 ;;
  -c|--config|--defaults|-l|--list|--check|--undescribed|--get|--set|--diff)
                 [ -x "$CONFIG_BIN" ] || { echo "aau: $CONFIG_BIN is missing (run ./deploy.sh)" >&2; exit 1; }
                 exec "$CONFIG_BIN" "$@" ;;
  --log)         shift; view_log "$@"; exit $? ;;
  --history)     shift; show_history "$@"; exit $? ;;
  --warnings)    shift; show_warnings "$@"; exit $? ;;
  --refused)     shift; show_refused "$@"; exit $? ;;
  --notify-test) notify_test; exit $? ;;
  --doctor|--status) aau_doctor; exit $? ;;
  --plan)        shift; aau_plan "$@"; exit $? ;;
  --rollback)    shift; aau_rollback "$@"; exit $? ;;
  --aurck)       shift; load_catalog; load_config; run_aurck "$@"; exit $? ;;
  --install)     EVERY=${2:-}; install_service; exit $? ;;
  --remove)      remove_service; exit $? ;;
  --agent)       shift
                 while [ $# -gt 0 ]; do
                   case "$1" in
                     --every) shift; EVERY=${1:-}
                              [ -n "$EVERY" ] || { echo "aau: --every needs a value (e.g. 30m, 1h)" >&2; exit 1; } ;;
                     *) usage >&2; exit 1 ;;
                   esac
                   shift
                 done
                 [ "$(id -u)" != 0 ] || { echo "aau --agent runs as your normal user, not root" >&2; exit 1; }
                 conf_exists || { echo "aau --agent needs $CONF (create it: aau --config)" >&2; exit 1; }
                 agent_loop; exit $? ;;
  --agent-run)
                 [ "$(id -u)" != 0 ] || { echo "aau: $1 runs as your normal user" >&2; exit 1; }
                 conf_exists || { echo "aau: $CONF does not exist (create it: aau --config)" >&2; exit 1; }
                 AUTO=1; export AAU_PART=user ;;
  "") ;;
  *) usage >&2; exit 1 ;;
esac

command -v expect >/dev/null || { echo "'expect' is missing (sudo pacman -S expect)" >&2; exit 127; }
command -v checkupdates >/dev/null || { echo "'checkupdates' is missing (sudo pacman -S pacman-contrib)" >&2; exit 127; }
if [ "$(id -u)" = 0 ] && [ -z "$RUSER" ]; then
  echo "aau: running as root without a normal user: AUR, Flatpak and news will be skipped" >&2
  echo "     (start it with 'sudo aau' or set AAU_AUR_USER=name)" >&2
fi


load_catalog
if conf_exists; then
  load_config
else
  echo "No configuration yet - opening the setup menu (w = save, the defaults are recommended)."
  sleep 1
  [ -x "$CONFIG_BIN" ] || { echo "aau: $CONFIG_BIN is missing (run ./deploy.sh)" >&2; exit 1; }
  "$CONFIG_BIN" || { echo "No configuration saved. Run 'aau --config' when you are ready." >&2; exit 1; }
  load_config
fi

apply_opts
RULES=$(mktemp) || exit 1

# private state dir (not /tmp): one log per run, the 10 newest are kept
STATE_DIR=$(state_dir)
cleanup() { rm -f "$RULES" "${STATUS_TMP:-}"; return 0; }
trap cleanup EXIT
build_rules > "$RULES"

( umask 077; mkdir -p "$STATE_DIR" ) && chmod 700 "$STATE_DIR" || { echo "cannot create $STATE_DIR" >&2; exit 1; }
LOG="$STATE_DIR/aau-$(date +%Y%m%d-%H%M%S)-$$.log"
( umask 077; : > "$LOG" ) || exit 1
ln -sfn "$LOG" "$STATE_DIR/last.log"
prune_logs "$STATE_DIR"
# the agent's round reads run.status; a manual run (maybe at the same time) uses a file of its own
if [ "${AAU_PART:-all}" = user ]; then STATUS_TMP=""; AAU_STATUS="$STATE_DIR/run.status"
else STATUS_TMP="$STATE_DIR/run.$$.status"; AAU_STATUS=$STATUS_TMP; fi
export AAU_LOG="$LOG" AAU_STATE_DIR="$STATE_DIR" AAU_STATUS
( umask 077; : > "$AAU_STATUS" )

# built-in AUR check (aurck), manual runs only (the service does it inside aau-root, as root's own child).
# On a problem the AUR part is skipped (repo and Flatpak go on) and the packages the check could not vouch for
# are held back from pacman -Syu (AAU_HOLD, see held_back). AAU_AURCK=0 skips it.
export AAU_HOLD=""
if [ "${AAU_AURCK:-1}" != 0 ] && [ "${AAU_PART:-all}" = all ] && aurck_wanted; then
  t=$(aurck_missing)
  if [ -n "$t" ]; then
    echo "aau: AUR check skipped ('$t' missing; AAU_AURCK=0 silences this)" >&2
  else
    # the output is captured here, so aurck cannot see the terminal: ask it for colors when ours is one
    if [ -t 2 ] && [ "${TERM:-}" != dumb ]; then export AURCK_COLOR=1; fi
    aurck_verdict; vrc=$?
    [ "$vrc" != 0 ] || [ -z "${AURCK_WARN:-}" ] || echo "aau: AUR check: $AURCK_WARN" >&2
    if [ "$vrc" != 0 ]; then
      { echo "== AUR check failed (exit $AURCK_RC) =="; printf '%s\n' "$AURCK_OUT" | sed 's/\x1b\[[0-9;]*m//g'; } >> "$LOG"
      printf '%s\n' "$AURCK_OUT" >&2
      export AAU_HOLD=$AURCK_HOLD AAU_HOLD_INFRA=$AURCK_INFRA
      if [ "$(aurck_flag aur.enable)" = 1 ]; then
        echo "aau: the AUR check failed - AUR is skipped in this run (repo and Flatpak go on)" >&2
        export AAU_SKIP_AUR=1
      else
        echo "aau: the check of the chaotic-aur packages failed - those it could not vouch for are held back" >&2
      fi
    fi
  fi
fi
if [ -n "${AAU_DEBUG:-}" ]; then
  DBG="$STATE_DIR/aau.debug"
  ( umask 077; : > "$DBG" )
  export AAU_DEBUG_FILE="$DBG"
fi

for ((i = 0; i < ${#K[@]}; i++)); do
  if [ "${V[i]}" = yy ]; then export PAGER=cat GIT_PAGER=cat BAT_PAGER=cat; fi
done

export AAU_AUTO="$AUTO" AAU_AUTO_IDLE="${AAU_AUTO_IDLE:-1200}" AAU_NEWS_LAST="$NEWS_LAST"
export AAU_RULES="$RULES" AAU_BIN="$BIN" AAU_SQUEEZE="$SQUEEZE" AAU_SUMMARY="$SUMMARY"
export AAU_TRACE="$STATE_DIR/aau.trace"; ( umask 077; : > "$AAU_TRACE" )

if [ "$AUTO" = 1 ]; then
  echo "aau --auto: one run; stops on any warning/error and on any question that needs you (config: $CONF)"
fi
if [ -e /run/aau.lock ] && command -v flock >/dev/null 2>&1; then
  flock -n /run/aau.lock true 2>/dev/null || echo "aau: another aau run (the service?) is in progress - waiting for it (up to 10 min)..." >&2
  flock -o -w 600 -E 75 /run/aau.lock expect -c "$EXPECT_SCRIPT"; rc=$?
  [ "$rc" = 75 ] && echo "aau: the other aau run did not finish in 10 min, try again later" >&2
else
  expect -c "$EXPECT_SCRIPT"; rc=$?
fi
record_history "$rc"
exit "$rc"
