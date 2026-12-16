set -u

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

# as root never trust the caller's PATH ("sudo env PATH=$PATH aau" would hand root your ~/.local/bin)
[ "$(id -u)" = 0 ] && export PATH=/usr/local/sbin:/usr/local/bin:/usr/bin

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

# pause of the automatic updates (set from the tray): one epoch in a file of yours. A past value = when the last
# pause ended. A value further than PAUSE_MAX ahead is ignored: nothing running as you can pause for ever.
PAUSE_MAX=604800
pause_end() { # prints the stored epoch, or nothing
  local f=${AAU_PAUSE_FILE:-$HOME/.local/state/aau/pause-until} v=""
  [ -f "$f" ] && [ -r "$f" ] || return 0
  read -r v < "$f" || true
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
CONFIG_VERSION=5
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
svc.enable|service|b|yes|opt|aau|aau setting|Automatic updates|aau-agent.service (as you) starts aau-run.service (as root, one update run per round) in the background and notifies you. yes = enabled and running, no = stopped and disabled. Applied when you save (w), needs sudo; if it is not installed yet, yes installs it. This shows the real systemd state and is not stored in the config file.
svc.every|service|b|1h|text|aau|aau setting|Check for updates every|How often the background service looks for updates: 90s, 30m, 2h, 1d (at least 60s). Left/right cycle common values, Enter types any. Every round reads this from the root-owned config, so a change applies within about 30 s after saving, no restart needed.
opt.summary|display|b|no|opt|aau|aau setting|Repeat warnings and errors at the end|When the update finishes, aau lists every warning and error it saw (==> ERROR/WARNING lines and pacman's error:) once more, so they do not scroll away. The summary appears only when there is something to report; with no warnings or errors nothing extra is printed. "no" never shows it. AAU_SUMMARY=1 aau overrides this for one run.
opt.squeeze|display|b|yes|opt|aau|aau setting|Hide empty lines in output|Removes empty lines from the output of the programs, so the update takes less screen. "no" keeps them. AAU_SQUEEZE=0 aau overrides this for one run.
ck.atoll|check|b|no|opt|aau|aau setting|Check packages still exist (Atoll)|Before every update the built-in AUR check asks the Atoll AUR mirror whether each installed AUR / chaotic-aur package still exists there and has content (needs curl, jq, git). no = this part is skipped. Off by default: turn it on together with the AUR or chaotic-aur packages you use. Kept in /etc/aau, so nothing running as you can switch it off.
ck.scan|check|b|no|opt|aau|aau setting|Security scan of AUR packages|Before every update the same packages are scanned with aur-scan. A finding holds back the chaotic-aur package and skips AUR in that run. no = no scan at all. Off by default: turn it on together with the AUR or chaotic-aur packages you use. Needs aur-scan installed; without it the scan is skipped with a warning.
ck.chaotic|check|b|no|opt|aau|aau setting|Also check chaotic-aur packages|Packages installed from chaotic-aur are checked (Atoll mirror + aur-scan) together with the AUR ones, and one that fails is held back from the update. no = chaotic-aur packages are not checked and never held back by the check (they are prebuilt binaries, not built from a PKGBUILD on your machine). AUR packages are still checked. Off by default: turn it on if you have chaotic-aur packages installed.
opt.hm|update|b|yes|opt|aau|aau setting|Turn off bad mirrors while updating|Before pacman installs updates, aau runs aau-hm (the CachyOS / Arch Linux mirror health check): unhealthy mirrors are switched off with #UH# in /etc/pacman.d, and right after pacman finishes they are switched on again (hm --clean). Only mirrors that are already in your lists are toggled, none is ever added. It runs as root from the root-owned copy /usr/lib/aau/aau-hm and needs curl and jq. If hm itself fails the update is not started. What happens when it finds no healthy mirror, leaves lists unchanged or cannot get the mirror status is set by the three options below (separately for the service and for manual runs). aau works with the original hm: it cannot tell which repositories are affected, so these options apply whenever hm reports the problem, also when no update from the affected repository is pending.
hm.partial|update|b|warn|opt|aau|aau setting|If some mirror lists can't be fixed|hm could not make some mirror lists safe (for example the znver4 list has no healthy server) and left them exactly as they were; the other lists were updated (hm exit 2). pacman usually copes with an old list: it tries the next server. go = go on. warn = go on and record a warning (history, notification). ask = you decide (the service stops and notifies you, like stop). stop = the update is not started. Manual runs and the service have separate values. Recommended: warn.
hm.none|update|b|ask|opt|aau|aau setting|If no working mirror is found|hm found no healthy server for any list it checks, so none of them could be updated (nothing was changed). pacman may still work with the old lists, but a server that is out of sync can bring an old database or mixed versions. go / warn / ask / stop as for the option above. Recommended: ask in manual runs, stop in the service.
hm.api|update|b|warn|opt|aau|aau setting|If mirrors can't be checked|The mirror status of the CachyOS or Arch Linux site could not be downloaded (outage, network not up yet after a wake-up), so the lists that depend on it were left unchanged (hm exit 3). go / warn / ask / stop as for the options above. Recommended: warn.
ck.ignore|check|b||text|aau|aau setting|Packages not to check|Packages the built-in AUR check (aurck) skips: they are not checked against the Atoll AUR mirror (does the package still exist there?) and not scanned with aur-scan. Names separated by spaces, globs allowed (foo-git lib32-*). Kept here in /etc/aau, so nothing running as you can switch the scan off. With AUR auto-build on, the scan is skipped for them there too; its other gates still apply.
aur.master|aur|b|no|opt|aau|aau setting|Use AUR at all|Master switch for everything AUR, one value for both modes (the service and manual runs). yes = AUR is available; "Include AUR packages" (Manual and Automatic tab) then decides per mode. no = there is no AUR at all: no paru, no auto-build, no AUR check, no "AUR updates waiting" notice, and every AUR entry disappears from this menu (the values stay in the config). chaotic-aur packages are a separate source: they are still checked (see the package check group). Off by default: turn it on if you use AUR packages.
aur.enable|aur|b|yes|opt|aau|aau setting|Include AUR packages|Whether AUR is used in this mode. It counts only while "Use AUR at all" (General tab) is yes. yes = manual runs update AUR packages with paru (with your review); the service checks the AUR packages, reports "N AUR updates waiting" and, if you enable it below, builds the allowlisted ones itself. no = AUR is skipped in this mode: no paru (manual), no AUR check, no notice and no auto-build (service), and the AUR entries of this mode leave the menu (the values stay in the config). Manual runs and the service have separate values: for example AUR on in manual runs and off in the service. Recommended: yes.
ab.enable|aur|b|no|opt|aau|aau setting|Build AUR updates automatically|The service builds AUR updates of the packages in the allowlist itself, as the unprivileged user aau-build (no network while compiling), and installs them as root. YOU DO NOT REVIEW THEM. Refused on: new maintainer, new source host, new or changed .install, cooldown, aur-scan finding. Manual runs still use paru. A package whose build needs missing dependencies is skipped unless "Install what a build needs" = yes.
ab.allow|aur|b||text|aau|aau setting|Packages to build|Installed AUR packages (names, globs allowed: foo bar-*) the service may build by itself. Only updates of installed packages, never new ones; VCS packages (-git, -svn...) are skipped. A baseline is recorded while a package is up to date, so a package that is outdated now needs one manual update first (aau; for a -git package that paru does not track: paru -S name).
ab.cooldown|aur|b|3|text|aau|aau setting|Wait before building (days)|Days to wait after the newest commit of an AUR package before the service builds it: time for others to notice a bad update. 0 = no wait. Recommended: 3.
ab.vcs|aur|b||text|aau|aau setting|-git packages to build|Installed -git AUR packages (names, globs allowed) the service may build by itself when the upstream repository has a newer HEAD. WEAKER than the normal allowlist: the code comes straight from the upstream HEAD and nobody reviews it (the scan and the baseline cover only the PKGBUILD). The cooldown counts from the newest upstream commit. Only git sources over https; the installed version must contain the commit hash. List only projects you trust.
ab.deps|aur|b|no|opt|aau|aau setting|Install what a build needs|Before it builds, the service installs the repository packages (depends, makedepends, checkdepends) that an allowlisted AUR package needs and that are missing: pacman -S --asdeps, as root. Without this a package with a missing dependency is NOT built: it is skipped and reported (the build would fail anyway). The names come from the PKGBUILD that the auto-build gates accepted, so this lets that file pull extra repository packages in unreviewed. AUR dependencies are never installed by the service. Make dependencies stay installed and show up as orphans until you remove them. They are installed only when the system is fully upgraded (right after this run's update, or with nothing pending); otherwise the build waits. Recommended: no, unless a package you listed needs it.
au.update|update|b|yes|yn|Arch-Update|Proceed with update?|Start the update|aau lists the available updates and, in a manual run, asks whether to go on: "yes" continues at once, "ask" lets you type the answer. The service never asks: it always goes on (to hold it back, switch the service off). The real safety question comes later from pacman ("Install updates"), where you see all package names and sizes.
au.news|update|b|ask|list|Arch-Update|Select the news to read|Arch Linux news before updating|Shown only when there is Arch Linux news you have not seen yet. Some news require manual steps before an update, so reading them is wise. "ask": you type numbers (0 = all) or just Enter to go on. "skip": aau presses Enter, so you read nothing (the news count as seen). The service has its own value on the Automatic tab: "stop" (default) stops and notifies you, "skip" reads nothing and lets the update go on.
au.services|update|b|ask|list|Arch-Update|Select the service(s) to restart|Restart services after update|Shown when updated packages left running services on old code (their process still uses deleted files). "ask": you type numbers (0 = all) or Enter to restart nothing. "skip": nothing is restarted (the service lists them in its notification). "all": restarts every one of them, also the display manager, login and network services, which can log you out or cut the connection: fine when you sit at the computer, dangerous in the background service. "smart": uses the protected and allowed service lists in General. A skipped service stays on the "still running old code" list. In the service "stop" stops the whole run at this question and notifies you (the cleanup steps after it are skipped).
au.keep|update|b||text|aau|aau setting|Never restart these|Used only when a restart setting is smart: every service on old code is restarted except the ones listed here (and exceptions win over this list). The built-in list covers display, login, network, Bluetooth and other services. Names with or without .service, wildcards * ? [0-9] allowed (docker* user@*). A pattern must match the whole name.
au.allow|update|b||text|aau|aau setting|Always restart these|Services listed here are restarted even when the protected list matches them. Empty = no exceptions. Names or wildcards. A lone * restarts everything, also the display manager, which can log you out.
au.orphans|cleanup|b|ask|yn|Arch-Update|Would you like to remove this orphan package (and its potential dependencies) now?;;Would you like to remove these orphan packages (and their potential dependencies) now?|Remove packages nothing needs|Orphans are packages installed as dependencies that nothing needs any more. "ask": you decide each time (recommended). "no" always keeps them, "yes" always removes them together with their dependencies. pacman then asks its own confirmation (see "Let pacman remove packages"). Service: notify (recommended) leaves them and only reminds you in the report, no leaves them silently (no status, no reminder), yes removes them. The service never stops on orphans.
au.cache|cleanup|b|yes|yn|Arch-Update|Would you like to remove it from the cache now?;;Would you like to remove them from the cache now?|Delete old downloaded packages|Deletes old and uninstalled package files from pacman's cache to free disk space (paccache): of every installed package the newest N versions stay (N = "Package versions kept on disk", 3 by default), packages that are no longer installed are removed completely. Safe in normal use; you only lose the ability to downgrade to the versions that are removed. The leftovers of interrupted downloads are a separate option (Delete unfinished downloads).
au.keepn|cleanup|b|3|text|aau|aau setting|Package versions kept on disk|How many versions of every installed package "Delete old downloaded packages" leaves in pacman's cache (paccache -k). 3 = the installed one and the two before it, so you can downgrade. 1 = only the installed version: no downgrade from the cache, and aau --rollback / the u key in aau-logs need the old files. A number from 1 to 99. One value for both modes (General tab); it counts only while "Delete old downloaded packages" is on.
au.dl|cleanup|b|yes|yn|aau|Would you like to remove this stale download directory now?;;Would you like to remove these stale download directories now?|Delete unfinished downloads|Interrupted downloads leave download-XXXXXX directories (with .part files) in pacman's cache, and paccache never touches them. This removes the ones older than 24 h (AAU_DL_STALE_MIN), and only while no package manager is running. Independent of "Delete old downloaded packages". Safe: they only hold unfinished downloads.
au.reboot|update|b|no|yn|Arch-Update|Would you like to reboot now?|Reboot after kernel update|Shown when the running kernel was replaced (its /usr/lib/modules directory is gone) and a reboot is needed to use the new one. Manual runs: "no" never reboots by itself (recommended), "yes" reboots right away, "ask" asks you. Service: "warn" only notifies you that a reboot is needed (recommended). "yes" lets the service restart the computer: if someone is logged in it shows a notification with the buttons Restart now / Postpone / Cancel and restarts after 60 s without a reaction (closing the notification = postpone, Cancel = no restart for this kernel); if nobody is logged in it restarts at once; if the notification with buttons cannot be shown it does NOT restart and only notifies you. A scheduled restart can be stopped with: systemctl stop aau-reboot.timer.
au.pacnew|cleanup|b|yes|yn|Arch-Update|Would you like to process this file now?;;Would you like to process these files now?|Handle .pacnew / .pacsave files|Config files that updates left next to your edited versions. Manual runs: "yes" (recommended) = aau answers yes and gives you the keyboard at once for the interactive pacdiff merge tool (Ctrl-] = back to automatic mode). "ask" = you type the yes yourself, then you keep the keyboard for pacdiff. "no" = skip pacnew files. Automatic tab: the service cannot merge files. "notify" (recommended) skips them and the run goes on, and the notification says that .pacnew files are waiting (run aau to merge them). "no" skips them silently: no status, no reminder. "stop" ends the run with a needs-you alert until you do.
au.flatpak|cleanup|b|ask|yn|Arch-Update|Would you like to remove this Flatpak unused package now?;;Would you like to remove these Flatpak unused packages now?|Remove unused Flatpak runtimes|Only shown when Flatpak is installed and has runtimes nothing uses. "ask": you decide each time (recommended). "no" always keeps them, "yes" always removes them and frees the disk space.
fp.update|update|b|yes|opt|aau|aau setting|Update Flatpak apps|The agent and manual runs run "flatpak update -y" as you when Flatpak updates are available. no = Flatpak updates are neither listed nor installed by aau (unused runtimes are still handled by "Remove unused Flatpak packages").
pm.install|update|b|yes|yn|pacman|Proceed with installation?|Install updates|pacman's own confirmation, shown together with the full list of packages, versions and sizes. When you run aau yourself this is the one question worth answering every time: "ask" = you type the answer. "yes" installs without asking. Default "yes": the service installs on its own; with its service value "stop" it stops and notifies you.
pm.pgp|questions|b|ask|yn|pacman|Import PGP key %s, "%s"?;;Import PGP key %s?|Trust a new signing key|A key needed to verify packages is missing. Import it only if you trust the source: a wrong key lets attackers sign malicious packages. Recommended: ask. Set yes/no only if you accept that the service answers it unattended.
pm.replace|questions|b|ask|yn|pacman|Replace %s with %s/%s?|Let a package replace another|A repository package replaces one you have installed (renamed or merged package). Usually fine, but it changes what is installed, so check the names. Recommended: ask.
pm.remove|questions|b|ask|yn|pacman|Do you want to remove these packages?|Let pacman remove packages|pacman asks "Do you want to remove these packages?" before it uninstalls anything. It comes right after "Remove packages nothing needs": aau asks first, then pacman asks again. yes = pacman may uninstall without asking (set automatically when orphans = yes). no = removal refused, nothing is uninstalled. ask = you answer. This rule answers every such pacman question, so keep ask unless orphans = yes.
pm.delete|questions|b|ask|yn|pacman|Do you want to delete it?|Delete a damaged file|pacman reports that a file is corrupted (the question shows the file name and the reason in brackets) and asks whether to delete it. It does not appear in a normal update, so it is not related to orphan removal. "ask": you decide each time (recommended). "yes" always deletes the file, "no" keeps it. Set yes/no only if you accept that the service answers it unattended.
pm.provider|questions|b|ask|list|pacman|Enter a number|Pick between alternative packages|Several packages provide the same thing (for example alternative libraries). Type the number of the one you want, or just Enter for the default (usually 1). "skip": aau presses Enter, i.e. takes the default.
pr.review|aur|b|yes|yn|paru|Proceed to review?|Read AUR build files first|paru shows the PKGBUILD and diffs before building: the main AUR security check. Manual runs only: the service builds nothing through paru (what auto-build does not cover is reported as waiting). yes = you answer and read it in the pager (Ctrl-] = back). yy = no pager, accepted automatically. no = aborts the upgrade.
pr.accept|aur|b|ask|yn|paru|Accept changes?|Accept reviewed files and build|After the review, paru asks whether to accept the PKGBUILD and diffs and go on to build the package. This is the final go/no-go for the AUR package, so "ask" is recommended: you type the answer and aau then returns to automatic mode. "yes" accepts at once, "no" declines. In the menu it follows "Read AUR build files first" automatically: yy -> yes, no -> no (the review aborts the upgrade anyway), yes -> ask.
pm.download|pacman|a|ask|yn|pacman|Proceed with download?|Download packages|Asked when packages are only downloaded, not installed. Rarely seen. Recommended: ask.
pm.ignore|pacman|a|ask|yn|pacman|%s is in IgnorePkg/IgnoreGroup. Install anyway?|Update a package you excluded|You told pacman to ignore this package in pacman.conf, yet an update wants it. "yes" overrides your own rule. Recommended: ask. Set yes/no only if you accept that the service answers it unattended.
pm.skip|pacman|a|ask|yn|pacman|Do you want to skip the above package for this upgrade?;;Do you want to skip the above packages for this upgrade?|Skip packages that can't update|Shown with a list of packages that cannot be upgraded safely right now (for example missing dependencies). "yes" leaves them out of this upgrade. Recommended: ask.
pm.hold|pacman|a|ask|yn|pacman|HoldPkg was found in target list. Do you want to continue?|Remove a system-critical package|A package listed in HoldPkg (system-critical) would be removed. Answering yes can break the system. Recommended: ask. Set yes/no only if you accept that the service answers it unattended.
pm.cacheall|pacman|a|ask|yn|pacman|Do you want to remove ALL files from cache?|Delete all downloaded packages|From "pacman -Sc/-Scc". Deletes every cached package file. aau does not ask this itself. Recommended: ask.
pm.cacheother|pacman|a|ask|yn|pacman|Do you want to remove all other packages from cache?|Delete downloads of removed packages|From "pacman -Sc". Removes cached files of packages that are not installed. Recommended: ask.
pm.unusedrepo|pacman|a|ask|yn|pacman|Do you want to remove unused repositories?|Delete data of unused repositories|From "pacman -Sc". Removes sync databases of repositories no longer in pacman.conf. Recommended: ask.
pm.conflict|pacman|a|ask|yn|pacman|%s and %s are in conflict. Remove %s?;;%s and %s are in conflict (%s). Remove %s?|Remove a conflicting package|Two packages cannot be installed together, and pacman asks whether to remove one of them to make room for the other. Answering yes removes an installed package, so check the names. Recommended: ask. Set yes/no only if you accept that the service answers it unattended.
pr.cacheall|paru (AUR)|a|ask|yn|paru|Do you want to clean ALL AUR packages from cache?|AUR: delete the whole cache|From "paru -Sc/-Scc". Deletes every built AUR package kept in paru's cache, so you cannot reinstall or downgrade from it without rebuilding. aau does not run paru -Sc itself. Recommended: ask.
pr.cacheother|paru (AUR)|a|ask|yn|paru|Do you want to clean all other AUR packages from cache?;;Do you want to remove all other AUR packages from cache?|AUR: delete cache of removed packages|From "paru -Sc". Removes cached AUR packages that are no longer installed; installed ones stay. aau does not run it itself. Recommended: ask.
pr.untracked|paru (AUR)|a|ask|yn|paru|Do you want to remove ALL untracked AUR files?|AUR: delete build leftovers|From "paru -Sc/-Scc". Deletes files in paru's clone directory that git does not track (build leftovers, downloaded sources). Harmless, but the next build downloads them again. aau does not run it itself. Recommended: ask.
pr.removemake|paru (AUR)|a|ask|yn|paru|Remove make dependencies after install?|AUR: remove build-only tools|After building an AUR package paru asks whether to uninstall packages that were needed only for the build. yes = tidy system, no = faster next build. Manual runs only: the service never builds AUR. Recommended: ask.
pr.diffs|paru (AUR)|a|ask|yn|paru|Do you want to remove all saved diffs?|AUR: delete review history|From "paru -Sc/-Scc". Deletes the PKGBUILD history paru keeps for reviews; the next review of a package then shows the whole file instead of only what changed. Harmless, but reviewing gets harder. aau does not run it itself. Recommended: ask.
pr.removal|paru (AUR)|a|ask|yn|paru|Proceed with removal?|AUR: confirm package removal|paru asks before it uninstalls packages (for example make dependencies it installed only for a build, or an explicit paru -R). Check the names it lists above. Manual runs only: the service never builds AUR. Recommended: ask.
pr.buildanyway|paru (AUR)|a|ask|yn|paru|Would you like to try build them anyway?|AUR: build despite errors|paru asks this when some packages could not be prepared or built (missing dependencies, failed download or an earlier build error) and offers to try the build anyway. yes can waste a long build or leave a half-updated AUR set, so read the error above first. Manual runs only. Recommended: ask.
desk.aau|desktop|b|yes|opt|aau|aau setting|Menu shortcut: run update|Show a launcher for running an update in the application menu. "no" hides only the launcher (a hidden entry in /usr/local/share/applications, the packaged file stays); aau itself remains installed.
desk.config|desktop|b|yes|opt|aau|aau setting|Menu shortcut: settings|Show AAU Config in the application menu. "no" hides only the launcher.
desk.logs|desktop|b|yes|opt|aau|aau setting|Menu shortcut: update history|Show AAU Logs in the application menu. "no" hides only the launcher.
desk.tray|desktop|b|yes|opt|aau|aau setting|Tray icon at login|Start aau-tray automatically when you sign in. This is the only autostart entry; "no" disables tray autostart.
nt.enable|notify|b|yes|opt|aau|aau setting|Show notifications|Master switch for service run reports, AUR auto-build refusals, stale-run alerts and service-run errors. no silences them all. The separate kernel-restart prompt (au.reboot = yes) is controlled by "Reboot after kernel update".
nt.level|notify|b|on|opt|aau|aau setting|How much to notify|alert = problems only (warnings, needs-you, failures, refusals, stale-run alerts); it also hides update results, reminders, reboot and restart notices. on = also update results, reminders and information. all = also notify when there is nothing to do. Each message group below can still be switched off. "After a trouble-free update" = no only matters at on and all. AAU_NOTIFY=all forces all; AAU_NOTIFY=0 silences service notifications.
nt.success|notify|b|yes|opt|aau|aau setting|After a trouble-free update|yes = a notification after every update that went fine. no = a clean update with nothing else to report stays silent. Warnings, service restarts, reboot notices, reminders, failures and needs-you alerts are still reported. Redundant at level alert, which already hides routine reports.
nt.updated|notify|b|yes|opt|aau|aau setting|List updated packages|Include the number and names of updated packages in service reports. Nothing else depends on it: reboot notices, warnings and reminders are controlled by their own options.
nt.waiting|notify|b|yes|opt|aau|aau setting|Things waiting for you|Include AUR updates waiting for review, orphans, pacnew files and packages to rebuild.
nt.reboot|notify|b|yes|opt|aau|aau setting|Reboot needed|Notify when a reboot is needed (a newer kernel is installed) or recommended (systemd, glibc, firmware or microcode were updated). Independent of the package list. Does not change the separate automatic-restart prompt.
nt.restart|notify|b|yes|opt|aau|aau setting|Restarted and outdated services|Include services restarted during the update and services still using old code.
nt.aur|notify|b|yes|opt|aau|aau setting|Notes on automatic AUR builds|Include notes about auto-build skips and AUR checks in service reports.
nt.warn|notify|b|yes|opt|aau|aau setting|Warnings and held-back packages|Include warnings, failed services, and packages held back by the AUR check.
nt.warnmax|notify|b|4|text|aau|aau setting|Most warnings per notification|Maximum number of warning lines in a service report (1-20). Further warnings are summarized.
nt.needs|notify|b|yes|opt|aau|aau setting|Update is waiting for your answer|Notify when the service stops and needs a manual answer. Turning this off can hide a stopped update.
nt.failed|notify|b|yes|opt|aau|aau setting|Notify on update failure|Notify when an update fails or aau-run.service leaves no result. Turning this off can hide a broken service.
nt.refused|notify|b|yes|opt|aau|aau setting|AUR build blocked for safety|Send the separate critical alert when an AUR auto-build refuses a package. Turning this off hides a security refusal.
nt.stale|notify|b|3d|text|aau|aau setting|No successful update for|Alert after this long without a successful service run: 1h, 1d, 3d and so on, the same scale as Repeat the same notice after (at least 60s). 0 disables the alert; the last-success time is still recorded.
nt.buttons|notify|b|yes|opt|aau|aau setting|Buttons in notifications|Show action buttons on service reports when the desktop supports them. Does not remove the buttons from the safety-critical automatic-reboot prompt.
nt.icons|notify|b|yes|opt|aau|aau setting|Icons in notifications|Show icons in service reports and alerts.
nt.pacwarn|notify|b|yes|opt|aau|aau setting|Include minor pacman warnings|Pacman's own plain "warning:" lines (not the ==> WARNING: lines of hooks) are reported like other warnings: summary, history, warnings.log, notification and exit code 2. They never stop the service. Lines about .pacnew / .pacsave files are left out: those are reported as waiting items. no = only ==> WARNING:, ==> ERROR: and error: lines count, as before. Applies to manual runs and the service.
nt.repeat|notify|b|1d|text|aau|aau setting|Repeat the same notice after|Minimum time before an identical reminder, refusal or service error is repeated: 1h, 6h, 1d (at least 60s).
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
SERVICES_KEEP_DEFAULT="display-manager.service gdm.service sddm.service lightdm.service greetd.service ly.service lxdm.service systemd-logind.service user@*.service user-runtime-dir@*.service getty@*.service serial-getty@*.service NetworkManager.service systemd-networkd.service systemd-resolved.service wpa_supplicant*.service iwd.service dbus*.service polkit.service systemd-udevd.service systemd-journald.service docker.service containerd.service libvirtd.service virtqemud.service sshd.service bluetooth.service tailscaled.service openvpn*.service aau-*.service"

# hold (keyboard stays yours) only makes sense where a pager/diff opens after the answer
HOLD_KEYS=" pr.review "

# options with a separate value for the background service (line "<value><TAB><key>@service" in the config).
# No such line = the service answers like a manual run.
SPLIT_KEYS=" au.news pm.install au.pacnew au.orphans au.services au.flatpak au.reboot pm.pgp pm.replace pm.remove pm.delete pm.provider au.cache au.dl fp.update aur.enable hm.partial hm.none hm.api "
is_split() { [[ $SPLIT_KEYS == *" ${K[$1]} "* ]]; }

# the service value of a split question: what a manual run calls "ask" is "stop" there (the run stops and
# notifies you). au.pacnew: yes and ask both stop the service (pacdiff needs you), so only stop / no exist.
svc_norm() { # key value
  case "$1:$2" in
    au.reboot:yes) echo yes; return ;;
    au.reboot:*)   echo warn; return ;;
    pm.install:no) echo stop; return ;;
    au.orphans:ask|au.orphans:stop) echo notify; return ;;
  esac
  case "$2" in
    ask) echo stop ;;
    yes) if [ "$1" = au.pacnew ]; then echo stop; else echo yes; fi ;;
    *)   echo "$2" ;;
  esac
}

# the service value of a split question that has no line of its own: what a fresh config should get
# (au.pacnew: the service cannot merge files, so the recommended value is notify, not stop)
svc_default() { # key manual-value
  case "$1:$2" in
    au.pacnew:no) echo no ;;
    au.pacnew:*)  echo notify ;;
    *)            svc_norm "$1" "$2" ;;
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
sopts_of() {
  local o out=""
  if [ "${K[$1]}" = au.pacnew ]; then echo "notify stop no"; return; fi
  if [ "${K[$1]}" = au.orphans ]; then echo "yes no notify"; return; fi
  case "${K[$1]}" in hm.partial|hm.none|hm.api) echo "go warn stop"; return ;; esac
  case "${K[$1]}" in
    pm.install)  echo "yes stop"; return ;;
    au.services) echo "skip stop all smart"; return ;;
    au.reboot)   echo "warn yes"; return ;;
  esac
  for o in $(opts_of "$1"); do
    [ "$o" = ask ] && o=stop
    out+="${out:+ }$o"
  done
  echo "$out"
}

# is this question text already described by a catalog entry (any domain)?
catalog_has() {
  local i
  for ((i = 0; i < ${#K[@]}; i++)); do
    [[ ${K[i]} == x.* ]] && continue
    [[ ";;${IDS[i]};;" == *";;$1;;"* ]] && return 0
  done
  return 1
}

opts_of() {
  [ "${K[$1]}" = svc.every ] && { echo "interval: 90s, 30m, 2h, 1d (min 60s)"; return; }
  [ "${K[$1]}" = ab.cooldown ] && { echo "days: 0-999"; return; }
  [ "${K[$1]}" = au.keepn ] && { echo "number of versions: 1-99"; return; }
  [ "${K[$1]}" = nt.level ] && { echo "alert on all"; return; }
  [ "${K[$1]}" = au.update ] && { echo "yes ask"; return; }
  case "${K[$1]}" in hm.partial|hm.none|hm.api) echo "go warn ask stop"; return ;; esac
  [ "${T[$1]}" = text ] && { echo "text (names separated by spaces)"; return; }
  [ "${T[$1]}" = opt ] && { echo "yes no"; return; }
  if [ "${K[$1]}" = au.services ]; then echo "ask skip all smart"
  elif [ "${T[$1]}" = list ]; then echo "ask skip"
  elif [ "${K[$1]}" = pr.review ]; then echo "yes yy no"
  elif [ "${K[$1]}" = au.pacnew ]; then echo "ask yes no"
  else echo "yes no ask"; fi
}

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
  for ((i = 0; i < ${#K[@]}; i++)); do
    while IFS= read -r x; do known["${DOM[i]}|$x"]=1; done \
      < <(printf '%s\n' "${IDS[i]//;;/$'\n'}")
  done
  for dom in pacman paru; do
    mo=$(find_mo "$dom"); mo=${mo:-$(any_mo "$dom")}
    [ -n "$mo" ] || continue
    while IFS= read -r id; do
      [ -n "${known["$dom|$id"]-}" ] && continue
      [ -n "${HAVE["x.$dom.$id"]-}" ] && continue
      catalog_has "$id" && continue
      add_item "x.$dom.$id" "$dom" a ask yn "$dom" "$id" "$id" ""
    done < <(msgunfmt "$mo" 2>/dev/null | awk -v mode=ids "$MSG_AWK")
  done
}

# ------------------------------------------------------------------- config
load_config() {
  conf_exists || return 1
  conf_trusted || {
    echo "aau: refusing $CONF: it and /etc/aau must be regular, owned by root and not writable by others." >&2
    echo "     fix:  sudo chown root:root /etc/aau /etc/aau/aau.conf && sudo chmod 755 /etc/aau && sudo chmod 644 /etc/aau/aau.conf" >&2
    exit 1
  }
  declare -A cfg=()
  local a k i v o ok dom id line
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
  CONF_NEW=()
  declare -A present=()
  while IFS= read -r k; do
    [ -n "$k" ] && present["${k%@service}"]=1
  done < <(awk -F'\t' '/^#/ || !NF { next } { print $NF }' "$CONF" 2>/dev/null)
  for ((i = 0; i < ${#K[@]}; i++)); do
    case "${K[i]}" in svc.enable|x.*) continue ;; esac
    [ -n "${present[${K[i]}]+x}" ] || CONF_NEW+=("${K[i]}")
  done
  CONF_UNKNOWN=()
  for k in "${!present[@]}"; do
    case "$k" in x.*|au.restart-order) continue ;; esac
    [ -n "${HAVE["$k"]-}" ] || CONF_UNKNOWN+=("$k")
  done
  if [ "${#CONF_UNKNOWN[@]}" -gt 1 ]; then
    mapfile -t CONF_UNKNOWN < <(printf '%s\n' "${CONF_UNKNOWN[@]}" | LC_ALL=C sort)
  fi

  # version 4: au.pacnew / au.orphans got the service value "notify" (leave it and remind you) and "no" became
  # silent (no status, no reminder). A pacnew "no" written earlier did remind you, so it becomes notify and keeps
  # doing what it did. (au.orphans: stop -> notify is done by svc_norm; an orphans "no" stays no = silent.)
  if [ "$CONF_VERSION" -lt 4 ] && [ "${cfg["au.pacnew@service"]-}" = no ]; then
    cfg["au.pacnew@service"]=notify
  fi
  # version 5: exceptions (au.allow) always win. With the old default "deny-first" the list had no effect,
  # so it is dropped to keep the behaviour (the previous file stays in aau.conf.bak after a save)
  if [ "$CONF_VERSION" -lt 5 ] && [ "${cfg[au.restart-order]-}" != allow-first ]; then
    unset 'cfg[au.allow]'
  fi
  # "Use AUR at all" is newer than the first configs: an existing config without it keeps AUR (yes);
  # only a new config gets the default (no)
  if [ -z "${cfg[aur.master]-}" ]; then i=$(idx_of aur.master); [ "$i" -ge 0 ] && V[i]=yes; fi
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
      if [ -n "$v" ]; then v=$(svc_norm "${K[i]}" "$v"); for o in $(sopts_of "$i"); do [ "$o" = "$v" ] && VS[i]=$v; done; fi
    fi
    [ -n "${cfg["${K[i]}"]+x}" ] || continue
    v=${cfg["${K[i]}"]}
    if [ "${T[i]}" = text ]; then
      v=$(clean_list "$v")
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
        nt.repeat)   valid_interval "$v" && V[i]=$v ;;
        au.keep)     [ -n "$v" ] && V[i]=$v ;;   # this list cannot be empty (the menu refuses it too)
        *)           V[i]=$v ;;
      esac
      continue
    fi
    ok=0
    for o in $(opts_of "$i"); do [ "$o" = "$v" ] && ok=1; done
    [ "$ok" = 1 ] && V[i]=$v
  done
  return 0
}

# index of a catalog key (-1 when missing)
idx_of() {
  local i
  for ((i = 0; i < ${#K[@]}; i++)); do
    [ "${K[i]}" = "$1" ] && { echo "$i"; return; }
  done
  echo -1
}

# AUR master switch (General tab, one value for both modes): "no" = no AUR at all. A missing item = yes.
aur_master() { local i; i=$(idx_of aur.master); if [ "$i" -ge 0 ] && [ "${V[i]}" = no ]; then echo no; else echo yes; fi; }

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

# regex for one item. A yes/no question must END with its [Y/n]-style bracket,
# so a longer, different question that merely contains the text does not match.
item_regex() {
  local i=$1 t re
  local -a parts=()
  while IFS= read -r t; do
    [ -n "$t" ] && parts+=("$(to_re "$t")")
  done < <(item_texts "$i")

  if [ "${#parts[@]}" -eq 0 ]; then printf '\\x01never\\x01'; return; fi
  re=$(IFS='|'; echo "${parts[*]}")
  if [ "${T[i]}" = list ]; then printf '(?:%s)[^\\r\\n]*:' "$re"
  else printf '(?:%s)\\s*\\[[A-Za-z]/[A-Za-z]\\]\\s*$' "$re"; fi
}

# ---- list helpers
# keep only safe tokens (names and globs) of a space-separated list
clean_list() {
  local re='^[]A-Za-z0-9@._+*?[-]+$' t out="" a=()
  read -ra a <<<"$1"
  for t in "${a[@]}"; do [[ $t =~ $re ]] && out+="${out:+ }$t"; done
  printf '%s' "$out"
}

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
