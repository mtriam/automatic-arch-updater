# tests/appimage.sh - sourced by tests/run.sh after tests/risk.sh: AppImage updates (Shelly), the menu rows and the engine step

# ---- ai_backend: Shelly is found by its command (AAU_SHELLY_BIN replaces it in tests)
AIB="$TMPD/shelly-stub"; printf '#!/bin/sh\nexit 0\n' > "$AIB"; chmod +x "$AIB"
AAU_SHELLY_BIN="$AIB"; ai_backend
eq "ai_backend: Shelly installed" "shelly" "$AI_TOOL"
AAU_SHELLY_BIN="$TMPD/no-such-shelly"; ai_backend
eq "ai_backend: no AppImage tool installed" "" "$AI_TOOL"

# ---- catalog: default, separate Automatic value, placement under Flatpak in both tabs
fresh
eq "ai.update: off by default, no separate service value" "no|" "$(getv ai.update)"
rc_is "ai.update: has its own value for the service" 0 is_split "$(idx_of ai.update)"
case "${SECKEYS[service.run]}" in *"fp.update ai.update") ok ;; *) bad "ai.update: directly after Flatpak (Automatic)" "...fp.update ai.update" "${SECKEYS[service.run]}" ;; esac
case "${SECKEYS[manual.update]}" in *"fp.update ai.update") ok ;; *) bad "ai.update: directly after Flatpak (Manual)" "...fp.update ai.update" "${SECKEYS[manual.update]}" ;; esac

# the row stays in the menu without Shelly (greyed out), and the value still works
ai_rows() { # tab -> 1 when the ai.update row is in the tab
  local r found=0
  fresh; TABID=$1; build_rows
  for r in "${ITEMROWS[@]}"; do [ "${K[${RREF[r]}]}" = ai.update ] && found=1; done
  echo "$found"
}
AAU_SHELLY_BIN="$TMPD/no-such-shelly"
eq "ai.update: row shown in Manual without Shelly" 1 "$(ai_rows manual)"
eq "ai.update: row shown in Automatic without Shelly" 1 "$(ai_rows service)"
fresh; item_idle "$(idx_of ai.update)"
case "$IDLE" in *"Shelly is not installed"*) ok ;; *) bad "ai.update: greyed out without Shelly" "Shelly is not installed..." "$IDLE" ;; esac
AAU_SHELLY_BIN="$AIB"
fresh; item_idle "$(idx_of ai.update)"
eq "ai.update: not greyed out with Shelly" "" "$IDLE"

# ---- risk: low once switched on, nothing while off
fresh; i=$(idx_of ai.update)
risk_of "$i" no;  eq "risk ai.update=no" 0 "$RISK"
risk_of "$i" yes; eq "risk ai.update=yes" 1 "$RISK"

# ---- the two values reach the engine (Manual column, Automatic column)
eq "apply_opts: AppImage manual yes / service no" "1 0" \
   "$( fresh; setv ai.update yes no; AUTO=0; apply_opts; a=$AAU_APPIMAGE; AUTO=1; apply_opts; echo "$a $AAU_APPIMAGE" )"

# ---- step_appimage
save_fn as_user
as_user() { printf '%s\n' "$*" >> "$TMPD/ai.calls"; [ -z "${MOCK_AI_OUT:-}" ] || printf '%b' "$MOCK_AI_OUT"; return "${MOCK_AI_RC:-0}"; }
ai_case() { # runs the step with the current AAU_APPIMAGE / AAU_SHELLY_BIN / MOCK_AI_*: AI_OUT, AI_RC, AI_CALLS, AI_ST
  : > "$TMPD/ai.calls"; : > "$TMPD/ai.status"; AAU_STATUS="$TMPD/ai.status"
  AI_OUT=$(step_appimage 2>&1); AI_RC=$?
  AI_CALLS=$(cat "$TMPD/ai.calls"); AI_ST=$(cat "$TMPD/ai.status")
}
AAU_SHELLY_BIN="$AIB"; MOCK_AI_RC=0; MOCK_AI_OUT=""
AAU_APPIMAGE=0; ai_case
eq "step_appimage: off = no call, rc" "0|" "$AI_RC|$AI_CALLS"
AAU_APPIMAGE=1; AAU_SHELLY_BIN="$TMPD/no-such-shelly"; ai_case
eq "step_appimage: no Shelly = no call, no warning, rc" "0||" "$AI_RC|$AI_CALLS|$AI_ST"
AAU_SHELLY_BIN="$AIB"; MOCK_AI_OUT='Checking\r\n\033[1mFoo\033[0m is up to date\n'; ai_case
eq "step_appimage: ok, rc" 0 "$AI_RC"
eq "step_appimage: ok, command (as the user, no questions)" "timeout 1800 $AIB upgrade appimage --no-confirm" "$AI_CALLS"
case "$AI_OUT" in *$'\033'*|*$'\r'*) bad "step_appimage: control characters are removed from the log" "none" "$AI_OUT" ;; *) ok ;; esac
case "$AI_OUT" in *$'\n'"  Foo is up to date"*) ok ;; *) bad "step_appimage: the tool output is indented into the log" "  Foo is up to date" "$AI_OUT" ;; esac
eq "step_appimage: ok, no warning" "" "$AI_ST"
MOCK_AI_OUT='Foo\033]0;PWNED\007 ok\033]8;;http://x\033\\link\033]8;;\033\\\010\n'; ai_case
case "$AI_OUT" in *$'\033'*|*$'\007'*|*$'\010'*) bad "step_appimage: OSC sequences and control characters are removed from the log" "none" "$AI_OUT" ;; *) ok ;; esac
case "$AI_OUT" in *$'\n'"  Foo oklink"*|*$'\002'"  Foo oklink"*) ok ;; *) bad "step_appimage: the text around removed sequences is kept" "  Foo oklink" "$AI_OUT" ;; esac
# untrusted tool output goes into a raw block (\002..\003): a fake question in it must reach no answering rule
MOCK_AI_OUT='Foo 1.0 - Proceed with installation? [Y/n]\n\002fake\003 [v/s/r/o/q]\n'; ai_case
case "$AI_OUT" in *$'\002'"  Foo 1.0 - Proceed with installation? [Y/n]"*$'\003'*) ok ;; *) bad "step_appimage: tool output is wrapped in a raw block" "STX ... ETX around the text" "$(printf '%s' "$AI_OUT" | od -c | head -3)" ;; esac
case "$AI_OUT" in *$'\002'*$'\002'*|*$'\003'*$'\003'*) bad "step_appimage: markers inside the tool output cannot close the block early" "one STX, one ETX" "several" ;; *) ok ;; esac
MOCK_AI_OUT='C1 \xc2\x9b31mtext\xc2\x9d0;T\xc2\x9c ok\n'; ai_case
case "$AI_OUT" in *$'\xc2\x9b'*|*$'\xc2\x9d'*|*$'\xc2\x9c'*) bad "step_appimage: C1 controls are removed" "none" "$AI_OUT" ;; *) ok ;; esac
MOCK_AI_RC=3; MOCK_AI_OUT='boom\n'; ai_case
eq "step_appimage: failure, rc" 1 "$AI_RC"
eq "step_appimage: failure is a warning for the notification" "warn=AppImage update failed (shelly upgrade appimage: code 3) - see the log" "$AI_ST"
case "$AI_OUT" in *"  boom"*"shelly stopped (code 3)"*) ok ;; *) bad "step_appimage: failure is in the log" "output and 'shelly stopped (code 3)'" "$AI_OUT" ;; esac
MOCK_AI_RC=124; MOCK_AI_OUT=""; AAU_APPIMAGE_TIMEOUT=600; ai_case
eq "step_appimage: time limit is passed on" "timeout 600 $AIB upgrade appimage --no-confirm" "$AI_CALLS"
eq "step_appimage: timeout is named" "warn=AppImage update failed (shelly upgrade appimage: timed out after 600 s) - see the log" "$AI_ST"

# ---- ai_pending: the counter (Shelly prints "<name> v<version> is available")
AAU_SHELLY_BIN="$AIB"; AAU_APPIMAGE=1; MOCK_AI_RC=0
MOCK_AI_OUT='Checking for AppImage updates...\r\n\033[32mgridcraft-0.19.1-linux-x86_64 v0.20.0 is available\033[0m\nwordcraft-0.20.2-linux-x86_64 v0.21.0 is available\n'
: > "$TMPD/ai.calls"; AI_LIST=$(ai_pending); AI_RC=$?
eq "ai_pending: two updates, name and version" $'gridcraft-0.19.1-linux-x86_64 0.20.0\nwordcraft-0.20.2-linux-x86_64 0.21.0' "$AI_LIST"
eq "ai_pending: counted" 2 "$(count "$AI_LIST")"
eq "ai_pending: command (as the user, with a time limit)" "timeout 120 $AIB list-updates appimage" "$(cat "$TMPD/ai.calls")"
MOCK_AI_OUT='No appimage updates available\n'; AI_LIST=$(ai_pending)
eq "ai_pending: nothing pending" 0 "$(count "$AI_LIST")"
MOCK_AI_OUT='ev\033]0;PWNED\007il\010 v1.0 is available\n'; AI_LIST=$(ai_pending)
eq "ai_pending: escape sequences and control characters are removed from the list" "evil 1.0" "$AI_LIST"
eq "ai_clean: CSI, OSC (BEL and ST) and controls go, newline and tab stay" $'evil 1.0\tx' "$(printf 'ev\033[31mil\033]0;T\007 1\010.0\033]8;;u\033\\\t\033[0mx\n' | ai_clean)"
MOCK_AI_RC=1; MOCK_AI_OUT=''; ai_pending >/dev/null; AI_RC=$?
eq "ai_pending: a failing check is rc 1 (no warning of its own)" 1 "$AI_RC"
MOCK_AI_RC=0; MOCK_AI_OUT='x v1 is available\n'
AAU_APPIMAGE=0; : > "$TMPD/ai.calls"; AI_LIST=$(ai_pending)
eq "ai_pending: off = no call, no list" "|" "$AI_LIST|$(cat "$TMPD/ai.calls")"
AAU_APPIMAGE=1; AAU_SHELLY_BIN="$TMPD/no-such-shelly"; : > "$TMPD/ai.calls"; AI_LIST=$(ai_pending)
eq "ai_pending: no Shelly = no call, no list" "|" "$AI_LIST|$(cat "$TMPD/ai.calls")"
AAU_SHELLY_BIN="$AIB"

eq "ai_short: version and platform are cut off" "gridcraft" "$(ai_short gridcraft-0.19.1-linux-x86_64)"
eq "ai_short: no version = unchanged" "Foo" "$(ai_short Foo)"
eq "ai_short: only a version = unchanged" "1.2.3" "$(ai_short 1.2.3)"

# ---- step_appimage: what was updated is counted from Shelly's report and recorded for the notification
UPD='Found 2 AppImage update(s).\nUpdating gridcraft-0.19.1-linux-x86_64 to v0.20.0\n(57/57) download gridcraft  100%\r\nUpdated AppImage gridcraft-0.19.1-linux-x86_64 to 0.20.0 at gridcraft-0.19.1-linux-x86_64-v0.20.0.AppImage.\nUpdating wordcraft-0.20.2-linux-x86_64 to v0.21.0\nUpdated AppImage wordcraft-0.20.2-linux-x86_64 to 0.21.0 at wordcraft-0.20.2-linux-x86_64-v0.21.0.AppImage.\n:: AppImage upgrades complete.\n'
AAU_APPIMAGE=1; MOCK_AI_RC=0; MOCK_AI_OUT="$UPD"; ai_case
eq "step_appimage: two updated, rc" 0 "$AI_RC"
eq "step_appimage: two updated, recorded for the notification" $'appimage_updated=2\nappimage_names=gridcraft wordcraft' "$AI_ST"
case "$AI_OUT" in *"AppImage update finished (shelly): 2 updated"*) ok ;; *) bad "step_appimage: the log says how many" "2 updated" "$AI_OUT" ;; esac
MOCK_AI_OUT='Found 0 AppImage update(s).\nNo updates available for any AppImage.\n:: AppImage upgrades complete.\n'; ai_case
eq "step_appimage: nothing to update = nothing recorded" "0|" "$AI_RC|$AI_ST"
MOCK_AI_OUT='AppImage gridcraft-0.19.1-linux-x86_64 is already up to date (v0.20.0).\n'; ai_case
eq "step_appimage: 'already up to date' is not an update" "" "$AI_ST"
MOCK_AI_OUT='Updated AppImage Foo Bar-1.0.0-x86_64 to 2.0 at x.AppImage.\nUpdated AppImage Foo Baz-1.0.0-x86_64 to 2.0 at y.AppImage.\n'; ai_case
eq "step_appimage: names with a space are counted and kept apart" $'appimage_updated=2\nappimage_names=Foo_Bar Foo_Baz' "$AI_ST"
MOCK_AI_RC=3; MOCK_AI_OUT='Updated AppImage gridcraft-0.19.1-linux-x86_64 to 0.20.0 at x.AppImage.\nerror: wordcraft download failed\n'; ai_case
eq "step_appimage: half done = what worked is recorded, plus the warning" $'appimage_updated=1\nappimage_names=gridcraft\nwarn=AppImage update failed (shelly upgrade appimage: code 3) - see the log' "$AI_ST"
eq "step_appimage: half done, rc" 1 "$AI_RC"
MOCK_AI_RC=0; MOCK_AI_OUT=""

# ---- the success notification
notify_case() ( # status-file-content  -> the notification text that was sent
  # shellcheck disable=SC1091
  source src/notify.sh
  NT_ENABLED=yes; NT_LEVEL=on; NT_UPDATED=yes; NT_WAITING=no; NT_REBOOT=no; NT_RESTART=no; NT_AUR=no; NT_WARN=yes
  NT_NEEDS=yes; NT_FAILED=yes; NT_REFUSED=no; NT_SUCCESS=yes; NT_WARNMAX=4; NT_REPEAT_SECONDS=86400; NT_ICONS=no; NT_BUTTONS=no
  STATE_DIR="$TMPD/notify-ai-state"; mkdir -p "$STATE_DIR"; : > "$STATE_DIR/notifications.log"
  AAU_STATUS="$TMPD/notify-ai-status"; printf '%b' "$1" > "$AAU_STATUS"; : > "$TMPD/notify-ai-sent"
  notify_send() { printf '%s\n' "$*" >> "$TMPD/notify-ai-sent"; }
  notify_has_actions() { return 1; }
  notify_icon_args() { NOTIFY_ICON_ARGS=(); }
  auto_notify "${2:-0}" >/dev/null 2>&1
  tr '\n' ' ' < "$TMPD/notify-ai-sent"
)
case "$(notify_case 'appimage_updated=2\nappimage_names=gridcraft wordcraft\n')" in
  *"aau: system updated"*"Updated 2 AppImage(s): gridcraft wordcraft"*) ok ;;
  *) bad "notify: AppImage-only update is reported" "title + 'Updated 2 AppImage(s): gridcraft wordcraft'" "$(notify_case 'appimage_updated=2\nappimage_names=gridcraft wordcraft\n')" ;;
esac
case "$(notify_case 'appimage_updated=1\n')" in
  *"Updated 1 AppImage(s)"*) ok ;;
  *) bad "notify: AppImage update without names" "Updated 1 AppImage(s)" "$(notify_case 'appimage_updated=1\n')" ;;
esac
case "$(notify_case 'repo_updated=2\nrepo_names=foo bar\nflatpak_updated=1\nflatpak_names=org.x.App\nappimage_updated=1\nappimage_names=gridcraft\n')" in
  *"Updated 2 repo package(s): foo bar"*"Updated 1 Flatpak package(s): org.x.App"*"Updated 1 AppImage(s): gridcraft"*) ok ;;
  *) bad "notify: repo, Flatpak and AppImage in one report" "three lines" "$(notify_case 'repo_updated=2\nrepo_names=foo bar\nflatpak_updated=1\nflatpak_names=org.x.App\nappimage_updated=1\nappimage_names=gridcraft\n')" ;;
esac
eq "notify: AppImage update counts as 'an update ran' (trouble-free filter)" "0" \
   "$( ( AAU_STATUS="$TMPD/nur"; printf 'appimage_updated=1\n' > "$AAU_STATUS"; source src/notify.sh; notify_update_ran; echo $? ) )"

# ---- core_main: the user part runs the step only when AppImage updates are pending or the check failed
core_user() ( # appimage-step-rc  flatpak-updates-pending(0/1)  auto(0/1)  pending-list  check-rc
  mock_rc=$1; mock_fp=$2; mock_list=${4:-}; mock_chk=${5:-0}
  AAU_PART=user; AAU_AUTO=${3:-1}; AAU_HM=0; AAU_FLATPAK=1; AAU_AUR_ON=0
  AAU_STATE_DIR="$TMPD/core-ai"; AAU_STATUS="$TMPD/core-ai.status"
  : > "$AAU_STATUS"; : > "$TMPD/core-ai.calls"
  call() { printf '%s\n' "$1" >> "$TMPD/core-ai.calls"; }
  sudo() { :; }
  flatpak() { :; }
  as_user() { if [ "$1" = flatpak ] && [ "$2" = remote-ls ] && [ "$mock_fp" != 0 ]; then echo org.example.App; fi; return 0; }
  aur_update_list() { :; }
  failed_units() { :; }
  step_flatpak_unused() { call flatpak-unused; }
  ai_pending() { printf '%b' "$mock_list"; return "$mock_chk"; }
  step_appimage() { call appimage; return "$mock_rc"; }
  core_main >/dev/null 2>&1
)
core_user 0 0
eq "core_main user part: nothing pending, no AppImage call (rc)" "0|" "$?|$(j < "$TMPD/core-ai.calls")"
core_user 1 0 1 'x 2\n'
eq "core_main user part: a failed AppImage step ends the run with 1" "1|flatpak-unused appimage" "$?|$(j < "$TMPD/core-ai.calls")"
core_user 0 0 1 '' 1
eq "core_main user part: the check failed, the AppImage step still runs" "0|appimage" "$?|$(j < "$TMPD/core-ai.calls")"
core_user 0 1
eq "core_main user part: Flatpak update only, no AppImage call" "0|flatpak-unused" "$?|$(j < "$TMPD/core-ai.calls")"
core_user 0 1 1 'x 2\n'
eq "core_main user part: after the Flatpak update and its cleanup" "0|flatpak-unused appimage" "$?|$(j < "$TMPD/core-ai.calls")"
core_user 1 1 1 'x 2\n'
eq "core_main user part: failed AppImage step after Flatpak updates (rc)" "1|flatpak-unused appimage" "$?|$(j < "$TMPD/core-ai.calls")"
core_user 0 0 0
eq "core_main user part: manual run with nothing to update" "0|flatpak-unused" "$?|$(j < "$TMPD/core-ai.calls")"

# a pending AppImage update is an update: listed, not "No update available" (manual run, nothing else pending)
core_ai_list() ( # pending-list  auto(0/1)
  mock_list=$1
  AAU_PART=user; AAU_AUTO=${2:-0}; AAU_HM=0; AAU_FLATPAK=0; AAU_AUR_ON=0; AAU_APPIMAGE=1
  AAU_STATE_DIR="$TMPD/core-ai"; AAU_STATUS="$TMPD/core-ai.status"; : > "$AAU_STATUS"
  sudo() { :; }
  as_user() { return 0; }
  aur_update_list() { :; }
  failed_units() { :; }
  ai_pending() { printf '%b' "$mock_list"; }
  step_flatpak_unused() { :; }
  step_appimage() { echo "step-appimage-ran"; return 0; }
  core_main 2>&1
)
AI_RUN=$(core_ai_list 'gridcraft-0.19.1-linux-x86_64 0.20.0\nwordcraft-0.20.2-linux-x86_64 0.21.0\n' 0)
case "$AI_RUN" in *"AppImage (2):"*"gridcraft-0.19.1-linux-x86_64 -> 0.20.0"*"step-appimage-ran"*) ok ;; *) bad "core_main: pending AppImage updates are listed with a count" "AppImage (2): ... step ran" "$AI_RUN" ;; esac
case "$AI_RUN" in *"No update available"*) bad "core_main: AppImage updates pending, not 'No update available'" "no such line" "$AI_RUN" ;; *) ok ;; esac
case "$AI_RUN" in *"-> AUR: off"*"-> Flatpak: off"*"-> AppImage: 2 pending"*) ok ;; *) bad "core_main: one state line per source" "AUR off, Flatpak off, AppImage 2 pending" "$AI_RUN" ;; esac
AI_RUN=$(core_ai_list '' 0)
case "$AI_RUN" in *"-> AppImage: up to date"*|*"-> AppImage: not installed"*) ok ;; *) bad "core_main: AppImage state with nothing pending" "up to date / not installed" "$AI_RUN" ;; esac
case "$AI_RUN" in *"No update available"*) case "$AI_RUN" in *"step-appimage-ran"*) bad "core_main: nothing pending, no AppImage step" "no step" "$AI_RUN" ;; *) ok ;; esac ;; *) bad "core_main: nothing pending" "No update available" "$AI_RUN" ;; esac
AI_RUN=$(core_ai_list 'gridcraft-0.19.1-linux-x86_64 0.20.0\n' 1)
case "$AI_RUN" in *"AppImage (1):"*"step-appimage-ran"*) ok ;; *) bad "core_main: agent (auto) lists and updates AppImages" "AppImage (1): + step" "$AI_RUN" ;; esac
AI_RUN=$(core_ai_list 'Foo Bar 2.0\n' 0)
case "$AI_RUN" in *"AppImage (1):"*"Foo Bar -> 2.0"*) ok ;; *) bad "core_main: AppImage name with a space is not cut" "Foo Bar -> 2.0" "$AI_RUN" ;; esac

restore_fn as_user
unset AAU_APPIMAGE AAU_APPIMAGE_TIMEOUT AAU_SHELLY_BIN AAU_STATUS MOCK_AI_RC MOCK_AI_OUT AI_OUT AI_RC AI_CALLS AI_ST
