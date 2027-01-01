# Command-line reference

This page summarizes the commands and environment variables intended for AAU
users. The installed `aau --help` and `aau-config --help` show the commands
available in that version.

## `aau`

Run `aau` with no arguments to start an update manually. On the first run, it
opens the configuration menu.

### Update and service

| Command | Description |
| --- | --- |
| `aau --plan [--manual]` | Show what an update would do and where it would stop; installs nothing. Without `--manual`, plans the service run. |
| `aau --install [INTERVAL]` | Install and start the service. Examples: `30m`, `2h`, `1d`; minimum `60s`, default `1h`. Run again with a new interval to change it. |
| `aau --remove` | Stop and remove the service; keeps the programs and configuration. |
| `aau --restart-services` | Review and restart services still using old files. |
| `aau --doctor` (`--status`) | Check the installation, configuration, service and recent runs. |
| `aau --agent` | Run the user-side service work. Normally used by the service unit. |
| `systemctl start aau-run.service` | Ask the service to run an update now. |
| `aau --version` | Show the versions of installed AAU programs and report a partial installation if they differ. |

### Configuration

| Command | Description |
| --- | --- |
| `aau --config` | Open AAU Config. |
| `aau --list` | Show configuration values. |
| `aau --get KEY` | Read one value. |
| `aau --set KEY=VALUE` | Change a value; saving requires sudo. |
| `aau --diff` | Compare the current configuration with recommended values. |
| `aau --defaults` | Write recommended defaults. |
| `aau --check` | Check the built-in question-rule order. |
| `aau --undescribed` | List configuration questions without a description. |

See [Configuration reference](configuration.md) for settings and
[`aau-config --help`](#aau-config) for the dedicated command's options.

### Logs and notifications

| Command | Description |
| --- | --- |
| `aau --log` | Open AAU Logs in a terminal; outside a terminal, print the newest run log. |
| `aau --log [N]` | Open the Nth newest run log in a pager (`1` is newest). |
| `aau --log -s` / `-m` | Limit logs to service or manual runs. |
| `aau --log -k` | Show runs kept because they had a problem. |
| `aau --log -f [N]` | Follow a run log. |
| `aau --history [-q] [N]` | Show recent runs; `-q` hides runs where nothing happened. |
| `aau --warnings [-a] [--no-mark] [N]` | Show warnings, errors and stops; `-a` includes repeats and `--no-mark` leaves unread items unread. |
| `aau --notifications [N]` | Show recent notification events, including events hidden by settings. |
| `aau --notify-test` | Test desktop notifications and the notification hook, if configured. |

### News, AUR and local packages

| Command | Description |
| --- | --- |
| `aau --news` | Read and mark unread Arch news as seen; updates nothing. |
| `aau --news new` | Print unread news in full and mark them as seen. |
| `aau --aurck [-v] [--vaur] [PACKAGE...]` | Run the built-in package checks. `-v` includes version comparisons; `--vaur` requires VAUR status too. |
| `aau --refused [N]` | Show AUR auto-build refusals and reasons. |
| `aau --accept-aur [PACKAGE...]` | Review and accept AUR recipe baselines without building or installing. |
| `aau --accept-build [PACKAGE...]` | Review configuration-file changes for a kept auto-build and install the checked package. |
| `aau --ab-status [PACKAGE...]` | Show auto-build status, cooldown, pauses, refusals and configuration differences. |
| `aau --ab-retry PACKAGE...` | Clear the six-hour pause after a failed or refused build; other checks and cooldowns remain. |
| `aau --local-add PACKAGE [DIR]` | Register a local package build directory. |
| `aau --local-remove PACKAGE` / `--local-list` | Remove or list local package directories. |
| `aau --local-check PACKAGE DIR` | Check whether a directory builds the named package. |
| `aau --local-status` | Show local packages that need a rebuild or have recipe changes. |
| `aau --local-update PACKAGE` | Review, scan, build and install a local package. With auto-build, the recipe is accepted before the build. |
| `aau --aur-commits` | Check for new upstream commits for installed AUR `-git` packages. |
| `aau --aur-rebuild PACKAGE` | Rebuild an AUR `-git` package with paru, after checks and recipe review. |

### Rollback and held versions

| Command | Description |
| --- | --- |
| `aau --rollback [-n] [N|TIMESTAMP]` | Undo a completed pacman transaction. Defaults to the newest eligible transaction; `-n` only previews the plan. |
| `aau --held` | Show package versions held after a rollback. |
| `aau --unhold PACKAGE...|all` | Release one or all held versions. |

### Exit statuses

| Status | Meaning |
| --- | --- |
| `0` | Completed successfully. |
| `1` | A step failed. |
| `2` | Completed with warnings. |
| `3` | Stopped because it needs your attention. |
| `4` | Postponed, for example because another package manager is running or the battery is low. |

## Command groups

The word-based commands are aliases for the options above:

| Group | Examples |
| --- | --- |
| `aau news` | `aau news`, `aau news new` |
| `aau aur` | `status`, `accept`, `install-kept`, `retry`, `refused`, `check`, `commits`, `rebuild` |
| `aau local` | `list`, `status`, `add`, `update`, `remove` |
| `aau config` | Open the menu, or use `list`, `get`, `set`, `diff`, `defaults`, `check`, `undescribed` |
| `aau log` | `show`, `history`, `warnings` |
| `aau notify` | `list`, `test` |
| `aau service` | `install`, `remove` |
| Other | `aau restart`, `plan`, `rollback`, `held`, `unhold`, `doctor`, `version`, `help` |

Options remain supported when using command groups. See `aau --help` for exact
arguments and optional flags.

## `aau-config`

With no arguments, open the configuration menu. Its keyboard shortcuts include
`W` to save and stay, `X` to save and quit, `Q` or `Esc` to quit, `F` or `/` to
search, `I` to show the full setting description, `D` to restore one setting's
default, `Z` twice to restore all defaults, and `C` to compare with the values
from when the menu opened. Keys work in either case; none needs Shift.

| Command | Description |
| --- | --- |
| `aau-config --defaults` | Write recommended defaults. Detects AUR and chaotic-aur and enables their checks when found. |
| `aau-config --list` | Show all settings and current values. |
| `aau-config --get KEY[@service]` | Read a setting. |
| `aau-config --set KEY=VALUE [KEY@service=VALUE...]` | Set values and save; requires sudo. |
| `aau-config --diff` | Show differences from recommended values. |
| `aau-config --check [--catalog]` | Check built-in question-rule order; `--catalog` checks built-in rules. |
| `aau-config --undescribed [--catalog]` | Find questions without descriptions; `--catalog` checks the built-in catalog only. |
| `aau-config --help` | Show the installed command's help. |

The configuration is `/etc/aau/aau.conf`, owned by root. Saving keeps the
previous file as `aau.conf.bak`. `KEY@service` addresses the service-specific
value where a setting has separate manual and automatic behavior.

## Environment variables

These are runtime overrides, not a replacement for saved settings. Prefer the
configuration menu for persistent choices. Unless stated otherwise, an unset
variable leaves the normal AAU behavior in effect.

### Update command and service

| Variable | Effect |
| --- | --- |
| `AAU_AUR_USER` | Name of the normal user when a command is run as root. `SUDO_USER` is used as a fallback. |
| `AAU_AUTO_INTERVAL` (`EVERY`) | Fallback interval for service checks when no interval is supplied; default `1h`. A saved `svc.every` value takes precedence. |
| `AAU_AUTO_IDLE` | Maximum silence during an automatic run before it stops; default `1200` seconds. |
| `AAU_AUTO_HOUSEKEEPING=1` | Run configured cleanup checks even when there are no updates. |
| `AAU_AURCK=0` | Skip the built-in AUR/package check for the run. |
| `AAU_DEVEL=1` | Include AUR development packages such as `-git` and `-svn` in manual updates. |
| `AAU_NEWS_NUM` | Number of Arch news items to list; default `5`. |
| `AAU_DL_STALE_MIN` | Age in minutes after which unfinished pacman download directories are considered stale; default `1440`. |
| `AAU_CACHE_KEEP` | Number of package-cache versions to keep; default `3`. |
| `AAU_LOG_DAYS` | Keep older run logs for this many days; default `3`, in addition to the newest logs. |
| `AAU_LOG_GROUP` | Group allowed to read service logs when installing or changing the service. |
| `AAU_KEEP_SUDO=0` | Do not refresh the sudo ticket when `aau` runs as root. |
| `AAU_SUMMARY=1` | Show the end-of-run warning/error summary regardless of the display setting. |
| `AAU_SQUEEZE=0` | Keep blank lines in command output. |
| `AAU_DEBUG=1` | Write diagnostic output for troubleshooting. |
| `DIFFPROG`, `AAU_DIFFPROG` | Select the program used to display pacdiff; `AAU_DIFFPROG` takes precedence. |

### Notifications

`AAU_NOTIFY=0` silences service notifications for the run; `AAU_NOTIFY=all`
sets the notification level to all (notifications must still be enabled).
The following variables override corresponding notification settings in
`/etc/aau/aau.conf`:

| Variable | Setting overridden |
| --- | --- |
| `AAU_NOTIFY_ENABLE` | `nt.enable` |
| `AAU_NOTIFY_LEVEL` | `nt.level` (`alert`, `on` or `all`) |
| `AAU_NOTIFY_HOOK` | `nt.hook` (`off`, `fallback`, `only` or `both`) |
| `AAU_NOTIFY_SUCCESS`, `AAU_NOTIFY_UPDATED`, `AAU_NOTIFY_WAITING` | `nt.success`, `nt.updated`, `nt.waiting` |
| `AAU_NOTIFY_REBOOT`, `AAU_NOTIFY_RESTART`, `AAU_NOTIFY_OUTDATED` | `nt.reboot`, `nt.restart`, `nt.outdated` |
| `AAU_NOTIFY_AUR`, `AAU_NOTIFY_WARN`, `AAU_NOTIFY_NEEDS`, `AAU_NOTIFY_FAILED`, `AAU_NOTIFY_REFUSED` | `nt.aur`, `nt.warn`, `nt.needs`, `nt.failed`, `nt.refused` |
| `AAU_NOTIFY_BUTTONS`, `AAU_NOTIFY_ICONS` | `nt.buttons`, `nt.icons` |
| `AAU_NOTIFY_WARNMAX` (`AAU_NOTIFY_WARN_MAX`) | `nt.warnmax`; default `4`. |
| `AAU_NOTIFY_STALE_HOURS` (`AAU_STALE_HOURS`) | `nt.stale`; legacy hour-based aliases. |
| `AAU_NOTIFY_REPEAT` | `nt.repeat`; accepts an interval such as `1d`. |
| `AAU_NOTIFY_REMIND` | `nt.remind`; accepts an interval such as `7d`. |
| `AAU_NOTIFY_ACTIONS` | Legacy alias for `AAU_NOTIFY_BUTTONS`. |

`AAU_LANG` selects the language for translated tray text and service
notifications. Without it, AAU uses the session or system locale. The tray
also honors the standard `LC_ALL`, `LC_MESSAGES`, `LANG` and `LANGUAGE`
environment variables.

### AUR checks

These variables tune the check run by `aau --aurck`; they are advanced
overrides, and the matching persistent settings in AAU Config are preferred.

| Variable | Effect |
| --- | --- |
| `ATOLL_URL` | Atoll service URL; default `https://atoll.seafoam-labs.org`. |
| `ATOLL_IGNORE` | Path to the Atoll check's ignore list. |
| `ATOLL_CHAOTIC` | Set to `0` to skip chaotic-aur packages. |
| `ATOLL_CHAOTIC_REPO` | Repository name; default `chaotic-aur`. |
| `ATOLL_JOBS` | Parallel Atoll git checks; default `16`. |
| `ATOLL_GIT_TIMEOUT` | Per-package git timeout in seconds; default `25`. |
| `AURCK_AUR` | Set to `0` to skip AUR packages. |
| `AURCK_VAUR` | Set to `1` to require VAUR status. |
| `AURCK_VAUR_URL` | VAUR URL; default `https://vaur.butterfly.so`. |
| `AURCK_AUR_URL` | AUR URL; default `https://aur.archlinux.org`. |
| `AURCK_ATOLL` | Set to `0` to skip Atoll checks. |
| `AURCK_SCAN` | Set to `0` to disable aur-scan. |
| `AURCK_SCAN_BIN` | aur-scan executable; default `aur-scan`. |
| `AURCK_SCAN_JOBS` | Parallel aur-scan jobs; default `16`. |
| `AURCK_SCAN_FAIL_ON` | Minimum finding severity that fails the scan; default `high`. |
| `AURCK_SCAN_TIMEOUT` | Per-package scan timeout in seconds; default `90`. |
| `AURCK_VERBOSE` | Set to `1` for verbose checker output. |
| `AURCK_COLOR` | Set to `1` to force checker colors; `NO_COLOR` disables them. |

### Desktop and logs

| Variable | Effect |
| --- | --- |
| `AAU_TERMINAL` (`TERMINAL`) | Select the terminal emulator used to open an interactive command. `AAU_TERMINAL` takes precedence. |
| `AAU_ONE_WINDOW=0` | Allow multiple AAU Config or AAU Logs windows in the same session. |
| `AAU_CONFIG_MOUSE=0` | Leave mouse handling to the terminal in AAU Config and AAU Logs. |
| `AAU_LOGS_PACLOG` | Pacman log file used by AAU Logs; default `/var/log/pacman.log`. |
| `AAU_LOGS_USER_STATE` | User AAU state directory used by AAU Logs; default `$XDG_STATE_HOME/aau` or `~/.local/state/aau`. |
| `AAU_LOGS_SVC_STATE` | Service state directory used by AAU Logs; default `/var/lib/aau`. |
| `AAU_LOGS_DBPATH` | Alternate pacman database path used by AAU Logs. |
| `AAU_LOCALE_DIR` | Locale catalog directory; default `/usr/share/locale`. |

Variables that are set internally by the service, or used only by tests, are
not a supported user interface. Standard process and desktop variables (such
as `HOME`, `PATH`, `TERM`, `DISPLAY` and `XDG_*`) are not listed exhaustively.
