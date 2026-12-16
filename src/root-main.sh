
# ===================================================================== main (aau-root)
# Only what aau-run.service needs: one root run. Everything else lives in /usr/bin/aau.
umask 027
HIST_UMASK=027
# common.sh points HOME at the user's home: nothing that runs as root here may read their dotfiles
# (~/.curlrc, ~/.expect.rc). as_user sets the user's HOME itself.
export HOME=/root
export AAU_PART=root
AUTO=1
# one aau run at a time (service vs. your manual "aau"): re-exec under flock; -o keeps the lock fd away from the children
if [ -z "${AAU_LOCKED:-}" ] && command -v flock >/dev/null 2>&1; then
  export AAU_LOCKED=1
  [ -e /run/aau.lock ] || ( umask 022; : > /run/aau.lock )
  exec flock -o -w 1800 -E 75 /run/aau.lock "$0" "$@"
fi
case "${1:-}" in
  --core)    umask 022; STATE_DIR=$(state_dir); core_main; exit $? ;;
  -a|--auto) shift ;;
  *) echo "aau-root: started only by aau-run.service (use /usr/bin/aau)" >&2; exit 1 ;;
esac
unset AAU_HOLD AAU_HOLD_INFRA   # only this process judges the AUR check (below); nothing from outside counts
while [ $# -gt 0 ]; do
  case "$1" in
    --once) ;;   # accepted (the unit passes it); one run is the only mode
    *) echo "aau-root: unknown option: $1" >&2; exit 1 ;;
  esac
  shift
done
[ "$(id -u)" = 0 ] || { echo "aau-root runs as root (aau-run.service)" >&2; exit 1; }
conf_exists || { echo "aau-root: $CONF does not exist (create it: aau --config)" >&2; exit 1; }
command -v expect >/dev/null || { echo "'expect' is missing (sudo pacman -S expect)" >&2; exit 127; }
command -v checkupdates >/dev/null || { echo "'checkupdates' is missing (sudo pacman -S pacman-contrib)" >&2; exit 127; }
[ -n "$RUSER" ] || echo "aau-root: no normal user (AAU_AUR_USER): checkupdates and the Arch news need one" >&2

load_catalog
load_config
apply_opts

STATE_DIR=$(state_dir)
[ -d "$STATE_DIR" ] || { echo "aau-root: $STATE_DIR is missing (run: aau --install)" >&2; exit 1; }
RULES=$(mktemp) || exit 1
cleanup() { rm -f "$RULES"; return 0; }
trap cleanup EXIT
build_rules > "$RULES"

LOG="$STATE_DIR/aau-$(date +%Y%m%d-%H%M%S)-$$.log"
: > "$LOG" || exit 1
ln -sfn "$LOG" "$STATE_DIR/last.log"
prune_logs "$STATE_DIR"
export AAU_LOG="$LOG" AAU_STATE_DIR="$STATE_DIR" AAU_STATUS="$STATE_DIR/run.status"
: > "$AAU_STATUS"

export AAU_AUTO=1 AAU_AUTO_IDLE="${AAU_AUTO_IDLE:-1200}" AAU_NEWS_LAST="$NEWS_LAST"
export AAU_RULES="$RULES" AAU_BIN="$BIN" AAU_SQUEEZE="$SQUEEZE" AAU_SUMMARY="$SUMMARY"
export AAU_TRACE="$STATE_DIR/aau.trace"; ( umask 077; : > "$AAU_TRACE" )

# the AUR check: started and judged by THIS process (as the normal user, in an empty HOME), so its verdict
# never passes through a file you can write. A failed check holds back the chaotic-aur packages it could not
# vouch for (held_back reads AAU_HOLD). Never run it as root: it needs a normal user.
export AAU_HOLD=""
export AAU_AB_BLOCK=""   # names (or *) the auto-build must not touch after a failed AUR check
if [ "${AAU_AURCK:-1}" != 0 ] && [ -n "$RUSER" ] && aurck_wanted; then
  miss=$(aurck_missing)
  if [ -n "$miss" ]; then
    # a check that cannot run gives no verdict: same as any other failure of the check itself (fail closed)
    echo "aau-root: the AUR check could not run ('$miss' missing)" >&2
    st warn "AUR check could not run: '$miss' is missing"
    if [ "$(aurck_flag ck.chaotic)" = 1 ]; then export AAU_HOLD='*' AAU_HOLD_INFRA=1; fi
    export AAU_AB_BLOCK='*'
  elif ! aurck_verdict; then
    { echo "== AUR check failed (exit $AURCK_RC) =="; printf '%s\n' "$AURCK_OUT" | sed 's/\x1b\[[0-9;]*m//g'; } >> "$LOG"
    export AAU_HOLD=$AURCK_HOLD AAU_HOLD_INFRA=$AURCK_INFRA
    if [ "$AURCK_RC" = 2 ] || [ -z "${AURCK_BAD// }" ]; then export AAU_AB_BLOCK='*'; else export AAU_AB_BLOCK=$AURCK_BAD; fi
    st warn "AUR check failed (exit $AURCK_RC): ${AURCK_BAD:-see the log}"
    echo "aau-root: the AUR check failed: chaotic-aur updates it cannot vouch for are held back" >&2
  elif [ -n "${AURCK_WARN:-}" ]; then
    st warn "AUR check: $AURCK_WARN"
  fi
fi

echo "aau-root $AAU_VERSION: one run; stops on any warning/error and on any question that needs you (config: $CONF)"
expect -c "$EXPECT_SCRIPT"
rc=$?
record_history "$rc"
# the agent reads these two files: status first, the run marker last
cp -f -- "$AAU_STATUS" "$STATE_DIR/last.status.tmp" && mv -f -- "$STATE_DIR/last.status.tmp" "$STATE_DIR/last.status"
reason=""
[ "$rc" != 4 ] || reason=$(st_get postpone_reason)
printf '%s %s %s%s\n' "$(date +%s%N)" "$rc" "$(date +%s)" "${reason:+ $reason}" > "$STATE_DIR/last-run.tmp" \
  && mv -f -- "$STATE_DIR/last-run.tmp" "$STATE_DIR/last-run"
exit "$rc"
