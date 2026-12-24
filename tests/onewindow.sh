# tests/onewindow.sh - sourced by tests/run.sh after tests/config.sh: one window for the config, unsaved changes
# move to the new one, and saving does not overwrite a file that changed meanwhile
# shellcheck disable=SC2034

one_saved=$(declare -p XDG_RUNTIME_DIR WAYLAND_DISPLAY 2>/dev/null)
XDG_RUNTIME_DIR=$TMPD/run; WAYLAND_DISPLAY=w; mkdir -p "$XDG_RUNTIME_DIR"
as_root_real=$(declare -f as_root)
as_root() { case $1 in chown) return 0 ;; install) mkdir -p "${CONF%/*}" ;; *) "$@" ;; esac; }

reset_catalog; init_svc_item; snap_take; SAVED=0
setv opt.mouse no; setv ab.cooldown 9; setv au.services smart stop
one_dump=$TMPD/dump; handoff_dump 0 >"$one_dump"
reset_catalog; init_svc_item
handoff_apply "$one_dump"
eq "one window: an unsaved value moves" "no|" "$(getv opt.mouse)"
eq "one window: a service value moves" "smart|stop" "$(getv au.services)"
eq "one window: no clash with an unchanged file" 0 "$HAND_CLASH"
reset_catalog; init_svc_item; setv ab.cooldown 4; handoff_apply "$one_dump"
eq "one window: a value changed on both sides is counted, ours stays" "1 9|" "$HAND_CLASH $(getv ab.cooldown)"
printf 'v\tab.cooldown\t1\tnot-a-number\nv\tno.such.key\ta\tb\n' >"$one_dump"
reset_catalog; init_svc_item; before=$(snap); handoff_apply "$one_dump"
eq "one window: invalid values and unknown keys are dropped" "$before" "$(snap)"

if command -v flock >/dev/null 2>&1; then
  if one_claim; then ok; else bad "one window: first instance" 0 1; fi
  old_fd=$ONE_FD; TAKE_WAIT=1
  if ( one_claim ); then bad "one window: a busy old instance stays" 1 0; else ok; fi
  eq "one window: no request is left behind" no "$([ -e "$ONE_PATH.take" ] && echo yes || echo no)"
  : >"$ONE_PATH.take"
  if one_asked; then ok; else bad "one window: the request is seen" 0 1; fi
  reset_catalog; init_svc_item; snap_take; setv opt.mouse no
  if one_handoff; then bad "one window: nobody takes the changes, the old one stays" 1 0; else ok; fi
  eq "one window: and it still holds the lock" "$old_fd" "$ONE_FD"
  ( TAKE_WAIT=5; one_claim && sleep 0.2 && handoff_take && printf '%s' "$(getv opt.mouse)" >"$TMPD/moved" ) &
  one_pid=$!
  for _ in {1..50}; do one_asked && break; sleep 0.1; done
  # the new process starts from the file, not from the values it inherited here
  if one_handoff; then ok; else bad "one window: the old one leaves once the changes are read" 0 1; fi
  wait "$one_pid"
  eq "one window: the new one has the change" "no|" "$(cat "$TMPD/moved" 2>/dev/null)"
  one_release; TAKE_WAIT=4
fi

reset_catalog; init_svc_item; snap_take; CONF="$TMPD/etc/merge.conf"; rm -f "$CONF"
conf_stamp; CONF_STAMP=$CONF_NOW
save_config; eq "save: a new file is written" 0 "$?"
conf_stamp; CONF_STAMP=$CONF_NOW
reset_catalog; load_config; init_svc_item; snap_take
setv ab.cooldown 5
printf 'no\topt.mouse\n' >>"$CONF"   # someone else saved meanwhile
save_config; eq "save: a file changed elsewhere is not overwritten" 3 "$?"
eq "save: no temporary file stays" no "$([ -e "$CONF.new" ] && echo yes || echo no)"
if conf_merge; then ok; else bad "save: merge" 0 1; fi
eq "save: merge keeps their change" "no|" "$(getv opt.mouse)"
eq "save: merge keeps ours" "5|" "$(getv ab.cooldown)"
save_config; eq "save: after the merge it saves" 0 "$?"

CONF="$TMPD/etc/aau.conf"; CONF_STAMP=""
eval "$as_root_real"
unset XDG_RUNTIME_DIR WAYLAND_DISPLAY; eval "$one_saved"
