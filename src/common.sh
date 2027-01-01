set -u

# As root never trust the caller's PATH ("sudo env PATH=$PATH aau" would hand root your ~/.local/bin).
# This has to come BEFORE the first external command (id, getent, cut below): $EUID is a shell variable, so
# nothing is looked up through the caller's PATH to find out who we are.
if [ "${EUID:-1}" = 0 ]; then export PATH=/usr/local/sbin:/usr/local/bin:/usr/bin; fi

# ----------------------------------------------------------- who is who
# As root (the service, sudo aau) config/logs/AUR still belong to the invoking user.
RUSER=""; RHOME=${HOME:-/root}; RUID=$(id -u)
if [ "$(id -u)" = 0 ]; then
  RUSER=${AAU_AUR_USER:-${SUDO_USER:-}}
  [ "$RUSER" = root ] && RUSER=""
  if [ -n "$RUSER" ]; then
    RHOME=$(getent passwd "$RUSER" | cut -d: -f6)
    RUID=$(id -u "$RUSER" 2>/dev/null)
    if [ -z "$RHOME" ] || [ -z "$RUID" ]; then echo "aau: unknown user: $RUSER" >&2; exit 1; fi
    export HOME=$RHOME
    unset XDG_CONFIG_HOME XDG_STATE_HOME XDG_CACHE_HOME XDG_DATA_HOME
  fi
fi

# the library check (au.libs) exists only with pax-utils: without scanelf it does nothing at all
libs_ready() { command -v scanelf >/dev/null 2>&1; }

# run a command as the normal user (when aau runs as root) / as root (when it does not)
as_user() {
  if [ "$(id -u)" = 0 ] && [ -n "$RUSER" ]; then
    runuser -u "$RUSER" -- env HOME="$RHOME" USER="$RUSER" LOGNAME="$RUSER" \
      XDG_RUNTIME_DIR="/run/user/$RUID" setsid -w "$@"   # no controlling terminal: no TIOCSTI into root's pty
  else
    "$@"
  fi
}
# like as_user, but the program keeps the terminal (paru asks sudo for the password there)
as_user_tty() {
  if [ "$(id -u)" = 0 ] && [ -n "$RUSER" ]; then
    runuser -u "$RUSER" -- env HOME="$RHOME" USER="$RUSER" LOGNAME="$RUSER" \
      XDG_RUNTIME_DIR="/run/user/$RUID" "$@"
  else
    "$@"
  fi
}
as_root() {
  if [ "$(id -u)" = 0 ]; then "$@"; else sudo "$@"; fi
}
# like as_root, but NEVER asks for a password (for detection only): root runs it directly, a normal
# user through sudo only while the sudo ticket is still valid, otherwise as the user (may see less)
probe_root() {
  if [ "$(id -u)" = 0 ]; then "$@"
  elif sudo -n true 2>/dev/null; then sudo -n "$@"
  else "$@"; fi
}
# is there a normal user to run things as? (as root without one, as_user would run them as root)
have_user() { [ "$(id -u)" != 0 ] || [ -n "$RUSER" ]; }

# AppImage updates: Shelly is the only tool for now (optional dependency; AAU_SHELLY_BIN overrides its command for tests).
# ai_backend -> AI_TOOL = the installed tool, "" = none. No subshell: the config menu calls it for every frame.
AI_TOOL=""
ai_backend() {
  AI_TOOL=""
  if command -v "${AAU_SHELLY_BIN:-shelly}" >/dev/null 2>&1; then AI_TOOL=shelly; fi
  return 0
}

# the config is root-owned (/etc/aau): the service runs as root, so what it answers must not be
# changeable by anything that merely runs as you
conf_exists() { [ -e "$CONF" ] || [ -L "$CONF" ]; }

# file and directory: regular file / real directory, owned by root, not writable by group/others
conf_trusted() {
  local p o m d=${CONF%/*}
  [ -f "$CONF" ] && [ ! -L "$CONF" ] && [ -d "$d" ] && [ ! -L "$d" ] || return 1
  for p in "$CONF" "$d"; do
    o=$(stat -c %u -- "$p" 2>/dev/null) || return 1
    m=$(stat -c %a -- "$p" 2>/dev/null) || return 1
    [ "$o" = 0 ] && [ $((8#$m & 022)) -eq 0 ] || return 1
  done
}

# The notify hook (nt.hook): a script of yours that passes a service notification on (phone, mail). The agent runs it
# as you, but only root may create or change it: no other program of yours can swap in its own.
NOTIFY_HOOK=${AAU_NOTIFY_HOOK_FILE:-/etc/aau/notify-hook}   # AAU_NOTIFY_HOOK_FILE: the tests set it

# 0 = run it. HOOK_STATE = ok | none (no file) | bad (HOOK_WHY says why it is not run)
hook_check() {
  local p o m d=${NOTIFY_HOOK%/*}
  HOOK_STATE=none; HOOK_WHY=""
  [ -e "$NOTIFY_HOOK" ] || [ -L "$NOTIFY_HOOK" ] || return 1
  HOOK_STATE=bad
  if [ ! -f "$NOTIFY_HOOK" ] || [ -L "$NOTIFY_HOOK" ] || [ -L "$d" ]; then
    HOOK_WHY="not a regular file (or a symbolic link)"; return 1
  fi
  for p in "$NOTIFY_HOOK" "$d"; do
    o=$(stat -c %u -- "$p" 2>/dev/null) && m=$(stat -c %a -- "$p" 2>/dev/null) || { HOOK_WHY="cannot check $p"; return 1; }
    [ "$o" = 0 ] && [ $((8#$m & 022)) -eq 0 ] || { HOOK_WHY="$p must belong to root and be writable by root only"; return 1; }
  done
  [ -x "$NOTIFY_HOOK" ] || { HOOK_WHY="not executable for you (sudo chmod 755 $NOTIFY_HOOK)"; return 1; }
  HOOK_STATE=ok
  return 0
}

# pause of the automatic updates (set from the tray): one epoch in a file of yours. A past value = when the last
# pause ended. A value further than PAUSE_MAX ahead is ignored: nothing running as you can pause for ever.
PAUSE_MAX=604800
pause_end() { # prints the stored epoch, or nothing
  local f=${AAU_PAUSE_FILE:-$HOME/.local/state/aau/pause-until} v=""
  [ -f "$f" ] && [ -r "$f" ] || return 0
  read -r -n 32 v < "$f" || true   # bounded: the file belongs to the user, root reads it
  [[ $v =~ ^[0-9]{1,12}$ ]] && printf '%s' "$((10#$v))"
  return 0
}
paused_until() { # [now]; 0 = paused now, PAUSE_UNTIL = end
  local now=${1:-} v
  PAUSE_UNTIL=""
  [ -n "$now" ] || now=$(date +%s)
  v=$(pause_end)
  [ -n "$v" ] && [ "$v" -gt "$now" ] && [ $((v - now)) -le "$PAUSE_MAX" ] || return 1
  PAUSE_UNTIL=$v
}

BIN=$(readlink -f -- "$0")
INSTALL_BIN=/usr/bin/aau
CONFIG_BIN=/usr/bin/aau-config
LOGS_BIN=/usr/bin/aau-logs
UNIT=/etc/systemd/system/aau.service            # the old single unit (removed by --install)
RUN_UNIT=/etc/systemd/system/aau-run.service    # root part, oneshot, started by the agent
AGENT_UNIT=/etc/systemd/system/aau-agent.service  # user part, long running
RULE_FILE=/etc/polkit-1/rules.d/50-aau.rules
ROOT_BIN=/usr/lib/aau/aau-root
# "last seen Arch news" is shared by the service (root) and your manual runs, so news you
# read in "aau" do not stop the service again. World-readable, written through root.
NEWS_LAST="${AAU_NEWS_LAST:-/var/lib/aau-news-last}"

# private state (logs, run status). Root never writes into a user-owned directory
# (symlink tricks), so as root it lives in /var/lib/aau.
state_dir() {
  if [ "$(id -u)" = 0 ]; then echo "${AAU_STATE_DIR:-/var/lib/aau}"
  else echo "${AAU_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/aau}"; fi
}

# run logs of dir $1: the 10 newest stay, older ones go only when they are also older than AAU_LOG_DAYS (3) days
# (the hourly agent must not push the logs of your manual runs out within hours)
prune_logs() {
  local f n=0
  while IFS= read -r f; do
    n=$((n + 1))
    [ "$n" -gt 10 ] || continue
    [ -n "$(find "$f" -mtime +"${AAU_LOG_DAYS:-3}" 2>/dev/null)" ] && rm -f -- "$f"
  done < <(ls -1t "$1"/aau-*.log 2>/dev/null)
  return 0
}

# Remove empty lines from the output (1 = on, 0 = off). One-off: AAU_SQUEEZE=0 aau
SQUEEZE="${AAU_SQUEEZE:-1}"

# Show all warnings/errors again at the end (1 = on, 0 = off). One-off: AAU_SUMMARY=1 aau
SUMMARY="${AAU_SUMMARY:-0}"

CONF=/etc/aau/aau.conf   # root-owned: the service refuses it otherwise (see conf_trusted)
# written into the config header; bump it when an option is renamed or its meaning changes
CONFIG_VERSION=6
# set by load_config: the version of the file, and the catalog keys the file does not mention yet
CONF_VERSION=0
declare -a CONF_NEW=()
declare -a CONF_UNKNOWN=()   # keys of the file that this aau does not know (dropped on save, kept in aau.conf.bak)
USER_STATE="${XDG_STATE_HOME:-$HOME/.local/state}/aau"   # manual runs
SVC_STATE=/var/lib/aau                                    # the service (root only)
AUTO=0
LOCALE_DIR="${AAU_LOCALE_DIR:-/usr/share/locale}"
SEP=$'\x1f'

# =============================================================== catalog
# key | section | level (b=basic, a=advanced) | default | type | gettext domain |
# English message ids (;; separated) | title | description
# type yn   = question with [Y/n]-style answer
# type list = choose-from-a-list question (ids are prefixes of the text)
read -r -d '' CATALOG <<'EOT'
svc.enable|service|b|yes|opt|aau|aau setting|Automatic updates|Enables the background service. It runs one update at a time as root and sends reports to your desktop. If needed, saving with w installs it; sudo is required. This shows the actual systemd state and is not stored in the config file.
svc.every|service|b|1h|text|aau|aau setting|Check for updates every|How often the service checks: for example 30m, 2h or 1d (minimum 60s). Use left/right for common values or Enter to type one. Changes apply within about 30 seconds; no restart is needed.
svc.bootdelay|service|b|5m|text|aau|aau setting|Wait after boot|After the computer starts, the service waits this long before its first update, so you can still pause it, for example after restoring a snapshot. Counted from the start of the system. Manual runs are not delayed. 0 = no wait.
up.hours|update|b|0|text|aau|aau setting|Hours for automatic updates|Automatic mode only. The service starts a round only between these full hours, for example 2-6 (from 02:00 to 06:00) or 22-6 (over midnight). 0 = any time. A round that is due outside the hours starts when they open; a round already running is not cut off. The computer must be on during these hours, or the service does not update. Manual runs ignore this. Recommended: 0.
up.metered|update|b|yes|opt|aau|aau setting|Update on a metered connection|Automatic mode only. no = the service waits while NetworkManager reports the connection as metered (set so, or guessed, as for a phone hotspot), also for checking and downloading. It is looked at when a round starts. Without NetworkManager it cannot be told and the service updates. Manual runs ignore this.
up.ac|update|b|no|opt|aau|aau setting|Update only on AC power|Automatic mode only. yes = the service updates only while the computer runs on AC power; on battery the update is postponed, not failed, and tried again in the next round. A desktop without a battery is never held back. Manual runs ignore this. no allows updates on battery (see the minimum level below).
up.minbat|update|b|30|text|aau|aau setting|Minimum battery for updates (%)|Automatic mode only. On battery power the service postpones the update while the charge is below this level (0-100). 0 = no limit. Without a battery, or while charging, it never waits. The update is postponed, not failed, and tried again in the next round. Manual runs ignore this. Recommended: 30.
opt.summary|display|b|no|opt|aau|aau setting|Repeat warnings and errors at the end|Repeats warnings and errors after an update so they do not scroll away. Nothing is added when there is nothing to report. no hides the summary. AAU_SUMMARY=1 overrides this for one run.
opt.squeeze|display|b|yes|opt|aau|aau setting|Hide empty lines in output|Removes blank lines from program output to save screen space. no keeps them. AAU_SQUEEZE=0 overrides this for one run.
opt.mouse|config|b|yes|opt|aau|aau setting|Mouse in config and logs|yes enables the mouse in the config menu and the logs viewer: the wheel scrolls, a click selects, a click on the selected option changes it (right click: the other way), a click on a tab opens it. Hold Shift while selecting text to let the terminal handle the selection. no leaves the mouse to the terminal. AAU_CONFIG_MOUSE=0 disables it for this run.
opt.onelogs|config|b|yes|opt|aau|aau setting|One window for the logs|yes: starting the logs viewer again (menu, tray, notification or terminal) closes the one that is open and shows the new window instead. The old one stays while a dialog, the search line or a command is open in it; the new one then says where it is. The graphical session, every text console and every SSH login count separately. no: every start opens another window.
opt.oneconf|config|b|yes|opt|aau|aau setting|One window for the config|yes: starting AAU Config again (menu, tray or terminal) closes the menu that is open and shows the new window instead, with the changes that were not saved yet. The old one stays while a dialog, the editor, the search line or sudo is open in it; the new one then says where it is. The graphical session, every text console and every SSH login count separately; saving merges instead of overwriting what another one saved. no: every start opens another window.
ck.atoll|check|b|yes|opt|aau|aau setting|Check package safety (Atoll)|Checks that installed AUR and chaotic-aur packages are in Atoll, a mirror that serves only revisions that passed its static scan. It does not compare the version or recipe with the AUR, so a newer revision may not be checked yet. Requires curl, jq and git. no skips this check.
ck.vaur|check|b|yes|opt|aau|aau setting|Check package safety (VAUR)|Also checks installed AUR and chaotic-aur packages against VAUR (vaur.butterfly.so, an AI-reviewed copy of the AUR). Unsafe, held or missing there = a problem. A newer AUR version that VAUR has not reviewed yet (with different recipe files, apart from .SRCINFO) is only a warning for AUR packages when Source of AUR packages = vaur, because VAUR's version is used. With aur, and for chaotic-aur packages, it is a problem. This only checks. Requires curl and jq.
ck.scan|check|b|no|opt|aau|aau setting|Security scan of AUR packages|Scans AUR and chaotic-aur packages with aur-scanner (command: aur-scan). A finding holds back the affected chaotic-aur package and skips AUR updates for that run. Extra check, not a guarantee; off by default (switched on in the first setup when aur-scan is installed). Install: paru -S aur-scanner. Project: https://github.com/KiefStudioMA/ks-aur-scanner. If aur-scan is missing, the scan is skipped with a warning; checks and automatic builds go on.
ck.chaotic|check|b|no|opt|aau|aau setting|Also check chaotic-aur packages|Includes installed chaotic-aur packages in the Atoll, VAUR and aur-scanner checks (those that are on). A failed check holds a package back. no leaves these packages unchecked; AUR packages are still checked. Enable only if you use chaotic-aur packages.
opt.hm|update|b|yes|opt|aau|aau setting|Turn off bad mirrors while updating|Runs the CachyOS / Arch mirror check before updates. It temporarily marks unhealthy mirrors in your existing lists and restores them; it never adds mirrors. Runs as root; needs curl and jq. If the check fails, the update does not start; if the check program is missing or not root-owned, you get a warning and the update goes on. Set the three outcomes below for unhealthy mirrors or unavailable status.
hm.partial|update|b|warn|opt|aau|aau setting|If some mirror lists can't be fixed|Some lists were left unchanged; the others were updated. An old list may still work, but could be out of date. go continues; warn continues and records a warning; ask lets you decide; stop cancels the update. Manual and Automatic values are separate. Recommended: warn.
hm.none|update|b|ask|opt|aau|aau setting|If no working mirror is found|No mirror list could be updated. An old mirror may work, but could serve outdated or mixed package versions. go continues; warn continues with a warning; ask lets you decide; stop cancels the update. Recommended: ask manually, stop automatically.
hm.api|update|b|warn|opt|aau|aau setting|If mirrors can't be checked|The mirror-status service was unreachable, so affected lists were left unchanged. go continues; warn continues and records a warning; ask lets you decide; stop cancels the update. Recommended: warn.
ck.ignore|check|b||text|aau|aau setting|Skipped package checks|Space-separated package names or globs (for example foo-git lib32-*). A listed package skips the Atoll, VAUR and aur-scanner checks, including the auto-build scan. In this menu, Edited in the table of Packages. In the config file, to skip only some of them, add a colon and the names: foo-git:scan or bar:scan,vaur (atoll, vaur, scan; no spaces). It does not change where the auto-build takes them from. Other auto-build safety checks still apply.
aur.master|aur|b|no|opt|aau|aau setting|AUR / local package support|The AUR in both modes, the AUR/Local tab of aau-logs (packages from outside the repositories; aau lists local ones, it never updates them). For local packages only, set Include AUR packages to no. no disables paru, AUR checks and auto-build; AUR options disappear from the menu, but their saved values remain. chaotic-aur is separate and can still be checked. Enable if you use AUR or local packages.
aur.enable|aur|b|yes|opt|aau|aau setting|Include AUR packages|Controls AUR separately for Manual and Automatic updates. Manual mode uses paru and lets you review builds; Automatic checks for updates and may build allowlisted packages. no skips AUR in that mode. Requires "AUR / local package support" = yes.
ab.enable|aur|b|no|opt|aau|aau setting|Build AUR updates automatically|The service builds allowlisted packages as an unprivileged user, then installs them as root. You do not review each build. It waits the cooldown first. In normal and strict mode it refuses a new maintainer, a new source host or a changed install script; relaxed skips this comparison. aur-scanner findings block a build only when the security scan is on and aur-scan is installed. Modes are set per package in Packages (I explains them). Manual runs still use paru.
ab.source|aur|b|vaur|opt|aau|aau setting|Source of AUR packages|Where AUR build files and package versions come from, for the automatic build and for manual runs (aau tells paru, whatever paru.conf says; paru typed by hand still follows paru.conf). vaur (default): VAUR (vaur.butterfly.so), an AI-reviewed copy of the AUR; unsafe, held or unpublished packages are not built, it can be up to a day behind, and there is no fallback to the AUR. All other auto-build checks stay. In the automatic build aur-scanner, if enabled, scans the downloaded VAUR files (needs a version with check --local). aur: the AUR itself.
ab.pkgs|aur|b||text|aau|aau setting|Packages|Installed packages: which the service builds (BUILD, MODE) and which checks each gets (ATOLL, VAUR, SCAN; the skipped ones are ck.ignore in the config file). In this menu, Enter opens one table: the arrows move, Space changes the cell. A: all checks of the row. +: a name or pattern whose checks are skipped. normal (default): all AAU checks (baseline, checks after prepare(), check of the built package). strict: also, any change of the recipe other than a version bump needs your review (aau --accept-aur PACKAGE). relaxed: no baseline comparison and no check of the built package. Packages built together use the strictest of their modes. -git sources come from upstream and are not reviewed. S in the table sets the folder with the PKGBUILD of a local package (like aau --local-add). A local package with a folder can be checked too, in strict mode only: you review its recipe with sudo (aau --accept-aur PACKAGE), any change of it needs a new review (except the pkgver that makepkg writes), and its source code is not reviewed. In the config file: foo bar:strict baz-git:relaxed (no patterns).
ab.cooldown|aur|b|3|text|aau|aau setting|Wait before building (days)|Wait this many days before building the newest commit automatically. The days count from its commit date or from when the service first saw it, whichever is later. For -git packages the upstream code is not waited for as a whole: the newest commit the service has seen at least this long ago is built. This gives others time to spot problems. 0 disables the wait. Recommended: 3.
ab.deps|aur|b|no|opt|aau|aau setting|Install what a build needs|Allows the service to install missing repository dependencies of an approved build as root, after the system is fully upgraded. The PKGBUILD can request extra packages without your review; AUR dependencies are never installed. Build-only dependencies remain as orphans. Recommended: no, unless a listed package needs this.
ab.prio|aur|b|idle|opt|aau|aau setting|Build priority|How much an automatic AUR build may get in the way of your work. idle (default): the build gets the processor and the disk mainly when nothing else wants them; while the computer is busy (for example a game) a build can take very long and reach the time limit. low: a small share even while the computer is busy. normal: no lowering. Manual runs (paru) are not changed. Recommended: idle.
ab.timeout|aur|b|2|text|aau|aau setting|Build time limit (hours)|The longest one package may compile in an automatic build (1-24); after that it is stopped and counts as failed. Downloading and prepare() keep their own limit of 15 minutes. While the service builds, a manual aau run has to wait, so a long limit can mean a long wait. Recommended: 2.
ab.ac|aur|b|no|opt|aau|aau setting|Build only on AC power|yes = an automatic AUR build starts only on AC power; on battery it is postponed, not failed, and the service looks again after the retry interval. no (default) allows builds on battery subject to the minimum battery level. Repository updates are not affected (see When to update). A desktop without a battery is never held back.
ab.minbat|aur|b|40|text|aau|aau setting|Minimum battery for builds (%)|On battery power an automatic AUR build waits while the charge is below this level (0-100). 0 = no limit. It matters only with Build only on AC power = no, because with yes every build on battery already waits. Without a battery, or while charging, it never waits. Recommended: 40.
ab.minmem|aur|b|3|text|aau|aau setting|Free memory needed (GB)|Free memory the machine needs before the service starts an automatic AUR build. Big packages such as browsers can use many GB while linking, and a build that runs out of memory is killed and not tried again for 6 hours. While less is available the build is postponed, not failed; memory used for caching counts as available. 0 turns the check off. Recommended: 3.
ab.cpuwait|aur|b|no|opt|aau|aau setting|Wait for a quiet CPU|Postpones automatic AUR builds while the CPU is busy, for example while you play. The CPU is watched for a few seconds before each package. Build priority already lowers a running build; this keeps it from starting at all, so they cannot cost frames, boost clocks or heat. A game that loads mostly the GPU may not raise the CPU load enough to be noticed. no starts builds whenever the other checks pass. Recommended: no.
ab.cpucore|aur|b|80|text|aau|aau setting|Busiest core limit (%)|A build waits when any single core was at least this busy during the measuring time. Games often keep one or two cores at full load while the whole CPU stays low. 0 = do not look at single cores. Counts only with "Wait for a quiet CPU" = yes. Recommended: 80.
ab.cputotal|aur|b|40|text|aau|aau setting|Whole CPU limit (%)|A build waits when the average load of all cores was at least this high during the measuring time. 0 = do not look at the whole CPU. Counts only with "Wait for a quiet CPU" = yes. Recommended: 40.
ab.cpuwin|aur|b|5|text|aau|aau setting|Measuring time (seconds)|How long the CPU is watched before each package (1-60). A longer time smooths out short spikes, a shorter one reacts faster. Counts only with "Wait for a quiet CPU" = yes. Recommended: 5.
ab.retry|aur|b|5|text|aau|aau setting|Retry interval (minutes)|After a build was postponed (busy CPU, not enough memory or the battery) the background service looks at the machine this often and starts a new round as soon as it is quiet, instead of waiting for the next regular check (Check for updates every). Between rounds it only checks battery, memory and CPU, nothing is updated until the machine is quiet. 1-999. Recommended: 5.
au.update|update|b|yes|yn|Arch-Update|Proceed with update?|Start the update|In Manual mode, yes starts immediately and ask lets you decide. Automatic mode always continues. The main confirmation is later, when pacman shows the package names and sizes.
au.news|update|b|ask|list|Arch-Update|Select the news to read|Arch Linux news before updating|Appears when you have unread Arch news; some posts require manual steps. Enter continues without reading and marks it seen; 0 selects all. Automatic mode defaults to stop and notify: system and AUR updates wait, Flatpak and AppImage still update. warn goes on with the update and reports the titles of the unread news as a warning; skip goes on and only logs them. With warn or skip the news stay unread for your next manual run.
au.newsfail|update|b|warn|opt|aau|aau setting|If news check fails|Automatic mode only. Used when the Arch Linux news cannot be checked (no network, feed error). warn records a warning, sends it with the report and goes on with the update, so you may not have seen a news item that needs manual steps. stop pauses the run before the update and notifies you. Has no effect while Arch Linux news is skip.
au.libs|update|b|warn|opt|aau|aau setting|Check libraries before update|Warns when a repository is only half rebuilt and an update would break a program. Mostly useful on CachyOS and other systems with their own rebuilds of Arch packages: each architecture level (v3, v4, znver4) is a separate set of repositories, which can lag behind for a while. On plain Arch this is rare, because library rebuilds are released together, but it can happen with third-party repositories (for example chaotic-aur), testing repositories or packages held by IgnorePkg. Example: the update brings protobuf 37.1, but your mirror still has opencv 5.1.0-6.1, built for protobuf 37.0. After the upgrade opencv cannot find libprotobuf.so.37.0.0. The fixed build, opencv 5.1.0-7, is already in extra but not yet in the optimized repository. aau reports: "opencv: libprotobuf.so.37.0.0 - try: sudo pacman -Syu extra/opencv (5.1.0-7, not checked)". If no repository has a newer build, the advice is to wait for your mirror. aau never runs this command itself. warn (default): report and go on with the update. stop: the service does not upgrade and notifies you; a manual run asks [y/N], and Enter cancels the whole run. no: no check. One value for manual runs and the service. While a package stays broken, you are reminded (the service once a day). Needs pax-utils (optional). Without it the row is greyed out and nothing is done, whatever the value; the value applies as soon as pax-utils is installed. If the check itself fails (for example the databases cannot be downloaded), warn says so and goes on, stop does not upgrade. Downloads the pacman files databases (extra traffic). Not detected: changes inside a library that keeps its name, Python version changes, libraries in subdirectories or lib32, and breakage that was there before the check was on. AUR packages are only listed as needing a rebuild.
au.services|update|b|ask|list|Arch-Update|Select the service(s) to restart|Restart services after update|Appears when services still use old files after an update. ask lets you choose; Enter or skip restarts none. smart uses the protected and allowed lists. all restarts every service and may log you out or disconnect you. Automatic mode can stop and notify instead.
au.keep|update|b||text|aau|aau setting|Never restart these|Used by smart restart and by aau --restart-services. Matching services stay running; in the command, Enter leaves them alone, but you can still pick them by number (0 = all, including them). The built-in list protects login, display, network and other essential services. Names may include wildcards.
au.allow|update|b||text|aau|aau setting|Always restart these|Exceptions to the protected list, for smart restart and aau --restart-services. Names may include wildcards. A lone * removes all protection, including the display manager, and may log you out.
au.orphans|cleanup|b|ask|yn|Arch-Update|Would you like to remove this orphan package (and its potential dependencies) now?;;Would you like to remove these orphan packages (and their potential dependencies) now?|Remove packages nothing needs|Orphans are dependencies no installed package needs. Manual: ask lets you decide; yes removes them and their unused dependencies; no keeps them. Automatic: notify leaves them for you; yes removes them; no stays silent. Pacman asks for a second confirmation unless its removal option is yes.
au.cache|cleanup|b|yes|yn|Arch-Update|Would you like to remove it from the cache now?;;Would you like to remove them from the cache now?|Delete old downloaded packages|yes removes old cached files to free disk space; no keeps them. Keeps N versions of installed packages (see "Package versions kept on disk") and deletes files for uninstalled packages. You cannot downgrade to deleted versions. Interrupted downloads are separate.
au.keepn|cleanup|b|3|text|aau|aau setting|Package versions kept on disk|How many cached versions of each installed package to keep (1-99). 3 allows downgrading to two older versions; 1 keeps only the installed version, so cached downgrades are unavailable. Shared by both modes; used only when cache cleanup is enabled.
au.dl|cleanup|b|yes|yn|aau|Would you like to remove this stale download directory now?;;Would you like to remove these stale download directories now?|Delete unfinished downloads|yes removes interrupted downloads older than 24 hours, only when no package manager is running; no keeps them. Independent of package-cache cleanup. These files are incomplete and cannot be installed.
au.reboot|update|b|no|yn|Arch-Update|Would you like to reboot now?|Reboot after kernel update|Appears when an update replaces the running kernel. Manual: no never reboots (recommended); ask prompts; yes reboots after a 5 second countdown. Automatic: warn only notifies (recommended); yes restarts. If logged in, a notification gives 60 seconds to restart, postpone or cancel; otherwise it restarts after about 20 seconds. Closing the notification postpones the restart by an hour. The service also waits while packages it rebuilds itself still need that rebuild. If buttons are unavailable, no automatic restart occurs. Cancel with systemctl stop aau-reboot.timer.
au.pacnew|cleanup|b|ask|yn|Arch-Update|Would you like to process this file now?;;Would you like to process these files now?|Handle .pacnew / .pacsave files|These are updated config files beside your edited versions. Manual: ask asks first and opens pacdiff for merging when you answer yes; no skips. Automatic cannot merge: notify skips and reminds you; stop pauses the run until you merge them; no skips them without a reminder.
au.flatpak|cleanup|b|ask|yn|Arch-Update|Would you like to remove this Flatpak unused package now?;;Would you like to remove these Flatpak unused packages now?|Remove unused Flatpak runtimes|Appears only when unused Flatpak runtimes exist. ask lets you decide; yes removes them; no keeps them.
fp.update|update|b|yes|opt|aau|aau setting|Update Flatpak apps|Updates available Flatpak apps in Manual and Automatic modes. no skips Flatpak updates; unused runtimes are handled separately.
ai.update|update|b|no|opt|aau|aau setting|Update AppImages|Updates your AppImages in Manual and Automatic modes by running shelly upgrade appimage as your user, after the Flatpak step. Needs Shelly (optional dependency); without it the row is greyed out, but the value is kept and applies as soon as Shelly is installed. Pending updates are counted and listed before the run, and the notification says what was updated. The output goes to the run log; a failed update is a warning and is reported in the notification. AppImages are not sandboxed and not reviewed by aau. no skips them.
pm.install|update|b|yes|yn|pacman|Proceed with installation?|Install updates|Pacman's confirmation lists packages, versions and sizes. Manual ask lets you review and decide; yes installs without asking. Automatic yes installs unattended; stop pauses and notifies you.
pm.pgp|questions|b|ask|yn|pacman|Import PGP key %s, "%s"?;;Import PGP key %s?|Trust a new signing key|A package-signing key is missing. Import it only if you trust its source; a wrong key can let malicious packages pass verification. Recommended: ask.
pm.replace|questions|b|ask|yn|pacman|Replace %s with %s/%s?|Let a package replace another|A repository package will replace an installed package, usually because it was renamed or merged. Check the package names. Recommended: ask.
pm.remove|questions|b|ask|yn|pacman|Do you want to remove these packages?|Let pacman remove packages|Pacman asks before uninstalling packages. yes allows unattended removal; no refuses; ask lets you decide. Keep ask unless orphan removal is enabled.
pm.delete|questions|b|ask|yn|pacman|Do you want to delete it?|Delete a damaged file|Pacman found a corrupted package file and asks whether to delete it. yes deletes it; no keeps it. If this appears, investigate the cause. Recommended: ask.
pm.provider|questions|b|ask|list|pacman|Enter a number|Pick between alternative packages|Several packages provide the same feature. Choose a number, or press Enter for the default (usually 1). skip also chooses the default.
pr.noreview|aur|b|no|opt|aau|aau setting|Build AUR updates without review|Manual mode only. no (recommended): paru shows the build files (PKGBUILD and changes) and you accept them yourself. yes: paru skips the review (--skipreview), so new build code runs unread. paru still asks "Proceed with installation?", answered as Install updates (pm.install) says. Both values override SkipReview in paru.conf.
pm.download|pacman|a|ask|yn|pacman|Proceed with download?|Download packages|Rare pacman question shown when packages are downloaded without installing them. Recommended: ask.
pm.ignore|pacman|a|ask|yn|pacman|%s is in IgnorePkg/IgnoreGroup. Install anyway?|Update a package you excluded|The package is in pacman's IgnorePkg/IgnoreGroup. yes overrides your exclusion. Recommended: ask.
pm.skip|pacman|a|ask|yn|pacman|Do you want to skip the above package for this upgrade?;;Do you want to skip the above packages for this upgrade?|Skip packages that can't update|Pacman lists packages it cannot safely upgrade now. yes leaves them out of this update. Recommended: ask.
pm.hold|pacman|a|ask|yn|pacman|HoldPkg was found in target list. Do you want to continue?|Remove a system-critical package|A package marked HoldPkg would be removed. yes can break the system. Recommended: ask.
pm.cacheall|pacman|a|ask|yn|pacman|Do you want to remove ALL files from cache?|Delete all downloaded packages|From pacman -Sc/-Scc. Deletes all cached package files, so downgrades and offline reinstalls are unavailable. aau does not ask this itself. Recommended: ask.
pm.cacheother|pacman|a|ask|yn|pacman|Do you want to remove all other packages from cache?|Delete downloads of removed packages|From pacman -Sc. Removes cached packages that are no longer installed. aau does not run this itself. Recommended: ask.
pm.unusedrepo|pacman|a|ask|yn|pacman|Do you want to remove unused repositories?|Delete data of unused repositories|From pacman -Sc. Removes sync databases for repositories no longer in pacman.conf. aau does not run this itself. Recommended: ask.
pm.conflict|pacman|a|ask|yn|pacman|%s and %s are in conflict. Remove %s?;;%s and %s are in conflict (%s). Remove %s?;;%s-%s%s%s and %s-%s%s%s are in conflict. Remove %s?;;%s-%s%s%s and %s-%s%s%s are in conflict (%s). Remove %s?|Remove a conflicting package|Two packages cannot coexist. yes removes the named installed package to resolve the conflict. Check the names. Recommended: ask.
pr.cacheall|paru (AUR)|a|ask|yn|paru|Do you want to clean ALL AUR packages from cache?|AUR: delete the whole cache|From paru -Sc/-Scc. Deletes all built AUR packages in paru's cache; reinstalling requires rebuilding. aau does not run this itself. Recommended: ask.
pr.cacheother|paru (AUR)|a|ask|yn|paru|Do you want to clean all other AUR packages from cache?;;Do you want to remove all other AUR packages from cache?|AUR: delete cache of removed packages|From paru -Sc. Deletes cached AUR packages that are no longer installed. aau does not run this itself. Recommended: ask.
pr.untracked|paru (AUR)|a|ask|yn|paru|Do you want to remove ALL untracked AUR files?|AUR: delete build leftovers|From paru -Sc/-Scc. Deletes untracked build files and downloaded sources; they will be fetched again when needed. aau does not run this itself. Recommended: ask.
pr.removemake|paru (AUR)|a|ask|yn|paru|Remove make dependencies after install?|AUR: remove build-only tools|After an AUR build, paru can remove tools needed only to build it. yes saves space; no keeps them for the next build. Manual mode only. Recommended: ask.
pr.diffs|paru (AUR)|a|ask|yn|paru|Do you want to remove all saved diffs?|AUR: delete review history|From paru -Sc/-Scc. Deletes saved PKGBUILD review history; future reviews show the full file instead of just changes. aau does not run this itself. Recommended: ask.
pr.removal|paru (AUR)|a|ask|yn|paru|Proceed with removal?|AUR: confirm package removal|paru asks before uninstalling packages, such as build dependencies. Check the names listed. Manual mode only. Recommended: ask.
pr.buildanyway|paru (AUR)|a|ask|yn|paru|Would you like to try build them anyway?|AUR: build despite errors|paru asks after a package could not be prepared or built. yes may waste time or leave AUR packages partly updated; read the error first. Manual mode only. Recommended: ask.
desk.aau|desktop|b|yes|opt|aau|aau setting|Menu shortcut: Run AAU Update|Shows the “Run AAU Update” launcher in the application menu. no hides the shortcut only; aau remains installed.
desk.config|desktop|b|yes|opt|aau|aau setting|Menu shortcut: AAU Config|Shows “AAU Config” in the application menu. no hides the shortcut only.
desk.logs|desktop|b|yes|opt|aau|aau setting|Menu shortcut: AAU Logs|Shows “AAU Logs” in the application menu. no hides the shortcut only.
desk.tray|desktop|b|yes|opt|aau|aau setting|Tray icon at login|Starts aau-tray when you sign in. no disables tray autostart.
desk.traywaiting|desktop|b|yes|opt|aau|aau setting|Tray: count things waiting for you|no leaves AUR updates to review, orphans, .pacnew files and packages to rebuild out of the tray's To do and its warning icon. Stops, failures, refused AUR builds and everything else still count. The Status tab lists all of them.
nt.enable|notify|b|yes|opt|aau|aau setting|Show notifications|Master switch for service notifications. no silences reports, errors, stale-run alerts and AUR build refusals. Restart prompts still appear: the automatic-reboot one and the warning not to restart while packages are being rebuilt. The tray and the Status tab still show what needs you.
nt.level|notify|b|on|opt|aau|aau setting|How much to notify|alert shows problems only. on also shows results and reminders. all also reports when there is nothing to do. Individual message groups below can still be disabled. AAU_NOTIFY=all or =0 overrides service notifications.
nt.hook|notify|b|fallback|opt|aau|aau setting|Notify hook|Also sends service notifications through /etc/aau/notify-hook (your script: phone, mail). fallback: only when the desktop cannot show one; both: desktop and hook; only: hook alone; off: never. Examples: /usr/share/aau/examples. The settings on this tab decide what is sent.
nt.success|notify|b|yes|opt|aau|aau setting|After a trouble-free update|yes reports every successful update; no keeps clean runs silent. Warnings, failures and action-needed notices still appear. With no, unchanged reminders (.pacnew, orphans, AUR to review) repeat only after the repeat time (nt.repeat), not with every update. This has no effect at alert level.
nt.updated|notify|b|yes|opt|aau|aau setting|List updated packages|Includes the number and names of updated packages in service reports. Other notifications are controlled separately.
nt.waiting|notify|b|yes|opt|aau|aau setting|Things waiting for you|Includes AUR updates to review, orphans, .pacnew files and packages to rebuild. The tray and the Status tab still list them.
nt.reboot|notify|b|yes|opt|aau|aau setting|Reboot needed|Reports when a reboot is needed after a kernel update or recommended after system updates. Does not control automatic rebooting.
nt.restart|notify|b|yes|opt|aau|aau setting|Restarted services|Lists the services that aau restarted after an update.
nt.outdated|notify|b|yes|opt|aau|aau setting|Services still running old code|Lists services that still use old files and were not restarted.
nt.aur|notify|b|yes|opt|aau|aau setting|Notes on automatic AUR builds|Includes automatic-build skips and AUR check notes in service reports.
nt.warn|notify|b|yes|opt|aau|aau setting|Warnings and held-back packages|Includes warnings, failed services and packages held back by the AUR check.
nt.warnmax|notify|b|4|text|aau|aau setting|Most warnings per notification|Maximum warning lines per service notification (1-20). Extra warnings are summarized.
nt.needs|notify|b|yes|opt|aau|aau setting|Update is waiting for your answer|Notifies you when the service pauses for a manual answer. Turning this off can hide a paused update.
nt.failed|notify|b|yes|opt|aau|aau setting|Notify on update failure|Notifies you when an update fails or the service produces no result. Turning this off can hide a broken service.
nt.refused|notify|b|yes|opt|aau|aau setting|AUR build blocked for safety|Sends a separate critical alert when an automatic AUR build is refused by a safety check.
nt.stale|notify|b|3d|text|aau|aau setting|No successful update for|Warns if the service has not completed an update for this long. Use 1h, 1d or 3d; 0 disables the alert.
nt.buttons|notify|b|yes|opt|aau|aau setting|Buttons in notifications|Shows action buttons when supported by your desktop. Restart prompts are unaffected.
nt.icons|notify|b|yes|opt|aau|aau setting|Icons in notifications|Shows icons in service reports and alerts.
nt.pacwarn|notify|b|yes|opt|aau|aau setting|Include minor pacman warnings|Includes pacman's plain warning lines in reports and history; they do not stop the service. no includes only hook warnings and errors. .pacnew notices are handled separately.
nt.repeat|notify|b|1d|text|aau|aau setting|Repeat the same notice after|Minimum time before repeating the same notice, refusal or service error. Use 1h, 6h or 1d (minimum 60s). Reminders have their own time (nt.remind).
nt.remind|notify|b|7d|text|aau|aau setting|Remind again after|A reminder (.pacnew, orphans, AUR to review, packages to rebuild) is sent when it is new or has changed, then again after this time. Until then the tray and the Status tab list it. Use 1d or 7d (minimum 60s).
EOT

declare -a K=() S=() L=() D=() T=() DOM=() IDS=() TI=() DE=() V=() VS=()
declare -A HAVE=()

add_item() { # key sec lvl def type dom ids title desc
  K+=("$1"); S+=("$2"); L+=("$3"); D+=("$4"); T+=("$5"); DOM+=("$6")
  IDS+=("$7"); TI+=("$8"); DE+=("$9"); V+=("$4"); VS+=(""); HAVE["$1"]=1
}

load_catalog() {
  local k s l d t dom ids ti de
  while IFS='|' read -r k s l d t dom ids ti de; do
    [ -n "$k" ] || continue
    [ "$k" != au.keep ] || d=$SERVICES_KEEP_DEFAULT
    add_item "$k" "$s" "$l" "$d" "$t" "$dom" "$ids" "$ti" "$de"
  done <<<"$CATALOG"
}

# services protected by default in "smart": default of the menu item au.keep, also used by the engine (svc_keep)
SERVICES_KEEP_DEFAULT="display-manager gdm sddm lightdm greetd ly lxdm systemd-logind user@* user-runtime-dir@* getty@* serial-getty@* NetworkManager systemd-networkd systemd-resolved wpa_supplicant* iwd dbus* polkit systemd-udevd systemd-journald docker containerd libvirtd virtqemud sshd bluetooth tailscaled openvpn* aau-*"
# the default as it was before ".service" was dropped from the names: a config that holds exactly that list is
# migrated to the new default by load_config (both forms match the same units, see svc_matches)
services_keep_old_default() {
  local t out=""
  local -a a=()
  read -ra a <<<"$SERVICES_KEEP_DEFAULT"
  for t in "${a[@]}"; do out+="${out:+ }$t.service"; done
  printf '%s' "$out"
}

# paru's questions of the AUR review. They are not menu options (pr.noreview decides whether there is a review):
# build_rules leaves both to you, and they must not show up as unknown "rare questions"
PARU_REVIEW_IDS=("Proceed to review?" "Accept changes?")

# options with a separate value for the background service (line "<value><TAB><key>@service" in the config).
# No such line = the service answers like a manual run.
SPLIT_KEYS=" au.news pm.install au.pacnew au.orphans au.services au.flatpak au.reboot pm.pgp pm.replace pm.remove pm.delete pm.provider au.cache au.dl fp.update ai.update aur.enable hm.partial hm.none hm.api "
is_split() { [[ $SPLIT_KEYS == *" ${K[$1]} "* ]]; }

# the service value of a split question: what a manual run calls "ask" is "stop" there (the run stops and
# notifies you). au.pacnew: yes and ask both stop the service (pacdiff needs you), so only stop / no exist.
svc_v() { # key value
  case "$1:$2" in
    au.reboot:yes) SN=yes; return ;;
    au.reboot:*)   SN=warn; return ;;
    pm.install:no) SN=stop; return ;;
    au.orphans:ask|au.orphans:stop) SN=notify; return ;;
  esac
  case "$2" in
    ask) SN=stop ;;
    yes) if [ "$1" = au.pacnew ]; then SN=stop; else SN=yes; fi ;;
    *)   SN="$2" ;;
  esac
}
svc_norm() { local SN; svc_v "$@"; echo "$SN"; }

# Match a name against a whitespace-separated list of shell patterns.
# an entry of ck.ignore may name the checks to skip: "foo-git:scan,vaur" (no suffix = all of them)
CK_SUFFIX_RE=':(atoll|vaur|scan)(,(atoll|vaur|scan))*$'

# package name -> pkgbase, from the local pacman database
ab_base_of() {
  local v db b=""
  v=$(pacman -Q -- "$1" 2>/dev/null | awk '{print $2}')
  db=$(pacman-conf DBPath 2>/dev/null)
  db=${db:-/var/lib/pacman}
  [ -z "$v" ] || b=$(awk '$0 == "%BASE%" { getline; print; exit }' "${db%/}/local/$1-$v/desc" 2>/dev/null)
  [[ $b =~ ^[A-Za-z0-9@_+][A-Za-z0-9@._+-]*$ ]] || b=$1
  printf '%s' "$b"
}

# ab.pkgs: "name name:strict name:relaxed" (no suffix = normal)
AB_PKG_RE='^[A-Za-z0-9@_+][A-Za-z0-9@._+-]*(:(relaxed|normal|strict))?$'
# ab_mode_in NAME LIST -> AM; status 1 = not on the list. A name listed twice gets the stricter mode
ab_mode_in() {
  local t r=0 k
  local -a a=()
  AM=""
  read -ra a <<<"$2"
  for t in ${a[@]+"${a[@]}"}; do
    [ "${t%%:*}" = "$1" ] || continue
    case "$t" in *:strict) k=3 ;; *:relaxed) k=1 ;; *) k=2 ;; esac
    [ "$k" -le "$r" ] || r=$k
  done
  case $r in 1) AM=relaxed ;; 2) AM=normal ;; 3) AM=strict ;; *) return 1 ;; esac
}
# old config (ab.allow, ab.vcs with patterns, one ab.mode) -> the ab.pkgs value. A pattern becomes the packages
# installed now that the old list really built; the old mode goes to every entry
ab_migrate() { # allow vcs mode
  local suffix="" installed kind p n out=" "
  local -a pats=() cand=()
  case "$3" in relaxed|strict) suffix=:$3 ;; esac
  installed=$(pacman -Qmq 2>/dev/null)
  for kind in allow vcs; do
    if [ "$kind" = allow ]; then read -ra pats <<<"$1"; else read -ra pats <<<"$2"; fi
    for p in ${pats[@]+"${pats[@]}"}; do
      cand=()
      if [[ $p == *[\*\?\[]* ]]; then
        while IFS= read -r n; do [[ -n $n && $n == $p ]] && cand+=("$n"); done <<<"$installed"
      else
        cand=("$p")
      fi
      for n in ${cand[@]+"${cand[@]}"}; do
        case "$n" in
          *-git) [ "$kind" = vcs ] || continue ;;
          *-svn|*-hg|*-bzr|*-darcs|*-nightly) continue ;;
          *) [ "$kind" = allow ] || continue ;;
        esac
        [[ $n =~ $AB_PKG_RE && $out != *" $n$suffix "* ]] && out+="$n$suffix "
      done
    done
  done
  out=${out# }
  printf '%s' "${out% }"
}

list_matches_name() {
  local name=$1 pattern
  local -a patterns=()
  read -ra patterns <<<"${2:-}"
  for pattern in "${patterns[@]}"; do
    [[ $pattern =~ $CK_SUFFIX_RE ]] && pattern=${pattern%:*}
    [[ $name == $pattern ]] && return 0
  done
  return 1
}

# Match service names with or without the .service suffix.
svc_matches() {
  list_matches_name "$1" "${2:-}" || list_matches_name "${1%.service}" "${2:-}"
}

# the service value of a split question that has no line of its own: what a fresh config should get
# (au.pacnew: the service cannot merge files, so the recommended value is notify, not stop. au.services: a stop at
# this question would skip the rest of the run, so skip and report the services)
svc_default() { # key manual-value
  case "$1:$2" in
    au.pacnew:no) echo no ;;
    au.pacnew:*)  echo notify ;;
    au.services:ask) echo skip ;;
    *)            svc_norm "$1" "$2" ;;
  esac
}
svc_default_v() { # as svc_default, but -> SN without a subshell
  case "$1:$2" in
    au.pacnew:no) SN=no ;;
    au.pacnew:*)  SN=notify ;;
    au.services:ask) SN=skip ;;
    *)            svc_v "$1" "$2" ;;
  esac
}

# value of item $1 in the current mode -> MV. AUTO=1 (aau-root, the agent) uses the @service value of a split
# item; a manual run (AUTO=0) and every item without a separate value use the normal one.
mode_val() {
  MV=${V[$1]}
  if [ "${AUTO:-0}" = 1 ] && [ -n "${VS[$1]-}" ] && is_split "$1"; then MV=${VS[$1]}; fi
  return 0
}

# allowed values of the SERVICE row of split item $1
sopts_v() {
  local o out=""
  if [ "${K[$1]}" = au.pacnew ]; then SOPTS="notify stop no"; return; fi
  if [ "${K[$1]}" = au.orphans ]; then SOPTS="yes no notify"; return; fi
  case "${K[$1]}" in hm.partial|hm.none|hm.api) SOPTS="go warn stop"; return ;; esac
  case "${K[$1]}" in
    pm.install)  SOPTS="yes stop"; return ;;
    au.services) SOPTS="skip stop all smart"; return ;;
    au.reboot)   SOPTS="warn yes"; return ;;
    au.news)     SOPTS="stop warn skip"; return ;;
  esac
  local OPTS
  opts_v "$1"
  for o in $OPTS; do
    [ "$o" = ask ] && o=stop
    out+="${out:+ }$o"
  done
  SOPTS="$out"
}
sopts_of() { local SOPTS; sopts_v "$@"; echo "$SOPTS"; }

# is this question text already described by a catalog entry (any domain)?
catalog_has() {
  local i
  for i in "${PARU_REVIEW_IDS[@]}"; do [ "$1" != "$i" ] || return 0; done
  for ((i = 0; i < ${#K[@]}; i++)); do
    [[ ${K[i]} == x.* ]] && continue
    [[ ";;${IDS[i]};;" == *";;$1;;"* ]] && return 0
  done
  return 1
}

opts_v() {
  [ "${K[$1]}" = svc.every ] && { OPTS="interval: 90s, 30m, 2h, 1d (min 60s)"; return; }
  [ "${K[$1]}" = ab.source ] && { OPTS="vaur aur"; return; }
  [ "${K[$1]}" = ab.prio ] && { OPTS="idle low normal"; return; }
  [ "${K[$1]}" = ab.cooldown ] && { OPTS="days: 0-999"; return; }
  case "${K[$1]}" in
    ab.minmem)              OPTS="GB: 0-128 (0 = off)"; return ;;
    ab.cpucore|ab.cputotal|up.minbat|ab.minbat) OPTS="percent: 0-100 (0 = off)"; return ;;
    ab.cpuwin)              OPTS="seconds: 1-60"; return ;;
    ab.retry)               OPTS="minutes: 1-999"; return ;;
    ab.timeout)             OPTS="hours: 1-24"; return ;;
    up.hours)               OPTS="from-to, e.g. 2-6 (0 = any time)"; return ;;
  esac
  [ "${K[$1]}" = au.keepn ] && { OPTS="number of versions: 1-99"; return; }
  [ "${K[$1]}" = nt.level ] && { OPTS="alert on all"; return; }
  [ "${K[$1]}" = au.update ] && { OPTS="yes ask"; return; }
  [ "${K[$1]}" = nt.hook ] && { OPTS="off fallback only both"; return; }
  [ "${K[$1]}" = au.newsfail ] && { OPTS="warn stop"; return; }
  [ "${K[$1]}" = au.libs ] && { OPTS="no warn stop"; return; }
  case "${K[$1]}" in hm.partial|hm.none|hm.api) OPTS="go warn ask stop"; return ;; esac
  [ "${T[$1]}" = text ] && { OPTS="text (names separated by spaces)"; return; }
  [ "${T[$1]}" = opt ] && { OPTS="yes no"; return; }
  if [ "${K[$1]}" = au.services ]; then OPTS="ask skip all smart"
  elif [ "${T[$1]}" = list ]; then OPTS="ask skip"
  elif [ "${K[$1]}" = au.pacnew ]; then OPTS="ask no"
  else OPTS="yes no ask"; fi
}
opts_of() { local OPTS; opts_v "$@"; echo "$OPTS"; }

# ================================================================= helpers

# %s / %d placeholders -> .*, everything else escaped for a Tcl regex
to_re() {
  sed -E 's/%[0-9]*\$?[-0-9.]*(ll|l|z)?[sdiu]/\x01/g; s/[][\\.(){}*+?^$|]/\\&/g; s/\x01/.*/g' <<<"$1"
}

# active locale candidates: pl_PL.UTF-8 -> pl_PL pl
locales() {
  local l=${LC_ALL:-${LC_MESSAGES:-${LANG:-}}}
  l=${l%%.*}; l=${l%%@*}
  [ -n "$l" ] && [ "$l" != C ] && [ "$l" != POSIX ] || return 0
  echo "$l"; echo "${l%%_*}"
}

find_mo() {
  local l f
  for l in $(locales); do
    f=$LOCALE_DIR/$l/LC_MESSAGES/$1.mo
    [ -f "$f" ] && { echo "$f"; return; }
  done
}

any_mo() { ls "$LOCALE_DIR"/*/LC_MESSAGES/"$1".mo 2>/dev/null | head -1; }

# gettext .po (from msgunfmt) -> awk
#   mode=map : "msgid<TAB>translation" (plural forms mapped to msgid_plural)
#   mode=ids : msgids that look like questions (end with '?')
read -r -d '' MSG_AWK <<'AWK'
function unq(s) { sub(/^"/, "", s); sub(/"$/, "", s); gsub(/\\"/, "\"", s); return s }
function strip(s) { sub(/ ?\[[A-Za-z]\/[A-Za-z]\] *$/, "", s); sub(/[ \t]+$/, "", s); return s }
function lastseg(s,   i) { while ((i = index(s, "\\n")) > 0) s = substr(s, i + 2); sub(/^[ \t]+/, "", s); return s }
function emit(k, v) { k = lastseg(k); v = lastseg(v); if (k != "" && v != "") print strip(k) "\t" strip(v) }
function flush(   i, t, u) {
    if (id != "") {
        if (mode == "map") {
            emit(id, str[0])
            if (idp != "") for (i = 1; i in str; i++) emit(idp, str[i])
        } else {
            t = strip(lastseg(id)); u = t
            gsub(/%[0-9]*\$?[-0-9.]*(ll|l|z)?[sdiu]/, "", u)
            if (length(u) >= 8 && t ~ /\?$/) print t
        }
    }
    id = ""; idp = ""; delete str; cur = 0; sect = ""
}
/^msgctxt "/      { flush(); sect = "ctx"; next }
/^msgid "/        { flush(); sect = "id"; id = unq(substr($0, 7)); next }
/^msgid_plural "/ { sect = "idp"; idp = unq(substr($0, 14)); next }
/^msgstr(\[[0-9]+\])? "/ {
    sect = "str"; cur = 0
    if (match($0, /^msgstr\[[0-9]+\]/)) cur = substr($0, 8, RLENGTH - 8) + 0
    str[cur] = unq(substr($0, index($0, "\"")))
    next
}
/^"/ {
    if (sect == "id") id = id unq($0)
    else if (sect == "idp") idp = idp unq($0)
    else if (sect == "str") str[cur] = str[cur] unq($0)
    next
}
END { flush() }
AWK

# ----------------------------------------------------------- extra questions
# Questions found in pacman/paru translation files that the catalog does not
# describe: shown under "Advanced", default "ask".
collect_extras() {
  command -v msgunfmt >/dev/null || return 0
  local dom mo id i x
  declare -A known=()
  for x in "${PARU_REVIEW_IDS[@]}"; do known["paru|$x"]=1; known["*|$x"]=1; done
  for ((i = 0; i < ${#K[@]}; i++)); do
    # "*|id" = in the catalog under any domain: one lookup, catalog_has walks the whole catalog
    while IFS= read -r x; do known["${DOM[i]}|$x"]=1; known["*|$x"]=1; done \
      <<<"${IDS[i]//;;/$'\n'}"
  done
  for dom in pacman paru; do
    mo=$(find_mo "$dom"); mo=${mo:-$(any_mo "$dom")}
    [ -n "$mo" ] || continue
    while IFS= read -r id; do
      [ -n "${known["$dom|$id"]-}" ] && continue
      [ -n "${HAVE["x.$dom.$id"]-}" ] && continue
      [ -n "${known["*|$id"]-}" ] && continue
      add_item "x.$dom.$id" "$dom" a ask yn "$dom" "$id" "$id" ""
    done < <(msgunfmt "$mo" 2>/dev/null | awk -v mode=ids "$MSG_AWK")
  done
}

# ------------------------------------------------------------------- config
# values of the file that are not allowed for their key (a typo, "No" for "no", "14d" for a number of days):
# the default is used -> CONF_INVALID
CONF_INVALID=""
conf_invalid() { # key value
  CONF_INVALID+="${CONF_INVALID:+, }$1=${2//[[:cntrl:]]/?}"
}
conf_invalid_text() {
  printf 'ignored invalid values in %s, the defaults are used instead: %s (fix them, or save in aau --config)' "$CONF" "$CONF_INVALID"
}

load_config() {
  CK_DROPPED=""
  CONF_INVALID=""
  conf_exists || return 1
  conf_trusted || {
    echo "aau: refusing $CONF: it and /etc/aau must be regular, owned by root and not writable by others." >&2
    echo "     fix:  sudo chown root:root /etc/aau /etc/aau/aau.conf && sudo chmod 755 /etc/aau && sudo chmod 644 /etc/aau/aau.conf" >&2
    exit 1
  }
  # unreadable is not empty: going on would use the defaults, and a save would write them over the file
  [ -r "$CONF" ] || {
    echo "aau: cannot read $CONF. fix:  sudo chmod 644 $CONF" >&2
    exit 1
  }
  declare -A cfg=()
  local a k i v o ok dom id line raw IX OPTS SOPTS SN CL
  local -a words=()
  # no "read -r a k" with a tab IFS: it swallows a leading tab, so an empty value would lose its key
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in ''|'#'*) continue ;; esac
    [[ $line == *$'\t'* ]] || continue
    a=${line%%$'\t'*}; k=${line#*$'\t'}
    [ -n "$k" ] && cfg["$k"]=$a
  done < <(cat -- "$CONF" 2>/dev/null)

  # what the file says about itself: its version, and which catalog keys it does not mention yet
  # (the last tab-separated field of every non-comment line is the key; "key@service" counts as "key")
  CONF_VERSION=$(sed -n 's/^# aau-config-version: \([0-9][0-9]*\)$/\1/p' "$CONF" 2>/dev/null | head -n 1)
  CONF_VERSION=${CONF_VERSION:-0}
  # no version line = written by hand (aau always writes one): its values mean what they mean today, so none of the
  # migrations of old files applies
  local from=$CONF_VERSION
  [ "$from" != 0 ] || from=$CONFIG_VERSION
  CONF_NEW=()
  declare -A present=()
  while IFS= read -r k; do
    [ -n "$k" ] && present["${k%@service}"]=1
  done < <(awk -F'\t' '/^#/ || !NF { next } { print $NF }' "$CONF" 2>/dev/null)
  # version 6: "Read AUR build files first" + "Accept reviewed files and build" became one switch. Only the old
  # "yy" (nothing was read) means "without review"; everything else reviews, and you answer both questions
  if [ "$from" -lt 6 ] && [ -z "${cfg[pr.noreview]-}" ] && [ "${cfg[pr.review]-}" = yy ]; then
    cfg[pr.noreview]=yes; present[pr.noreview]=1
  fi
  for ((i = 0; i < ${#K[@]}; i++)); do
    case "${K[i]}" in svc.enable|x.*) continue ;; esac
    [ -n "${present[${K[i]}]+x}" ] || CONF_NEW+=("${K[i]}")
  done
  # ab.pkgs replaces ab.allow, ab.vcs and the global ab.mode
  if [ -z "${present[ab.pkgs]-}" ] && [ -n "${present[ab.allow]-}${present[ab.vcs]-}" ]; then
    cfg[ab.pkgs]=$(ab_migrate "${cfg[ab.allow]-}" "${cfg[ab.vcs]-}" "${cfg[ab.mode]-}")
    present[ab.pkgs]=1
    local -a still=()
    for k in ${CONF_NEW[@]+"${CONF_NEW[@]}"}; do [ "$k" = ab.pkgs ] || still+=("$k"); done
    CONF_NEW=(${still[@]+"${still[@]}"})
  fi
  unset 'present[ab.allow]' 'present[ab.vcs]' 'present[ab.mode]'
  CONF_UNKNOWN=()
  for k in "${!present[@]}"; do
    case "$k" in x.*|au.restart-order|pr.review|pr.accept) continue ;; esac
    [ -n "${HAVE["$k"]-}" ] || CONF_UNKNOWN+=("$k")
  done
  if [ "${#CONF_UNKNOWN[@]}" -gt 1 ]; then
    mapfile -t CONF_UNKNOWN < <(printf '%s\n' "${CONF_UNKNOWN[@]}" | LC_ALL=C sort)
  fi

  # version 4: au.pacnew / au.orphans got the service value "notify" (leave it and remind you) and "no" became
  # silent (no status, no reminder). A pacnew "no" written earlier did remind you, so it becomes notify and keeps
  # doing what it did. (au.orphans: stop -> notify is done by svc_norm; an orphans "no" stays no = silent.)
  if [ "$from" -lt 4 ] && [ "${cfg["au.pacnew@service"]-}" = no ]; then
    cfg["au.pacnew@service"]=notify
  fi
  # version 5: exceptions (au.allow) always win. With the old default "deny-first" the list had no effect,
  # so it is dropped to keep the behaviour (the previous file stays in aau.conf.bak after a save)
  if [ "$from" -lt 5 ] && [ "${cfg[au.restart-order]-}" != allow-first ]; then
    unset 'cfg[au.allow]'
  fi
  # "AUR / local package support" is newer than the first configs: an existing config without it keeps AUR (yes);
  # only a new config gets the default (no)
  if [ -z "${cfg[aur.master]-}" ]; then idx_v aur.master; i=$IX; [ "$i" -ge 0 ] && V[i]=yes; fi
  # "Services still running old code" used to be part of nt.restart: an older config that silenced both keeps both off
  if [ -z "${cfg[nt.outdated]-}" ] && [ "${cfg[nt.restart]-}" = no ]; then idx_v nt.outdated; i=$IX; [ "$i" -ge 0 ] && V[i]=no; fi
  # "Delete unfinished downloads" (au.dl) used to be part of "Clean the package cache" (au.cache):
  # a config written before it existed takes over the value of au.cache (both modes)
  if [ -z "${cfg[au.dl]-}" ] && [ -n "${cfg[au.cache]-}" ]; then
    i=$(idx_of au.dl)
    if [ "$i" -ge 0 ]; then
      for o in $(opts_of "$i"); do [ "$o" = "${cfg[au.cache]}" ] && V[i]=$o; done
      v=${cfg["au.cache@service"]-}
      if [ -n "$v" ]; then v=$(svc_norm au.dl "$v"); for o in $(sopts_of "$i"); do [ "$o" = "$v" ] && VS[i]=$v; done; fi
    fi
  fi
  # extra questions that are in the config but not (yet) discovered
  for k in "${!cfg[@]}"; do
    [[ $k == x.* ]] || continue
    [ -n "${HAVE["$k"]-}" ] && continue
    dom=${k#x.}; dom=${dom%%.*}; id=${k#x."$dom".}
    catalog_has "$id" && continue
    add_item "$k" "$dom" a ask yn "$dom" "$id" "$id" ""
  done

  for ((i = 0; i < ${#K[@]}; i++)); do
    if is_split "$i"; then
      v=${cfg["${K[i]}@service"]-}
      if [ -n "$v" ]; then
        svc_v "${K[i]}" "$v"; v=$SN; sopts_v "$i"; ok=0
        for o in $SOPTS; do [ "$o" = "$v" ] && { VS[i]=$v; ok=1; }; done
        [ "$ok" = 1 ] || conf_invalid "${K[i]}@service" "${cfg["${K[i]}@service"]}"
      fi
    fi
    [ -n "${cfg["${K[i]}"]+x}" ] || continue
    v=${cfg["${K[i]}"]}
    if [ "${T[i]}" = text ]; then
      [ "${K[i]}" != ck.ignore ] || ck_find_dropped "$v"
      raw=$v
      clean_v "$v" "${K[i]}"; v=$CL
      # every branch ends with status 1 when the value is not used
      case "${K[i]}" in
        svc.every)   valid_interval "$v" && V[i]=$v ;;
        ab.cooldown) [[ $v =~ ^[0-9]{1,3}$ ]] && V[i]=$((10#$v)) ;;   # decimal: "08" is no octal error, "010" is not 8
        au.keepn)    [[ $v =~ ^[1-9][0-9]?$ ]] && V[i]=$v ;;
        nt.warnmax)  [[ $v =~ ^([1-9]|1[0-9]|20)$ ]] && V[i]=$v ;;
        nt.stale)    # a plain number is from an older config: hours
                     if [[ $v =~ ^[1-9][0-9]{0,4}$ ]]; then
                       if [ $((v % 24)) = 0 ]; then v=$((v / 24))d; else v=${v}h; fi
                     fi
                     valid_stale "$v" && V[i]=$v ;;
        svc.bootdelay) valid_stale "$v" && V[i]=$v ;;
        nt.repeat|nt.remind) valid_interval "$v" && V[i]=$v ;;
        ab.minmem)   valid_gb "$v" && V[i]=$v ;;
        ab.cpucore|ab.cputotal|up.minbat|ab.minbat) valid_pct "$v" && V[i]=$v ;;
        ab.cpuwin)   valid_win "$v" && V[i]=$v ;;
        up.hours)    valid_hwin "$v" && V[i]=$v ;;
        ab.retry)    valid_retry "$v" && V[i]=$v ;;
        ab.timeout)  valid_hours "$v" && V[i]=$v ;;
        au.keep)     # this list cannot be empty (the menu refuses it too); the old default (with .service) becomes the new one
                     if [ -n "$v" ]; then
                       read -ra words <<<"$raw"; ok=0
                       [ "$v" != "${words[*]}" ] || ok=1   # no entry was dropped
                       if [ "$v" = "$(services_keep_old_default)" ]; then v=$SERVICES_KEEP_DEFAULT; fi
                       V[i]=$v
                       [ "$ok" = 1 ]
                     else false
                     fi ;;
        # lists; ck.ignore reports its dropped entries itself (CK_DROPPED)
        *)           V[i]=$v; read -ra words <<<"$raw"; [ "${K[i]}" = ck.ignore ] || [ "$v" = "${words[*]}" ] ;;
      esac || conf_invalid "${K[i]}" "$raw"
      continue
    fi
    [ "$v" != "${V[i]}" ] || continue   # most values are the default: no subshell for them
    ok=0
    opts_v "$i"
    for o in $OPTS; do [ "$o" = "$v" ] && ok=1; done
    if [ "$ok" = 1 ]; then V[i]=$v; else conf_invalid "${K[i]}" "$v"; fi
  done
  # no au.services@service line and the manual value "ask": the service skips it too (a saved "stop" stays)
  idx_v au.services; i=$IX
  if [ "$i" -ge 0 ] && [ -z "${VS[i]-}" ] && [ "${V[i]}" = ask ]; then VS[i]=skip; fi
  return 0
}

# index of a catalog key (-1 when missing)
idx_v() { # key -> IX (-1 = no such item)
  for ((IX = 0; IX < ${#K[@]}; IX++)); do [ "${K[IX]}" != "$1" ] || return 0; done
  IX=-1
}
idx_of() { local IX; idx_v "$1"; echo "$IX"; }

# AUR master switch (General tab, one value for both modes): "no" = no AUR at all. A missing item = yes.
aur_master_v() { local IX; idx_v aur.master; if [ "$IX" -ge 0 ] && [ "${V[IX]}" = no ]; then AUM=no; else AUM=yes; fi; }
aur_master() { local AUM; aur_master_v; echo "$AUM"; }

# ============================================================ rules (runtime)
declare -A LOC=()

load_loc() { # gettext domain
  local dom=$1 mo k v
  command -v msgunfmt >/dev/null || return 0
  mo=$(find_mo "$dom"); [ -n "$mo" ] || return 0
  while IFS=$'\t' read -r k v; do
    [ -n "$k" ] && [ -n "$v" ] && LOC["$dom|$k"]+="${LOC["$dom|$k"]:+$SEP}$v"
  done < <(msgunfmt "$mo" 2>/dev/null | awk -v mode=map "$MSG_AWK")
}

trim_trailing() { local s=$1; printf '%s' "${s%"${s##*[![:space:]]}"}"; }

# every text (English + translation of the active locale) that identifies item $1
item_texts() {
  local i=$1 id base alt k
  # opt and text items are settings of aau, not questions: no question texts, no rules
  # (text items are settings: several share the id "aau setting")
  case "${T[i]}" in opt|text) return 0 ;; esac
  local -a alts=()
  while IFS= read -r id; do
    [ -n "$id" ] || continue
    if [ "${T[i]}" = list ]; then
      base=${id%%(*}; base=$(trim_trailing "$base"); echo "$base"
      for k in "${!LOC[@]}"; do
        [ "${k%%|*}" = "${DOM[i]}" ] || continue
        [[ ${k#*|} == "$id"* ]] || continue
        IFS=$SEP read -ra alts <<<"${LOC[$k]}"
        for alt in "${alts[@]}"; do
          alt=${alt%%(*}; alt=$(trim_trailing "$alt")
          [ -n "$alt" ] && echo "$alt"
        done
      done
    else
      echo "$id"
      alts=()
      IFS=$SEP read -ra alts <<<"${LOC["${DOM[i]}|$id"]-}"
      for alt in "${alts[@]}"; do
        [ -n "$alt" ] && echo "$alt"
      done
    fi
  done < <(printf '%s\n' "${IDS[i]//;;/$'\n'}")
}

# regex for one item. A yes/no question must start the line (or follow "::") and END with its
# [Y/n]-style bracket (paru writes a colon after it), so a longer, different question that contains or ends with the text does not match.
item_regex() {
  local i=$1 t re
  local -a parts=()
  while IFS= read -r t; do
    [ -n "$t" ] && parts+=("$(to_re "$t")")
  done < <(item_texts "$i")

  if [ "${#parts[@]}" -eq 0 ]; then printf '\\x01never\\x01'; return; fi
  re=$(IFS='|'; echo "${parts[*]}")
  if [ "${T[i]}" = list ]; then printf '(?:%s)[^\\r\\n]*:' "$re"
  else printf '(?:^|::)\\s*(?:%s)\\s*\\[[A-Za-z]/[A-Za-z]\\](?::|：)?\\s*$' "$re"; fi
}

# ---- list helpers
# entries of ck.ignore that clean_list does not keep (a typo, a space after a comma) -> CK_DROPPED
CK_DROPPED=""
ck_find_dropped() { # value
  local t a=()
  CK_DROPPED=""
  read -ra a <<<"$1"
  for t in ${a[@]+"${a[@]}"}; do
    [ -n "$(clean_list "$t" ck.ignore)" ] || CK_DROPPED+="${CK_DROPPED:+ }${t//[[:cntrl:]]/?}"
  done
  return 0
}
ck_dropped_text() {
  printf "'Packages' (skipped checks): ignored invalid entries: %s (use name or name:atoll,vaur,scan without spaces; saving in aau --config removes them)" "$CK_DROPPED"
}

# keep only safe tokens (names and globs) of a space-separated list
# $2 = the option key: only ck.ignore may carry the ":checks" suffix
clean_v() {
  local re='^[]A-Za-z0-9@._+*?[-]+$' t n out="" a=()
  read -ra a <<<"$1"
  for t in "${a[@]}"; do
    if [ "${2:-}" = ab.pkgs ]; then   # exact names with an optional mode, no patterns
      [[ $t =~ $AB_PKG_RE ]] && out+="${out:+ }$t"
      continue
    fi
    n=$t
    [ "${2:-}" = ck.ignore ] && [[ $n =~ $CK_SUFFIX_RE ]] && n=${n%:*}
    [[ $n =~ $re ]] && out+="${out:+ }$t"
  done
  CL=$out
}
clean_list() { local CL; clean_v "$@"; printf '%s' "$CL"; }

# ---- intervals (used by the config, the agent and aau --install)
# 30 / 90s / 15m / 2h / 1d -> seconds (status 1 when invalid)
parse_interval() {
  local v=$1 n u=s
  case "$v" in ''|*[!0-9smhd]*) return 1 ;; esac
  case "$v" in
    *[0-9]) n=$v ;;
    *) n=${v%?}; u=${v: -1} ;;
  esac
  case "$n" in ''|*[!0-9]*) return 1 ;; esac
  case "$u" in
    s) echo $((10#$n)) ;;
    m) echo $((10#$n * 60)) ;;
    h) echo $((10#$n * 3600)) ;;
    d) echo $((10#$n * 86400)) ;;
  esac
}

# stale alert: 0 (off) or an interval with a unit
valid_stale() { [ "$1" = 0 ] || { [[ $1 == *[smhd] ]] && valid_interval "$1"; }; }

# valid interval: 90s / 30m / 2h / 1d, at least 60 seconds
valid_interval() {
  local s
  [ -n "$1" ] && [ "${#1}" -le 6 ] || return 1
  s=$(parse_interval "$1") || return 1
  [ "$s" -ge 60 ]
}

# numbers of the auto-build "when to build" settings (plain decimal, no leading zero)
valid_gb()    { [[ $1 =~ ^([0-9]|[1-9][0-9]|1[01][0-9]|12[0-8])$ ]]; }   # 0-128
valid_pct()   { [[ $1 =~ ^(100|[1-9]?[0-9])$ ]]; }                         # 0-100
valid_win()   { [[ $1 =~ ^([1-9]|[1-5][0-9]|60)$ ]]; }                     # 1-60
valid_retry() { [[ $1 =~ ^[1-9][0-9]{0,2}$ ]]; }                           # 1-999
# hours of the day the service may start a round in: "0" (any) or FROM-TO, FROM 0-23, TO 1-24, not equal
valid_hwin() {
  [ "$1" = 0 ] && return 0
  [[ $1 =~ ^(1?[0-9]|2[0-3])-(1?[0-9]|2[0-4])$ ]] || return 1
  [ "${BASH_REMATCH[1]}" != "${BASH_REMATCH[2]}" ] && [ "${BASH_REMATCH[2]}" != 0 ]
}
# rc 0 = hour $1 (00-23) is inside the window $2 (an invalid window never holds anything back)
hwin_open() {
  local h=$((10#$1)) a b
  [ "$2" != 0 ] && valid_hwin "$2" || return 0
  a=${2%-*}; b=${2#*-}
  if [ "$a" -lt "$b" ]; then [ "$h" -ge "$a" ] && [ "$h" -lt "$b" ]
  else [ "$h" -ge "$a" ] || [ "$h" -lt "$b" ]; fi
}
valid_hours() { [[ $1 =~ ^([1-9]|1[0-9]|2[0-4])$ ]]; }                  # 1-24

# ---- the recipe facts of strict mode (the service decides by them; aau-config asks about a review by them)
# Measure tracked working-tree files without sourcing the recipe or using file filters.
# After prepare(), makepkg can rewrite the literal pkgver/pkgrel assignments of a VCS recipe.
# Accept only that exact rewrite, using the original bytes from the previously checked commit.
read -r -d '' AB_RECIPE_PY <<'PYEOF'
import hashlib, os, re, stat, subprocess, sys

os.chdir(sys.argv[1])
commit = sys.argv[2]

def git(*args):
    return subprocess.check_output(["git", "--no-optional-locks", *args])

entries = {}
for entry in git("ls-tree", "-rz", "--full-tree", "HEAD").split(b"\0")[:-1]:
    metadata, name = entry.split(b"\t", 1)
    mode, kind, oid = metadata.split()
    if name in entries or kind != b"blob" or mode not in (b"100644", b"100755"):
        sys.exit(1)
    entries[name] = (mode, oid)
if not {b"PKGBUILD", b".SRCINFO"} <= entries.keys():
    sys.exit(1)
if not commit and git("ls-files", "--others", "-z"):
    sys.exit(1)

SUMS = rb"(?:md5|sha1|sha224|sha256|sha384|sha512|b2)sums(?:_[a-z0-9_]+)?"
HEX = rb"[0-9a-f]{32,128}"

# Extra facts that let strict mode pass a plain version bump. Only literal assignments are masked, the recipe is
# never run; anything else that differs still needs a review. A new pkgver may come with new checksums.
# None = this recipe cannot be judged that way.
def masked(pkgbuild, srcinfo):
    ver = re.findall(rb"(?m)^pkgver=([A-Za-z0-9._+~]+)$", pkgbuild)
    rel = re.findall(rb"(?m)^pkgrel=([0-9]+(?:\.[0-9]+)?)$", pkgbuild)
    # one assignment each: a second one (not literal) would be masked with it
    if (len(ver) != 1 or len(rel) != 1 or not re.search(rb"[0-9]", ver[0])
            or len(re.findall(rb"(?m)^pkg(?:ver|rel)=", pkgbuild)) != 2):
        return None
    ver, rel = ver[0], rel[0]
    if re.findall(rb"(?m)^\tpkgver = (.*)$", srcinfo) != [ver] or re.findall(rb"(?m)^\tpkgrel = (.*)$", srcinfo) != [rel]:
        return None
    sums = []

    def value(v):
        sums.append(v)
        return b"\0H"

    def array(m):
        tokens = []
        for t in m[2].split():
            if re.fullmatch(rb"""'(%s|SKIP)'|"(%s|SKIP)"|%s|SKIP""" % (HEX, HEX, HEX), t):
                t = re.sub(HEX, lambda h: value(h[0]), t)
            else:
                return m[0]
            tokens.append(t)
        return m[1] + b"=(" + b" ".join(tokens) + b")"

    build = re.sub(rb"(?m)^pkgver=.*$", b"pkgver=\0V", pkgbuild)
    build = re.sub(rb"(?m)^pkgrel=.*$", b"pkgrel=\0R", build)
    build = re.sub(rb"(?m)^(" + SUMS + rb")=\(([^()]*)\)$", array, build)
    lines = []
    for line in srcinfo.split(b"\n"):
        m = re.fullmatch(rb"(\t?)([a-z0-9_]+) = (.*)", line)
        if m:
            key, text = m[2], m[3]
            if key == b"pkgver":
                text = b"\0V"
            elif key == b"pkgrel":
                text = b"\0R"
            elif re.fullmatch(SUMS, key) and re.fullmatch(HEX, text):
                text = value(text)
            elif re.match(rb"(source|noextract)(_|$)", key):
                text = re.sub(rb"(?<![0-9])" + re.escape(ver) + rb"(?![0-9])", b"\0V", text)
            elif re.match(rb"(provides|conflicts|replaces|(make|check|opt)?depends)(_|$)", key):
                text = re.sub(rb"([<>]?=)" + re.escape(ver) + rb"(-" + re.escape(rel) + rb")?$", b"\\1\0V", text)
            line = m[1] + key + b" = " + text
        lines.append(line)
    return ver, {"PKGBUILD": build, ".SRCINFO": b"\n".join(lines)}, b"\n".join(sums)

object_format = git("rev-parse", "--show-object-format").decode().strip()
texts = {}
print("z:recipe-static-v1")
for name, (git_mode, oid) in sorted(entries.items()):
    if not re.fullmatch(rb"[A-Za-z0-9@._+/-]+", name):
        sys.exit(1)
    if any(part in (b"", b".", b"..") for part in name.split(b"/")) or os.path.realpath(name) != os.path.abspath(name):
        sys.exit(1)
    with os.fdopen(os.open(name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK), "rb") as file:
        info = os.fstat(file.fileno())
        mode = info.st_mode
        if not stat.S_ISREG(mode) or bool(mode & stat.S_IXUSR) != (git_mode == b"100755"):
            sys.exit(1)
        blob = hashlib.new(object_format)
        digest = hashlib.sha256()
        if name == b"PKGBUILD":
            contents = file.read(262145)
            if len(contents) > 262144 or b"\0" in contents:
                sys.exit(1)
            if commit and commit != "prepared":
                original = git("show", commit + ":PKGBUILD")
                if contents != original:
                    version = re.findall(rb"(?m)^pkgver=([A-Za-z0-9._+~]+)$", contents)
                    if len(version) != 1:
                        sys.exit(1)
                    expected, nv = re.subn(rb"(?m)^pkgver=[^ \n]*$", b"pkgver=" + version[0], original)
                    expected, nr = re.subn(rb"(?m)^pkgrel=[^ \n]*$", b"pkgrel=1", expected)
                    if not expected.endswith(b"\n"):
                        expected += b"\n"
                    if nv != 1 or nr != 1 or expected != contents:
                        sys.exit(1)
                contents = original
            texts[name] = contents
            blob.update(f"blob {len(contents)}\0".encode())
            blob.update(contents)
            digest.update(contents)
        else:
            blob.update(f"blob {info.st_size}\0".encode())
            for block in iter(lambda: file.read(65536), b""):
                if name == b".SRCINFO" and len(texts.get(name, b"")) <= 1048576:
                    texts[name] = texts.get(name, b"") + block
                blob.update(block)
                digest.update(block)
    if blob.hexdigest().encode() != oid:
        sys.exit(1)
    path = name.decode("ascii")
    print(f"p:{path}:{digest.hexdigest()}")
    print(f"q:{path}:{stat.S_IMODE(mode):04o}")

result = masked(texts.get(b"PKGBUILD", b""), texts.get(b".SRCINFO", b""))
if result:
    ver, files, sums = result
    print("n:" + ver.decode("ascii"))
    for path, text in files.items():
        print(f"w:{path}:{hashlib.sha256(text).hexdigest()}")
    print("k:" + hashlib.sha256(sums).hexdigest())
PYEOF

# exactly the same files and modes
ab_recipe_same() { # facts facts
  local old new
  old=$(grep -E '^[pq]:' <<<"$1" | LC_ALL=C sort)
  new=$(grep -E '^[pq]:' <<<"$2" | LC_ALL=C sort)
  [ -n "$old" ] && [ "$old" = "$new" ]
}

# the same recipe except for a version bump (see masked() in AB_RECIPE_PY)
ab_recipe_bump() { # accepted new
  local re='^(q:|w:|p:)' own='^p:(PKGBUILD|\.SRCINFO):' old new
  old=$(grep -E "$re" <<<"$1" | grep -Ev "$own" | LC_ALL=C sort)
  new=$(grep -E "$re" <<<"$2" | grep -Ev "$own" | LC_ALL=C sort)
  grep -q '^w:' <<<"$old" && [ "$old" = "$new" ] || return 1
  # new checksums come only with a new pkgver
  [ "$(grep '^n:' <<<"$1")" != "$(grep '^n:' <<<"$2")" ] || [ "$(grep '^k:' <<<"$1")" = "$(grep '^k:' <<<"$2")" ]
}
