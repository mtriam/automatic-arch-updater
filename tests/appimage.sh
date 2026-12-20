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
MOCK_AI_RC=3; MOCK_AI_OUT='boom\n'; ai_case
eq "step_appimage: failure, rc" 1 "$AI_RC"
eq "step_appimage: failure is a warning for the notification" "warn=AppImage update failed (shelly upgrade appimage: code 3) - see the log" "$AI_ST"
case "$AI_OUT" in *"  boom"*"shelly stopped (code 3)"*) ok ;; *) bad "step_appimage: failure is in the log" "output and 'shelly stopped (code 3)'" "$AI_OUT" ;; esac
MOCK_AI_RC=124; MOCK_AI_OUT=""; AAU_APPIMAGE_TIMEOUT=600; ai_case
eq "step_appimage: time limit is passed on" "timeout 600 $AIB upgrade appimage --no-confirm" "$AI_CALLS"
eq "step_appimage: timeout is named" "warn=AppImage update failed (shelly upgrade appimage: timed out after 600 s) - see the log" "$AI_ST"

# ---- core_main: the user part runs the step on every path (nothing to update, Flatpak updates, a manual run)
core_user() ( # appimage-step-rc  flatpak-updates-pending(0/1)  auto(0/1)
  mock_rc=$1; mock_fp=$2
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
  step_appimage() { call appimage; return "$mock_rc"; }
  core_main >/dev/null 2>&1
)
core_user 0 0
eq "core_main user part: nothing to update, the AppImage step still runs (rc)" "0|appimage" "$?|$(j < "$TMPD/core-ai.calls")"
core_user 1 0
eq "core_main user part: a failed AppImage step ends the run with 1" "1|appimage" "$?|$(j < "$TMPD/core-ai.calls")"
core_user 0 1
eq "core_main user part: after the Flatpak update and its cleanup" "0|flatpak-unused appimage" "$?|$(j < "$TMPD/core-ai.calls")"
core_user 1 1
eq "core_main user part: failed AppImage step after Flatpak updates (rc)" "1|flatpak-unused appimage" "$?|$(j < "$TMPD/core-ai.calls")"
core_user 0 0 0
eq "core_main user part: manual run with nothing to update" "0|flatpak-unused appimage" "$?|$(j < "$TMPD/core-ai.calls")"

restore_fn as_user
unset AAU_APPIMAGE AAU_APPIMAGE_TIMEOUT AAU_SHELLY_BIN AAU_STATUS MOCK_AI_RC MOCK_AI_OUT AI_OUT AI_RC AI_CALLS AI_ST
