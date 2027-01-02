
# bump when install_service writes different units, polkit rule or tmpfiles entry
UNIT_TEMPLATE=4

usage() {
  cat <<'EOT'
aau                  run the update yourself (first run: opens the setup menu)
aau --install [30m]  install and start the service: aau-agent.service (you) + aau-run.service (root)
                     (every 1h by default; 90s, 30m, 2h, 1d; min 60s; saved to the config).
                     Run it again with a new interval to change it. A package upgrade restarts the agent.
aau --restart-services  restart services still running old code (asks which)
aau --remove         stop and remove the service (the binary and your config stay)
                     pause / stop / start: tray menu (a pause lasts at most 7 days and survives reboots)
aau --agent          what aau-agent.service runs (user): starts aau-run.service (the root part, it runs the AUR check), AUR/Flatpak, notifies
aau --config         menu: choose what aau answers for every question
aau --defaults       write the recommended defaults, no menu
aau --list           show every question with its current setting
aau --get KEY / --set KEY=VALUE / --diff   read, change or compare the config without the menu (see: aau-config --help)
aau --undescribed    list questions that still have no description (should be none)
aau --log                on a terminal: AAU Logs (aau-logs); otherwise the newest run log as text
aau --log [-s|-m] [-k] [-f] [N]  open the N-th newest run log (default 1) in a pager;
                     -s service, -m manual runs, -k kept logs (runs with problems), -f follow live
aau --history [-q] [N]   one line per run (last 30); -q hides runs where nothing happened
aau --warnings [-a] [--no-mark] [N]  short log: last warnings/errors/stops, repeats merged (-a = every one);
                     unread ones (●) are always all shown; on a terminal they then count as read (--no-mark: not)
aau --news           read the unread Arch news and mark them as seen; nothing is updated
aau --news new       print only the unread news in full (no question) and mark them as seen
aau --refused [N]    what the AUR auto-build refused and why (each refusal also sends its own critical notification)
aau --notifications [N]  the last N notification events (including ones hidden by settings; default 10)
aau --notify-test    send a test notification: desktop (with buttons) and the notify hook, if installed
aau --doctor         check the installation: files, programs, config, service, last runs (alias: --status)
aau --plan [--manual]  what a run would do now: updates, AUR check, where it would stop; installs nothing
aau --rollback [-n] [N|TIMESTAMP]  undo a pacman transaction by number or start timestamp (-n = only show the plan): old versions come back from
                     the package cache, what it installed is removed, what it removed is reinstalled (cache, else repositories)
aau --check          self-test of the rule order only (not of the expect run)
aau --aurck [-v] [--vaur] [pkg]  the built-in AUR check by hand (updates run it when relevant packages are pending; AAU_AURCK=0 skips it)
aau --accept-aur [pkg ...]  show PKGBUILDs and confirm each recipe for strict without building (local packages too)
aau --accept-build [pkg ...]  show the config changes of a kept auto-build and install exactly that package
aau --ab-status [pkg ...]   auto-build state: accepted commit, cooldown, pause after a failure, last refusal, config diff
aau --local-add PKG [DIR]   build the local package PKG from the PKGBUILD in DIR (--local-remove PKG, --local-list)
aau --local-check PKG DIR   only check that DIR builds PKG (the "set directory" window of aau logs)
aau --local-status          local packages with a directory: rebuild needed, new commits, newer PKGBUILD
aau --local-update PKG      show and pull new PKGBUILD changes, scan (aur-scan), build and install PKG
                             (if the auto-build handles PKG, a changed recipe is then shown for review)
aau --aur-commits           AUR -git packages: has the source new commits since the installed build
aau --aur-rebuild PKG       rebuild one AUR -git package with paru (AUR check and recipe review first)
aau --held                  versions held after a rollback (aau --unhold PACKAGE...|all releases them)
aau --ab-retry pkg ...      drop the 6 h pause after a failed or refused build (cooldown and checks stay)
one run now:         systemctl start aau-run.service (as you; log: aau --log -s)
aau --version        versions of the installed AAU programs (differences = partial install)
aau --help           this text

The same commands by group; the options above keep working.
aau news                             --news
aau aur status [PKG...]              --ab-status
aau aur accept [PKG...]              --accept-aur
aau aur install-kept [PKG...]        --accept-build
aau aur retry PKG...                 --ab-retry
aau aur refused [N]                  --refused
aau aur check [-v] [--vaur] [PKG]    --aurck
aau aur commits                      --aur-commits
aau aur rebuild PKG                  --aur-rebuild
aau local list                       --local-list
aau local status                     --local-status
aau local add PKG [DIR]              --local-add
aau local update PKG                 --local-update
aau local remove PKG                 --local-remove
aau config                           --config (the menu)
aau config list                      --list
aau config get KEY                   --get
aau config set KEY=VALUE...          --set
aau config diff                      --diff
aau config defaults                  --defaults
aau config check                     --check
aau config undescribed               --undescribed
aau log [show] [-s|-m] [-k] [-f] [N] --log
aau log history [-q] [N]             --history
aau log warnings [-a] [--no-mark] [N]  --warnings
aau notify list [N]                  --notifications
aau notify test                      --notify-test
aau service install [30m]            --install
aau service remove                   --remove
aau restart                          --restart-services
aau plan [--manual]                  --plan
aau rollback [-n] [N|TIMESTAMP]      --rollback
aau held                             --held
aau unhold PKG...|all                --unhold
aau doctor                           --doctor
aau version                          --version
aau help                             --help

How the two fit together: there is ONE config (/etc/aau/aau.conf, root-owned; saving it asks for sudo).
         The service installs what the config allows (yes/no/skip/all). The moment it meets
         "ask", a warning/error, or new Arch news it STOPS (exit 3) and notifies you. Then you
         run "aau": the same steps, the same config, and now you answer the "ask" questions.
         The service installs on its own because "Install updates" (pm.install) defaults to yes.
Actions: yes  answer yes automatically
         no   answer no automatically
         ask  you answer (service: stops and waits for you)
         (pacnew: you keep the keyboard for pacdiff (Ctrl-] = back). In the service it stops it)
         skip press Enter for you (list questions only)
Output:  empty lines are removed (AAU_SQUEEZE=0 aau keeps them)
Summary: warnings/errors listed again at the end (menu option; AAU_SUMMARY=1 aau)
Logs:    ~/.local/state/aau/ (service: /var/lib/aau/), private, the 10 newest runs plus everything from the last 3 days (AAU_LOG_DAYS)
         Runs with a warning/error/exit != 0 are also kept in keep/ (30 newest). The service logs are
         group-readable (your group); if not, --log/--history/--warnings fall back to sudo.
AUR:     the service never builds AUR packages (paru needs your sudo and your review): it reports
         "N AUR updates waiting": run "aau" to review and build them. pr.noreview=yes (build without review) works in manual runs only.
         With nothing to update a run ends at once (AAU_AUTO_HOUSEKEEPING=1 = still check
         orphans / cache / pacnew); silence longer than AAU_AUTO_IDLE seconds (1200) stops it.
         Exception: with "Build AUR updates automatically" = yes the service builds the AUR updates of the allowlisted
         packages itself (user aau-build, no network while compiling, no review by you): see aau --config.
AUR off: "AUR / local package support" = no (General tab of aau --config) switches AUR off completely, in the service and in manual runs: no paru, no auto-build, no AUR check, no "AUR updates waiting" notice, and every AUR entry leaves the menu.
         "Include AUR packages" (Manual / Automatic tab) switches AUR off for one mode only. chaotic-aur packages are a
         separate source: they are still checked, see "Also check chaotic-aur packages").
Notify:  The Alerts tab sets the notification level, routine-success reports, message groups,
         repeat interval and stale-run alert. "After a trouble-free update" = no hides only clean update reports.
         AAU_NOTIFY=all forces "all"; =0 silences notifications (the config remains unchanged). Legacy overrides
         AAU_NOTIFY_REPEAT, AAU_NOTIFY_ACTIONS and AAU_STALE_HOURS still work. notify-send goes to the user's
         session bus (AAU_AUR_USER / SUDO_USER). Buttons (when supported): "Show logs" and, when action is needed,
         "Run aau" (in a terminal) or "Run update" (the service, after a mirror check pause). aau --notify-test reports the effective settings and tests desktop buttons.
Security: the service runs as root, so: the config lives in /etc/aau, root-owned (the service refuses it
         otherwise; saving it asks for sudo); PGP key import, HoldPkg, IgnorePkg, corrupt-file delete stop it unless YOU set yes/no in the config; unknown
         questions not in the config always stop it; root ignores the caller's PATH;
         the unit is sandboxed as far as a package manager allows (systemd-analyze security
         aau-run.service). The service never builds AUR packages through paru. The only exception is the opt-in
         AUR auto-build (off by default): it builds allowlisted packages WITHOUT your review, behind the gates
         described under AUR: (maintainer, source host, .install, cooldown, aur-scan, package checks).
Other:   AAU_DEVEL=1 includes AUR -git/-svn packages, AAU_NEWS_NUM=5 sets how many news are
         listed, DIFFPROG (or AAU_DIFFPROG, which wins) sets the pacdiff program, AAU_KEEP_SUDO=0 stops the
         ticket refresh when aau runs as root, AAU_DL_STALE_MIN=1440 sets the age (minutes) after
         which a pacman download-XXXXXX directory left in the cache counts as stale
Exit:    0 ok, 1 a step failed, 2 finished with warnings, 3 stopped (needs you), 4 postponed (another package manager, low battery)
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


# svc.bootdelay from the config -> CONF_BOOTDELAY in seconds (default 5 min, 0 = off)
conf_bootdelay() {
  local v
  CONF_BOOTDELAY=300
  conf_trusted || return 0
  v=$(awk -F'\t' '$2 == "svc.bootdelay" { print $1 }' "$CONF" 2>/dev/null | tail -n 1)
  v=${v//[[:space:]]/}
  if [ -n "$v" ] && valid_stale "$v"; then CONF_BOOTDELAY=$(parse_interval "$v"); fi
  return 0
}

# 0 = the system started less than svc.bootdelay ago: BOOT_LEFT = seconds still to wait
boot_wait() {
  local up
  BOOT_LEFT=0
  read -r up _ < "${AAU_UPTIME_FILE:-/proc/uptime}" 2>/dev/null || return 1
  up=${up%%.*}
  [[ $up =~ ^[0-9]+$ ]] || return 1
  conf_bootdelay
  [ "$up" -lt "$CONF_BOOTDELAY" ] || return 1
  BOOT_LEFT=$((CONF_BOOTDELAY - up))
}

# ab.retry (minutes) from the config -> CONF_RETRY in seconds (default 5 min)
conf_retry() {
  local v
  CONF_RETRY=300
  conf_trusted || return 0
  v=$(awk -F'\t' '$2 == "ab.retry" { print $1 }' "$CONF" 2>/dev/null | tail -n 1)
  v=${v//[[:space:]]/}
  if valid_retry "$v"; then CONF_RETRY=$((10#$v * 60)); fi
  return 0
}

# one value of the config, read cheaply (the agent looks at it often)
conf_value() { # key
  conf_trusted || return 0
  awk -F'\t' -v k="$1" '$2 == k { v = $1 } END { print v }' "$CONF" 2>/dev/null
}

# NetworkManager: 1 = metered, 3 = guessed metered (a phone hotspot)
net_metered() {
  local out
  command -v busctl >/dev/null 2>&1 || return 1
  out=$(busctl --system --auto-start=no get-property org.freedesktop.NetworkManager \
    /org/freedesktop/NetworkManager org.freedesktop.NetworkManager Metered 2>/dev/null) || return 1
  [[ $out =~ ^u\ [13]$ ]]
}

# rc 0 = the service must not start a round now (AGENT_HOLD says why): up.hours, up.metered
agent_hold() {
  local hours
  AGENT_HOLD=""
  hours=$(conf_value up.hours)
  if ! hwin_open "$(date +%H)" "${hours:-0}"; then AGENT_HOLD="outside the hours for automatic updates ($hours)"; return 0; fi
  if [ "$(conf_value up.metered)" = no ] && net_metered; then AGENT_HOLD="the connection is metered"; return 0; fi
  return 1
}

# for the tray: a due round is waiting (no argument: it is not)
agent_mark() {
  local f=${AAU_WAIT_FILE:-$HOME/.local/state/aau/waiting}
  if [ -n "${1:-}" ]; then { mkdir -p -- "${f%/*}" && printf '%s\n' "$1" > "$f"; } 2>/dev/null
  else rm -f -- "$f" 2>/dev/null; fi
  return 0
}

root_trusted_file() {
  local o m
  o=$(stat -c %u -- "$1" 2>/dev/null) && m=$(stat -c %a -- "$1" 2>/dev/null) || return 1
  [ "$o" = 0 ] && [ $(( 8#$m & 022 )) -eq 0 ]
}

# aau --install [interval]: the split setup
#   /usr/bin/aau                         client + agent (normal user)
#   /usr/lib/aau/aau-root                the root part (built by build.sh)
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
  # both names end up inside a polkit rule (JavaScript), unit files and a tmpfiles line, written as root: only the
  # characters useradd allows by default (a name with a quote or a newline could add rules or unit settings)
  local nre='^[A-Za-z_][A-Za-z0-9_.-]*[$]?$'
  [[ $u =~ $nre ]] && [[ $g =~ $nre ]] || {
    echo "aau: unusual user or group name ('$u' / '$g'): not written into the polkit rule and the units" >&2
    return 1
  }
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
    fill_service_defaults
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
  local pv
  pi=$(idx_of pm.install)
  pv=${VS[pi]:-$(svc_norm pm.install "${V[pi]}")}
  if [ "$pv" != yes ]; then
    echo "aau: note: 'Install updates' (pm.install) is '$pv' for the service: the service will stop and notify you" >&2
    echo "     instead of installing. Set it to yes in 'aau --config' (Automatic tab) if it should install on its own." >&2
  fi

  # what root runs must belong to root and be unwritable for others
  for d in "$INSTALL_BIN" "$ROOT_BIN" "${ROOT_BIN%/*}" /usr/bin /usr/lib; do
    [ -e "$d" ] && root_trusted_file "$d" || {
      echo "aau: $d must exist, be owned by root and not be writable by others." >&2
      echo "     reinstall:  ./install.sh   (builds the package and installs it with pacman)" >&2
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

  # AUR auto-build (only used when "Build AUR updates automatically" = yes): unprivileged build user, root-owned state
  as_root install -d -m 755 /etc/sysusers.d || return 1
  printf 'u aau-build - "aau AUR builder" /var/cache/aau-build /usr/bin/nologin\n' \
    | as_root tee /etc/sysusers.d/aau-build.conf >/dev/null || return 1
  as_root systemd-sysusers /etc/sysusers.d/aau-build.conf || return 1
  # only the directory itself: it belongs to aau-build, so a build can put a symlink where src or out should be, and
  # install -d would follow it and give its target away. ab_home_reset makes both after it has emptied the directory
  as_root install -d -m 700 -o aau-build -g aau-build /var/cache/aau-build || return 1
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
X-AAU-Template=$UNIT_TEMPLATE
Wants=network-online.target
After=network-online.target

[Service]
Type=oneshot
TimeoutStartSec=infinity
Environment=AAU_AUR_USER=$u
Environment=AAU_PART=root
Environment=TERM=dumb
# pacman, makepkg and paru talk English here: the rules that watch their output must not depend on the locale
Environment=LC_MESSAGES=C
Environment=PATH=/usr/local/sbin:/usr/local/bin:/usr/bin
ExecStart=$ROOT_BIN --auto --once
# exit 2 (warnings) and 3 (stopped, needs you) are reported by aau itself, not as a failed unit
SuccessExitStatus=2 3 4 75
# hardening (check: systemd-analyze security aau-run.service). If a package hook ever breaks,
# relax with: systemctl edit aau-run.service  ->  [Service] NoNewPrivileges=no
# no ProtectHome: package hooks (systemd-tmpfiles) write to /home, /root and /run/user, and a failed
# hook stops the run before the next install
NoNewPrivileges=yes
PrivateTmp=yes
ProtectHostname=yes
ProtectKernelLogs=yes
LockPersonality=yes
RestrictRealtime=yes
RestrictAddressFamilies=AF_UNIX AF_INET AF_INET6 AF_NETLINK
# no ProtectKernelTunables: it makes /sys and /proc/sys read-only, and pacman hooks write there (udevadm trigger
# after new udev rules, sysctl after new sysctl.d files)
ProtectControlGroups=yes
SystemCallArchitectures=native
UMask=0077
# no RestrictNamespaces: pacman sandboxes hooks (snap-pac...) with unshare(CLONE_NEWNET) and refuses to run them otherwise
# CAP_NET_ADMIN stays allowed: ab_run -n brings up lo (ip link set lo up) in the empty network namespace of the build
# user; without it a check() that talks to 127.0.0.1 always fails. The build user itself runs without capabilities.
CapabilityBoundingSet=~CAP_SYS_TIME CAP_SYS_PACCT CAP_WAKE_ALARM CAP_BLOCK_SUSPEND CAP_SYS_MODULE CAP_BPF CAP_SYS_TTY_CONFIG CAP_NET_RAW CAP_NET_BROADCAST CAP_AUDIT_CONTROL CAP_AUDIT_READ CAP_AUDIT_WRITE CAP_MAC_ADMIN CAP_MAC_OVERRIDE CAP_LEASE CAP_NET_BIND_SERVICE CAP_SYS_BOOT CAP_IPC_LOCK CAP_LINUX_IMMUTABLE
SystemCallFilter=~@clock @cpu-emulation @debug @module @obsolete @raw-io @reboot @swap
SystemCallErrorNumber=EPERM
EOT
  as_root tee "$AGENT_UNIT" >/dev/null <<EOT || return 1
[Unit]
Description=aau agent (AUR/Flatpak, notifications; starts aau-run.service)
X-AAU-Template=$UNIT_TEMPLATE
Wants=network-online.target
After=network-online.target user@$uid.service

[Service]
Type=simple
User=$u
Environment=XDG_RUNTIME_DIR=/run/user/$uid
Environment=DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/$uid/bus
Environment=TERM=dumb
# paru and flatpak output is watched for warnings: English, whatever the system locale is
Environment=LC_MESSAGES=C
Environment=PATH=/usr/local/bin:/usr/bin
ExecStart=$INSTALL_BIN --agent --every $every
Restart=always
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
  # lock file shared by the service and your manual runs (created at boot, readable for root and the group of the logs)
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
  echo "  remove the programs too:  sudo pacman -R aau   (or ./install.sh --uninstall)"
  echo "  AUR auto-build leftovers: sudo rm /etc/sysusers.d/aau-build.conf; sudo userdel aau-build; sudo rm -r /var/cache/aau-build /var/lib/aau"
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

# terminal output -> readable text: \r overwrites; of the escape sequences only colors (SGR) stay, for less -R.
# SGR is set aside as \x01 while every other sequence and control character goes (tab stays).
log_clean() {
  LC_ALL=C sed -E '
    s/\r$//; s/.*\r//
    s/\x1b\][^\x07\x1b]*(\x07|\x1b\\)//g
    s/\x1b[]PX^_][^\x1b]*(\x1b\\)?//g
    s/[\x01-\x08\x0b\x0c\x0e-\x1a\x1c-\x1f\x7f]//g
    s/\xc2[\x80-\x9f]//g
    s/\x1b\[([0-9;:]*)m/\x01\1m/g
    s#\x1b\[[0-?]*[ -/]*[@-~]##g
    s#\x1b[ -/]*[0-~]##g
    s/\x1b//g
    s/\x01/\x1b[/g
    /^spawn .* --core$/d'
}

# $VIEWER, else $PAGER, else less; a value whose command is not installed is skipped. Fails when there is none.
pager_cmd() {
  local v w
  for v in "${VIEWER:-}" "${PAGER:-}"; do
    w=""; read -r w _ <<<"$v" || true
    [ -n "$w" ] && command -v "$w" >/dev/null 2>&1 && { printf '%s' "$v"; return 0; }
  done
  command -v less >/dev/null 2>&1 && printf less
}

# stdin in the viewer. less keeps the colors and starts at the end; other viewers get plain text. $VIEWER gets the
# name of a file (unless it ends with "-"): a viewer in its own window (foot -e ...) does not see our stdin.
page_log() { # command
  local w cmd=$1 tmp start rc=0
  read -r w _ <<<"$cmd"
  [ "${w##*/}" != less ] || cmd+=" -R +G"
  {
    if [ "${w##*/}" = less ]; then cat; else LC_ALL=C sed -E 's/\x1b\[[0-9;:]*m//g'; fi
  } | {
    if [ "$1" != "${VIEWER:-}" ] || [[ $1 =~ (^|[[:space:]])-[[:space:]]*$ ]]; then
      sh -c "$cmd"
    else
      tmp=$(mktemp --tmpdir aau-XXXXXX.txt) || exit 1
      cat >"$tmp"
      start=$SECONDS
      sh -c "$cmd \"\$1\"" aau-view "$tmp" </dev/tty || rc=$?
      # a viewer that returns at once may still be reading the file
      if [ "$((SECONDS - start))" -lt 1 ]; then read -rp "Enter = continue " </dev/tty || true; fi
      rm -f -- "$tmp"
      exit "$rc"
    fi
  }
}

# a bare "aau --log" on a terminal is aau-logs; with arguments, or in a pipe, the run log as text
log_cmd() {
  if [ "$#" -eq 0 ] && [ -t 0 ] && [ -t 1 ] && [ -x "$LOGS_BIN" ]; then exec "$LOGS_BIN"; fi
  view_log "$@"
}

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
  [[ ! $n =~ ^0+$ ]] || n=1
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
  local txt rows pager
  if [ -r "$f" ]; then txt=$(cat -- "$f"); else txt=$(as_root cat -- "$f"); fi
  txt=$(printf '%s\n' "$txt" | log_clean)
  rows=$(tput lines 2>/dev/null || echo 24)
  if [ -t 1 ] && pager=$(pager_cmd) \
     && [ "$(printf '%s\n' "$txt" | wc -l)" -ge "$((rows - 1))" ]; then
    printf '%s\n' "$txt" | page_log "$pager"
  else
    printf '%s\n' "$txt"
  fi
}

# aau --history [-q] [N]
show_history() {
  local n=30 quiet=0 a data d m rc r au fp ai w s l c
  for a in "$@"; do
    case "$a" in
      -q|--quiet) quiet=1 ;;
      ''|*[!0-9]*) echo "usage: aau --history [-q] [N]" >&2; return 1 ;;
      *) n=$a ;;
    esac
  done
  setup_colors
  data=$(read_state_file history.log | LC_ALL=C sort -t$'\t' -k1,1)
  [ "$quiet" = 1 ] && data=$(printf '%s\n' "$data" | awk -F'\t' '!($3==0&&$4==0&&$5==0&&$6==0&&$7==0&&$11+0==0&&$8=="-")')
  [ -n "$data" ] || { echo "No history yet (it is written at the end of every run)."; return 0; }
  printf '%s%-19s  %-7s  %-4s  %4s %4s %4s %4s  %4s  %s%s\n' "$DIM" DATE MODE EXIT REPO AUR FP AI WARN "STOPPED / NOTE" "$R"
  while IFS=$'\t' read -r d m rc r au fp w s l reason ai; do
    ai=${ai:-0}   # lines from before the AppImage column have no 11th field
    c=$GRN
    if [ "$rc" = 0 ] && [ "$r$au$fp$ai$w" = 00000 ] && [ "$s" = - ]; then c=$DIM
    elif [ "$rc" = 2 ] || [ "$rc" = 4 ]; then c=$YEL
    elif [ "$rc" != 0 ]; then c=$RED; fi
    [ "$s" = - ] && s=""
    if [ "$rc" = 4 ]; then
      s="Postponed"
      [ -z "$reason" ] || [ "$reason" = - ] || s+=": $reason"
    fi
    printf '%s%-19s  %-7s  %-4s  %4s %4s %4s %4s  %4s  %s%s\n' "$c" "$d" "$m" "$rc" "$r" "$au" "$fp" "$ai" "$w" "$s" "$R"
  done < <(printf '%s\n' "$data" | tail -n "$n")
  echo "${DIM}exit: 0 ok · 1 a step failed · 2 finished with warnings · 3 stopped (needs you) · 4 postponed   |   details: aau --log [-k]${R}"
}

# aau --warnings [-a] [--no-mark] [N]   (identical repeats are merged unless -a)
# Parsing, severity, the unread mark and the output are in aau_warnings.py (shared with aau-logs and the tray).
# Showing the list marks it as read, but only on a terminal.
show_warnings() {
  local n=20 all=0 mark=1 color=0 a py=${BIN%/*}/aau_warnings.py
  for a in "$@"; do
    case "$a" in
      -a|--all) all=1 ;;
      --no-mark) mark=0 ;;
      ''|*[!0-9]*) echo "usage: aau --warnings [-a] [--no-mark] [N]" >&2; return 1 ;;
      *) n=$a ;;
    esac
  done
  [ -t 1 ] || mark=0
  setup_colors
  [ -z "$RED" ] || color=1
  [ -f "$py" ] || py=/usr/lib/aau/aau_warnings.py
  [ -f "$py" ] || { echo "aau: $py is missing (reinstall: ./install.sh)" >&2; return 1; }
  read_state_file warnings.log | python3 -I -B "$py" show "$USER_STATE" "$all" "$n" "$mark" "$color"
}



# aau --notifications [N]: notification activity (including items hidden by settings), from notifications.log
show_notifications() {
  local n=10 a f="$USER_STATE/notifications.log" d u s t b c
  for a in "$@"; do
    case "$a" in ''|*[!0-9]*) echo "usage: aau --notifications [N]" >&2; return 1 ;; *) n=$a ;; esac
  done
  setup_colors
  [ -r "$f" ] || { echo "No notifications recorded yet (the agent writes them to $f)."; return 0; }
  while IFS=$'\t' read -r d u s t b; do
    [ -n "$t$b" ] || continue
    c=$GRN; [ "$s" = sent ] || c=$YEL; [ "$u" = critical ] && c=$RED
    printf '%s%s  %-11s%s  %s%s%s\n' "$DIM" "$d" "$s" "$R" "$c" "$t" "$R"
    printf '%s\n' "${b//$'\036'/$'\n'}" | sed 's/^/    /'
  done < <(tail -n "$n" -- "$f")
  echo "${DIM}states: sent · throttled · undelivered · filtered (hidden by settings; shown with a in aau-logs).${R}"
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
  local f v i k t cok=0 aur_on=0 ab=0 now rc ep reason secs ok_ep lim n cut
  setup_colors
  DR_OK=0; DR_WARN=0; DR_BAD=0
  printf '%saau doctor%s   aau %s\n' "$B" "$R" "$AAU_VERSION"

  dr_head "installed files"
  for f in "$INSTALL_BIN" "$ROOT_BIN" "$CONFIG_BIN" /usr/bin/aau-logs /usr/bin/aau-tray /usr/bin/aau-terminal; do
    if [ ! -x "$f" ]; then dr_bad "$f is missing (reinstall: ./install.sh)"
    elif ! root_trusted_file "$f"; then dr_bad "$f is not root-owned, or is writable by others"
    else dr_ok "$f"; fi
  done
  for f in "$ROOT_BIN" "$CONFIG_BIN"; do
    v=$(sed -n 's/^AAU_VERSION="\([^"]*\)".*$/\1/p' "$f" 2>/dev/null | head -n 1)
    [ -z "$v" ] || [ "$v" = "$AAU_VERSION" ] || dr_warn "${f##*/} is version $v, aau is $AAU_VERSION: partial install (reinstall: ./install.sh)"
  done
  v=$(sed -n 's/^__version__ = "\([^"]*\)".*$/\1/p' /usr/bin/aau-logs 2>/dev/null | head -n 1)
  [ -z "$v" ] || [ "$v" = "$AAU_VERSION" ] || dr_warn "aau-logs is version $v, aau is $AAU_VERSION: partial install (reinstall: ./install.sh)"
  v=$(sed -n 's/^__version__ = "\([^"]*\)".*$/\1/p' /usr/bin/aau-tray 2>/dev/null | head -n 1)
  [ -z "$v" ] || [ "$v" = "$AAU_VERSION" ] || dr_warn "aau-tray is version $v, aau is $AAU_VERSION: partial install (reinstall: ./install.sh)"
  # aau-hm: root-owned copy of hm (src/aau-hm), optional: only the mirror check (opt.hm) uses it
  if [ -e "$HM_BIN" ] || [ -L "$HM_BIN" ]; then
    if hm_trusted; then dr_ok "$HM_BIN"
    else dr_bad "$HM_BIN must be a regular executable file, owned by root and not writable by others (reinstall: ./install.sh)"; fi
  else
    dr_warn "$HM_BIN is missing (optional: only the mirror check needs it; the package ships it when src/aau-hm exists)"
  fi

  dr_head "config ($CONF)"
  load_catalog
  if ! conf_exists; then dr_warn "no config yet: run aau --config"
  elif ! conf_trusted; then dr_bad "refused: $CONF and ${CONF%/*} must be regular, root-owned and not writable by others"
  else
    load_config; notify_apply_config; cok=1
    dr_ok "readable (file version $CONF_VERSION, this aau writes version $CONFIG_VERSION)"
    dr_ok "service notifications: $NT_ENABLED, level $NT_LEVEL, stale alert ${NT_STALE}, repeat ${NT_REPEAT_SECONDS}s"
    [ -z "$CK_DROPPED" ] || dr_warn "$(ck_dropped_text)"
    [ -z "$CONF_INVALID" ] || dr_warn "$(conf_invalid_text)"
    if [ "$(conf_value up.metered)" = no ] && ! busctl --system --auto-start=no status org.freedesktop.NetworkManager >/dev/null 2>&1; then
      dr_warn "Update on a metered connection is no, but NetworkManager is not running: the connection cannot be checked"
    fi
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
  if ! hook_check && [ "$HOOK_STATE" = bad ] && [ "${NT_HOOK:-fallback}" != off ]; then
    dr_warn "notify hook is not run: $HOOK_WHY"
  elif [ "$HOOK_STATE" = ok ]; then
    dr_ok "notify hook $NOTIFY_HOOK (setting: ${NT_HOOK:-fallback}; test: aau --notify-test)"
  elif [ "${NT_HOOK:-fallback}" = only ]; then
    dr_warn "Notify hook is 'only', but there is no $NOTIFY_HOOK: the desktop is used instead"
  fi
  dr_tool pkexec opt "tray: Start / Stop without a terminal (polkit)"
  # the mirror check (opt.hm) runs aau-hm as root: it needs curl and jq, and the file itself (see "installed files")
  i=$(idx_of opt.hm)
  if [ "$i" -ge 0 ] && [ "${V[i]}" = yes ]; then
    if [ -e "$HM_BIN" ]; then
      dr_tool curl opt "mirror check (hm)"
      dr_tool jq opt "mirror check (hm)"
    else
      dr_bad "the mirror check (opt.hm) is on, but $HM_BIN is missing: every run records a warning (the service stops on it). Add src/aau-hm and run ./install.sh, or set opt.hm = no"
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
    for t in git curl jq makepkg fakeroot bsdtar unshare runuser timeout vercmp pkill pgrep nice ionice chrt ip; do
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
    for f in "$RUN_UNIT" "$AGENT_UNIT"; do
      if [ -r "$f" ] && ! grep -qx "X-AAU-Template=$UNIT_TEMPLATE" "$f"; then
        dr_warn "$f was written by another version of aau: run aau --install"
      fi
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
  if [ -r "$SVC_STATE/last-run" ] && read -r _ rc ep reason < "$SVC_STATE/last-run" && [[ $rc =~ ^[0-9]+$ && $ep =~ ^[0-9]+$ ]]; then
    n="root run $(date -d "@$ep" '+%F %T') ($(dr_ago $((now - ep))) ago), exit $rc"
    case "$rc" in
      0) dr_ok "$n" ;;
      2) dr_warn "$n (warnings: aau --warnings)" ;;
      3) if stop_expired "$ep"; then dr_ok "$n (stopped at the services question; restarted since)"
         else dr_warn "$n (stopped, needs you: run aau)"; fi ;;
      4) dr_warn "$n (update postponed${reason:+: $reason})" ;;
      *) dr_bad "$n (failed: aau --log -s)" ;;
    esac
    if paused_until "$now"; then
      dr_warn "automatic updates are paused until $(date -d "@$PAUSE_UNTIL" '+%F %T') (resume: tray menu)"
    elif [ -f "$AGENT_UNIT" ] && agent_hold; then
      dr_ok "automatic updates are waiting: $AGENT_HOLD"
    elif [ -f "$AGENT_UNIT" ]; then
      conf_every 1h; secs=$(parse_interval "$CONF_EVERY")
      if [ $((ep + secs)) -gt "$now" ]; then dr_ok "next round about $(date -d "@$((ep + secs))" '+%F %T') (every $CONF_EVERY)"
      else dr_warn "the next round was due $(dr_ago $((now - ep - secs))) ago (every $CONF_EVERY)"; fi
    fi
  else
    dr_warn "no service run recorded yet ($SVC_STATE/last-run)"
  fi
  lim=${NT_STALE_SECONDS:-259200}
  if [ -r "$USER_STATE/last-ok" ] && read -r ok_ep < "$USER_STATE/last-ok" && [[ $ok_ep =~ ^[0-9]+$ ]]; then
    n="last successful round $(dr_ago $((now - ok_ep))) ago"
    local since=$ok_ep pe
    pe=$(pause_end)
    if [ -n "$pe" ] && [ "$pe" -gt "$since" ]; then since=$pe; fi
    if [ "$lim" -gt 0 ] && [ $((now - since)) -ge "$lim" ]; then dr_bad "$n (limit ${NT_STALE:-3d})"; else dr_ok "$n"; fi
  fi
  cut=$(date -d '7 days ago' '+%F %T')
  n=$(read_state_file ab-refused.log | awk -F'\t' -v c="$cut" '$1 >= c' | wc -l)
  if [ "$n" -gt 0 ]; then dr_warn "$n AUR auto-build refusal(s) in the last 7 days: aau --refused"
  elif [ "$ab" = 1 ]; then dr_ok "the AUR auto-build refused nothing in the last 7 days"; fi

  dr_head "cache"
  n=$(count "$(stale_downloads)")
  if [ "$n" -gt 0 ]; then
    dr_warn "$n stale download-XXXXXX dir(s) in pacman's cache (interrupted downloads, older than ${AAU_DL_STALE_MIN:-1440} min): 'Delete unfinished downloads' (au.dl) removes them; if new ones keep appearing, something interrupts the downloads"
  else
    dr_ok "no stale download dirs in pacman's cache"
  fi

  printf '\n%s ok · %s warning(s) · %s problem(s)\n' "$DR_OK" "$DR_WARN" "$DR_BAD"
  [ "$DR_BAD" -eq 0 ]
}

# ============================================================ aau --status-data (tab Status of aau logs)

# as stop_expired of aau_warnings.py: 0 = the last service run (ended at $1) stopped only at the services question
# and the computer has booted since
stop_expired() {
  local up why
  [[ ${1:-} =~ ^[0-9]{1,12}$ ]] || return 1
  why=$(sed -n 's/^stop=//p' "$SVC_STATE/last.status" 2>/dev/null | tail -n 1)
  [[ $why == "a choice needs you: "*"Select the service(s) to restart"* ]] || return 1
  read -r up _ < "${AAU_UPTIME_FILE:-/proc/uptime}" 2>/dev/null || return 1
  up=${up%%.*}
  [[ $up =~ ^[0-9]+$ ]] || return 1
  [ "$1" -lt $(($(date +%s) - up)) ]
}

# Read-only facts, one record per line, fields separated by TAB. Nothing is changed and no password is ever asked:
# what needs root is looked at only as root or with a valid sudo ticket, otherwise the record says so.
srow() { # fields...
  local a out="" sep=""
  for a in "$@"; do out+="$sep${a//[[:cntrl:]]/ }"; sep=$'\t'; done
  printf '%s\n' "$out"
}

# the lock file is 0640 root:<group of the logs>. Without read access flock fails, which must not be taken for
# "another run holds it"
lock_unreadable() { [ -e "$1" ] && [ ! -r "$1" ]; }
lock_unreadable_text() { # path
  printf '%s is not readable for you (group %s): just added to the group? Log out and in again' \
    "$1" "$(stat -c %G -- "$1" 2>/dev/null || echo '?')"
}

status_can_root() { [ "$(id -u)" = 0 ] || sudo -n true 2>/dev/null; }

# the automatic updates: state, last and next run, what is in the way. Sets STATUS_STOP (why the last run stopped).
status_auto() {
  local now state="" enabled=0 active="" rc="" ep="" why="" next="" secs db lk busy=0
  STATUS_STOP=""
  now=$(date +%s)
  if [ ! -f "$AGENT_UNIT" ]; then
    srow auto absent
  else
    systemctl is-enabled --quiet aau-agent.service 2>/dev/null && enabled=1
    active=$(systemctl is-active aau-agent.service 2>/dev/null)
    case "$active" in
      active|activating|reloading)
        if paused_until "$now"; then state=paused; else state=on; fi
        [ "$enabled" = 1 ] || srow auto-block "aau-agent.service is not enabled: it will not start after a reboot" ;;
      *)
        if [ "$enabled" = 1 ] || [ "$active" = failed ]; then
          state=stopped
          srow auto-block "aau-agent.service is not running (${active:-unknown}): systemctl status aau-agent.service"
        else state=off; fi ;;
    esac
    srow auto "$state" "${PAUSE_UNTIL:-}"
  fi

  lk=${AAU_LOCK:-/run/aau.lock}
  if lock_unreadable "$lk"; then
    busy=1; srow auto-block "$(lock_unreadable_text "$lk")"   # unknown: do not report a run or a leftover db.lck
  elif [ -e "$lk" ] && command -v flock >/dev/null 2>&1 && ! flock -n "$lk" true 2>/dev/null; then
    busy=1; srow auto-run 1
  fi
  db=$(pacman-conf DBPath 2>/dev/null); db=${db:-/var/lib/pacman/}
  if [ "$busy" = 0 ] && [ -e "${db%/}/db.lck" ]; then
    srow auto-block "the pacman database is locked (${db%/}/db.lck): another package manager, or a leftover lock"
  fi

  if [ -r "$SVC_STATE/last-run" ]; then
    read -r _ rc ep why < "$SVC_STATE/last-run"
    [[ $rc =~ ^[0-9]{1,3}$ && $ep =~ ^[0-9]{1,12}$ ]] || { rc=""; ep=""; why=""; }
  elif [ -e "$SVC_STATE/last-run" ]; then
    srow auto-block "cannot read $SVC_STATE/last-run"
  fi
  [ -z "$ep" ] || srow auto-last "$ep" "$rc"
  case "$rc" in
    ""|0|2) ;;
    3) if ! stop_expired "$ep"; then
         [ -r "$SVC_STATE/last.status" ] && STATUS_STOP=$(sed -n 's/^stop=//p' "$SVC_STATE/last.status" 2>/dev/null | tail -n 1)
         srow auto-block "the last run stopped and needs you: ${STATUS_STOP:-see the Warnings tab} (u = run aau)"
       fi ;;
    4) srow auto-block "the last run was postponed${why:+: $why}" ;;
    *) srow auto-block "the last run failed (exit $rc): see the Logs tab" ;;
  esac

  case "$state" in
    paused) srow auto-next "$PAUSE_UNTIL" "" ;;   # the agent starts a round as soon as the pause ends
    on)
      conf_every 1h; secs=$(parse_interval "$CONF_EVERY")
      if agent_hold; then srow auto-block "automatic updates are waiting: $AGENT_HOLD"
      elif boot_wait; then next=$((now + BOOT_LEFT))
      elif [ -n "$ep" ]; then next=$((ep + secs)); fi
      srow auto-next "$next" "$CONF_EVERY" ;;
  esac
}

# the unread news in full, nothing is marked: NEWS_TS = time of the newest one, NEWS_TEXT. rc 0, 10 = none, 1 = error
news_unread() {
  local last=0 out rc
  command -v python3 >/dev/null 2>&1 || { echo "aau: python3 is missing" >&2; return 1; }
  [ -r "$NEWS_LAST" ] && last=$(<"$NEWS_LAST")
  case "$last" in ''|*[!0-9]*) last=0 ;; esac
  out=$(as_user python3 -I -c "$NEWS_PY" full 20 "$last" 2>&1); rc=$?
  case $rc in
    0) ;;
    10) return 10 ;;
    *) echo "aau: could not read the Arch Linux news: $(printf '%s' "${out##*$'\n'}" | news_clean)" >&2; return 1 ;;
  esac
  NEWS_TS=${out%%$'\n'*}
  NEWS_TEXT=$(printf '%s\n' "${out#*$'\n'}" | news_clean)
}

# aau news: only the news and the "last seen" time of a run, nothing is updated
# "new" = the unread ones in full, no question; "peek" and "seen TIME" are the two halves of it for aau-logs
news_cmd() {
  local NEWS_RESULT=failed NEWS_TS="" NEWS_TEXT="" rc=0
  local done_msg="Marked as seen. The service goes on at its next run (update now: aau)."
  case ${1:-} in
    "") ;;
    new|peek)
      news_unread || rc=$?
      if [ "$rc" = 10 ]; then echo "No unread Arch news."; [ "$1" = new ] && return 0; return 10; fi
      [ "$rc" = 0 ] || return 1
      if [ "$1" = peek ]; then printf '%s\n%s\n' "$NEWS_TS" "$NEWS_TEXT"; return 0; fi
      printf '%s\n\n' "$NEWS_TEXT"
      news_mark "$NEWS_TS" || { echo "aau: could not record the news as seen ($NEWS_LAST)" >&2; return 1; }
      echo "$done_msg"; return 0 ;;
    seen)
      news_mark "${2:-}" || { echo "aau: could not record the news as seen ($NEWS_LAST)" >&2; return 1; }
      echo "$done_msg"; return 0 ;;
    *) echo "usage: aau news [new]" >&2; return 1 ;;
  esac
  step_news direct
  case $NEWS_RESULT in
    none) echo "No unread Arch news." ;;
    read) echo "$done_msg" ;;
    unsaved) echo "aau: could not record the news as seen ($NEWS_LAST)" >&2; return 1 ;;
    *) return 1 ;;
  esac
}

# unread Arch news. Looking does not mark them as seen.
status_news() {
  command -v python3 >/dev/null 2>&1 || { srow news-state error "python3 is missing"; return 0; }
  local last=0 tdir out rc line re='^ *[0-9]+\) \[NEW\] ([0-9-]+)  (.*)$'
  [ -r "$NEWS_LAST" ] && last=$(<"$NEWS_LAST")
  case "$last" in ''|*[!0-9]*) last=0 ;; esac
  tdir=$(as_user mktemp -d 2>/dev/null) || { srow news-state error "no temp directory"; return 0; }
  out=$(as_user python3 -I -c "$NEWS_PY" list "${AAU_NEWS_NUM:-5}" "$last" "$tdir/news.json" 2>&1); rc=$?
  as_user rm -rf -- "$tdir"
  out=$(printf '%s\n' "$out" | news_clean)
  case "$rc" in
    0) while IFS= read -r line; do
         [[ $line =~ $re ]] && srow news "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}"
       done <<<"$out" ;;
    10) srow news-state read ;;
    *) srow news-state error "${out##*$'\n'}" ;;
  esac
}

status_held() {
  local n v at why cur
  while read -r n v at why; do
    [ -n "$n" ] || continue
    cur=$(pacman -Q -- "$n" 2>/dev/null | awk '{ print $2 }')
    srow held "$n" "$v" "$at" "$why" "$cur"
  done < <(held_rows)
}

status_ignored() {
  local key out line
  for key in IgnorePkg IgnoreGroup; do
    if ! out=$(pacman-conf "$key" 2>/dev/null); then srow ignore-state error "pacman-conf $key failed"; continue; fi
    while IFS= read -r line; do
      [ -z "$line" ] || srow ignore "$key" "$line"
    done <<<"$out"
  done
}

status_restart() {
  local list u keep
  if reboot_pending; then srow kernel "$(uname -r)" 1; else srow kernel "$(uname -r)" 0; fi
  command -v systemctl >/dev/null 2>&1 || { srow stale-state error "systemctl is missing"; return 0; }
  # without root the memory maps of other users' processes are closed: an empty list would be a false "all fine"
  status_can_root || { srow stale-state noroot; return 0; }
  list=$(probe_root bash -c "$STALE_SH" 2>/dev/null) || { srow stale-state error "the check failed"; return 0; }
  while IFS= read -r u; do
    [ -n "$u" ] || continue
    if svc_keep "$u"; then keep=1; else keep=0; fi
    srow stale "$u" "$keep"
  done <<<"$list"
}

status_pacnew() {
  local out f
  command -v pacdiff >/dev/null 2>&1 || { srow pacnew-state missing; return 0; }
  out=$(probe_root pacdiff -o 2>/dev/null) || { srow pacnew-state error "pacdiff -o failed"; return 0; }
  status_can_root || srow pacnew-state partial
  while IFS= read -r f; do
    [ -z "$f" ] || srow pacnew "$f"
  done <<<"$out"
}

# as the normal user: checkrebuild runs ldd over package files, no reason to do that as root
status_rebuild() {
  local out name
  if ! command -v checkrebuild >/dev/null 2>&1; then
    # without "AUR / local package support" the tool is not missed
    if [ "$(aur_master)" = no ]; then srow rebuild-state off; else srow rebuild-state missing; fi
    return 0
  fi
  out=$(as_user checkrebuild 2>/dev/null) || { srow rebuild-state error "checkrebuild failed"; return 0; }
  while read -r name; do
    [[ $name =~ $AB_NAME_RE ]] && srow rebuild "$name"
  done < <(awk 'NF { print $NF }' <<<"$out")
}

# repository packages the library check (au.libs) recorded as broken, by the service and by your manual runs.
# Only what is still broken now is listed; the records are not changed (the next run cleans them up).
status_libs() {
  local f all="" pkg libs lib keep=""
  [ "${AAU_LIBS:-warn}" != no ] || { srow libs-state error "Check libraries before update is no"; return 0; }
  libs_ready || { srow libs-state missing; return 0; }
  if [ -d "$SVC_STATE" ] && ! { [ -r "$SVC_STATE" ] && [ -x "$SVC_STATE" ]; }; then
    srow libs-state error "the records of the service are not readable (log in again after aau --install)"
  fi
  for f in "$SVC_STATE/libs.broken" "$(state_dir)/libs.broken"; do
    [ -r "$f" ] && all+=$(cat -- "$f")$'\n'
  done
  while IFS= read -r -u 5 lib; do
    pkg=${lib%%: *}; lib=${lib#*: }
    [[ $pkg =~ $AB_NAME_RE && $lib =~ ^[A-Za-z0-9._+-]+$ ]] || continue
    ! libs_still "$pkg" "$lib" || keep+="$pkg: $lib"$'\n'
  done 5< <(awk 'NF && !seen[$0]++' <<<"$all")
  [ -n "$keep" ] || return 0
  while IFS=$'\t' read -r -u 5 pkg libs; do
    srow libs "$pkg" "$libs" "$(libs_hint "$pkg")"
  done 5< <(libs_group "$keep")
}

status_orphans() {
  local out rc name ver err
  out=$(LC_ALL=C pacman -Qdt 2>/dev/null); rc=$?
  # pacman -Qdt exits 1 both for "no orphans" (silent) and for a real error (a message on stderr)
  if [ "$rc" != 0 ] && [ -z "$out" ]; then
    err=$(LC_ALL=C pacman -Qdt 2>&1 >/dev/null)
    if [ -n "$err" ]; then srow orphan-state error "${err%%$'\n'*}"; return 0; fi
  fi
  while read -r name ver; do
    [ -z "$name" ] || srow orphan "$name" "$ver"
  done <<<"$out"
}

# "done <section>" after each one: the view shows it at once. The quick ones come first; news needs status_auto.
status_data() {
  status_local() { local n s d; while IFS=$'\t' read -r n s d; do [ -z "$n" ] || srow local "$n" "$s" "$d"; done < <(lp_status); }
  local s
  for s in auto held ignored orphans pacnew news restart libs rebuild local; do
    "status_$s"
    srow "done" "$s"
  done
  srow end   # a reader that does not see it got a cut-off answer
}

# ============================================================ local packages (aau --local-*)
# packages that no repository and no AUR has, built from a directory of the user. The list is root's file, the
# checks and the build run as the user: makepkg runs the PKGBUILD, so nothing here ever runs as root.
LP_CONF="${AAU_LOCAL_CONF:-/etc/aau/local-packages}"   # lines: NAME DIRECTORY

lp_dir() { awk -v n="$1" '$1 == n { sub(/^[^ ]+ +/, ""); print; exit }' "$LP_CONF" 2>/dev/null; }
lp_names() { awk '$1 !~ /^#/ && NF > 1 { print $1 }' "$LP_CONF" 2>/dev/null; }
lp_git() { GIT_TERMINAL_PROMPT=0 GIT_SSH_COMMAND='ssh -oBatchMode=yes' timeout 30 git "$@"; }
lp_info() { (cd -- "$1" && makepkg --printsrcinfo) 2>/dev/null; }
lp_has() { awk -v n="$2" '$1 == "pkgname" && $3 == n { f = 1 } END { exit !f }' <<<"$1"; }
lp_version() { awk '$1 == "pkgver" { v = $3 } $1 == "pkgrel" { r = $3 } $1 == "epoch" { e = $3 ":" } END { print e v "-" r }' <<<"$1"; }
# the installed version of exactly this name: "pacman -Q NAME" also answers with a package that only provides it
lp_installed() { pacman -Q -- "$1" 2>/dev/null | awk -v n="$1" '$1 == n { print $2 }'; }
lp_owned() { [ -O "$1" ] && [ -f "$1/PKGBUILD" ] && [ -O "$1/PKGBUILD" ]; }
# the PKGBUILD version is below the installed one. Not judged with pkgver(): the file holds an old value until a build
lp_older() { # directory, PKGBUILD version, installed version
  ! grep -qE '^[[:space:]]*(function[[:space:]]+)?pkgver[[:space:]]*\(\)' "$1/PKGBUILD" && [ "$(vercmp "$2" "$3")" -lt 0 ]
}

# "url ref commit" of every git source that can move; fails when one cannot be asked
lp_heads() { # srcinfo
  local src url ref sha
  while read -r src; do
    src=${src#*::}
    case "$src" in git+*) src=${src#git+} ;; git://*) ;; *) continue ;; esac
    url=${src%%#*}; url=${url%%\?*}; ref=HEAD
    case "$src" in
      *'#branch='*) ref=${src##*#branch=}; ref=refs/heads/${ref%%\?*} ;;
      *'#'*) continue ;;   # pinned to a commit or tag
    esac
    sha=$(lp_git ls-remote -- "$url" "$ref" 2>/dev/null | awk 'NR == 1 { print $1 }')
    [ -n "$sha" ] || return 1
    printf '%s %s %s\n' "$url" "$ref" "$sha"
  done < <(awk '$1 ~ /^source(_[a-z0-9_]+)?$/ { print $3 }' <<<"$1")
}

# the installed build is the PKGBUILD version with a number added to pkgrel (install.sh: 1.1-1.20261227172040)
lp_stamped() { [[ $2 == "$1".* && ${2#"$1".} =~ ^[0-9]+$ ]]; } # PKGBUILD version, installed version

# the installed version names the commit (1.2.r3.g1a2b3c4, r120.1a2b3c4) of the only git source and it is the head
lp_built_from() { # srcinfo, installed version, heads
  local v=${2#*:} url ref sha
  [ "$(awk '$1 ~ /^source(_[a-z0-9_]+)?$/ && $3 ~ /(^|::)git(\+|:\/\/)/' <<<"$1" | wc -l)" = 1 ] || return 2
  v=${v%-*}
  [[ $v =~ (^|[._+])g([0-9a-f]{7,40})($|[._+]) || $v =~ (^|[._+])r[0-9]+[._]()([0-9a-f]{7,40})($|[._+]) ]] || return 2
  v=${BASH_REMATCH[2]:-${BASH_REMATCH[3]}}
  read -r url ref sha <<<"$3"
  [[ $sha == "$v"* ]]
}

lp_state() { # name, names that need a rebuild -> one line: name TAB state TAB detail
  local n=$1 dir info have new heads rec behind built note=""
  dir=$(lp_dir "$n")
  lp_say() { printf '%s\t%s\t%s\n' "$n" "$1" "$2"; }
  have=$(lp_installed "$n")
  [ -n "$have" ] || { lp_say gone "not installed"; return; }   # removed: not a problem, the directory is kept
  [ -f "$dir/PKGBUILD" ] || { lp_say missing "no PKGBUILD in $dir"; return; }
  lp_owned "$dir" || { lp_say error "the directory or PKGBUILD is not yours"; return; }
  info=$(lp_info "$dir") && lp_has "$info" "$n" || { lp_say error "the PKGBUILD does not build $n"; return; }
  new=$(lp_version "$info")
  { ! lp_older "$dir" "$new" "$have" || lp_stamped "$new" "$have"; } && grep -qxF -- "$n" <<<"$2" && { lp_say rebuild "libraries changed"; return; }
  if lp_git -C "$dir" rev-parse -q --verify '@{u}' >/dev/null 2>&1; then
    lp_git -C "$dir" fetch -q >/dev/null 2>&1 || note="could not fetch the PKGBUILD repository"
    behind=$(lp_git -C "$dir" rev-list --count 'HEAD..@{u}' -- . 2>/dev/null)
    [ "${behind:-0}" = 0 ] || { lp_say remote "PKGBUILD repository: $behind new commit(s)"; return; }
  fi
  [ "$(vercmp "$new" "$have")" -le 0 ] || { lp_say newer "PKGBUILD has $new"; return; }
  ! lp_older "$dir" "$new" "$have" || lp_stamped "$new" "$have" || { lp_say older "PKGBUILD has $new, installed is $have"; return; }
  rec=$(state_dir)/local/$n
  heads=$(lp_heads "$info") || { lp_say unknown "could not ask the source for new commits"; return; }
  if [ -n "$heads" ]; then
    built=0; lp_built_from "$info" "$have" "$heads" || built=$?   # 0 the head, 1 another commit, 2 not named
    if [ "$built" != 0 ]; then
      if [ -f "$rec" ]; then
        [ "$heads" = "$(cat -- "$rec")" ] || { lp_say commits "new commits in the source"; return; }
      elif [ "$built" = 1 ]; then lp_say commits "the source is at another commit than the installed build"; return
      else lp_say unknown "commits unknown until the first build with u"; return
      fi
    fi
  fi
  lp_say ok "$note"
}

lp_status() {
  local n rebuild=""
  [ "$(id -u)" != 0 ] || return 0
  [ -n "$(lp_names)" ] || return 0
  ! command -v checkrebuild >/dev/null 2>&1 || rebuild=$(checkrebuild 2>/dev/null | awk 'NF { print $NF }')
  while read -r n; do lp_state "$n" "$rebuild" </dev/null; done < <(lp_names)
}

lp_yes() { local a; read -rp "$1 [y/N] " a && [[ $a == [yY] ]]; }

lp_built_on() { LC_ALL=C pacman "$@" 2>/dev/null | sed -n 's/^Build Date *: //p'; } # -Qi name | -Qip file

# Install what was just built: of a split package only the parts you already have, the one asked for, and the parts
# these need from the same build. The others are named and left alone.
lp_install() { # directory, name
  local dir=$1 list f p s dep need more=1
  local -A file=() want=()
  list=$(cd -- "$dir" && makepkg --packagelist) || return 1
  while IFS= read -r f; do
    [ -f "$f" ] || continue   # listed, but not built (no debug package, say)
    p=$(LC_ALL=C pacman -Qp -- "$f" 2>/dev/null | awk '{ print $1 }')
    [ -n "$p" ] || { echo "aau: cannot read $f" >&2; return 1; }
    file[$p]=$f
  done <<<"$list"
  [ -n "${file[$2]:-}" ] || { echo "aau: the build left no package $2" >&2; return 1; }
  want[$2]=1
  for p in "${!file[@]}"; do
    [ -z "$(lp_installed "$p")" ] || want[$p]=1
  done
  while [ "$more" = 1 ]; do
    more=0
    for p in "${!want[@]}"; do
      while IFS= read -r dep; do
        [ -n "$dep" ] || continue
        ! pacman -T "$dep" >/dev/null 2>&1 || continue   # an installed package satisfies it
        need=${dep%%[<>=]*}
        for s in "${!file[@]}"; do
          [ -z "${want[$s]:-}" ] || continue
          [ "$s" = "$need" ] || grep -qxF -- "$need" < <(bsdtar -xOf "${file[$s]}" .PKGINFO 2>/dev/null |
            sed -n 's/^provides = //p' | sed 's/[<>=].*//') || continue
          want[$s]=1; more=1
          echo "aau: adding $s: $p needs $dep"
          break
        done
      done < <(bsdtar -xOf "${file[$p]}" .PKGINFO 2>/dev/null | sed -n 's/^depend = //p')
    done
  done
  local -a files=()
  for p in "${!file[@]}"; do
    if [ -n "${want[$p]:-}" ]; then files+=("${file[$p]}"); else echo "aau: not installed, skipped: $p"; fi
  done
  sudo pacman -U -- "${files[@]}" || return 1
  # pacman may end with success after a "no": see that the new build is what is installed
  for p in "${!want[@]}"; do
    [ "$(lp_built_on -Qi -- "$p")" = "$(lp_built_on -Qip -- "${file[$p]}")" ] ||
      { echo "aau: $p was not installed" >&2; return 1; }
  done
}

# aur-scan on the recipe files before makepkg runs any of them, with the settings of the AUR check ("Packages",
# AAU_AURCK=0). Only the files at the top level are scanned, as the check and the auto-build do.
# rc 0 = go on (passed, switched off, no aur-scan, or you said so)
lp_scan() { # directory name
  local tmp rc=0 AAU_CK_IGNORE
  [ "${AAU_AURCK:-1}" != 0 ] && [ "$(aurck_flag ck.scan)" = 1 ] || return 0
  AAU_CK_IGNORE=$(aurck_ignore_value)
  ! ab_scan_ignored "$2" || { echo "aau: aur-scan skipped for $2 (switched off in 'Packages')"; return 0; }
  command -v aur-scan >/dev/null 2>&1 || { echo "aau: warning: aur-scan not found; $2 is not scanned" >&2; return 0; }
  tmp=$(mktemp -d) || return 1
  if mkdir -- "$tmp/r" &&
     find "$1" -maxdepth 1 -type f -size -257k ! -name '.*' ! -name '*.pkg.tar*' -exec cp -t "$tmp/r" -- {} +; then
    timeout 180 aur-scan check --no-deps --no-confirm --fail-on high --local "$tmp/r" > "$tmp/out" 2>&1 < /dev/null || rc=$?
  else
    rc=1; echo "aau: could not copy the recipe files" > "$tmp/out"
  fi
  [ "$rc" = 0 ] || ab_text < "$tmp/out"
  rm -rf -- "$tmp"
  [ "$rc" != 0 ] || return 0
  lp_yes "aur-scan did not pass for $2 (exit $rc). Build it anyway?"
}

# The service builds a local package only from the recipe you accepted. lp_update asks for that review before the
# build (--gate: a "no" or a failure fails, so nothing is built); a first install is reviewed after it (--pending asks
# nothing when the folder is accepted as it is). Never recorded without your yes.
lp_reviewed() { [ "${AAU_AB:-0}" = 1 ] && ab_lr_want "$1" && [ -x "$ROOT_BIN" ]; }
lp_review() { # name [--gate]
  local -a opt=()
  lp_reviewed "$1" || return 0
  if ! pacman -Qmq -- "$1" >/dev/null 2>&1; then   # the service takes its candidates from pacman -Qm
    echo "aau: $1 is also in a repository: the service does not build it, so there is no recipe to review"
    return 0
  fi
  [ -z "${NO_COLOR:-}" ] || opt=(--no-color)   # sudo drops NO_COLOR
  echo "aau: the auto-build builds $1 too: checking its recipe against your review"
  as_root "$ROOT_BIN" --accept-aur ${opt[@]+"${opt[@]}"} --pending ${2:+"$2"} "$1" && return 0
  [ -z "${2:-}" ] || return 1
  echo "aau: $1 is installed, but its recipe was not reviewed: aau --accept-aur $1" >&2
}

# Is the review the one question about these commits? Yes when they change the PKGBUILD by more than the version that
# pkgver() writes, or an install script and nothing but recipe files. Else the pull is asked about, with its diff: the
# review remembers only the install script that the recipe names, so one it does not name must not let code in unasked.
# Decided by git alone: which local files the recipe names would take makepkg --printsrcinfo, which runs the PKGBUILD
# before the scan and the review.
lp_recipe_changed() { # directory, commit
  local changed all old new v
  changed=$(git -C "$1" diff --name-only --no-renames --relative "HEAD...$2" -- .) || return 1
  all=$(git -C "$1" diff --name-only --no-renames --no-relative "HEAD...$2") || return 1   # outside the directory too
  if grep -qE '^[^/]+\.install$' <<<"$changed" && ! grep -qvE '^(PKGBUILD|\.SRCINFO|[^/]+\.install)$' <<<"$changed" &&
     [ "$(grep -c . <<<"$all")" = "$(grep -c . <<<"$changed")" ]; then
    return 0
  fi
  grep -qxF PKGBUILD <<<"$changed" || return 1
  old=$(git -C "$1" show HEAD:./PKGBUILD) && new=$(git -C "$1" show "$2:./PKGBUILD") || return 0
  grep -qE '^[[:space:]]*(function[[:space:]]+)?pkgver[[:space:]]*\(\)' <<<"$old" || return 0
  v=$(sed -n 's/^pkgver=\([^ ]*\).*/\1/p' <<<"$new" | head -n 1)
  [[ $v =~ ^[A-Za-z0-9._+~]+$ ]] || return 0
  [ "$(sed "s/^pkgver=[^ ]*/pkgver=$v/; s/^pkgrel=[^ ]*/pkgrel=1/" <<<"$old")" != "$new" ]
}

# take back a pull that you did not accept, with the pkgver() bump it removed: nothing unaccepted stays in the
# folder, where makepkg --printsrcinfo (aau logs) would run it with your rights
lp_unpull() { # directory, commit before the pull, PKGBUILD content before it ("" = unmodified)
  git -C "$1" reset -q --keep "$2" || { echo "aau: could not undo the pull in $1" >&2; return 1; }
  [ -z "$3" ] || printf '%s\n' "$3" > "$1/PKGBUILD"
}

# The lock of the aau runs, held on fd 8 until this process ends, so that no service round builds or installs the
# package during your build. Taken after the review: aau-root takes the same lock. What the build starts gets no
# copy of fd 8 (8<&-), or a daemon it leaves behind would keep the lock.
lp_lock() {
  local lk=${AAU_LOCK:-/run/aau.lock}   # AAU_LOCK: only the tests set it
  command -v flock >/dev/null 2>&1 && [ -e "$lk" ] || return 0
  { exec 8<"$lk"; } 2>/dev/null || { echo "aau: cannot read $lk: the service may build at the same time" >&2; return 0; }
  ! flock -n 8 || return 0
  echo "aau: another aau run (the service?) is active, waiting for it (up to 30 min)" >&2
  flock -w 1800 8 || { echo "aau: the other run did not end: nothing was built" >&2; return 1; }
}

# makepkg writes the result of pkgver() into the PKGBUILD (and sets pkgrel=1), so a build leaves it modified and
# git refuses a pull that changes it. True when that is the only change: the committed file with these two lines
# rewritten is the file on disk. Any other edit of yours is kept.
lp_bumped() { # directory
  local v
  ! git -C "$1" diff --quiet HEAD -- PKGBUILD 2>/dev/null || return 1
  grep -qE '^[[:space:]]*(function[[:space:]]+)?pkgver[[:space:]]*\(\)' < <(git -C "$1" show HEAD:./PKGBUILD 2>/dev/null) || return 1
  v=$(sed -n 's/^pkgver=\([^ ]*\).*/\1/p' "$1/PKGBUILD" | head -n 1)
  [[ $v =~ ^[A-Za-z0-9._+~]+$ ]] || return 1
  git -C "$1" show HEAD:./PKGBUILD | sed "s/^pkgver=[^ ]*/pkgver=$v/; s/^pkgrel=[^ ]*/pkgrel=1/" | cmp -s - "$1/PKGBUILD"
}

# fast-forward to the reviewed commit; the pkgver() bump of an earlier build is taken back first (the next build
# writes it again), and put back if git does not merge
lp_merge() { # directory, commit
  local keep=""
  if lp_bumped "$1"; then
    keep=$(cat -- "$1/PKGBUILD") && git -C "$1" checkout -q HEAD -- PKGBUILD || return 1
  fi
  git -C "$1" merge --ff-only "$2" && return 0
  [ -z "$keep" ] || printf '%s\n' "$keep" > "$1/PKGBUILD"
  return 1
}

lp_update() { # name
  local n=${1:-} dir info target heads rec have new ask prefix other tmp gate=0 before="" keep=""
  [ "$(id -u)" != 0 ] || { echo "aau: run it as your user, not root" >&2; return 1; }
  dir=$(lp_dir "$n")
  [ -n "$dir" ] || { echo "aau: no directory for $n (aau --local-add $n)" >&2; return 1; }
  lp_owned "$dir" || { echo "aau: $dir: no PKGBUILD of yours there" >&2; return 1; }
  have=$(lp_installed "$n")
  # the review is then the one question, before the build. Not for a name that a repository has too: aau-root reviews
  # foreign packages only, and its refusal must not stop your build
  [ -z "$have" ] || ! lp_reviewed "$n" || ! pacman -Qmq -- "$n" >/dev/null 2>&1 || gate=1
  if git -C "$dir" rev-parse -q --verify '@{u}' >/dev/null 2>&1; then
    git -C "$dir" fetch || echo "aau: could not fetch, going on with the files you have" >&2
    target=$(git -C "$dir" rev-parse '@{u}') || return 1
    if [ "$(git -C "$dir" rev-list --count "HEAD..$target" -- .)" = 0 ]; then
      :
    elif [ "$gate" = 1 ] && lp_recipe_changed "$dir" "$target"; then
      before=$(git -C "$dir" rev-parse HEAD) || return 1
      ! lp_bumped "$dir" || keep=$(cat -- "$dir/PKGBUILD")
      printf '\nThe pull changes:\n%s\n' "$(git -C "$dir" diff --stat "HEAD...$target" | ab_text)"
      lp_merge "$dir" "$target" || { echo "aau: git did not merge (see above): nothing was built, sort it out by hand" >&2; return 1; }
    else
      # the screen you decide on: .gitattributes of the repository cannot hide a change, no terminal codes in it
      tmp=$(mktemp -d) || return 1
      git -C "$dir" diff --text --no-color --no-ext-diff --no-textconv "HEAD...$target" -- . > "$tmp/diff" ||
        { rm -rf -- "$tmp"; echo "aau: cannot show the changes" >&2; return 1; }
      AB_COLOR=0; if ab_tty && [ -z "${NO_COLOR:-}" ]; then AB_COLOR=1; fi
      ab_text < "$tmp/diff" | ab_color_diff > "$tmp/show"
      ab_page "$tmp/show"
      rm -rf -- "$tmp"; AB_COLOR=0
      ask="Pull these changes into $dir?"
      prefix=$(git -C "$dir" rev-parse --show-prefix)
      if [ -n "$prefix" ]; then
        ask="Pull these changes into $dir (the whole repository is updated)?"
        # the merge brings these too, and a PKGBUILD may use files outside its directory
        other=$(git -C "$dir" diff --stat "HEAD...$target" -- ':/' ":(top,exclude,literal)${prefix%/}")
        [ -z "$other" ] || printf '\nAlso changed outside this directory:\n%s\n' "$(ab_text <<<"$other")"
      fi
      if lp_yes "$ask"; then
        lp_merge "$dir" "$target" || { echo "aau: git did not merge (see above): nothing was built, sort it out by hand" >&2; return 1; }
      else
        lp_yes "Build the files you have now?" || return 1
      fi
    fi
  fi
  [ -z "$before" ] || trap 'lp_unpull "$dir" "$before" "$keep"; exit 130' INT TERM HUP
  # the scan comes first: before lp_info (makepkg --printsrcinfo already runs the PKGBUILD) and before the review,
  # which records your yes: a recipe that you do not build after the scan must not be left accepted for the service
  if ! lp_scan "$dir" "$n"; then
    [ -z "$before" ] || lp_unpull "$dir" "$before" "$keep"
    trap - INT TERM HUP
    return 1
  fi
  if [ "$gate" = 1 ]; then   # before anything of the recipe runs with your rights
    if ! lp_review "$n" --gate; then
      [ -z "$before" ] || lp_unpull "$dir" "$before" "$keep"
      trap - INT TERM HUP
      echo "aau: the recipe of $n was not accepted: nothing was built" >&2
      return 1
    fi
    trap - INT TERM HUP   # accepted: Ctrl+C while waiting for the lock must not take the pull back
    lp_lock || return 1
  fi
  trap - INT TERM HUP
  info=$(lp_info "$dir" 8<&-) && lp_has "$info" "$n" || { echo "aau: the PKGBUILD in $dir does not build $n" >&2; return 1; }
  new=$(lp_version "$info")
  if [ -n "$have" ] && lp_older "$dir" "$new" "$have"; then
    echo "aau: the PKGBUILD in $dir has $n $new, OLDER than the installed $have."
    echo "aau: building it downgrades the package; changes that only the installed build has are lost."
    lp_yes "Build and install the older version?" || return 1
  fi
  heads=$(lp_heads "$info" 8<&-) || heads=""   # read before the build: a commit that lands meanwhile shows up again
  (cd -- "$dir" && makepkg -sCf) 8<&- || return 1
  lp_install "$dir" "$n" 8<&- || return 1
  rec=$(state_dir)/local/$n
  if [ -n "$heads" ]; then mkdir -p -- "${rec%/*}" && printf '%s\n' "$heads" > "$rec"; else rm -f -- "$rec"; fi
  [ "$gate" = 1 ] || lp_review "$n"
}

# -git packages from the AUR that you build yourself: is the source past the commit the installed version names?
# Only .SRCINFO is read (nothing of the recipe runs), only https sources are asked.
vc_bases() { # name... -> name TAB pkgbase, from the configured source
  local n json
  local -a args=()
  for n in "$@"; do args+=(--data-urlencode "arg[]=$n"); done
  json=$(curl -gfsS -m 30 -G "$(ab_url)/rpc" -d v=5 -d type=info "${args[@]}" 2>/dev/null) || return 1
  jq -r '.results[] | [.Name, .PackageBase] | @tsv' <<<"$json"
}

vc_state() { # name pkgbase installed-version
  local n=$1 repo info heads built=0
  vc_say() { printf '%s\t%s\t%s\n' "$n" "$1" "$2"; }
  [[ $2 =~ ^[A-Za-z0-9@_+][A-Za-z0-9@._+-]*$ ]] || { vc_say unknown "not found in $(ab_src)"; return; }
  repo=$(state_dir)/aur-info/$2.git
  [ -d "$repo" ] || { mkdir -p -- "${repo%/*}" && git init -q --bare "$repo"; } >/dev/null 2>&1
  local -a depth=()
  ab_vaur || depth=(--depth 1)   # VAUR serves git over dumb HTTP, which cannot fetch shallow
  lp_git --git-dir="$repo" fetch -q "${depth[@]}" "$(ab_url)/$2.git" >/dev/null 2>&1 &&
    info=$(git --git-dir="$repo" show FETCH_HEAD:.SRCINFO 2>/dev/null) ||
    { vc_say unknown "could not read the recipe from $(ab_src)"; return; }
  # the name before "::" is cut off as lp_heads cuts it: the URL checked here is the URL that is asked
  if awk '$1 ~ /^source(_[a-z0-9_]+)?$/ { s = $3; if (i = index(s, "::")) s = substr(s, i + 2); if (s ~ /^git(\+|:)/ && s !~ /^git\+https:/) f = 1 }
          END { exit !f }' <<<"$info"; then
    vc_say unknown "a git source is not https: not asked"; return
  fi
  heads=$(lp_heads "$info") || { vc_say unknown "could not ask the source for new commits"; return; }
  [ -n "$heads" ] || { vc_say ok "the source is pinned"; return; }
  lp_built_from "$info" "$3" "$heads" || built=$?
  case "$built" in
    0) vc_say ok "" ;;
    1) vc_say commits "new commits in the source" ;;
    *) vc_say unknown "the version does not name one commit" ;;
  esac
}

vc_status() {
  local n rows b
  local -a names=()
  local -A base=()
  [ "$(id -u)" != 0 ] || return 0
  while read -r n; do
    [[ $n == *-git ]] && [ -z "$(lp_dir "$n")" ] && names+=("$n")
  done < <(pacman -Qmq 2>/dev/null)
  [ "${#names[@]}" -gt 0 ] || return 0
  rows=$(vc_bases "${names[@]}") || return 1
  while IFS=$'\t' read -r n b; do [ -z "$n" ] || base[$n]=$b; done <<<"$rows"
  for n in "${names[@]}"; do
    vc_state "$n" "${base[$n]:--}" "$(pacman -Q -- "$n" 2>/dev/null | awk '{ print $2 }')" </dev/null
  done
}

vc_rebuild() { # name: rebuild one -git package with paru, from the configured source
  local n=${1:-}
  [ "$(id -u)" != 0 ] || { echo "aau: run it as your user, not root" >&2; return 1; }
  [[ $n == *-git ]] && grep -qxF -- "$n" < <(pacman -Qmq 2>/dev/null) ||
    { echo "usage: aau --aur-rebuild PACKAGE (an installed -git package from the AUR)" >&2; return 1; }
  command -v paru >/dev/null 2>&1 || { echo "aau: paru not installed" >&2; return 1; }
  [ "${AAU_AURCK:-1}" = 0 ] || run_aurck "$n" || lp_yes "The AUR check reported a problem. Build $n anyway?" || return 1
  paru_src_args
  paru_fix_clones
  paru "${PARU_SRC[@]}" -S --aur --rebuild --review -- "$n"
}

lp_write() { # name [directory]: replace or drop the line, as root
  local new
  new=$( { awk -v n="$1" '$1 != n' "$LP_CONF" 2>/dev/null; [ -z "${2:-}" ] || printf '%s %s\n' "$1" "$2"; } )
  if [ -w "${LP_CONF%/*}" ]; then printf '%s\n' "$new" > "$LP_CONF"
  else # before the first save of the config there is no /etc/aau yet
    { [ -d "${LP_CONF%/*}" ] || sudo install -d -m 755 -o root -g root -- "${LP_CONF%/*}"; } &&
      printf '%s\n' "$new" | sudo tee "$LP_CONF" >/dev/null && sudo chmod 644 "$LP_CONF"
  fi
}

# prints the absolute path when DIRECTORY has a PKGBUILD of yours that builds the package (nothing is written)
lp_check() { # name directory
  local n=${1:-} dir=${2:-} info
  dir=${dir/#\~/$HOME}
  dir=$(cd -- "$dir" 2>/dev/null && pwd) || { echo "aau: no such directory" >&2; return 1; }
  lp_owned "$dir" || { echo "aau: $dir: no PKGBUILD of yours there" >&2; return 1; }
  info=$(lp_info "$dir") && lp_has "$info" "$n" || { echo "aau: the PKGBUILD there does not build $n" >&2; return 1; }
  printf '%s\n' "$dir"
}

lp_add() { # name [directory]
  local n=${1:-} dir=${2:-}
  [[ $n =~ ^[A-Za-z0-9@_+][A-Za-z0-9@._+-]*$ ]] || { echo "usage: aau --local-add PACKAGE [DIRECTORY]" >&2; return 1; }
  [ "$(id -u)" != 0 ] || { echo "aau: run it as your user (it asks for sudo itself)" >&2; return 1; }
  [ -n "$dir" ] || read -rep "Directory with the PKGBUILD of $n (empty = cancel): " dir || return 1
  [ -n "$dir" ] || return 1
  dir=$(lp_check "$n" "$dir") || return 1
  lp_write "$n" "$dir" && echo "aau: $n is built from $dir"
}

lp_list() { cat -- "$LP_CONF" 2>/dev/null; }

# ============================================================ aau --plan
pl_asks() { [ "$1" = ask ] || [ "$1" = stop ]; }
pl_val() { local i; i=$(idx_of "$1"); [ "$i" -ge 0 ] || return 0; mode_val "$i"; printf '%s' "$MV"; }

# What a run would do now, without doing it: pending updates, the AUR check, what would be held back and the
# questions on which the service would stop. Read-only (the AUR check and checkupdates are what aau runs anyway).
aau_plan() {
  local prof=service repo aur fp ai nai nrepo naur nfp nupd held t v rc n o names tdir last out lbl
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
  if [ "${AAU_AUR_ON:-0}" = 1 ] && command -v paru >/dev/null 2>&1; then
    aur=$(aur_update_list) || { echo "aau: could not check for AUR updates (paru -Qua)" >&2; return 1; }
  fi
  if [ "${AAU_FLATPAK:-1}" = 1 ] && have_user && command -v flatpak >/dev/null 2>&1; then
    fp=$(flatpak remote-ls --updates --columns=application) || return 1
  fi
  nrepo=$(count "$repo"); naur=$(count "$aur"); nfp=$(count "$fp")
  dr_head "updates"
  ai=""; nai=""
  ai_backend
  if [ "${AAU_APPIMAGE:-0}" = 1 ] && have_user && [ -n "$AI_TOOL" ]; then
    if ai=$(ai_pending); then nai=$(count "$ai"); else nai="?"; fi
  fi
  if [ -n "$nai" ]; then printf '  repo %s · AUR %s · Flatpak %s · AppImage %s (%s)\n' "$nrepo" "$naur" "$nfp" "$nai" "$AI_TOOL"
  else printf '  repo %s · AUR %s · Flatpak %s\n' "$nrepo" "$naur" "$nfp"; fi
  [ "$nrepo" -gt 0 ] && sed 's/^/    /' <<<"$repo"
  [ "$naur" -gt 0 ] && sed 's/^/    AUR  /' <<<"$aur"
  [ -z "$ai" ] || awk 'NF { v = $NF; $NF = ""; sub(/ +$/, ""); printf "    AppImage  %s -> %s\n", $0, v }' <<<"$ai"

  # what makes a run "have updates" (news, "Proceed with update?"): a manual run counts pending AppImage updates too,
  # like core_main; the service's root part never sees them (the agent updates them without asking)
  nupd=$((nrepo + naur + nfp))
  if [ "$prof" = manual ] && [[ $nai =~ ^[0-9]+$ ]]; then nupd=$((nupd + nai)); fi

  dr_head "AUR check"
  AAU_HOLD=""; AAU_HOLD_INFRA=0
  local check_failed=0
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
      check_failed=1
    fi
  fi
  if [ "$check_failed" = 1 ] && [ "$naur" -gt 0 ] && [ "$prof" = manual ]; then
    if ! aurck_keep "$aur"; then notes+=("all AUR updates would be skipped (AUR check)")
    elif [ -n "$HOLD_AUR" ]; then notes+=("AUR updates that would be held back: $HOLD_AUR"); fi
  fi
  held=$(held_back "$repo")
  if [ -n "$held" ] && [ "$AAU_HOLD_INFRA" = 1 ]; then
    blocked+=("the update would NOT run: the AUR check could not vouch for the pending chaotic-aur updates ($held), no partial upgrade")
  elif [ -n "$held" ]; then
    notes+=("held back from pacman -Syu (partial upgrade): $held")
  fi

  if command -v python3 >/dev/null 2>&1 && tdir=$(mktemp -d); then
    last=0; [ -r "$NEWS_LAST" ] && last=$(<"$NEWS_LAST")
    case "$last" in ''|*[!0-9]*) last=0 ;; esac
    out=$(python3 -I -c "$NEWS_PY" list "${AAU_NEWS_NUM:-5}" "$last" "$tdir/news.json" 2>&1); rc=$?
    rm -rf -- "$tdir"
    case "$rc" in
      0) v=$(pl_val au.news)
         if pl_asks "$v"; then stops+=("new Arch news (Select the news to read = $v)")
         elif [ "$prof" = service ]; then notes+=("new Arch news would be skipped and stay unread for your next manual run")
         else notes+=("new Arch news would be skipped and marked as seen"); fi ;;
      10) ;;
      *) notes+=("could not read the Arch news: $(printf '%s' "${out##*$'\n'}" | news_clean)") ;;
    esac
  fi

  if [ "$nupd" -gt 0 ]; then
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
      [ "$(pl_val au.libs)" != stop ] || ! libs_ready || stops+=("library check: a repository package would lose a library (au.libs = stop)")
      notes+=("other pacman questions: PGP key = $(pl_val pm.pgp), replace = $(pl_val pm.replace), remove = $(pl_val pm.remove), delete file = $(pl_val pm.delete), provider = $(pl_val pm.provider)")
    fi
    if [ "$naur" -gt 0 ]; then
      if [ "$prof" = service ]; then
        notes+=("$naur AUR update(s) wait for a manual run (the service never builds through paru)")
        if [ "${AAU_AB:-0}" = 1 ]; then
          names=""
          while read -r n _; do
            [ -n "$n" ] || continue
            if ab_listed "$n"; then names+="${names:+ }$n"; fi
          done <<<"$aur"
          [ -z "$names" ] || notes+=("auto-build would be tried for: $names (baseline, cooldown, aur-scan and package gates decide at run time)")
        fi
      elif [ "$(pl_val pr.noreview)" = yes ]; then
        notes+=("$naur AUR update(s): paru builds them WITHOUT review (pr.noreview = yes)")
        v=$(pl_val pm.install)
        case "$v" in
          yes) ;;
          no)  notes+=("paru's 'Proceed with installation?' is answered no: no AUR update would be built") ;;
          *)   stops+=("paru: Proceed with installation? (pm.install = $v)") ;;
        esac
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
      case "$v" in yes) notes+=("$n orphan package(s) would be removed") ;; no) notes+=("$n orphan package(s) left alone$([ "$prof" = service ] && echo ', silently')") ;; notify) notes+=("$n orphan package(s) left alone, the report reminds you") ;;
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
        elif [ "$v" = notify ]; then notes+=("$n .pacnew/.pacsave file(s): the service only reminds you, merge them with aau")
        elif [ "$prof" = service ]; then stops+=("$n .pacnew/.pacsave file(s): the pacdiff merge needs you")
        else notes+=("$n .pacnew/.pacsave file(s): you merge them with pacdiff"); fi
      fi
    fi
    if have_user && command -v flatpak >/dev/null 2>&1; then
      t=$(flatpak_unused_list); n=$(count "$t")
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
# Check package availability before invoking pacman. Each pacman invocation commits separately.
# 0 = safe to plan, 1 = package state changed, 2 = an install is already undone.
rollback_package_state() {
  local op=$1 cur=$2 old=$3 new=$4
  case "$op" in
    installed) [ -n "$cur" ] || return 2; [ "$cur" = "$old" ] ;;
    removed)   [ -z "$cur" ] ;;
    *)         [ -n "$new" ] && [ "$cur" = "$new" ] ;;
  esac
}

# Return the exact archive or the repository fallback used by rollback.
rollback_package_source() {
  local op=$1 name=$2 version=$3 cd f
  shift 3
  for cd in "$@"; do
    for f in "${cd%/}/$name-$version-"*.pkg.tar.*; do
      [ -f "$f" ] || continue
      case "$f" in *.sig) continue ;; esac
      if [ "$(pacman -Qp -- "$f" 2>/dev/null)" = "$name $version" ]; then
        printf '%s\n' "$f"
        return 0
      fi
    done
  done
  if [ "$op" = removed ] && pacman -Si -- "$name" >/dev/null 2>&1; then
    printf '%s\n' repository
    return 0
  fi
  return 1
}

# Query archive metadata in bounded batches. With a damaged archive pacman can
# omit a row, so split failed batches to isolate unreadable files.
rollback_archive_batch() {
  local -n candidates=$1 expected=$2 found_archives=$3
  local start=$4 count=$5 offset index output half
  local -a rows=()
  if output=$(pacman -Qp -- "${candidates[@]:start:count}" 2>/dev/null); then
    mapfile -t rows <<<"$output"
  fi
  if [ "${#rows[@]}" -ne "$count" ]; then
    [ "$count" -gt 1 ] || return 0
    half=$((count / 2))
    rollback_archive_batch "$1" "$2" "$3" "$start" "$half"
    rollback_archive_batch "$1" "$2" "$3" "$((start + half))" "$((count - half))"
    return 0
  fi
  for ((offset=0; offset<count; offset++)); do
    index=$((start + offset))
    output=${rows[offset]}
    if [ "$output" = "${expected[index]}" ]; then
      found_archives["$output"]=${candidates[index]}
    fi
  done
}

# Evaluate history with a single installed-package snapshot and batched lookups.
rollback_package_states() {
  local packages key op name old new version state cd f target i count source repo_loaded=0
  local -a cdirs=() keys=() states=() versions=() targets=() repo_names=()
  local -a archives=() archive_targets=()
  local -A installed=() searched=() available=() repo=()
  mapfile -t cdirs < <(pacman-conf CacheDir 2>/dev/null)
  [ "${#cdirs[@]}" -gt 0 ] || cdirs=(/var/cache/pacman/pkg/)
  packages=$(LC_ALL=C pacman -Q) || return 1
  while read -r name version; do
    [ -z "$name" ] || installed[$name]=$version
  done <<<"$packages"

  while IFS=$'\t' read -r key op name old new; do
    [[ $key =~ ^[0-9]+$ ]] || return 1
    target=""
    if [[ ! $name =~ $AB_NAME_RE || ! $old =~ $AB_VER_RE ]]; then
      state=2 version=absent
    else
      case "$op" in
        installed|removed|upgraded|downgraded) ;;
        *) return 1 ;;
      esac
      version=${installed[$name]-}
      rollback_package_state "$op" "$version" "$old" "$new"; state=$?
      if [ "$state" = 0 ] && [ "$op" != installed ]; then
        target="$name $old"
        if [ -z "${searched[$target]-}" ]; then
          searched[$target]=1
          for cd in "${cdirs[@]}"; do
            for f in "${cd%/}/$name-$old-"*.pkg.tar.*; do
              [ -f "$f" ] || continue
              case "$f" in *.sig) continue ;; esac
              archives+=("$f")
              archive_targets+=("$target")
            done
          done
        fi
      fi
    fi
    keys+=("$key"); states+=("$state"); versions+=("${version:-absent}"); targets+=("$target")
    if [ -n "$target" ] && [ "$op" = removed ]; then
      repo_names+=("$name")
    else
      repo_names+=("")
    fi
  done

  for ((i=0; i<${#archives[@]}; i+=128)); do
    count=$((${#archives[@]} - i))
    [ "$count" -le 128 ] || count=128
    rollback_archive_batch archives archive_targets available "$i" "$count"
  done
  for i in "${!keys[@]}"; do
    target=${targets[i]}
    name=${repo_names[i]}
    state=${states[i]}
    source=""
    [ -z "$target" ] || source=${available[$target]-}
    if [ -n "$target" ] && [ -z "$source" ]; then
      state=3
      if [ -n "$name" ]; then
        # Build the repository index only if an actual removal needs it.
        if [ "$repo_loaded" = 0 ]; then
          while IFS= read -r version; do
            [ -z "$version" ] || repo[$version]=1
          done < <(pacman -Slq 2>/dev/null)
          repo_loaded=1
        fi
        if [ -n "${repo[$name]-}" ]; then state=0 source=repository; fi
      fi
    fi
    printf '%s\t%s\t%s\t%s\n' "${keys[i]}" "$state" "${versions[i]}" "$source"
  done
}

aau_rollback() {
  local n=1 a data ts op name o nw cur found state miss=0
  local -a cdirs=() files=() reinst=() gone=()
  local q="" drift=0 check_rc
  local -a undone=()
  local dry=0 selector_re='^([0-9]+|[0-9]{4}-[0-9]{2}-[0-9]{2}[T ][0-9]{2}:[0-9]{2}(:[0-9]{2})?([+-][0-9]{4})?)$'
  for a in "$@"; do
    case "$a" in
      -n|--dry-run) dry=1 ;;
      *) [[ $a =~ $selector_re ]] || { echo "usage: aau --rollback [-n] [N|TIMESTAMP]" >&2; return 1; }; n=$a ;;
    esac
  done
  [[ ! $n =~ ^0+$ ]] || n=1
  [ -r /var/log/pacman.log ] || { echo "aau: cannot read /var/log/pacman.log" >&2; return 1; }
  # take the lock (fd 9) and keep it until aau exits: the service cannot start in the middle of the undo
  if [ "$dry" = 0 ] && command -v flock >/dev/null 2>&1 && [ -e /run/aau.lock ]; then
    # never undo without the lock
    { exec 9</run/aau.lock; } 2>/dev/null || { echo "aau: $(lock_unreadable_text /run/aau.lock)" >&2; return 1; }
    if ! flock -n 9; then
      echo "aau: another aau run (the service?) is in progress, try again in a moment" >&2
      exec 9<&-; return 1
    fi
  fi
  data=$(rollback_tx "$n" < /var/log/pacman.log) || { echo "aau: more than one transaction started at $n" >&2; return 1; }
  [ -n "$data" ] || { echo "aau: no completed pacman transaction matches $n" >&2; return 1; }
  ts=$(head -n 1 <<<"$data")
  mapfile -t cdirs < <(pacman-conf CacheDir 2>/dev/null)
  [ "${#cdirs[@]}" -gt 0 ] || cdirs=(/var/cache/pacman/pkg/)
  setup_colors
  printf 'Transaction %s. To undo it:\n' "$ts"
  while IFS=$'\t' read -r op name o nw; do
    [ -n "$op" ] || continue
    case "$op" in
      installed|upgraded|downgraded|removed) ;;
      *) continue ;;
    esac
    [[ $name =~ $AB_NAME_RE && $o =~ $AB_VER_RE ]] || { printf '  %s? skipping an unusual entry: %s%s\n' "$YEL" "$name" "$R"; continue; }
    cur=$(pacman -Q -- "$name" 2>/dev/null | awk '{print $2}')
    rollback_package_state "$op" "$cur" "$o" "$nw"; state=$?
    case "$state" in
      1) drift=1
         printf '  %s! %s changed since that transaction (installed now: %s)%s\n' "$YEL" "$name" "${cur:-absent}" "$R"
         continue ;;
      2) printf '  %s· %s %s: installed by it, already gone%s\n' "$DIM" "$name" "$o" "$R"
         continue ;;
    esac
    if [ "$op" = upgraded ] && [[ $nw =~ $AB_VER_RE ]]; then undone+=("$name $nw"); fi
    if [ "$op" = installed ]; then
      gone+=("$name")
      printf '  %s✔ %s %s: remove (it was installed by that transaction)%s\n' "$GRN" "$name" "$o" "$R"
      continue
    fi
    if ! found=$(rollback_package_source "$op" "$name" "$o" "${cdirs[@]}"); then
      miss=1; printf '  %s✘ %s %s: no package source available%s\n' "$RED" "$name" "$o" "$R"; continue
    fi
    if [ "$found" = repository ]; then
      reinst+=("$name")
      printf '  %s✔ %s %s: not in the package cache, reinstall the repository version%s\n' "$GRN" "$name" "$o" "$R"
      continue
    fi
    files+=("$found")
    if [ "$op" = removed ]; then printf '  %s✔ %s %s: reinstall%s\n' "$GRN" "$name" "$o" "$R"
    else printf '  %s✔ %s: %s -> %s%s\n' "$GRN" "$name" "${cur:-?}" "$o" "$R"; fi
  done < <(tail -n +2 <<<"$data")
  if [ "$drift" = 1 ]; then echo "aau: rollback blocked because package state changed since that transaction" >&2; return 1; fi
  if [ "$miss" = 1 ]; then echo "aau: not every old version is in the cache: nothing was changed" >&2; return 1; fi
  [ $(( ${#files[@]} + ${#reinst[@]} + ${#gone[@]} )) -gt 0 ] || { echo "Nothing to restore."; return 0; }
  if [ "${#reinst[@]}" -eq 0 ] && [ -x /usr/bin/aau-logs ]; then
    /usr/bin/aau-logs --check-rollback "${#files[@]}" "${files[@]}" "${gone[@]}"; check_rc=$?
    [ "$check_rc" != 1 ] || return 1
  fi
  if (( (${#files[@]} > 0) + (${#reinst[@]} > 0) + (${#gone[@]} > 0) > 1 )); then
    echo "Warning: this rollback uses separate pacman transactions. A failure can leave it partially applied." >&2
  fi
  [ "$dry" = 0 ] || return 0
  [ "${#files[@]}" -eq 0 ] || q="restore ${#files[@]} package(s) from the cache"
  [ "${#reinst[@]}" -eq 0 ] || q+="${q:+, }reinstall ${#reinst[@]} from the repositories"
  [ "${#gone[@]}" -eq 0 ] || q+="${q:+, }remove ${#gone[@]}"
  ask_yn "Undo that transaction ($q)?" || { echo "Cancelled."; return 0; }
  # first the old versions come back, then what it added goes (that package may have needed the newer ones)
  local failed=0 ran=0 u
  local -a rest=() back=()
  if [ "${#files[@]}" -gt 0 ]; then
    if pm_run pacman -U -- "${files[@]}" 9<&-; then ran=1
    else failed=1; u=$(printf ' %q' "${files[@]}"); rest+=("pacman -U --$u"); fi
  fi
  if [ "${#reinst[@]}" -gt 0 ]; then
    if [ "$failed" = 0 ] && pm_run pacman -S --needed -- "${reinst[@]}" 9<&-; then ran=1
    else failed=1; rest+=("pacman -S --needed -- ${reinst[*]}"); fi
  fi
  if [ "${#gone[@]}" -gt 0 ]; then
    if [ "$failed" = 0 ] && pm_run pacman -R -- "${gone[@]}" 9<&-; then ran=1
    else failed=1; rest+=("pacman -R -- ${gone[*]}"); fi
  fi
  if [ "$failed" = 1 ]; then
    # only what really left the newer version can be held
    for u in "${undone[@]}"; do
      [ "$(pacman -Q -- "${u%% *}" 2>/dev/null | awk '{print $2}')" = "${u#* }" ] || back+=("$u")
    done
    undone=("${back[@]}")
    [ "$ran" = 1 ] || [ "${#undone[@]}" -gt 0 ] || return 1
    echo "aau: the rollback stopped half way (a step failed or was declined)" >&2
    echo "Still to do by hand:"
    printf '  sudo %s\n' "${rest[@]}"
  fi
  if [ "${#undone[@]}" -gt 0 ]; then
    echo "Without a hold the next aau run installs these versions again:"
    printf '  %s\n' "${undone[@]}"
    echo "A hold skips only these exact versions: when a newer one is released, aau installs it."
    echo "(IgnorePkg / pacman --ignore are different: they block a package by name, in every version.)"
    echo "While held, the system is partially upgraded."
    echo "Release a hold at any time:  aau --unhold ${undone[*]%% *}    (all: aau --unhold all)"
    if ask_yn "Hold these versions?"; then
      if HELD_WHY="undone with aau --rollback (transaction of $ts)" held_add "${undone[@]}"; then echo "Held. List: aau --held, release: aau --unhold PACKAGE|all"
      else echo "aau: could not save the hold" >&2; return 1; fi
    fi
  fi
  [ "$failed" = 0 ] || return 1
  echo "Done."
}

# ============================================================ agent (aau-agent.service, normal user)
# worst exit code wins: 3 needs you > 1 failed > 2 warnings > 0
# any other code (127, 143, 255, ...) is a failure
merge_rc() {
  local a=$1 b=$2 c
  case "$a" in 0|1|2|3) ;; *) a=1 ;; esac
  case "$b" in 0|1|2|3) ;; *) b=1 ;; esac
  for c in 3 1 2 0; do
    if [ "$a" = "$c" ] || [ "$b" = "$c" ]; then echo "$c"; return; fi
  done
}

# the marker the root run leaves behind: "id rc epoch [postpone reason]" (sets LR_ID / LR_RC)
last_run_read() {
  LR_ID=""; LR_RC=""
  local a b c
  [ -r "$SVC_STATE/last-run" ] || return 1
  read -r a b c _ < "$SVC_STATE/last-run" || return 1
  [[ $a =~ ^[0-9]{10,25}$ ]] && [[ $b =~ ^[0-9]{1,3}$ ]] || return 1
  LR_ID=$a; LR_RC=$b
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
  local before rc_root rc_user=0 rc tmp AAU_USER_SKIPPED=0
  STATE_DIR=$(state_dir)
  ( umask 077; mkdir -p "$STATE_DIR"; : > "$STATE_DIR/run.status" ) || return 1
  rm -f -- "$STATE_DIR/ab-retry"
  notify_load_config || return 1

  last_run_read; before=$LR_ID
  systemctl --no-ask-password start aau-run.service 2>&1 | sed 's/^/aau --agent: systemctl: /'
  last_run_read
  if [ -z "$LR_ID" ] || [ "$LR_ID" = "$before" ]; then
    # a manual "aau" holds the lock (aau-root waits up to 30 min for it): not a failure, the next round tries again
    local lk=${AAU_LOCK:-/run/aau.lock}
    if [ -r "$lk" ] && command -v flock >/dev/null 2>&1 && ! flock -n "$lk" true 2>/dev/null; then
      printf '%s aau --agent: another aau run holds the lock, skipping this round\n' "$(date '+%F %T')"
      stale_watch 1   # a lock that is never released must not stay silent
      return 0
    fi
    printf '%s aau --agent: aau-run.service left no result (polkit rule missing? a long manual run holding the lock? journalctl -u aau-run.service)\n' "$(date '+%F %T')"
    service_failure_notify
    stale_watch 1
    return 1
  fi
  rc_root=$LR_RC
  # the root part postponed an AUR build (busy CPU / little memory): agent_loop then looks at the machine more often
  if grep -qa '^ab_wait=' "$SVC_STATE/last.status" 2>/dev/null; then : > "$STATE_DIR/ab-retry"; fi
  if [ "$rc_root" = 4 ]; then stale_watch 4; return 4; fi
  agent_sync_devel

  # AUR and Flatpak only after a root run that finished (a stop or failure there ends the round). One exception:
  # a stop at unread Arch news. The news concern the system packages; the user part installs none of them (the
  # service only counts AUR updates), so Flatpak and AppImage go on
  case "$rc_root" in
    0|2) "$BIN" --agent-run; rc_user=$? ;;
    3) ! grep -qa '^stop=a [a-z]* needs you.*Select the news to read' "$SVC_STATE/last.status" 2>/dev/null ||
         { "$BIN" --agent-run; rc_user=$?; } ;;
  esac
  # 75 = a manual run held the lock: the user part is skipped, the next round does it
  if [ "$rc_user" = 75 ]; then
    printf '%s aau --agent: another aau run holds the lock, AUR/Flatpak skipped this round\n' "$(date '+%F %T')"
    rc_user=0
    AAU_USER_SKIPPED=1   # read by auto_notify: what was not looked at is not resolved
  fi

  rc=$(merge_rc "$rc_root" "$rc_user")
  tmp=$(mktemp) || return 1
  cat "$SVC_STATE/last.status" "$STATE_DIR/run.status" > "$tmp" 2>/dev/null
  AAU_STATUS=$tmp auto_notify "$rc"
  rm -f "$tmp"
  stale_watch "$rc"
  return "$rc"
}

# 0 = the root run of the service was cut off (restart, kill): its marker is still there and no run holds the lock
agent_root_interrupted() {
  [ -e "$SVC_STATE/running" ] || return 1
  local lk=${AAU_LOCK:-/run/aau.lock}   # AAU_LOCK: only the tests set it
  if [ -e "$lk" ] && command -v flock >/dev/null 2>&1 && ! flock -n "$lk" true 2>/dev/null; then return 1; fi
  return 0
}

# is the machine quiet enough for the AUR build that was postponed? The same gates as the root part (memory, CPU),
# with the settings of the config. 0 = quiet.
agent_quiet_now() {
  (
    load_catalog
    load_config || exit 1
    AUTO=1
    apply_opts
    ! ab_gate_wait
  ) >/dev/null 2>&1
}

# "Update now" of the tray: a file in the user's state directory asks for a round at once
run_now_file() { echo "${AAU_RUN_NOW_FILE:-$HOME/.local/state/aau/run-now}"; }

run_now_take() { # 0 = a request was there; it is gone now
  local f; f=$(run_now_file)
  [ -f "$f" ] && rm -f -- "$f" 2>/dev/null
}

# "Run update" of a notification: a round of the service, like "Update now" of the tray
ask_service_run() {
  local f; f=$(run_now_file)
  if systemctl is-active --quiet aau-agent.service 2>/dev/null; then
    { mkdir -p -- "${f%/*}" && echo notification > "$f"; } 2>/dev/null && return 0
  fi
  systemctl --no-ask-password --no-block start aau-run.service
}

# the pause between two ticks of the agent (30 s), cut short by a request
agent_nap() {
  local f i; f=$(run_now_file)
  for ((i = 0; i < 15; i++)); do
    [ ! -f "$f" ] || return 0
    sleep 2 & wait $!
  done
}

# what aau-agent.service runs: wall-clock ticks (a resume from sleep is noticed within 30 s).
# The interval is re-read from /etc/aau/aau.conf on every tick; --every / AAU_AUTO_INTERVAL is the fallback.
agent_loop() {
  local base=${EVERY:-${AAU_AUTO_INTERVAL:-1h}} cur="" new secs=3600 last=0 retry=0 prev now rc warned_bad="" paused="" wait_at=0 early=0 asked=0 boot_said=0 held_said=""
  valid_interval "$base" || { echo "aau: bad interval '$base' (use e.g. 90s, 30m, 2h, 1d; at least 60s)" >&2; return 1; }
  trap 'exit 0' INT TERM
  echo "aau --agent: aau-run.service (with the AUR check) -> AUR/Flatpak -> notification; interval from $CONF (fallback $base)"
  prev=$(date +%s)
  agent_mark
  run_now_take   # a request from before the start is stale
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
    if paused_until "$now"; then
      if [ "$PAUSE_UNTIL" != "$paused" ]; then
        paused=$PAUSE_UNTIL
        printf '%s aau --agent: paused until %s\n' "$(date '+%F %T')" "$(date -d "@$paused" '+%F %T')"
      fi
    elif [ -n "$paused" ]; then
      paused=""; last=0; retry=0
      printf '%s aau --agent: pause ended\n' "$(date '+%F %T')"
    fi
    # an AUR build was postponed (busy CPU / little memory): look at the machine every ab.retry minutes and start
    # the round early as soon as it is quiet (the regular interval still applies)
    early=0
    if [ "$wait_at" -gt 0 ] && [ -z "$paused" ] && [ "$now" -ge "$wait_at" ] && [ "$now" -lt $((last + secs)) ]; then
      conf_retry; wait_at=$((now + CONF_RETRY))
      if agent_quiet_now; then early=1; fi
    fi
    # asked for by the user: runs even when paused, outside up.hours, on a metered connection or just after boot
    asked=0
    if run_now_take; then
      asked=1
      printf '%s aau --agent: update requested from the tray\n' "$(date '+%F %T')"
    fi
    if [ "$asked" = 1 ] || { [ -z "$paused" ] && { [ "$now" -ge $((last + secs)) ] || [ "$early" = 1 ]; } && [ "$now" -ge "$retry" ]; }; then
      # up.hours / up.metered: the round stays due and starts as soon as neither holds it back
      if [ "$asked" = 0 ] && agent_hold; then
        agent_mark "$AGENT_HOLD"
        [ "$AGENT_HOLD" = "$held_said" ] || printf '%s aau --agent: waiting: %s\n' "$(date '+%F %T')" "$AGENT_HOLD"
        held_said=$AGENT_HOLD
      elif [ "$asked" = 0 ] && boot_wait; then
        if [ "$boot_said" = 0 ]; then
          boot_said=1
          printf '%s aau --agent: just booted, first round at about %s (svc.bootdelay)\n' "$(date '+%F %T')" "$(date -d "@$((now + BOOT_LEFT))" '+%T')"
        fi
      elif ! wait_net 180; then
        retry=$(( $(date +%s) + 300 ))
        [ "$asked" = 0 ] || last=0   # the request is not lost: the round stays due
        printf '%s aau --agent: no network, trying again in 300s\n' "$(date '+%F %T')"
      # looked at again: only with the network up is it known whether the connection is metered
      elif [ "$asked" = 1 ] || ! agent_hold; then
        held_said=""
        agent_mark
        ( agent_cycle ); rc=$?
        last=$(date +%s)
        wait_at=0
        if [ -e "$(state_dir)/ab-retry" ]; then conf_retry; wait_at=$((last + CONF_RETRY)); fi
        if agent_root_interrupted; then
          # an update that was cut off is not a finished round: look again in 5 minutes, not after the whole interval
          retry=$((last + 300)); last=0
          printf '%s aau --agent: the last run did not finish (restart or kill), trying again in 300s\n' "$(date '+%F %T')"
        else
          printf '%s aau --agent: round finished (code %s), next in %ss\n' "$(date '+%F %T')" "$rc" "$secs"
        fi
        [ "$wait_at" -eq 0 ] || printf '%s aau --agent: an AUR build was postponed (busy machine): looking at it every %ss\n' "$(date '+%F %T')" "$CONF_RETRY"
      fi
    fi
    prev=$(date +%s)
    agent_nap
  done
}

# ===================================================================== command groups
# the lines of --help that start with "aau WORD"
group_usage() { usage | grep -E "^aau $1( |\$)"; }

# "aau aur status" -> WORDS=(--ab-status); options pass through unchanged. 3 = help was asked for and printed,
# 1 = not a command of that group. Asking a command for help never runs it.
words_to_options() {
  local group=${1:-} verb=${2:-} opt="" used=1 a
  WORDS=("$@")
  case $group in ""|-*) return 0 ;; esac
  group_usage "$group" >/dev/null 2>&1 || return 0   # not a known word: the usual usage error
  for a in "${@:2}"; do
    case $a in -h|--help) group_usage "$group"; return 3 ;; esac
  done
  case $group in
    news|plan|rollback|held|unhold|doctor|version|help) opt=--$group ;;
    restart) opt=--restart-services ;;
    config)
      case $verb in
        "") opt=--config ;;
        list|get|set|diff|defaults|check|undescribed) opt=--$verb; used=2 ;;
      esac ;;
    log)
      case $verb in
        ""|-*|[0-9]*) opt=--log ;;
        show) opt=--log; used=2
              [ $# -gt 2 ] || set -- "$@" 1 ;;   # a bare --log opens aau-logs, "show" stays text
        history|warnings) opt=--$verb; used=2 ;;
      esac ;;
    *)
      used=2
      case "$group $verb" in
        "aur status") opt=--ab-status ;;
        "aur accept") opt=--accept-aur ;;
        "aur install-kept") opt=--accept-build ;;
        "aur retry") opt=--ab-retry ;;
        "aur refused") opt=--refused ;;
        "aur check") opt=--aurck ;;
        "aur commits") opt=--aur-commits ;;
        "aur rebuild") opt=--aur-rebuild ;;
        "local list"|"local status"|"local add"|"local update"|"local remove") opt=--local-$verb ;;
        "notify list") opt=--notifications ;;
        "notify test") opt=--notify-test ;;
        "service install") opt=--install ;;
        "service remove") opt=--remove ;;
      esac
      [ -n "$verb" ] || { group_usage "$group"; return 3; } ;;
  esac
  [ -n "$opt" ] || { echo "aau: unknown command: $group $verb" >&2; group_usage "$group" >&2; return 1; }
  WORDS=("$opt" "${@:used+1}")
}

# ===================================================================== main

words_to_options "$@"
case $? in
  0) set -- ${WORDS[@]+"${WORDS[@]}"} ;;
  3) exit 0 ;;
  *) exit 1 ;;
esac

EVERY=""
case "${1:-}" in
  --core)        load_catalog; load_config; STATE_DIR=$(state_dir); core_main; exit $? ;;
  -h|--help)     usage; exit 0 ;;
  -V|--version)  versions=("aau $AAU_VERSION")
                 same_version=1
                 for f in "$ROOT_BIN" "$CONFIG_BIN" /usr/bin/aau-logs /usr/bin/aau-tray /usr/bin/aau-terminal /usr/lib/aau/aau_warnings.py "$HM_BIN"; do
                   if [ ! -f "$f" ]; then
                     [ "$f" != "$HM_BIN" ] || continue
                     versions+=("${f##*/} (missing)")
                     same_version=0
                     continue
                   fi
                   v=$(sed -nE 's/^(AAU_VERSION=|__version__ = )"([^"]*)".*$/\2/p' "$f" 2>/dev/null | head -n 1)
                   versions+=("${f##*/} ${v:-(version unavailable)}")
                   [ "$v" = "$AAU_VERSION" ] || same_version=0
                 done
                 if [ "$same_version" = 1 ]; then printf '%s\n' "$AAU_VERSION"
                 else printf '%s\n' "${versions[@]}"; fi
                 exit 0 ;;
  -c|--config|--defaults|-l|--list|--check|--undescribed|--get|--set|--diff)
                 [ -x "$CONFIG_BIN" ] || { echo "aau: $CONFIG_BIN is missing (reinstall: ./install.sh)" >&2; exit 1; }
                 exec "$CONFIG_BIN" "$@" ;;
  --log)         shift; log_cmd "$@"; exit $? ;;
  --history)     shift; show_history "$@"; exit $? ;;
  --warnings)    shift; show_warnings "$@"; exit $? ;;
  --refused)     shift; show_refused "$@"; exit $? ;;
  --news)        shift; news_cmd "$@"; exit $? ;;
  --notifications) shift; show_notifications "$@"; exit $? ;;
  --notify-test) notify_test; exit $? ;;
  --restart-services)
                 load_catalog
                 if conf_exists; then load_config || exit 1; fi
                 apply_opts
                 restart_services_now; exit $? ;;
  --doctor|--status) aau_doctor; exit $? ;;
  --status-data) load_catalog
                 if conf_exists; then load_config >/dev/null || true; fi
                 apply_opts
                 status_data; exit 0 ;;
  --plan)        shift; aau_plan "$@"; exit $? ;;
  --rollback-package-states) rollback_package_states; exit $? ;;
  --rollback)    shift; aau_rollback "$@"; exit $? ;;
  --held)        held_list; exit 0 ;;
  --local-status) lp_status; exit 0 ;;
  --local-update) shift; load_catalog
                  if conf_exists; then load_config >/dev/null || true; fi
                  apply_opts
                  lp_update "$@"; exit $? ;;
  --local-add)   shift; lp_add "$@"; exit $? ;;
  --local-check) shift; lp_check "$@"; exit $? ;;
  --local-remove) shift; [ -n "${1:-}" ] || { echo "usage: aau --local-remove PACKAGE" >&2; exit 1; }
                 lp_write "$1"; exit $? ;;
  --local-list)  lp_list; exit 0 ;;
  --aur-commits) load_catalog; load_config >/dev/null 2>&1; vc_status; exit $? ;;
  --aur-rebuild) shift; load_catalog; load_config; vc_rebuild "$@"; exit $? ;;
  --unhold)      shift; [ "$#" -gt 0 ] || { echo "usage: aau --unhold PACKAGE...|all" >&2; exit 1; }
                 held_remove "$@"; exit $? ;;
  --aurck)       shift; load_catalog; load_config; run_aurck "$@"; exit $? ;;
  --accept-aur|--accept-build|--ab-status|--ab-retry)  [ -x "$ROOT_BIN" ] || { echo "aau: $ROOT_BIN is missing (reinstall: ./install.sh)" >&2; exit 1; }
                 if [ "$1" = --accept-aur ] && [ -n "${NO_COLOR:-}" ]; then shift; set -- --accept-aur --no-color "$@"; fi   # sudo drops NO_COLOR
                 as_root "$ROOT_BIN" "$@"; exit $? ;;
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
  echo "No configuration yet - opening the setup menu (W = save, the defaults are recommended)."
  sleep 1
  [ -x "$CONFIG_BIN" ] || { echo "aau: $CONFIG_BIN is missing (reinstall: ./install.sh)" >&2; exit 1; }
  { "$CONFIG_BIN" && conf_exists; } || { echo "No configuration saved. Run 'aau --config' when you are ready." >&2; exit 1; }
  load_config
fi

# before a log is started: a run that cannot take the lock never began
if command -v flock >/dev/null 2>&1 && lock_unreadable /run/aau.lock; then
  echo "aau: $(lock_unreadable_text /run/aau.lock)" >&2
  exit 1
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
( umask 077; if [ "${AAU_PART:-all}" = user ]; then echo "aau --agent-run: user part of a service round" > "$LOG"; else : > "$LOG"; fi ) || exit 1
prev_log=$(readlink -- "$STATE_DIR/last.log" 2>/dev/null) || prev_log=""
ln -sfn "$LOG" "$STATE_DIR/last.log"
prune_logs "$STATE_DIR"
# the agent's round reads run.status; a manual run (maybe at the same time) uses a file of its own
if [ "${AAU_PART:-all}" = user ]; then STATUS_TMP=""; AAU_STATUS="$STATE_DIR/run.status"
else STATUS_TMP="$STATE_DIR/run.$$.status"; AAU_STATUS=$STATUS_TMP; fi
export AAU_LOG="$LOG" AAU_STATE_DIR="$STATE_DIR" AAU_STATUS
( umask 077; : > "$AAU_STATUS" )

if [ -n "${AAU_DEBUG:-}" ]; then
  DBG="$STATE_DIR/aau.debug"
  ( umask 077; : > "$DBG" )
  export AAU_DEBUG_FILE="$DBG"
fi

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
# The ordinary --accept-build entry point locks and revalidates the kept packages.
# Run it outside the flock above so it can acquire that same lock.
if [ "$AUTO" != 1 ] && { [ "$rc" = 0 ] || [ "$rc" = 1 ] || [ "$rc" = 2 ]; }; then
  kept=()
  read -ra kept <<<"$(st_get kept_builds)"
  if [ "${#kept[@]}" -gt 0 ]; then
    held_offer "${kept[@]}" 2>&1 | tee -a -- "$LOG"
    [ "${PIPESTATUS[0]}" = 0 ] || rc=1
  fi
fi
# 75 = the wait for the lock ran out: this run never started, so it must not appear in the history as "failed"
if [ "$rc" = 75 ]; then
  # last.log goes back to the run before, unless another run has moved it meanwhile
  if [ "$(readlink -- "$STATE_DIR/last.log")" = "$LOG" ]; then
    if [ -f "$prev_log" ]; then ln -sfn "$prev_log" "$STATE_DIR/last.log"; else rm -f -- "$STATE_DIR/last.log"; fi
  fi
  rm -f -- "$LOG"
else record_history "$rc"; fi
exit "$rc"
