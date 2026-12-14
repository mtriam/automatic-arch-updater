
# ===================================================================== main (upd-root)
# Only what upd-run.service needs: one root run. Everything else lives in /usr/local/bin/upd.
umask 027
HIST_UMASK=027
export UPD_PART=root
AUTO=1
# one upd run at a time (service vs. your manual "upd"): re-exec under flock; -o keeps the lock fd away from the children
if [ -z "${UPD_LOCKED:-}" ] && command -v flock >/dev/null 2>&1; then
  export UPD_LOCKED=1
  [ -e /run/upd.lock ] || ( umask 022; : > /run/upd.lock )
  exec flock -o -w 1800 -E 75 /run/upd.lock "$0" "$@"
fi
case "${1:-}" in
  --core)    umask 022; STATE_DIR=$(state_dir); core_main; exit $? ;;
  -a|--auto) shift ;;
  *) echo "upd-root: started only by upd-run.service (use /usr/local/bin/upd)" >&2; exit 1 ;;
esac
unset UPD_HOLD UPD_HOLD_INFRA   # only this process judges the AUR check (below); nothing from outside counts
while [ $# -gt 0 ]; do
  case "$1" in
    --once) ;;   # accepted (the unit passes it); one run is the only mode
    *) echo "upd-root: unknown option: $1" >&2; exit 1 ;;
  esac
  shift
done
[ "$(id -u)" = 0 ] || { echo "upd-root runs as root (upd-run.service)" >&2; exit 1; }
conf_exists || { echo "upd-root: $CONF does not exist (create it: upd --config)" >&2; exit 1; }
command -v expect >/dev/null || { echo "'expect' is missing (sudo pacman -S expect)" >&2; exit 127; }
command -v checkupdates >/dev/null || { echo "'checkupdates' is missing (sudo pacman -S pacman-contrib)" >&2; exit 127; }
[ -n "$RUSER" ] || echo "upd-root: no normal user (UPD_AUR_USER): checkupdates and the Arch news need one" >&2

load_catalog
load_config
apply_opts

STATE_DIR=$(state_dir)
[ -d "$STATE_DIR" ] || { echo "upd-root: $STATE_DIR is missing (run: upd --install)" >&2; exit 1; }
RULES=$(mktemp) || exit 1
cleanup() { rm -f "$RULES"; return 0; }
trap cleanup EXIT
build_rules > "$RULES"

LOG="$STATE_DIR/upd-$(date +%Y%m%d-%H%M%S)-$$.log"
: > "$LOG" || exit 1
ln -sfn "$LOG" "$STATE_DIR/last.log"
prune_logs "$STATE_DIR"
export UPD_LOG="$LOG" UPD_STATE_DIR="$STATE_DIR" UPD_STATUS="$STATE_DIR/run.status"
: > "$UPD_STATUS"

export UPD_AUTO=1 UPD_AUTO_IDLE="${UPD_AUTO_IDLE:-1200}" UPD_NEWS_LAST="$NEWS_LAST"
export UPD_RULES="$RULES" UPD_BIN="$BIN" UPD_SQUEEZE="$SQUEEZE" UPD_SUMMARY="$SUMMARY"
export UPD_TRACE="$STATE_DIR/upd.trace"; ( umask 077; : > "$UPD_TRACE" )

# the AUR check: started and judged by THIS process (as the normal user, in an empty HOME), so its verdict
# never passes through a file you can write. A failed check holds back the chaotic-aur packages it could not
# vouch for (held_back reads UPD_HOLD). Never run it as root: it needs a normal user.
export UPD_HOLD=""
export UPD_AB_BLOCK=""   # names (or *) the auto-build must not touch after a failed AUR check
if [ "${UPD_AURCK:-1}" != 0 ] && [ -n "$RUSER" ] && aurck_wanted; then
  miss=$(aurck_missing)
  if [ -n "$miss" ]; then
    # a check that cannot run gives no verdict: same as any other failure of the check itself (fail closed)
    echo "upd-root: the AUR check could not run ('$miss' missing)" >&2
    st warn "AUR check could not run: '$miss' is missing"
    if [ "$(aurck_flag ck.chaotic)" = 1 ]; then export UPD_HOLD='*' UPD_HOLD_INFRA=1; fi
    export UPD_AB_BLOCK='*'
  elif ! aurck_verdict; then
    { echo "== AUR check failed (exit $AURCK_RC) =="; printf '%s\n' "$AURCK_OUT" | sed 's/\x1b\[[0-9;]*m//g'; } >> "$LOG"
    export UPD_HOLD=$AURCK_HOLD UPD_HOLD_INFRA=$AURCK_INFRA
    if [ "$AURCK_RC" = 2 ] || [ -z "${AURCK_BAD// }" ]; then export UPD_AB_BLOCK='*'; else export UPD_AB_BLOCK=$AURCK_BAD; fi
    st warn "AUR check failed (exit $AURCK_RC): ${AURCK_BAD:-see the log}"
    echo "upd-root: the AUR check failed: chaotic-aur updates it cannot vouch for are held back" >&2
  elif [ -n "${AURCK_WARN:-}" ]; then
    st warn "AUR check: $AURCK_WARN"
  fi
fi

echo "upd-root $UPD_VERSION: one run; stops on any warning/error and on any question that needs you (config: $CONF)"
expect -c "$EXPECT_SCRIPT"
rc=$?
record_history "$rc"
# the agent reads these two files: status first, the run marker last
cp -f -- "$UPD_STATUS" "$STATE_DIR/last.status.tmp" && mv -f -- "$STATE_DIR/last.status.tmp" "$STATE_DIR/last.status"
printf '%s %s %s\n' "$(date +%s%N)" "$rc" "$(date +%s)" > "$STATE_DIR/last-run.tmp" \
  && mv -f -- "$STATE_DIR/last-run.tmp" "$STATE_DIR/last-run"
exit "$rc"
