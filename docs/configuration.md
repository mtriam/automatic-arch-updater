# Configuration reference

AAU's configuration is stored in `/etc/aau/aau.conf`. Use `aau-config` (or
`aau --config`) to edit it; saving requires sudo and keeps the previous file as
`aau.conf.bak`.

In the menu, `I` opens the full description for the selected setting, including
allowed values, risk and recommendations. This page is a quick reference to
the settings and their built-in defaults. A value shown as `—` has no
package-specific default. Service state such as whether the service is enabled
is detected from systemd rather than stored as a setting.

## Editing from the command line

```sh
aau-config --list
aau-config --get pm.install
aau-config --set pm.install=yes
aau-config --diff
aau-config --defaults
```

Settings with separate manual and automatic values accept `KEY@service`, for
example `aau-config --get au.services@service`. For available commands, see
the [`aau-config` reference](cli.md#aau-config).

## Service and update timing

| Key | Default | Description |
| --- | --- | --- |
| `svc.enable` | `yes` | Whether the scheduled update service is enabled. This reflects systemd state; it is not written as an ordinary config value. |
| `svc.every` | `1h` | Time between scheduled checks; minimum `60s`. |
| `svc.bootdelay` | `5m` | Delay after boot before the first service update; `0` disables the delay. |
| `up.hours` | `0` | Hours when automatic update rounds may start; `0` means any time. |
| `up.metered` | `yes` | Allow automatic updates while NetworkManager marks the connection metered. |
| `up.ac` | `no` | Require AC power for automatic repository updates. |
| `up.minbat` | `30` | Minimum battery percentage for automatic updates while on battery; `0` disables the threshold. |

## Display and interface

| Key | Default | Description |
| --- | --- | --- |
| `opt.summary` | `no` | Repeat warnings and errors at the end of a run. |
| `opt.squeeze` | `yes` | Remove blank lines from command output. |
| `opt.mouse` | `yes` | Enable mouse input in AAU Config and AAU Logs. |
| `opt.onelogs` | `yes` | Reuse the open AAU Logs window in the same session. |
| `opt.oneconf` | `yes` | Reuse the open AAU Config window in the same session. |

## Package checks and mirrors

| Key | Default | Description |
| --- | --- | --- |
| `ck.atoll` | `yes` | Check installed AUR packages against Atoll. |
| `ck.vaur` | `yes` | Check installed AUR packages against VAUR. |
| `ck.scan` | `no` | Scan AUR and chaotic-aur packages with `aur-scan`; the first setup switches it on when `aur-scan` is installed. |
| `ck.chaotic` | `no` | Include packages installed from chaotic-aur in enabled checks. |
| `ck.ignore` | `—` | Packages or patterns to exclude from Atoll, VAUR and aur-scan checks. |
| `opt.hm` | `yes` | Check mirror health and temporarily mark unhealthy mirrors in existing lists. |
| `hm.partial` | `warn` | Action when some mirror lists could not be updated: `go`, `warn`, `ask` or `stop`. |
| `hm.none` | `ask` | Action when no working mirror is found: `go`, `warn`, `ask` or `stop`. |
| `hm.api` | `warn` | Action when mirror status cannot be checked: `go`, `warn`, `ask` or `stop`. |

## AUR and automatic builds

| Key | Default | Description |
| --- | --- | --- |
| `aur.master` | `no` | Enable AUR and local-package support globally. |
| `aur.enable` | `yes` | Include AUR packages in the selected mode (manual or automatic). |
| `ab.enable` | `no` | Let the service build allowlisted AUR packages without per-build review. |
| `ab.source` | `vaur` | Source of AUR recipes and package versions: `vaur` or `aur`. |
| `ab.pkgs` | `—` | Installed packages eligible for automatic builds, with optional per-package modes. |
| `ab.cooldown` | `3` | Days a recipe or upstream commit must cool down before an automatic build; `0` disables the wait. |
| `ab.deps` | `no` | Allow automatic installation of missing repository dependencies for builds. |
| `ab.prio` | `idle` | Build priority: `idle`, `low` or `normal`. |
| `ab.timeout` | `2` | Maximum automatic build time per package, in hours. |
| `ab.ac` | `no` | Require AC power for automatic AUR builds. |
| `ab.minbat` | `40` | Minimum battery percentage for automatic builds on battery; `0` disables the threshold. |
| `ab.minmem` | `3` | Free memory required before an automatic build, in GB; `0` disables the check. |
| `ab.cpuwait` | `no` | Wait for a quiet CPU before starting automatic builds. |
| `ab.cpucore` | `80` | Busy-core threshold used when `ab.cpuwait=yes`; `0` disables the per-core check. |
| `ab.cputotal` | `40` | Whole-CPU threshold used when `ab.cpuwait=yes`; `0` disables this check. |
| `ab.cpuwin` | `5` | CPU measurement duration in seconds. |
| `ab.retry` | `5` | Minutes between retries when a build is postponed because the machine is busy or lacks resources. |

`ab.pkgs` entries can use `normal`, `strict` or `relaxed` mode, for example
`foo bar:strict baz-git:relaxed`. Strict mode requires review for recipe
changes; relaxed mode skips the baseline comparison and built-package checks.
See [Security and undo](security.md) for the full gate descriptions and risks.

`ab.cooldown` also delays new commits of your local `-git` packages. While they
cool down, the Status tab of AAU Logs says so under **Info**, not **To do**, with
the time the service can build from. The tray does not count them.

## Update behavior and pacman prompts

| Key | Default | Description |
| --- | --- | --- |
| `au.update` | `yes` | Proceed with a manual update; automatic mode continues. |
| `au.news` | `ask` | How to handle unread Arch Linux news before updating. Automatic runs: `stop` (notify and wait), `warn` (update and warn), `skip` (update, log only). |
| `au.newsfail` | `warn` | Automatic-run action when Arch news cannot be checked: warn and continue, or stop. |
| `au.libs` | `warn` | Check for likely broken library dependencies before updating. |
| `au.services` | `ask` | Choose services to restart after an update; `smart` respects protected services, `all` restarts all. While a reboot is needed for a new kernel, services are only listed: no question and no restart. |
| `au.keep` | `—` | Services never restarted by smart restart; supports patterns. |
| `au.allow` | `—` | Services allowed by smart restart even if protected; supports patterns. |
| `pm.install` | `yes` | Answer whether to install repository updates. |
| `pm.pgp` | `ask` | Answer a request to trust a new PGP signing key. |
| `pm.replace` | `ask` | Answer a request to replace a package. |
| `pm.remove` | `ask` | Answer a request to remove packages. |
| `pm.delete` | `ask` | Answer a request to delete a damaged file. |
| `pm.provider` | `ask` | Choose between alternative packages. |
| `pm.download` | `ask` | Answer package-download confirmation prompts. |
| `pm.ignore` | `ask` | Answer prompts about updating an ignored package. |
| `pm.skip` | `ask` | Answer prompts about skipping packages that cannot be updated. |
| `pm.hold` | `ask` | Answer requests to remove a system-critical package. |
| `pm.cacheall` | `ask` | Answer requests to delete all cached package files. |
| `pm.cacheother` | `ask` | Answer requests to delete cached files for removed packages. |
| `pm.unusedrepo` | `ask` | Answer requests to delete data for unused repositories. |
| `pm.conflict` | `ask` | Answer requests to remove a conflicting package. |
| `pr.noreview` | `no` | Build manual AUR updates without reviewing their recipes first. |
| `pr.cacheall` | `ask` | Answer requests to delete the whole paru build cache. |
| `pr.cacheother` | `ask` | Answer requests to delete paru cache for removed packages. |
| `pr.untracked` | `ask` | Answer requests to delete untracked paru build files. |
| `pr.removemake` | `ask` | Answer requests to remove build-only AUR dependencies. |
| `pr.diffs` | `ask` | Answer requests to delete AUR recipe review history. |
| `pr.removal` | `ask` | Confirm package removal requested by paru. |
| `pr.buildanyway` | `ask` | Answer requests to build despite errors. |

A single failed download of repository packages is not notified; the second one in a row is.

For automatic runs, an `ask` response stops the run and notifies you rather
than guessing. Unknown questions also stop the run.

An automatic run checks the news at its start, also when there is nothing to
update. With `au.news = stop` the system part then ends there until you have read
them: repository packages, the AUR auto-build and the cleanup steps wait. The
service still updates Flatpak and AppImage (when they are on), which do not
depend on them. With `warn` and `skip` the run goes
on and the news stay unread for `aau` or `aau news`; `warn` also records the
unread titles as a warning (notification, tray, warnings). A successful run that
changed nothing and repeats only this warning does not add its log to the logs
kept for runs with problems.

## Cleanup and optional package sources

| Key | Default | Description |
| --- | --- | --- |
| `au.orphans` | `ask` | Remove packages no other installed package needs. |
| `au.cache` | `yes` | Remove old downloaded package files. |
| `au.keepn` | `3` | Number of package versions to retain in the cache. |
| `au.dl` | `yes` | Remove unfinished pacman downloads. |
| `au.pacnew` | `ask` | Handle `.pacnew` and `.pacsave` files. |
| `au.flatpak` | `ask` | Remove unused Flatpak runtimes. |
| `au.reboot` | `no` | Reboot after a kernel update. |
| `fp.update` | `yes` | Update installed Flatpak applications. |
| `ai.update` | `no` | Update AppImages with Shelly when available. |

## Desktop integration

| Key | Default | Description |
| --- | --- | --- |
| `desk.aau` | `yes` | Show the AAU Update launcher in the application menu. |
| `desk.config` | `yes` | Show AAU Config in the application menu. |
| `desk.logs` | `yes` | Show AAU Logs in the application menu. |
| `desk.tray` | `yes` | Start the tray applet at login. |
| `desk.traywaiting` | `yes` | Include waiting items in the tray status. |

## Notifications

| Key | Default | Description |
| --- | --- | --- |
| `nt.enable` | `yes` | Show service notifications. |
| `nt.level` | `on` | Notification level: alerts only, normal reports, or all. |
| `nt.hook` | `fallback` | When to run `/etc/aau/notify-hook`: `off`, `fallback`, `only` or `both`. |
| `nt.success` | `no` | Report a trouble-free update. |
| `nt.updated` | `yes` | Include the updated package list in notifications. |
| `nt.waiting` | `yes` | Report items waiting for your attention. |
| `nt.reboot` | `yes` | Notify when a reboot is needed. |
| `nt.restart` | `yes` | Report services restarted after an update. |
| `nt.outdated` | `yes` | Report services still running old files, also while a reboot is waiting. |
| `nt.aur` | `yes` | Include notes about automatic AUR builds. |
| `nt.warn` | `yes` | Include warnings and held-back packages. |
| `nt.warnmax` | `4` | Maximum number of warnings shown in one notification. |
| `nt.needs` | `yes` | Notify when an update needs your answer. |
| `nt.failed` | `yes` | Notify when an update fails. |
| `nt.refused` | `yes` | Send a critical notification when a safety check refuses an AUR build. |
| `nt.stale` | `3d` | Warn when the service has not completed a successful update for this long; `0` disables the alert. |
| `nt.buttons` | `yes` | Show action buttons when supported by the desktop. |
| `nt.icons` | `yes` | Include icons in notification messages. |
| `nt.pacwarn` | `yes` | Include minor pacman warnings; they do not stop the run. |
| `nt.repeat` | `1d` | Minimum interval before repeating the same notice or error. |
| `nt.remind` | `7d` | Interval before an unchanged reminder (.pacnew, orphans, AUR to review, rebuild) is sent again. |

Notification settings can also be overridden for a run with environment
variables; see [Environment variables](cli.md#environment-variables) in the
CLI reference.
