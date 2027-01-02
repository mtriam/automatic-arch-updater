# Notifications of the service (aau-agent.service, normal user): desktop, and the notify hook.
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

  NT_HOOK=$(notify_value nt.hook AAU_NOTIFY_HOOK); NT_HOOK=${NT_HOOK:-fallback}
  case "$NT_HOOK" in off|fallback|only|both) ;; *) NT_HOOK=fallback ;; esac

  NT_SUCCESS=$(notify_value nt.success AAU_NOTIFY_SUCCESS); NT_SUCCESS=${NT_SUCCESS:-no}
  case "$NT_SUCCESS" in yes|no) ;; *) NT_SUCCESS=no ;; esac
  NT_UPDATED=$(notify_value nt.updated AAU_NOTIFY_UPDATED); NT_UPDATED=${NT_UPDATED:-yes}
  NT_WAITING=$(notify_value nt.waiting AAU_NOTIFY_WAITING); NT_WAITING=${NT_WAITING:-yes}
  NT_REBOOT=$(notify_value nt.reboot AAU_NOTIFY_REBOOT); NT_REBOOT=${NT_REBOOT:-yes}
  NT_RESTART=$(notify_value nt.restart AAU_NOTIFY_RESTART); NT_RESTART=${NT_RESTART:-yes}
  NT_OUTDATED=$(notify_value nt.outdated AAU_NOTIFY_OUTDATED); NT_OUTDATED=${NT_OUTDATED:-yes}
  NT_AUR=$(notify_value nt.aur AAU_NOTIFY_AUR); NT_AUR=${NT_AUR:-yes}
  NT_WARN=$(notify_value nt.warn AAU_NOTIFY_WARN); NT_WARN=${NT_WARN:-yes}
  NT_NEEDS=$(notify_value nt.needs AAU_NOTIFY_NEEDS); NT_NEEDS=${NT_NEEDS:-yes}
  NT_FAILED=$(notify_value nt.failed AAU_NOTIFY_FAILED); NT_FAILED=${NT_FAILED:-yes}
  NT_REFUSED=$(notify_value nt.refused AAU_NOTIFY_REFUSED); NT_REFUSED=${NT_REFUSED:-yes}
  NT_BUTTONS=$(notify_value nt.buttons AAU_NOTIFY_BUTTONS AAU_NOTIFY_ACTIONS); NT_BUTTONS=${NT_BUTTONS:-yes}
  NT_ICONS=$(notify_value nt.icons AAU_NOTIFY_ICONS); NT_ICONS=${NT_ICONS:-yes}

  NT_WARNMAX=$(notify_value nt.warnmax AAU_NOTIFY_WARNMAX AAU_NOTIFY_WARN_MAX); NT_WARNMAX=${NT_WARNMAX:-4}
  [[ $NT_WARNMAX =~ ^([1-9]|1[0-9]|20)$ ]] || NT_WARNMAX=4
  v=$(notify_value nt.stale AAU_NOTIFY_STALE_HOURS AAU_STALE_HOURS); v=${v:-3d}
  [[ $v =~ ^[1-9][0-9]{0,4}$ ]] && v=${v}h   # the legacy variables are in hours
  valid_stale "$v" || v=3d
  NT_STALE=$v; NT_STALE_SECONDS=$(parse_interval "$v")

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

  v=$(notify_value nt.remind AAU_NOTIFY_REMIND); v=${v:-7d}
  valid_interval "$v" || v=7d
  NT_REMIND_SECONDS=$(parse_interval "$v")
}

notify_load_config() {
  load_catalog
  if conf_exists; then
    if conf_trusted && [ -r "$CONF" ]; then
      load_config || return 1
    else
      printf '%s aau --agent: refusing untrusted or unreadable config; using notification defaults\n' "$(date '+%F %T')" >&2
    fi
  fi
  notify_apply_config
  notify_detect_langs
}

# ---- translations of the notifications (gettext domain aau-notify, catalogs: po/notify/*.po)
# The agent runs with LC_MESSAGES=C (paru and flatpak output is parsed), so the language is not taken from its own
# environment: AAU_LANG, else the user's session (systemctl --user show-environment), else /etc/locale.conf.
# Catalogs are read by python's gettext (no generated system locale needed; the same .mo mechanism as the tray).
# A language without a catalog, or a missing python3, simply leaves the English text.
# The whole catalog is read ONCE per round (nt_load_catalog) into NT_CAT; T only looks it up.
read -r -d '' NT_I18N_PY <<'PYEOF'
import gettext, sys
d, langs = sys.argv[1], [x for x in sys.argv[2].split(":") if x]
try:
    t = gettext.translation("aau-notify", d, languages=langs, fallback=False)
except (OSError, ValueError):
    sys.exit(0)
cat = {}
while t is not None:
    for k, v in getattr(t, "_catalog", {}).items():
        if isinstance(k, str) and k and isinstance(v, str) and v:
            cat.setdefault(k, v)
    t = getattr(t, "_fallback", None)
out = sys.stdout.buffer
for k, v in cat.items():
    out.write(k.encode("utf-8") + b"\0" + v.encode("utf-8") + b"\0")
PYEOF

declare -A NT_CAT=()
NT_CAT_KEY=""

# fill NT_CAT for the current NT_LANGS (the key remembers what it was filled for, also after a failure)
nt_load_catalog() {
  local k v
  NT_CAT=()
  NT_CAT_KEY="$LOCALE_DIR|${NT_LANGS:-}"
  [ -n "${NT_LANGS:-}" ] && command -v python3 >/dev/null 2>&1 || return 0
  while IFS= read -r -d '' k && IFS= read -r -d '' v; do
    NT_CAT["$k"]=$v
  done < <(python3 -I -X utf8 -c "$NT_I18N_PY" "$LOCALE_DIR" "$NT_LANGS" 2>/dev/null)
  return 0
}

# T MSGID [ARGS...]: MSGID translated (it is a printf format), then filled with ARGS
T() {
  local fmt=$1 out
  shift
  if [ -n "${NT_LANGS:-}" ]; then
    # T usually runs inside $(...): the catalog must already be loaded in the parent (notify_detect_langs does it)
    [ "$NT_CAT_KEY" = "$LOCALE_DIR|$NT_LANGS" ] || nt_load_catalog
    out=${NT_CAT["$fmt"]-}
    [ -z "$out" ] || fmt=$out
  fi
  # shellcheck disable=SC2059
  printf -- "$fmt" "$@"
}

notify_env_value() { # NAME text-with-NAME=value-lines: the value of the first match (quotes removed)
  local line v
  while IFS= read -r line; do
    case "$line" in
      "$1="*) v=${line#*=}; v=${v#[\"\']}; v=${v%[\"\']}; printf '%s' "$v"; return 0 ;;
    esac
  done <<<"$2"
  return 0
}

# NT_LANGS = colon-separated candidates, like ui_languages() of aau-tray ("" = English)
notify_detect_langs() {
  local src loc="" lv="" k name c
  local -a names=()
  NT_LANGS=""
  if [ -n "${AAU_LANG:-}" ]; then
    loc=$AAU_LANG
  else
    src=$(systemctl --user show-environment 2>/dev/null; cat -- "${AAU_LOCALE_CONF:-/etc/locale.conf}" 2>/dev/null)
    for k in LC_ALL LC_MESSAGES LANG; do
      loc=$(notify_env_value "$k" "$src")
      [ -z "$loc" ] || break
    done
    lv=$(notify_env_value LANGUAGE "$src")
  fi
  case "$loc" in ''|C|POSIX|C.*) return 0 ;; esac
  IFS=: read -ra names <<<"$lv"
  names+=("$loc")
  for name in "${names[@]}"; do
    name=${name%%.*}; name=${name%%@*}
    for c in "$name" "${name%%_*}"; do
      case "$c" in ''|C|POSIX) continue ;; esac
      case ":$NT_LANGS:" in *":$c:"*) continue ;; esac
      NT_LANGS+="${NT_LANGS:+:}$c"
    done
    # the texts are English already (there is no "en" catalog): a language listed after it must not win
    case ${name%%_*} in en|C|POSIX) break ;; esac
  done
  nt_load_catalog
  return 0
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
    outdated) enabled=${NT_OUTDATED:-yes} ;;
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
    [ "$1" = updated ] || [ "$1" = waiting ] || NL_OTHER=1   # reminders: only those that are due
    case "$1" in
      updated) ;;
      waiting) NL_WAIT+="$2"$'\n' ;;
    esac
  else
    local urgency=normal
    case "$1" in needs|failed|refused|stale) urgency=critical ;; esac
    notify_log "$urgency" "aau: notification hidden ($1)" "$2" filtered
  fi
  return 0
}

notify_update_ran() { # true when this round installed something (repo, AUR, Flatpak or AppImage)
  [ -n "$(st_get repo_updated)$(st_get aur_updated)$(st_get flatpak_updated)$(st_get appimage_updated)" ]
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

# The files of these two hold one line "key epoch" for each of the latest notices, so that A, B, A does not
# bring A back before nt.repeat has passed.
notify_repeat_due() { # path key now
  local key t old_time=""
  if [ -r "$1" ]; then
    while read -r key t; do [ "$key" != "$2" ] || old_time=$t; done < "$1"
  fi
  [[ $old_time =~ ^[0-9]+$ ]] || return 0
  [ "$3" -lt "$old_time" ] || [ "$(($3 - old_time))" -ge "${NT_REPEAT_SECONDS:-86400}" ]
}

notify_record_repeat() { # path key now
  { K=$2 awk '$1 != ENVIRON["K"]' "$1" 2>/dev/null | tail -n 19; printf '%s %s\n' "$2" "$3"; } > "$1.tmp" &&
    mv -f -- "$1.tmp" "$1"
}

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

# ---- the notify hook: $1 = urgency (normal | critical), $2 = title, the text on stdin; exit 0 = sent.
# The text comes partly from pacman and the network: it is passed as data only, without control characters.
notify_hook() { # urgency title body
  local t b rc secs=${AAU_NOTIFY_HOOK_TIMEOUT:-30}
  [[ $secs =~ ^[1-9][0-9]{0,2}$ ]] || secs=30
  t=$(printf '%s' "$2" | LC_ALL=C tr -d '\000-\010\013-\037\177' | LC_ALL=C tr '\t\n' '  ')
  b=$(printf '%s' "$3" | LC_ALL=C tr -d '\000-\010\013-\037\177')
  # a here-string, not a pipe: a hook that does not read the text must not count as failed
  timeout -k 5 "$secs" "$NOTIFY_HOOK" "$1" "$t" <<<"$b"
  rc=$?
  [ "$rc" = 0 ] && return 0
  printf '%s aau: notify hook failed (exit %s%s): %s\n' "$(date '+%F %T')" "$rc" \
    "$([ "$rc" != 124 ] || printf ', no answer in %ss' "$secs")" "$NOTIFY_HOOK"
  return 1
}

# true when the desktop is left out: "only", and the hook can run (else the desktop, so nothing gets lost silently)
notify_hook_only() { [ "${NT_HOOK:-fallback}" = only ] && hook_check; }

# Send one notification the way nt.hook says. CMD [ARGS...] is the desktop way. 0 = at least one way delivered it.
notify_deliver() { # urgency title body CMD [ARGS...]
  local u=$1 t=$2 b=$3 mode=${NT_HOOK:-fallback} rc=1
  local -a NOTIFY_FALLBACK=()   # for notify_wait_background: the hook to run when the desktop fails later
  shift 3
  if [ "$mode" != off ]; then
    if hook_check; then
      case $mode in
        only) notify_hook "$u" "$t" "$b"; return ;;
        both) "$@" && rc=0
              notify_hook "$u" "$t" "$b" && rc=0
              return "$rc" ;;
        *) NOTIFY_FALLBACK=("$u" "$t" "$b")
           "$@" && return 0
           notify_hook "$u" "$t" "$b"; return ;;
      esac
    elif [ "$HOOK_STATE" = bad ]; then
      printf '%s aau: notify hook not run: %s\n' "$(date '+%F %T')" "$HOOK_WHY"
    fi
  fi
  "$@"
}

# "Updated N <what> package(s)" plus names when they fit in the notification. $3 = repo | AUR | Flatpak | AppImage.
aau_line() {
  if [ -n "$2" ] && [ "${#2}" -le "${AAU_NOTIFY_LIST_MAX:-160}" ]; then
    case "$3" in
      AUR)     T "Updated %s AUR package(s): %s" "$1" "$2" ;;
      Flatpak) T "Updated %s Flatpak package(s): %s" "$1" "$2" ;;
      AppImage) T "Updated %s AppImage(s): %s" "$1" "$2" ;;
      *)       T "Updated %s repo package(s): %s" "$1" "$2" ;;
    esac
  else
    case "$3" in
      AUR)     T "Updated %s AUR package(s)" "$1" ;;
      Flatpak) T "Updated %s Flatpak package(s)" "$1" ;;
      AppImage) T "Updated %s AppImage(s)" "$1" ;;
      *)       T "Updated %s repo package(s)" "$1" ;;
    esac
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

# the report with buttons waits for the click in the background: it counts as delivered. When notify-send then
# fails after all, the hook of "fallback" is still run.
notify_wait_background() {
  {
    notify_wait_action "$@" || {
      printf '%s aau: desktop notification failed\n' "$(date '+%F %T')"
      [ "${#NOTIFY_FALLBACK[@]}" = 0 ] || notify_hook "${NOTIFY_FALLBACK[@]}"
    }
  } &
  return 0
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
  local out c rc w=${AAU_NOTIFY_WAIT:-43200}
  [[ $w =~ ^[0-9]+$ ]] || w=43200
  out=$(timeout "$w" notify-send "$@" 2>/dev/null </dev/null); rc=$?
  # 124 = shown, nobody pressed a button in time; anything else but 0 = not delivered
  [ "$rc" = 0 ] || [ "$rc" = 124 ] || return 1
  c=$(printf '%s\n' "$out" | head -n 1 | tr -cd 'a-z')
  case "$c" in
    status) launch_gui /usr/bin/aau-logs --status ;;
    news) launch_gui /usr/bin/aau-logs --news ;;
    update) ask_service_run || printf '%s aau: could not ask the service for an update\n' "$(date '+%F %T')" ;;
  esac
  return 0
}

notify_test() {
  local hrc=1
  notify_load_config || return 1
  printf 'Service notifications: %s; level %s; routine successes %s; buttons %s; icons %s; repeat %ss; stale alert %s\n' \
    "$NT_ENABLED" "$NT_LEVEL" "$NT_SUCCESS" "$NT_BUTTONS" "$NT_ICONS" "$NT_REPEAT_SECONDS" "$NT_STALE"
  # the hook is tried whenever it is in use, also with "fallback": else it could not be tested next to a desktop
  hook_check
  case $HOOK_STATE in
    ok)   printf 'Notify hook: %s (%s)\n' "$NT_HOOK" "$NOTIFY_HOOK" ;;
    none) printf 'Notify hook: %s, not installed (no %s)\n' "$NT_HOOK" "$NOTIFY_HOOK" ;;
    *)    printf 'Notify hook: %s, NOT run: %s\n' "$NT_HOOK" "$HOOK_WHY" ;;
  esac
  if [ "$NT_HOOK" != off ] && [ "$HOOK_STATE" = ok ]; then
    if notify_hook normal "$(T "aau: test")" "Test of the notify hook."; then
      hrc=0; echo "aau: hook: test notification sent"
    else
      echo "aau: hook: NOT sent"
    fi
    [ "$NT_HOOK" != fallback ] || echo "aau: in service runs the hook is used only when the desktop cannot show a notification"
    [ "$NT_HOOK" != only ] || return "$hrc"
  fi
  local -a nargs=(-u normal -a aau) aa=(-A "status=$(T "Show status")")
  notify_icon_args dialog-information; nargs+=("${NOTIFY_ICON_ARGS[@]}")
  if ! notify_has_actions; then
    echo "aau: no buttons here (daemon without actions, no gdbus, old libnotify, or notification buttons disabled): notifications stay plain"
    notify_send "${nargs[@]}" -- "$(T "aau: test")" "$(T "A plain notification: no buttons available.")" && return 0
    echo "aau: desktop: NOT delivered (no notify-send, no session bus or no notification daemon)"
    return "$hrc"
  fi
  echo "aau: test notification sent: press a button (waits up to 5 min)"
  AAU_NOTIFY_WAIT=300 notify_wait_action "${nargs[@]}" "${aa[@]}" -- "$(T "aau: test")"
}

# Mirror check: what happened and what to do. $1 = kind, $2 = reason text of hm. 1 = not recognized.
hm_advice() {
  local rest=$2 item name cachy="" arch="" empty="" api="" out=""
  [ -n "$rest" ] || return 1
  if [ "$1" = "mirror status unavailable" ]; then
    [[ $rest != *"CachyOS: "* ]] || api="CachyOS"
    [[ $rest != *"Arch Linux: "* ]] || api+="${api:+, }Arch Linux"
    [ -n "$api" ] || return 1
    T "Mirror status unavailable (%s), lists unchanged. Check the network or wait." "$api"
    return 0
  fi
  while [ -n "$rest" ]; do
    item=${rest%%"; "*}
    if [[ $rest == *"; "* ]]; then rest=${rest#*"; "}; else rest=""; fi
    name=${item%%": "*}
    case ${item#*": "} in
      "none of the mirrors listed by the API is healthy"*)
        if [[ $name == cachyos* ]]; then cachy+="${cachy:+, }$name"; else arch+="${arch:+, }$name"; fi ;;
      "no active mirror") empty+="${empty:+, }$name" ;;
    esac
  done
  [ -z "$cachy" ] || out+="$(T "Mirrors %s: none is synced now, list unchanged. This usually passes; checked again next run." "$cachy")"$'\n'
  [ -z "$arch" ] || out+="$(T "Mirrors %s: none is up to date (https), list unchanged. If this repeats, refresh /etc/pacman.d/mirrorlist." "$arch")"$'\n'
  [ -z "$empty" ] || out+="$(T "Mirrors %s: no active server in the list. Check the file in /etc/pacman.d." "$empty")"$'\n'
  [ -n "$out" ] || return 1
  printf '%s' "${out%$'\n'}"
}

# The warnings of aau itself (st warn, English) are translated; a warning that is not listed stays as it is.
warn_text() {
  local s=$1 why
  local check='^AUR check failed \(exit ([0-9]+)\): (.*)$' missing="^AUR check could not run: '(.*)' is missing$"
  local hm='^hm: (mirror lists left unchanged|no healthy mirror found|mirror status unavailable) \(exit ([0-9]+)\)(: (.*))?$'
  local ign='^warning: ([^ ]+): ignoring package upgrade \((.*)\)$'
  local appimage='^AppImage update failed \(.* upgrade appimage: (.*)\) - see the log$'
  if [[ $s == "AUR check found problems: "* ]]; then T "AUR check found problems: %s" "${s#*: }"
  elif [[ $s =~ $check ]]; then
    why=${BASH_REMATCH[2]}
    [ "$why" != "see the log" ] || why=$(T "see the log")
    T "AUR check failed (exit %s): %s" "${BASH_REMATCH[1]}" "$why"
  elif [ "$s" = "AUR check could not run: no normal user" ]; then T "AUR check could not run: no normal user"
  elif [[ $s =~ $missing ]]; then T "AUR check could not run: '%s' is missing" "${BASH_REMATCH[1]}"
  elif [[ $s == "AUR check: "* ]]; then T "AUR check: %s" "${s#*: }"
  elif [ "$s" = "Could not check for AUR updates (paru -Qua)" ]; then T "Could not check for AUR updates (paru -Qua)"
  elif [ "$s" = "Could not check for Flatpak updates (flatpak remote-ls)" ]; then T "Could not check for Flatpak updates (flatpak remote-ls)"
  elif [ "$s" = "reboot needed, but the notification with buttons could not be shown: not restarting" ]; then
    T "Reboot needed, but the notification with buttons could not be shown: not restarting"
  elif [[ $s == "Arch news could not be checked: "* ]]; then T "Arch news could not be checked: %s" "${s#*: }"
  elif [[ $s == "Unread Arch news (aau news): "* ]]; then T "Unread Arch news (aau news): %s" "${s#*: }"
  elif [[ $s =~ $appimage ]]; then T "AppImage update failed: %s" "${BASH_REMATCH[1]}"
  elif [[ $s =~ $hm ]]; then
    hm_advice "${BASH_REMATCH[1]}" "${BASH_REMATCH[4]}" && return 0
    case ${BASH_REMATCH[1]} in
      "mirror lists left unchanged") T "Mirror check: mirror lists left unchanged (exit %s)" "${BASH_REMATCH[2]}" ;;
      "no healthy mirror found") T "Mirror check: no healthy mirror found (exit %s)" "${BASH_REMATCH[2]}" ;;
      *) T "Mirror check: mirror status unavailable (exit %s)" "${BASH_REMATCH[2]}" ;;
    esac
  elif [[ $s =~ $ign ]]; then T "%s: upgrade skipped (%s)" "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}"
  else printf '%s' "$s"; fi
}

# The note of the AUR auto-build ("AUR auto-build: name: reason; name2: reason2") comes from the engine in English.
# The prefix and the fixed reasons are translated here; a reason with names, versions or text of other programs
# (and a note cut at 300 characters) stays as it is.
aur_note_text() {
  local s=$1 item name why out="" sep=""
  local young='^no upstream commit is ([0-9]+) day\(s\) old yet \(cooling down\)$'
  local -a items=()
  case "$s" in
    "AUR auto-build postponed: "*)
      T "AUR auto-build postponed: %s" "$(postpone_reason_text "${s#"AUR auto-build postponed: "}")"
      return 0 ;;
    "AUR auto-build skipped: '"*"' is missing")
      name=${s#*\'}; T "AUR auto-build skipped: '%s' is missing" "${name%%\'*}"; return 0 ;;
    "AUR auto-build skipped: run aau --install")
      T "AUR auto-build skipped: run aau --install"; return 0 ;;
    "AUR auto-build skipped: only "*" MB free on the build disk")
      name=${s#*only }; T "AUR auto-build skipped: only %s MB free on the build disk" "${name%% *}"; return 0 ;;
    "AUR auto-build skipped: the AUR check failed")
      T "AUR auto-build skipped: the AUR check failed"; return 0 ;;
    "AUR auto-build: "*) ;;
    *) printf '%s' "$s"; return 0 ;;
  esac
  s=${s#"AUR auto-build: "}
  while [[ $s == *"; "* ]]; do items+=("${s%%"; "*}"); s=${s#*"; "}; done
  items+=("$s")
  for item in "${items[@]}"; do
    if [[ $item == *": "* ]]; then
      name=${item%%": "*}; why=${item#*": "}
      case "$why" in
        "the installed version has no commit hash, cannot compare with upstream")
          why=$(T "the installed version has no commit hash, cannot compare with upstream") ;;
        "cooling down")
          why=$(T "cooling down") ;;
        "the last build failed less than 6 h ago"*)
          why="$(T "the last build failed less than 6 h ago")${why#the last build failed less than 6 h ago}" ;;
      esac
      [[ $why =~ $young ]] && why=$(T "no upstream commit is %s day(s) old yet (cooling down)" "${BASH_REMATCH[1]}")
      item="$name: $why"
    fi
    out+="$sep$item"; sep="; "
  done
  T "AUR auto-build: %s" "$out"
  # the next step; program, tab and key names are the same in every language
  printf '\n-> aau-logs: AUR, Enter'
}

# reasons of a postponed AUR auto-build (engine.sh, preflight): the two known ones are translated
postpone_reason_text() {
  local r=$1 re='^low battery \(([0-9]+)%, limit ([0-9]+)%\)$'
  if [ "$r" = "another package manager is running" ]; then
    T "another package manager is running"
  elif [ "$r" = "on battery (AC power required)" ]; then
    T "on battery (AC power required)"
  elif [ "$r" = "the system is going to sleep or shutting down" ]; then
    T "the system is going to sleep or shutting down"
  elif [[ $r =~ $re ]]; then
    T "low battery (%s, limit %s)" "${BASH_REMATCH[1]}%" "${BASH_REMATCH[2]}%"
  else
    printf '%s' "$r"
  fi
}

# the reason of an AUR auto-build refusal (English, from engine.sh): the strict-mode recipe reasons and the
# "(after reviewing ...)" hint are translated, every other reason stays as it is
refusal_reason_text() {
  local r=$1 pkg=""
  local re='^(.*) \(after reviewing, update with aau or use aau --accept-aur ([A-Za-z0-9@_+][A-Za-z0-9@._+-]*); aau-logs: AUR tab, a\)$'
  if [[ $r =~ $re ]]; then
    r=${BASH_REMATCH[1]}
    pkg=${BASH_REMATCH[2]}
  fi
  case "$r" in
    "recipe variable changed: "*)
      r=$(T "recipe variable changed: %s" "${r#"recipe variable changed: "}") ;;
    "recipe function changed: "*)
      r=$(T "recipe function changed: %s" "${r#"recipe function changed: "}") ;;
    "top-level commands of the PKGBUILD changed")
      r=$(T "top-level commands of the PKGBUILD changed") ;;
  esac
  if [ -n "$pkg" ]; then
    T "%s (after reviewing, update with aau or use aau --accept-aur %s; aau-logs: AUR tab, a)" "$r" "$pkg"
  else
    printf '%s' "$r"
  fi
}

# one line of the refusal list: "package: reason"
refusal_text() {
  local l=$1
  case "$l" in *": "*) ;; *) printf '%s' "$l"; return 0 ;; esac
  printf '%s: %s' "${l%%": "*}" "$(refusal_reason_text "${l#*": "}")"
}

# The failed builds in the note of the AUR auto-build are reported once for each package and version: the note says
# them again in every round ("... less than 6 h ago") and after every retry. Sets AUR_NOTE (what is left, may be
# empty) and AUR_FAILS (lines "package<TAB>version" to record once the notification is out).
notify_aur_filter() {
  local s=$1 f="$STATE_DIR/notify.abfail" item name why ver out="" sep=""
  local -a items=()
  AUR_NOTE=$s; AUR_FAILS=()
  case $s in "AUR auto-build: "*) s=${s#"AUR auto-build: "} ;; *) return 0 ;; esac
  while [[ $s == *"; "* ]]; do items+=("${s%%"; "*}"); s=${s#*"; "}; done
  items+=("$s")
  for item in "${items[@]}"; do
    name=${item%%": "*}; why=${item#*": "}
    case $why in
      # waiting out the cooldown needs nothing from the user (the Status tab lists it under Info)
      "cooling down"|*"(cooling down)") continue ;;
      "build failed"*|"stopped by the build time limit"*|"the build produced"*)
        ver=$(st_all ab_failver | N=$name awk '$1 == ENVIRON["N"] { sub(/^[^ ]+ /, ""); v = $0 } END { print v }')
        ! grep -qxF -- "$name"$'\t'"$ver" "$f" 2>/dev/null || continue
        AUR_FAILS+=("$name"$'\t'"$ver") ;;
      "the last build failed less than 6 h ago"*)
        ! N=$name awk -F'\t' '$1 == ENVIRON["N"] { f = 1 } END { exit !f }' "$f" 2>/dev/null || continue
        AUR_FAILS+=("$name"$'\t') ;;
    esac
    out+="$sep$item"; sep="; "
  done
  AUR_NOTE=${out:+"AUR auto-build: $out"}
}

notify_record_fails() {
  local f="$STATE_DIR/notify.abfail" l
  for l in "${AUR_FAILS[@]}"; do
    { N=${l%%$'\t'*} awk -F'\t' '$1 != ENVIRON["N"]' "$f" 2>/dev/null; printf '%s\n' "$l"; } > "$f.tmp" && mv -f -- "$f.tmp" "$f"
  done
}

# Reminders (class "waiting") have a memory of their own, one "key epoch" line each: a line of NL that was sent less
# than nt.remind ago is taken out. $1 = exit code of the round. NL, NL_WAIT come from auto_notify; sets WAIT_KEYS.
notify_due_reminders() {
  local f="$STATE_DIR/notify.reminders" line key now t k due drop="" kept=""
  local -a out=()
  WAIT_KEYS=()
  now=$(date +%s)
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    key=$(printf '%s' "$line" | sha1sum | cut -d' ' -f1); due=1
    if [ -r "$f" ]; then
      while read -r k t; do
        if [ "$k" = "$key" ] && [[ $t =~ ^[0-9]+$ ]] && [ "$now" -ge "$t" ] && [ $((now - t)) -lt "${NT_REMIND_SECONDS:-604800}" ]; then
          due=0
        fi
      done < "$f"
    fi
    kept+="$key "
    if [ "$due" = 1 ]; then WAIT_KEYS+=("$key"); else drop+="$line"$'\n'; fi
  done <<<"$NL_WAIT"
  # a finished round tells what is resolved: when it comes back, it is a new reminder
  if { [ "$1" = 0 ] || [ "$1" = 2 ]; } && [ "${AAU_USER_SKIPPED:-0}" != 1 ] && [ -f "$f" ]; then
    K=" $kept" awk 'index(ENVIRON["K"], " " $1 " ")' "$f" > "$f.tmp" && mv -f -- "$f.tmp" "$f"
  fi
  [ -n "$drop" ] || return 0
  notify_log normal "$(T "aau: notice")" "${drop%$'\n'}" throttled
  for line in "${NL[@]}"; do
    [[ $'\n'$drop == *$'\n'"$line"$'\n'* ]] || out+=("$line")
  done
  NL=("${out[@]}")
}

notify_record_reminders() {
  local f="$STATE_DIR/notify.reminders" key now
  now=$(date +%s)
  for key in "${WAIT_KEYS[@]}"; do
    { K=$key awk '$1 != ENVIRON["K"]' "$f" 2>/dev/null; printf '%s %s\n' "$key" "$now"; } > "$f.tmp" && mv -f -- "$f.tmp" "$f"
  done
}

# A failed download often passes by itself: the first round of the service that only could not download the
# repository packages says nothing, the next one in a row does. 0 = keep quiet this time.
notify_first_net_fail() { # rc
  local f="$STATE_DIR/notify.netfail"
  if { [ "$1" != 1 ] && [ "$1" != 3 ]; } || [ "$(st_get net_fail)" != 1 ] || notify_update_ran; then
    rm -f -- "$f"; return 1
  fi
  [ ! -f "$f" ] || return 1
  : > "$f"
}

auto_notify() {
  local rc=$1 urgency=normal title body="" v w stop updated=0 now key f ico sent=0 has_warn=0 NL_OTHER=0 NL_CANDIDATE=0 uptodate=0
  local NL_WAIT=""
  local -a WAIT_KEYS=()
  local -a NL=()
  # NT_ALT[line]: what a desktop notification with buttons says in place of a line that names a command. The hook,
  # the log and a desktop without buttons keep the command.
  local -A NT_ALT=()
  local line status then_u then_enter mirror_line="" dbody
  status=$(T "Show status"); then_u=$(T "'%s', then U" "$status"); then_enter=$(T "'%s', then Enter on that line" "$status")
  refusal_notify
  if notify_first_net_fail "$rc"; then
    notify_log normal "$(T "aau: failed (exit %s)" "$rc")" "$(T "Details: aau --log")" throttled
    return 0
  fi
  v=$(st_get repo_updated);    [ -n "$v" ] && { notify_add updated "$(aau_line "$v" "$(st_get repo_names)" repo)"; notify_class_visible updated && updated=1; }
  v=$(st_get aur_updated);     [ -n "$v" ] && { notify_add updated "$(aau_line "$v" "$(st_get aur_names)" AUR)"; notify_class_visible updated && updated=1; }
  v=$(st_get flatpak_updated); [ -n "$v" ] && { notify_add updated "$(aau_line "$v" "$(st_get flatpak_names)" Flatpak)"; notify_class_visible updated && updated=1; }
  v=$(st_get appimage_updated); [ -n "$v" ] && { notify_add updated "$(aau_line "$v" "$(st_get appimage_names)" AppImage)"; notify_class_visible updated && updated=1; }
  v=$(st_get aur_pending)
  if [ -n "$v" ]; then
    w=$(st_get aur_pending_names)
    if [ -n "$w" ] && [ "${#w}" -le "${AAU_NOTIFY_LIST_MAX:-160}" ]; then
      line=$(T "%s AUR update(s) waiting (%s): run 'aau' to review and build them" "$v" "$w")
      NT_ALT["$line"]="$(T "AUR updates waiting: %s" "$v ($w)") ($then_u)"
    else
      line=$(T "%s AUR update(s) waiting: run 'aau' to review and build them" "$v")
      NT_ALT["$line"]="$(T "AUR updates waiting: %s" "$v") ($then_u)"
    fi
    notify_add waiting "$line"
  fi
  local AUR_NOTE="" v_note
  local -a AUR_FAILS=()
  v_note=$(st_get aur_note)
  if [ -n "$v_note" ]; then
    notify_aur_filter "$v_note"
    if [ -n "$AUR_NOTE" ]; then
      notify_add aur "$(aur_note_text "$AUR_NOTE")"
      [ "${#AUR_FAILS[@]}" = 0 ] || ! notify_class_visible aur || has_warn=1
    else
      NL_CANDIDATE=1
    fi
  fi
  v=$(st_get held);            [ -n "$v" ] && { notify_add warn "$(T "Held back, not verified by the AUR check: %s" "$v")"; notify_class_visible warn && has_warn=1; }
  [ "$(st_get reboot)" = 1 ] && notify_add reboot "$(T "Reboot needed: a newer kernel is installed")"
  v=$(st_get reboot_hint); [ -n "$v" ] && [ "$(st_get reboot)" != 1 ] && notify_add reboot "$(T "Reboot recommended: updated %s" "$v")"
  v=$(st_get restarted);       [ -n "$v" ] && notify_add restart "$(T "Restarted service(s): %s" "$v")"
  v=$(st_get stale)
  if [ -n "$v" ]; then
    # no button: restarting some of these services ends the session, a restart of the computer is the safe way
    w=$(T "Service(s) still running old code: %s" "$v")
    [ "$(st_get reboot)" = 1 ] || w+=$'\n'"$(T "Restart the computer when convenient.")"
    notify_add outdated "$w"
  fi
  v=$(st_get orphans)
  if [ -n "$v" ]; then
    line=$(T "%s orphan package(s) left: run 'aau' to remove them" "$v")
    NT_ALT["$line"]="$(T "Orphan packages: %s" "$v") ($then_enter)"
    notify_add waiting "$line"
  fi
  v=$(st_get pacnew)
  if [ -n "$v" ]; then
    line=$(T "%s .pacnew/.pacsave file(s) to review: run 'aau'" "$v")
    NT_ALT["$line"]="$(T ".pacnew/.pacsave files to review: %s" "$v") ($then_enter)"
    notify_add waiting "$line"
  fi
  v=$(st_get rebuild); [ -n "$v" ] && notify_add waiting "$(T "%s AUR package(s) linked against changed libraries, rebuild: %s" "$v" "$(st_get rebuild_names | cut -c1-120)")"
  v=$(st_get after_boot); [ -n "$v" ] && { notify_add warn "$(T "Service(s) failing since the reboot after an update: %s" "${v:0:150}")"; notify_class_visible warn && has_warn=1; }
  v=$(st_get failed_units); [ -n "$v" ] && { notify_add warn "$(T "Service(s) failed during the update: %s" "${v:0:150}")"; notify_class_visible warn && has_warn=1; }
  local nw=0 maxw=${NT_WARNMAX:-4}
  while IFS= read -r w; do
    [ -n "$w" ] || continue
    [[ $w == "AUR auto-build refused "* ]] && continue
    nw=$((nw + 1))
    notify_class_visible warn && has_warn=1
    if [ "$nw" -le "$maxw" ]; then
      local cap=200
      [[ $w != "hm: "* ]] || cap=400
      w=$(warn_text "$w"); notify_add warn "⚠ ${w:0:$cap}"
    fi
  done < <(st_all warn | awk '!seen[$0]++')
  if [ "$nw" -gt "$maxw" ]; then
    line=$(T "… and %s more warning(s): aau --warnings" "$((nw - maxw))")
    NT_ALT["$line"]=$(T "… and %s more: AAU Logs, key %s" "$((nw - maxw))" 4)
    notify_add warn "$line"
  fi

  notify_due_reminders "$rc"
  [ "${#WAIT_KEYS[@]}" = 0 ] || NL_OTHER=1

  # "After a trouble-free update" = no: drop the report of an update that ran and has nothing else to say. Decided on
  # what is actually shown (NL_OTHER), so a message class you switched off cannot make a clean update look special.
  if [ "$rc" = 0 ] && [ "${NT_SUCCESS:-yes}" = no ] && [ "$NL_OTHER" = 0 ] && notify_update_ran; then
    if [ "${#NL[@]}" -gt 0 ]; then
      body=$(printf '%s\n' "${NL[@]}")
      notify_log normal "$(T "aau: system updated")" "$body" filtered
    fi
    return 0
  fi

  stop=$(st_get stop)
  case "$rc" in
    3)
      if ! notify_class_visible needs; then
        body="$(T "Stopped: %s - run 'aau'" "${stop:0:200}")"
        for w in "${NL[@]}"; do body+=$'\n'"$w"; done
        notify_log critical "$(T "aau: needs you")" "$body" filtered
        return 0
      fi
      urgency=critical; title=$(T "aau: needs you")
      case "$stop" in
        *"Mirror check: "*)
          mirror_line=$(T "Update paused by the mirror check: it is retried on the next run, or run 'aau'")
          NL=("$mirror_line" "${NL[@]}") ;;
        *"Select the news"*) NL=("$(T "New Arch Linux news: read them with 'aau news' (system and AUR updates wait until then)")" "${NL[@]}") ;;
        *) line=$(T "Stopped: %s - run 'aau'" "${stop:0:200}")
           NT_ALT["$line"]="$(T "Stopped: %s" "${stop:0:200}") ($then_u)"
           NL=("$line" "${NL[@]}") ;;
      esac
      local STALE_LAST STALE_FIRST
      ! stale_reached "$(date +%s)" || NL+=("$(stale_detail)") ;;
    1|*)
      if [ "$rc" != 0 ] && [ "$rc" != 2 ]; then
        if ! notify_class_visible failed; then
          body=$(T "Details: aau --log")
          [ -z "$stop" ] || body="$(T "Stopped: %s" "${stop:0:200}")"$'\n'"$body"
          for w in "${NL[@]}"; do body+=$'\n'"$w"; done
          notify_log critical "$(T "aau: failed (exit %s)" "$rc")" "$body" filtered
          return 0
        fi
        urgency=critical; title=$(T "aau: failed (exit %s)" "$rc")
        [ -n "$stop" ] && NL=("$(T "Stopped: %s" "${stop:0:200}")" "${NL[@]}")
      fi ;;
  esac
  if [ "$rc" = 2 ]; then
    notify_add warn "$(T "Update completed with warnings")"
    notify_class_visible warn && has_warn=1
  fi
  local changed
  changed="$(st_get repo_updated)$(st_get aur_updated)$(st_get flatpak_updated)$(st_get appimage_updated)"
  [ "$rc" = 0 ] || [ "$rc" = 2 ] || NL+=("$(T "Details: aau --log")")
  if [ "${#NL[@]}" -eq 0 ]; then
    [ "$NL_CANDIDATE" = 0 ] || return 0
    if [ "$NT_LEVEL" != all ] || ! notify_enabled; then
      [ "$rc" = 0 ] && notify_log normal "$(T "aau: up to date")" "$(T "No updates available")" filtered
      return 0
    fi
    uptodate=1; title=$(T "aau: up to date"); NL=("$(T "No updates available")")
  elif [ "$rc" = 0 ]; then
    title=$(T "aau: system updated"); [ "$updated" = 1 ] || title=$(T "aau: notice")
    if [ "$has_warn" = 1 ]; then
      title=$(T "aau: warnings")
      [ -z "$changed" ] || title=$(T "aau: updated, with warnings")
    fi
  elif [ "$rc" = 2 ]; then
    title=$(T "aau: updated, with warnings")
    [ -n "$changed" ] || title=$(T "aau: warnings")
    if [ "$has_warn" = 0 ]; then
      title=$(T "aau: system updated"); [ "$updated" = 1 ] || title=$(T "aau: notice")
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
       [ "$uptodate" = 1 ] && ico=emblem-default ;;
    2) ico=dialog-warning ;;
    3) ico=dialog-question ;;
    *) ico=dialog-error ;;
  esac
  notify_icon_args "$ico"
  local etitle ebody k a
  local -a nargs=(-u "$urgency" -a aau) acts=() aa=()
  local waits=0
  etitle=$(esc_markup "$title"); ebody=$(esc_markup "$body")
  nargs+=("${NOTIFY_ICON_ARGS[@]}")
  for k in aur_pending orphans pacnew rebuild; do
    [ -n "$(st_get "$k")" ] && notify_class_visible waiting && waits=1
  done
  # every button leads to the tab Status. A service run is offered only where it can help without an answer: after a
  # failure, or a pause by the mirror check alone. A manual "aau" (also key u of the tab) works as before.
  if { [ "$rc" = 3 ] && [[ $stop == *"Select the news"* ]]; } || [[ $(st_all warn) == *"Unread Arch news ("* ]]; then
    acts+=("news=$(T "Read news")")
  fi
  [ "$uptodate" = 1 ] || acts+=("status=$(T "Show status")")
  if { [ "$rc" = 3 ] && [[ $stop == *"Mirror check: "* ]] && [ "$waits" = 0 ]; } \
      || { [ "$rc" != 0 ] && [ "$rc" != 2 ] && [ "$rc" != 3 ]; }; then acts+=("update=$(T "Run update")"); fi
  local -a desk=(notify_send "${nargs[@]}")
  if [ "${#acts[@]}" -gt 0 ] && ! notify_hook_only && notify_has_actions; then
    for a in "${acts[@]}"; do aa+=(-A "$a"); done
    if [ -n "$mirror_line" ]; then
      line=$(T "Update paused by the mirror check: it is retried on the next run")
      if [[ " ${acts[*]}" == *" update="* ]]; then line+=" ('$(T "Run update")')"; else line+=" ($then_u)"; fi
      NT_ALT["$mirror_line"]=$line
    fi
    dbody=""
    for line in "${NL[@]}"; do dbody+="${dbody:+$'\n'}${NT_ALT["$line"]-$line}"; done
    ebody=$(esc_markup "$dbody")
    desk=(notify_wait_background "${nargs[@]}" "${aa[@]}")
  fi
  notify_deliver "$urgency" "$title" "$body" "${desk[@]}" -- "$etitle" "$ebody" && sent=1
  if [ "$sent" = 1 ]; then notify_log "$urgency" "$title" "$body" sent; else notify_log "$urgency" "$title" "$body" undelivered; fi
  if [ "$sent" = 1 ] && [ "$updated" = 0 ]; then notify_record_repeat "$f" "$key" "$now"; fi
  [ "$sent" != 1 ] || ! notify_class_visible aur || notify_record_fails
  [ "$sent" != 1 ] || notify_record_reminders
  [ "$sent" = 1 ] || printf '%s aau: notification not delivered (no desktop to show it on, and no notify hook that sent it)\n' "$(date '+%F %T')"
  return 0
}

# notify-send with "Show status" (and "Run update" when $1 = run) where buttons work; else a plain notification
notify_status_send() { # run|- notify-send-args...
  local -a a=(-A "status=$(T "Show status")")
  [ "$1" != run ] || a+=(-A "update=$(T "Run update")")
  shift
  if ! notify_hook_only && notify_has_actions; then notify_wait_background "${a[@]}" "$@"
  else notify_send "$@"; fi
}

# 0 = you settled this refusal (aau --accept-aur / --accept-build) before the round sent its notices
refusal_settled() { # "name: reason"
  N=${1%%:*} awk -F'\t' '($1 == ENVIRON["N"] || $2 == ENVIRON["N"]) && $5 == "note" &&
    ($6 == "recipe accepted: waits for the service" || $6 == "installed after your review") { f = 1 }
    END { exit !f }' "$SVC_STATE/ab-status.tsv" 2>/dev/null
}

refusal_notify() {
  local f="$STATE_DIR/notify.refused" now key body="" n=0 l title
  local -a RL=()
  mapfile -t RL < <(st_all ab_refused | awk '!seen[$0]++' |
    while IFS= read -r l; do refusal_settled "$l" || printf '%s\n' "$l"; done)
  [ "${#RL[@]}" -gt 0 ] || return 0
  for l in "${RL[@]}"; do
    n=$((n + 1))
    if [ "$n" -le "${NT_WARNMAX:-4}" ]; then
      l=$(refusal_text "$l")
      body+="${body:+$'\n'}⛔ ${l:0:300}"
    fi
  done
  local dbody=$body
  if [ "$n" -gt "${NT_WARNMAX:-4}" ]; then
    body+="${body:+$'\n'}$(T "… and %s more: aau --refused" "$((n - NT_WARNMAX))")"
    dbody+="${dbody:+$'\n'}$(T "… and %s more: AAU Logs, key %s" "$((n - NT_WARNMAX))" 5)"
  fi
  dbody+="${dbody:+$'\n'}$(T "NOT installed. Review the package or take it off the allowlist.") ($(T "'%s', then U" "$(T "Show status")"))"
  body+="${body:+$'\n'}$(T "NOT installed. Review the package, then update it with 'aau' or take it off the allowlist. Details: aau --refused")"
  title=$(T "aau: ⛔ AUR auto-build REFUSED (%s)" "$n")
  if ! notify_class_visible refused; then
    notify_log critical "$title" "$body" filtered
    return 0
  fi
  printf '%s [critical] aau: AUR auto-build REFUSED (%s)\n%s\n' "$(date '+%F %T')" "$n" "$body"
  now=$(date +%s)
  key=$(printf '%s' "${RL[*]}" | sha1sum | cut -d' ' -f1)
  notify_repeat_due "$f" "$key" "$now" || { notify_log critical "$title" "$body" throttled; return 0; }
  notify_icon_args dialog-warning
  # the text with the button only where the button is shown; the hook always gets the commands
  if notify_hook_only || ! notify_has_actions; then dbody=$body; fi
  if notify_deliver critical "$title" "$body" notify_status_send - -u critical -t 0 -a aau "${NOTIFY_ICON_ARGS[@]}" -- \
    "$(esc_markup "$title")" "$(esc_markup "$dbody")"; then
    notify_log critical "$title" "$body" sent
    notify_record_repeat "$f" "$key" "$now"
  else
    notify_log critical "$title" "$body" undelivered
    printf '%s aau: refusal notification not delivered (no desktop to show it on, and no notify hook that sent it)\n' "$(date '+%F %T')"
  fi
  return 0
}

service_failure_notify() {
  local f="$STATE_DIR/notify.agent-failure" now title body
  title=$(T "aau: failed")
  body=$(T "aau-run.service left no result (polkit rule, or another aau run held the lock). Check: journalctl -u aau-run.service")
  if ! notify_class_visible failed; then
    notify_log critical "$title" "$body" filtered
    return 0
  fi
  now=$(date +%s)
  notify_repeat_due "$f" aau-run-no-result "$now" || return 0
  notify_icon_args dialog-error
  if notify_deliver critical "$title" "$body" notify_status_send - -u critical -a aau "${NOTIFY_ICON_ARGS[@]}" -- "$title" "$body"; then
    notify_log critical "$title" "$body" sent
    notify_record_repeat "$f" aau-run-no-result "$now"
  else
    notify_log critical "$title" "$body" undelivered
  fi
  return 0
}

# 0 = no successful round for nt.stale. Sets STALE_LAST (epoch) and STALE_FIRST (1 = none was seen yet).
stale_reached() { # now
  local f="$STATE_DIR/last-ok" lim=${NT_STALE_SECONDS:-259200} since pe
  STALE_LAST=""; STALE_FIRST=0
  [[ $lim =~ ^[0-9]+$ ]] && [ "$lim" -gt 0 ] || return 1
  [ -f "$f" ] || { f="$STATE_DIR/stale.since"; STALE_FIRST=1; }
  [ -f "$f" ] || return 1
  read -r STALE_LAST < "$f"
  [[ $STALE_LAST =~ ^[0-9]+$ ]] || return 1
  since=$STALE_LAST
  pe=$(pause_end)   # time spent paused does not count as "no successful update"
  if [ -n "$pe" ] && [ "$pe" -le "$1" ] && [ "$pe" -gt "$since" ]; then since=$pe; fi
  [ $(($1 - since)) -ge "$lim" ]
}

stale_detail() { # the text about STALE_LAST
  if [ "$STALE_FIRST" = 1 ]; then
    T "First observed round without success: %s. See: aau --history, aau --warnings" "$(date -d "@$STALE_LAST" '+%F %T')"
  else
    T "Last successful round: %s. See: aau --history, aau --warnings" "$(date -d "@$STALE_LAST" '+%F %T')"
  fi
}

stale_watch() {
  local ok="$STATE_DIR/last-ok" nf="$STATE_DIR/stale.notified" notified="" now age
  local baseline="$STATE_DIR/stale.since" detail tage title STALE_LAST STALE_FIRST
  now=$(date +%s)
  case "$1" in
    0|2) printf '%s\n' "$now" > "$ok"; rm -f "$nf" "$baseline"; return 0 ;;
  esac
  [ -f "$ok" ] || [ -f "$baseline" ] || { printf '%s\n' "$now" > "$baseline"; return 0; }
  # a round that waits for you says so itself, with the date (auto_notify): no second alert beside it
  if [ "$1" = 3 ] && notify_class_visible needs; then return 0; fi
  stale_reached "$now" || return 0
  age=$((now - STALE_LAST))
  if [ "$age" -lt 7200 ]; then
    tage=$(T "%s min" "$((age / 60))"); age="$((age / 60)) min"
  else
    tage=$(T "%s h" "$((age / 3600))"); age="$((age / 3600)) h"
  fi
  title=$(T "aau: no successful update for %s" "$tage")
  detail=$(stale_detail)
  if ! notify_class_visible stale; then
    printf '%s aau --agent: no successful update round for %s\n' "$(date '+%F %T')" "$age"
    notify_log critical "$title" "$detail" filtered
    return 0
  fi
  [ -r "$nf" ] && read -r notified < "$nf"
  [[ $notified =~ ^[0-9]+$ ]] || notified=0
  [ $((now - notified)) -ge "${NT_REPEAT_SECONDS:-86400}" ] || return 0
  printf '%s aau --agent: no successful update round for %s\n' "$(date '+%F %T')" "$age"
  notify_icon_args dialog-warning
  if notify_deliver critical "$title" "$detail" notify_status_send run -u critical -a aau "${NOTIFY_ICON_ARGS[@]}" -- "$title" \
    "$detail"; then
    notify_log critical "$title" "$detail" sent
    printf '%s\n' "$now" > "$nf"
  else
    notify_log critical "$title" "$detail" undelivered
  fi
  return 0
}
