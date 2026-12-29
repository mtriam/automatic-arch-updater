
# ===================================================================== main (aau-root)
# The service run and privileged operations on its state.
umask 027
HIST_UMASK=027
# common.sh points HOME at the user's home: nothing that runs as root here may read their dotfiles
# (~/.curlrc, ~/.expect.rc). as_user sets the user's HOME itself.
export HOME=/root
export AAU_PART=root
AUTO=1
# one aau run at a time (service vs. your manual "aau"): re-exec under flock; -o keeps the lock fd away from the children
if [ "${1:-}" != --ab-status ] && [ -z "${AAU_LOCKED:-}" ] && command -v flock >/dev/null 2>&1; then
  export AAU_LOCKED=1
  [ -e /run/aau.lock ] || ( umask 022; : > /run/aau.lock )
  case "${1:-}" in   # typed by you: say why nothing happens yet
    --accept-aur|--accept-build|--ab-retry)
      flock -n /run/aau.lock true || echo "aau: another aau run is active, waiting for it (up to 30 min)" >&2 ;;
  esac
  exec flock -o -w 1800 -E 75 /run/aau.lock "$0" "$@"
fi
case "${1:-}" in
  --core)    umask 022; load_catalog; load_config; STATE_DIR=$(state_dir); core_main; exit $? ;;
  --accept-aur)
    [ "$(id -u)" = 0 ] || { echo "aau-root: run aau --accept-aur" >&2; exit 1; }
    command -v flock >/dev/null 2>&1 || { echo "aau: --accept-aur needs flock" >&2; exit 127; }
    shift
    load_catalog; load_config; apply_opts
    STATE_DIR=$(state_dir)
    trap '[ -z "${AB_VIEW:-}" ] || rm -rf -- "$AB_VIEW"' EXIT
    ab_accept_aur "$@"; exit $? ;;
  --accept-build)
    [ "$(id -u)" = 0 ] || { echo "aau-root: run aau --accept-build" >&2; exit 1; }
    command -v flock >/dev/null 2>&1 || { echo "aau: --accept-build needs flock" >&2; exit 127; }
    shift
    umask 022   # pacman and its hooks run from here
    load_catalog; load_config; apply_opts
    STATE_DIR=$(state_dir)
    ab_accept_build "$@"; exit $? ;;
  --ab-status|--ab-retry)
    [ "$(id -u)" = 0 ] || { echo "aau-root: run aau $1" >&2; exit 1; }
    cmd=$1; shift
    load_catalog; load_config; apply_opts
    STATE_DIR=$(state_dir)
    if [ "$cmd" = --ab-retry ]; then ab_retry "$@"; else ab_status "$@"; fi
    exit $? ;;
  -a|--auto) shift ;;
  *) echo "aau-root: started only by aau-run.service (use /usr/bin/aau)" >&2; exit 1 ;;
esac
unset AAU_HOLD AAU_HOLD_INFRA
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

echo "aau-root $AAU_VERSION: one run; stops on any warning/error and on any question that needs you (config: $CONF)"
expect -c "$EXPECT_SCRIPT"
rc=$?
# stopped at a question is not a cut-off run: no early retry by the agent
[ "$rc" != 3 ] || rm -f -- "$STATE_DIR/running"
record_history "$rc"
# the agent reads these two files: status first, the run marker last
cp -f -- "$AAU_STATUS" "$STATE_DIR/last.status.tmp" && mv -f -- "$STATE_DIR/last.status.tmp" "$STATE_DIR/last.status"
reason=""
[ "$rc" != 4 ] || reason=$(st_get postpone_reason)
printf '%s %s %s%s\n' "$(date +%s%N)" "$rc" "$(date +%s)" "${reason:+ $reason}" > "$STATE_DIR/last-run.tmp" \
  && mv -f -- "$STATE_DIR/last-run.tmp" "$STATE_DIR/last-run"
exit "$rc"
