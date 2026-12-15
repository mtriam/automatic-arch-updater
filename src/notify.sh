# Desktop notifications for the service (aau-agent.service, normal user).
# The config is loaded by the agent once per round; the agent itself need not restart.

notify_value() { # config-key environment-name [legacy-environment-name]
  local i
  if [[ -v $2 ]]; then printf '%s' "${!2}"; return 0; fi
  if [ -n "${3:-}" ] && [[ -v $3 ]]; then printf '%s' "${!3}"; return 0; fi
  i=$(idx_of "$1")
  if [ "$i" -ge 0 ]; then printf '%s' "${V[i]}"; else printf ''; fi
}

notify_apply_config() {
  local v
  NT_ENABLED=$(notify_value nt.enable AAU_NOTIFY_ENABLE); NT_ENABLED=${NT_ENABLED:-yes}
  if [ "${AAU_NOTIFY:-}" = 0 ]; then NT_ENABLED=no; fi
  NT_LEVEL=$(notify_value nt.level AAU_NOTIFY_LEVEL); NT_LEVEL=${NT_LEVEL:-on}
  [ "${AAU_NOTIFY:-}" = all ] && NT_LEVEL=all
  case "$NT_ENABLED" in yes|no) ;; *) NT_ENABLED=yes ;; esac
  case "$NT_LEVEL" in alert|on|all) ;; *) NT_LEVEL=on ;; esac

  NT_SUCCESS=$(notify_value nt.success AAU_NOTIFY_SUCCESS); NT_SUCCESS=${NT_SUCCESS:-yes}
  case "$NT_SUCCESS" in yes|no) ;; *) NT_SUCCESS=yes ;; esac
  NT_UPDATED=$(notify_value nt.updated AAU_NOTIFY_UPDATED); NT_UPDATED=${NT_UPDATED:-yes}
  NT_WAITING=$(notify_value nt.waiting AAU_NOTIFY_WAITING); NT_WAITING=${NT_WAITING:-yes}
  NT_REBOOT=$(notify_value nt.reboot AAU_NOTIFY_REBOOT); NT_REBOOT=${NT_REBOOT:-yes}
  NT_RESTART=$(notify_value nt.restart AAU_NOTIFY_RESTART); NT_RESTART=${NT_RESTART:-yes}
  NT_AUR=$(notify_value nt.aur AAU_NOTIFY_AUR); NT_AUR=${NT_AUR:-yes}
  NT_WARN=$(notify_value nt.warn AAU_NOTIFY_WARN); NT_WARN=${NT_WARN:-yes}
  NT_NEEDS=$(notify_value nt.needs AAU_NOTIFY_NEEDS); NT_NEEDS=${NT_NEEDS:-yes}
  NT_FAILED=$(notify_value nt.failed AAU_NOTIFY_FAILED); NT_FAILED=${NT_FAILED:-yes}
  NT_REFUSED=$(notify_value nt.refused AAU_NOTIFY_REFUSED); NT_REFUSED=${NT_REFUSED:-yes}
  NT_BUTTONS=$(notify_value nt.buttons AAU_NOTIFY_BUTTONS AAU_NOTIFY_ACTIONS); NT_BUTTONS=${NT_BUTTONS:-yes}
  NT_ICONS=$(notify_value nt.icons AAU_NOTIFY_ICONS); NT_ICONS=${NT_ICONS:-yes}

  NT_WARNMAX=$(notify_value nt.warnmax AAU_NOTIFY_WARNMAX AAU_NOTIFY_WARN_MAX); NT_WARNMAX=${NT_WARNMAX:-4}
  [[ $NT_WARNMAX =~ ^([1-9]|1[0-9]|20)$ ]] || NT_WARNMAX=4
  NT_STALE_HOURS=$(notify_value nt.stale AAU_NOTIFY_STALE_HOURS AAU_STALE_HOURS); NT_STALE_HOURS=${NT_STALE_HOURS:-72}
  [[ $NT_STALE_HOURS =~ ^(0|[1-9][0-9]{0,4})$ ]] || NT_STALE_HOURS=72

  v=$(notify_value nt.repeat AAU_NOTIFY_REPEAT)
  v=${v:-1d}
  if [[ $v =~ ^[0-9]+$ ]] && [ "${#v}" -le 9 ]; then
    NT_REPEAT_SECONDS=$((10#$v))
  elif valid_interval "$v"; then
    NT_REPEAT_SECONDS=$(parse_interval "$v")
  else
    NT_REPEAT_SECONDS=86400
  fi
  [[ $NT_REPEAT_SECONDS =~ ^[0-9]+$ ]] || NT_REPEAT_SECONDS=86400
  [ "$NT_REPEAT_SECONDS" -gt 0 ] || NT_REPEAT_SECONDS=86400
}

notify_load_config() {
  load_catalog
  if conf_exists; then
    if conf_trusted; then
      load_config || return 1
    else
      printf '%s aau --agent: refusing untrusted config; using notification defaults\n' "$(date '+%F %T')" >&2
    fi
  fi
  notify_apply_config
}

notify_enabled() { [ "${NT_ENABLED:-yes}" = yes ]; }

notify_class_visible() { # class
  local enabled
  notify_enabled || return 1
  case "$1" in
    updated) enabled=${NT_UPDATED:-yes} ;;
    waiting) enabled=${NT_WAITING:-yes} ;;
    reboot) enabled=${NT_REBOOT:-yes} ;;
    restart) enabled=${NT_RESTART:-yes} ;;
    aur) enabled=${NT_AUR:-yes} ;;
    warn) enabled=${NT_WARN:-yes} ;;
    needs) enabled=${NT_NEEDS:-yes} ;;
    failed) enabled=${NT_FAILED:-yes} ;;
    refused) enabled=${NT_REFUSED:-yes} ;;
    stale) enabled=yes ;;
    *) return 1 ;;
  esac
  [ "$enabled" = yes ] || return 1
  case "${NT_LEVEL:-on}:$1" in
    alert:warn|alert:needs|alert:failed|alert:refused|alert:stale) return 0 ;;
    alert:*) return 1 ;;
    on:*|all:*) return 0 ;;
  esac
  return 1
}

# NL and NL_OTHER are dynamically scoped by auto_notify. NL_OTHER = 1 once a visible line of any class but "updated"
# was added: what makes a report more than a routine one is decided on what is shown, never on the raw status keys.
notify_add() { # class line
  NL_CANDIDATE=1
  if notify_class_visible "$1"; then
    NL+=("$2")
    [ "$1" = updated ] || NL_OTHER=1
  else
    local urgency=normal
    case "$1" in needs|failed|refused|stale) urgency=critical ;; esac
    notify_log "$urgency" "aau: notification hidden ($1)" "$2" filtered
  fi
  return 0
}

notify_update_ran() { # true when this round installed something (repo, AUR or Flatpak)
  [ -n "$(st_get repo_updated)$(st_get aur_updated)$(st_get flatpak_updated)" ]
}

# One line per notification in $STATE_DIR/notifications.log (the agent runs as you, so this is your state dir):
# date TAB urgency TAB state TAB title TAB body (newlines of the body = \036).
# state: sent / throttled / undelivered / filtered.
# The text comes partly from pacman and the network: control characters are removed, tabs become spaces.
notify_log() { # urgency title body state
  local f=${STATE_DIR:-}/notifications.log t b
  [ -n "${STATE_DIR:-}" ] && [ -d "$STATE_DIR" ] || return 0
  t=$(printf '%s' "$2" | LC_ALL=C tr -d '\000-\010\013-\037\177' | LC_ALL=C tr '\t\n' '  ')
  b=$(printf '%s' "$3" | LC_ALL=C tr -d '\000-\010\013-\037\177' | LC_ALL=C tr '\t\n' ' \036')
  ( umask 077; printf '%s\t%s\t%s\t%s\t%s\n' "$(date '+%F %T')" "$1" "$4" "$t" "$b" >> "$f" ) 2>/dev/null || return 0
  if [ "$(wc -l < "$f" 2>/dev/null || echo 0)" -gt 1200 ]; then
    ( umask 077; tail -n 1000 -- "$f" > "$f.tmp" && mv -f -- "$f.tmp" "$f" ) 2>/dev/null
  fi
  return 0
}

notify_icon_args() { # icon; sets NOTIFY_ICON_ARGS
  local icon=${AAU_NOTIFY_ICON:-$1}
  NOTIFY_ICON_ARGS=()
  [ "${NT_ICONS:-yes}" = no ] || NOTIFY_ICON_ARGS=(-i "$icon")
}

notify_repeat_due() { # path key now
  local old_key="" old_time=""
  [ -r "$1" ] && read -r old_key old_time < "$1"
  [[ $old_time =~ ^[0-9]+$ ]] || old_time=0
  [ "$old_key" != "$2" ] || [ "$3" -lt "$old_time" ] \
    || [ "$(($3 - old_time))" -ge "${NT_REPEAT_SECONDS:-86400}" ]
}

notify_record_repeat() { printf '%s %s\n' "$2" "$3" > "$1"; }

# notify-send reads markup (<b>, <a href>): text from pacman or the network is shown as plain text.
esc_markup() { printf '%s' "$1" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g'; }

# notify-send on the session bus of the normal user (the service runs as root).
notify_send() {
  # no notify-send = nothing was delivered: say so, so that notifications.log shows "undelivered", not "sent"
  command -v notify-send >/dev/null 2>&1 || return 1
  local rc
  [ -S "/run/user/$RUID/bus" ] || return 1
  if [ "$(id -u)" = 0 ] && [ -n "$RUSER" ]; then
    runuser -u "$RUSER" -- env HOME="$RHOME" XDG_RUNTIME_DIR="/run/user/$RUID" \
      DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$RUID/bus" notify-send "$@" 2>/dev/null
  else
    notify-send "$@" 2>/dev/null
  fi
  rc=$?
  return "$rc"
}

# "Updated N <what> package(s)" plus names when they fit in the notification.
aau_line() {
  if [ -n "$2" ] && [ "${#2}" -le "${AAU_NOTIFY_LIST_MAX:-160}" ]; then
    printf 'Updated %s %s package(s): %s' "$1" "$3" "$2"
  else
    printf 'Updated %s %s package(s)' "$1" "$3"
  fi
}

notify_has_actions() {
  local caps
  [ "$(id -u)" != 0 ] || return 1
  [ "${NT_BUTTONS:-yes}" = yes ] || return 1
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

launch_gui() {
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

notify_wait_action() {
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

notify_test() {
  notify_load_config || return 1
  printf 'Service notifications: %s; level %s; routine successes %s; buttons %s; icons %s; repeat %ss; stale alert %sh\n' \
    "$NT_ENABLED" "$NT_LEVEL" "$NT_SUCCESS" "$NT_BUTTONS" "$NT_ICONS" "$NT_REPEAT_SECONDS" "$NT_STALE_HOURS"
  local -a nargs=(-u normal -a aau) aa=(-A "logs=Show logs" -A "update=Run update")
  notify_icon_args dialog-information; nargs+=("${NOTIFY_ICON_ARGS[@]}")
  if ! notify_has_actions; then
    echo "aau: no buttons here (daemon without actions, no gdbus, old libnotify, or notification buttons disabled): notifications stay plain"
    notify_send "${nargs[@]}" -- "aau: test" "A plain notification: no buttons available."
    return 0
  fi
  echo "aau: test notification sent: press a button (waits up to 5 min)"
  AAU_NOTIFY_WAIT=300 notify_wait_action "${nargs[@]}" "${aa[@]}" -- "aau: test" "Buttons: Show logs, Run update"
}

auto_notify() {
  local rc=$1 urgency=normal title body="" v w stop updated=0 now key f ico sent=0 has_warn=0 NL_OTHER=0 NL_CANDIDATE=0
  local built_names pending_count=0 name
  local -a NL=() pending=() remaining=()
  refusal_notify
  v=$(st_get repo_updated);    [ -n "$v" ] && { notify_add updated "$(aau_line "$v" "$(st_get repo_names)" repo)"; notify_class_visible updated && updated=1; }
  v=$(st_get aur_updated);     [ -n "$v" ] && { notify_add updated "$(aau_line "$v" "$(st_get aur_names)" AUR)"; notify_class_visible updated && updated=1; }
  v=$(st_get flatpak_updated); [ -n "$v" ] && { notify_add updated "$(aau_line "$v" "$(st_get flatpak_names)" Flatpak)"; notify_class_visible updated && updated=1; }
  v=$(st_get aur_pending)
  if [ -n "$v" ]; then
    w=$(st_get aur_pending_names)
    built_names=$(st_get aur_names)
    if [[ $v =~ ^[0-9]+$ ]] && [ -n "$w" ] && [ -n "$built_names" ]; then
      read -r -a pending <<< "$w"
      for name in "${pending[@]}"; do
        case " $built_names " in
          *" $name "*) pending_count=$((pending_count + 1)) ;;
          *) remaining+=("$name") ;;
        esac
      done
      if [ "$pending_count" -gt 0 ]; then
        v=$((v - pending_count))
        [ "$v" -gt 0 ] || v=0
        w=${remaining[*]}
        [ -n "$w" ] || v=0
      fi
    fi
    if [ -n "$v" ] && { [[ ! $v =~ ^[0-9]+$ ]] || [ "$v" -gt 0 ]; }; then
      if [ -n "$w" ] && [ "${#w}" -le "${AAU_NOTIFY_LIST_MAX:-160}" ]; then
        notify_add waiting "$v AUR update(s) waiting ($w): run 'aau' to review and build them"
      else
        notify_add waiting "$v AUR update(s) waiting: run 'aau' to review and build them"
      fi
    fi
  fi
  v=$(st_get aur_note);        [ -n "$v" ] && notify_add aur "$v"
  v=$(st_get held);            [ -n "$v" ] && { notify_add warn "Held back, not verified by the AUR check: $v"; notify_class_visible warn && has_warn=1; }
  [ "$(st_get reboot)" = 1 ] && notify_add reboot "Reboot needed: a newer kernel is installed"
  v=$(st_get reboot_hint); [ -n "$v" ] && [ "$(st_get reboot)" != 1 ] && notify_add reboot "Reboot recommended: updated $v"
  v=$(st_get restarted);       [ -n "$v" ] && notify_add restart "Restarted service(s): $v"
  v=$(st_get stale);           [ -n "$v" ] && notify_add restart "Service(s) still running old code: $v"
  v=$(st_get orphans);         [ -n "$v" ] && notify_add waiting "$v orphan package(s) left: run 'aau' to remove them"
  v=$(st_get pacnew);          [ -n "$v" ] && notify_add waiting "$v .pacnew/.pacsave file(s) to review: run 'aau'"
  v=$(st_get rebuild); [ -n "$v" ] && notify_add waiting "$v AUR package(s) linked against changed libraries, rebuild: $(st_get rebuild_names | cut -c1-120)"
  v=$(st_get failed_units); [ -n "$v" ] && { notify_add warn "Service(s) failed during the update: ${v:0:150}"; notify_class_visible warn && has_warn=1; }
  local nw=0 maxw=${NT_WARNMAX:-4}
  while IFS= read -r w; do
    [ -n "$w" ] || continue
    [[ $w == "AUR auto-build refused "* ]] && continue
    nw=$((nw + 1))
    notify_class_visible warn && has_warn=1
    [ "$nw" -le "$maxw" ] && notify_add warn "⚠ ${w:0:200}"
  done < <(st_all warn | awk '!seen[$0]++')
  [ "$nw" -gt "$maxw" ] && notify_add warn "… and $((nw - maxw)) more warning(s): aau --warnings"

  # "Routine successful updates" = no: drop the report of an update that ran and has nothing else to say. Decided on
  # what is actually shown (NL_OTHER), so a message class you switched off cannot make a clean update look special.
  if [ "$rc" = 0 ] && [ "${NT_SUCCESS:-yes}" = no ] && [ "$NL_OTHER" = 0 ] && notify_update_ran; then
    if [ "${#NL[@]}" -gt 0 ]; then
      body=$(printf '%s\n' "${NL[@]}")
      notify_log normal "aau: system updated" "$body" filtered
    fi
    return 0
  fi

  stop=$(st_get stop)
  case "$rc" in
    3)
      if ! notify_class_visible needs; then
        body="Stopped: ${stop:0:200} - run 'aau'"
        for w in "${NL[@]}"; do body+=$'\n'"$w"; done
        notify_log critical "aau: needs you" "$body" filtered
        return 0
      fi
      urgency=critical; title="aau: needs you"
      case "$stop" in
        *"Select the news"*) NL=("New Arch Linux news: read them with 'aau' (updates wait until then)" "${NL[@]}") ;;
        *) NL=("Stopped: ${stop:0:200} - run 'aau'" "${NL[@]}") ;;
      esac ;;
    1|*)
      if [ "$rc" != 0 ]; then
        if ! notify_class_visible failed; then
          body="Details: aau --log"
          [ -z "$stop" ] || body="Stopped: ${stop:0:200}"$'\n'"$body"
          for w in "${NL[@]}"; do body+=$'\n'"$w"; done
          notify_log critical "aau: failed (exit $rc)" "$body" filtered
          return 0
        fi
        urgency=critical; title="aau: failed (exit $rc)"
        [ -n "$stop" ] && NL=("Stopped: ${stop:0:200}" "${NL[@]}")
      fi ;;
  esac
  if [ "$rc" = 2 ]; then
    notify_add warn "Update completed with warnings"
    notify_class_visible warn && has_warn=1
  fi
  [ "$rc" = 0 ] || [ "$rc" = 2 ] || NL+=("Details: aau --log")
  if [ "${#NL[@]}" -eq 0 ]; then
    [ "$NL_CANDIDATE" = 0 ] || return 0
    if [ "$NT_LEVEL" != all ] || ! notify_enabled; then
      [ "$rc" = 0 ] && notify_log normal "aau: up to date" "No updates available" filtered
      return 0
    fi
    title="aau: up to date"; NL=("No updates available")
  elif [ "$rc" = 0 ]; then
    title="aau: system updated"; [ "$updated" = 1 ] || title="aau: notice"
    [ "$has_warn" = 0 ] || title="aau: updated, with warnings"
  elif [ "$rc" = 2 ]; then
    title="aau: updated, with warnings"
    if [ "$has_warn" = 0 ]; then
      title="aau: system updated"; [ "$updated" = 1 ] || title="aau: notice"
    fi
    urgency=normal
  fi
  for w in "${NL[@]}"; do body+="${body:+$'\n'}$w"; done
  printf '%s [%s] %s\n%s\n' "$(date '+%F %T')" "$urgency" "$title" "$body"

  if ! notify_enabled; then
    notify_log "$urgency" "$title" "$body" filtered
    return 0
  fi
  if [ "$updated" = 0 ]; then
    f="$STATE_DIR/notify.last"; now=$(date +%s)
    key=$(printf '%s\n%s' "$title" "$body" | sha1sum | cut -d' ' -f1)
    notify_repeat_due "$f" "$key" "$now" || { notify_log "$urgency" "$title" "$body" throttled; return 0; }
  fi
  case "$rc" in
    0) ico=software-update-available; [ "$updated" = 1 ] || ico=dialog-information
       [ "$(st_get reboot)" = 1 ] && ico=system-reboot
       [ "$title" = "aau: up to date" ] && ico=emblem-default ;;
    2) ico=dialog-warning ;;
    3) ico=dialog-question ;;
    *) ico=dialog-error ;;
  esac
  notify_icon_args "$ico"
  local etitle ebody k a need=0
  local -a nargs=(-u "$urgency" -a aau) acts=() aa=()
  etitle=$(esc_markup "$title"); ebody=$(esc_markup "$body")
  nargs+=("${NOTIFY_ICON_ARGS[@]}")
  [ "$rc" = 3 ] && need=1
  for k in aur_pending orphans pacnew rebuild; do
    [ -n "$(st_get "$k")" ] && notify_class_visible waiting && need=1
  done
  [ "$title" = "aau: up to date" ] || acts+=("logs=Show logs")
  [ "$need" = 0 ] || acts+=("update=Run update")
  if [ "${#acts[@]}" -gt 0 ] && notify_has_actions; then
    for a in "${acts[@]}"; do aa+=(-A "$a"); done
    notify_wait_action "${nargs[@]}" "${aa[@]}" -- "$etitle" "$ebody" &
    sent=1
  else
    notify_send "${nargs[@]}" -- "$etitle" "$ebody" && sent=1
  fi
  if [ "$sent" = 1 ]; then notify_log "$urgency" "$title" "$body" sent; else notify_log "$urgency" "$title" "$body" undelivered; fi
  if [ "$sent" = 1 ] && [ "$updated" = 0 ]; then notify_record_repeat "$f" "$key" "$now"; fi
  [ "$sent" = 1 ] || printf '%s aau: notification not delivered (no notify-send, or no session bus yet?)\n' "$(date '+%F %T')"
  return 0
}

refusal_notify() {
  local f="$STATE_DIR/notify.refused" now key old_key="" old_time="" body="" n=0 l
  local -a RL=()
  mapfile -t RL < <(st_all ab_refused | awk '!seen[$0]++')
  [ "${#RL[@]}" -gt 0 ] || return 0
  for l in "${RL[@]}"; do
    n=$((n + 1))
    [ "$n" -le "${NT_WARNMAX:-4}" ] && body+="${body:+$'\n'}⛔ ${l:0:300}"
  done
  [ "$n" -gt "${NT_WARNMAX:-4}" ] && body+="${body:+$'\n'}… and $((n - NT_WARNMAX)) more: aau --refused"
  body+="${body:+$'\n'}NOT installed. Review the package, then update it with 'aau' or take it off the allowlist. Details: aau --refused"
  if ! notify_class_visible refused; then
    notify_log critical "aau: ⛔ AUR auto-build REFUSED ($n)" "$body" filtered
    return 0
  fi
  printf '%s [critical] aau: AUR auto-build REFUSED (%s)\n%s\n' "$(date '+%F %T')" "$n" "$body"
  now=$(date +%s)
  key=$(printf '%s' "${RL[*]}" | sha1sum | cut -d' ' -f1)
  notify_repeat_due "$f" "$key" "$now" || { notify_log critical "aau: ⛔ AUR auto-build REFUSED ($n)" "$body" throttled; return 0; }
  notify_icon_args dialog-warning
  if notify_send -u critical -t 0 -a aau "${NOTIFY_ICON_ARGS[@]}" -- \
    "$(esc_markup "aau: ⛔ AUR auto-build REFUSED ($n)")" "$(esc_markup "$body")"; then
    notify_log critical "aau: ⛔ AUR auto-build REFUSED ($n)" "$body" sent
    notify_record_repeat "$f" "$key" "$now"
  else
    notify_log critical "aau: ⛔ AUR auto-build REFUSED ($n)" "$body" undelivered
    printf '%s aau: refusal notification not delivered (no notify-send, or no session bus yet?)\n' "$(date '+%F %T')"
  fi
  return 0
}

service_failure_notify() {
  local f="$STATE_DIR/notify.agent-failure" now
  if ! notify_class_visible failed; then
    notify_log critical "aau: failed" "aau-run.service left no result (polkit rule, or another aau run held the lock). Check: journalctl -u aau-run.service" filtered
    return 0
  fi
  now=$(date +%s)
  notify_repeat_due "$f" aau-run-no-result "$now" || return 0
  notify_icon_args dialog-error
  if notify_send -u critical -a aau "${NOTIFY_ICON_ARGS[@]}" -- "aau: failed" \
    "aau-run.service left no result (polkit rule, or another aau run held the lock). Check: journalctl -u aau-run.service"; then
    notify_log critical "aau: failed" "aau-run.service left no result (polkit rule, or another aau run held the lock). Check: journalctl -u aau-run.service" sent
    notify_record_repeat "$f" aau-run-no-result "$now"
  else
    notify_log critical "aau: failed" "aau-run.service left no result (polkit rule, or another aau run held the lock). Check: journalctl -u aau-run.service" undelivered
  fi
  return 0
}

stale_watch() {
  local ok="$STATE_DIR/last-ok" nf="$STATE_DIR/stale.notified" last="" notified="" now lim=${NT_STALE_HOURS:-72} hours
  now=$(date +%s)
  case "$1" in
    0|2) printf '%s\n' "$now" > "$ok"; rm -f "$nf"; return 0 ;;
  esac
  [[ $lim =~ ^[0-9]+$ ]] && [ "$lim" -gt 0 ] || return 0
  [ -f "$ok" ] || { printf '%s\n' "$now" > "$ok"; return 0; }
  read -r last < "$ok"; [[ $last =~ ^[0-9]+$ ]] || return 0
  [ $((now - last)) -ge $((lim * 3600)) ] || return 0
  hours=$(( (now - last) / 3600 ))
  if ! notify_class_visible stale; then
    printf '%s aau --agent: no successful update round for %s h\n' "$(date '+%F %T')" "$hours"
    notify_log critical "aau: no successful update for ${hours} h" \
      "Last successful round: $(date -d "@$last" '+%F %T'). See: aau --history, aau --warnings" filtered
    return 0
  fi
  [ -r "$nf" ] && read -r notified < "$nf"
  [[ $notified =~ ^[0-9]+$ ]] || notified=0
  [ $((now - notified)) -ge "${NT_REPEAT_SECONDS:-86400}" ] || return 0
  printf '%s aau --agent: no successful update round for %s h\n' "$(date '+%F %T')" "$hours"
  notify_icon_args dialog-warning
  if notify_send -u critical -a aau "${NOTIFY_ICON_ARGS[@]}" -- "aau: no successful update for ${hours} h" \
    "Last successful round: $(date -d "@$last" '+%F %T'). See: aau --history, aau --warnings"; then
    notify_log critical "aau: no successful update for ${hours} h" "Last successful round: $(date -d "@$last" '+%F %T'). See: aau --history, aau --warnings" sent
    printf '%s\n' "$now" > "$nf"
  else
    notify_log critical "aau: no successful update for ${hours} h" "Last successful round: $(date -d "@$last" '+%F %T'). See: aau --history, aau --warnings" undelivered
  fi
  return 0
}
