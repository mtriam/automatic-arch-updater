# Automatic Arch Updater (AAU)

AAU automates Arch Linux system updates while keeping important decisions visible and configurable. It can update repository packages, optionally update AUR, Flatpak and AppImage packages, check package and mirror health, notify you about results, and keep logs you can inspect or use to roll back a pacman transaction.

AAU is designed for Arch Linux with systemd. Updates can be started manually or run on a schedule by the background service.

## What it does

- **Repository updates:** runs pacman updates and lets you choose how AAU answers pacman prompts. The default service configuration installs repository updates automatically. **When to update** (Automatic tab) can postpone the service's updates on battery power (default: below 30%) or require AC power. **Hours for automatic updates** limits when a round may start (for example `2-6`), and **Update on a metered connection** = no makes the service wait on a connection NetworkManager reports as metered. A manual run is never held back.
- **AUR updates:** manual runs use `paru` and let you review build files. **Build AUR updates without review** (off by default, high risk) skips that review in manual runs. A built-in check can hold back packages with problems.
- **Source of AUR packages:** build files and package versions come from [VAUR](https://vaur.butterfly.so) (default) or from the [AUR](https://aur.archlinux.org) itself. VAUR is a third-party, filtered copy of the AUR: its PKGBUILDs are reviewed by AI, and higher-risk packages also need the approval of a human maintainer. With VAUR, unsafe, held or unpublished packages are not built, it can be up to a day behind the AUR, and AAU does not fall back to the AUR. The setting applies to automatic builds and manual `aau` runs; `paru` typed by hand still follows `paru.conf`.
- **Optional AUR auto-builds:** allowlisted packages can be built by the service only when explicitly enabled. Supported checks include [aur-scanner](https://github.com/KiefStudioMA/ks-aur-scanner), verification that packages are listed as safe in [VAUR](https://vaur.butterfly.so) (a separate check, on by default, that works with either source), verification that packages have passed [Atoll's security checks](https://atoll.seafoam-labs.org/?security=verified), and AAU's own tests after building. These safeguards reduce risk but do not replace manual review. In **Packages to build** each package has its own mode, which chooses how strict AAU's own gates are (press `I` in that table for details): `normal` (default) applies all of them; `relaxed` skips the baseline comparison and the check of the built package, but keeps aur-scanner (if enabled), the cooldown, and the version and integrity checks. `strict` additionally refuses any change of the build recipe itself (functions, variables, sources, patches, top-level commands) compared to the last accepted one. Strict can take over a changed recipe after you review and install that version with a manual `aau` run, or when you explicitly trust it with `aau --accept-aur`. Builds start only while the machine is quiet: **When to build** (Automatic tab) sets the free memory needed and, optionally, CPU limits (busiest core, whole CPU, measured over a few seconds). It also holds the AC-power and minimum-battery conditions for builds (default: AC power is not required; on battery a build waits below 40 %). A build that has to wait is postponed, not failed, and the service looks at the machine again after the retry interval.
- **Flatpak updates:** updates installed Flatpak applications when Flatpak is available.
- **AppImage updates (optional):** with [Shelly](https://github.com/Seafoam-Labs/Shelly-ALPM) installed, **Update AppImages** (Manual and Automatic tabs, off by default) runs `shelly upgrade appimage` as your user after the Flatpak step. Without Shelly the setting is greyed out, but it keeps its value. Pending updates are counted and listed before the run (`shelly list-updates appimage`), what was updated is reported in the notification ("Updated 2 AppImage(s): ..."), and the output goes to the run log; a failed update is reported as a warning. AppImages are not sandboxed and not reviewed by AAU.
- **Service and mirror handling:** optionally checks mirror health and can smart-restart services still using old files, using protected and allowed lists.
- **Notifications and logs:** reports results and action-needed events. Browse run history, warnings, and detailed logs in the terminal or desktop apps.
- **Rollback:** inspect a rollback plan or undo a completed pacman transaction while the required package versions are available.
- **Tray controls:** check status, pause or stop automatic updates, open the status window and configuration, or ask the service to update now. A **To do** line appears only when something needs you (a stopped or failed update, a refused or waiting AUR package, .pacnew files, rebuilds, orphans, failed or outdated services, new warnings, a restart) and opens the Status tab, where each item is listed once with its key.

The service stops and notifies you when a configured answer requires your attention, an unknown pacman question appears, or a critical check prevents it from proceeding. Some package-check failures hold back only the affected packages. AUR auto-build is off by default; normally, AUR updates wait for you to review them in a manual run.

## Screenshots

### Configuration menu

![AAU configuration menu](images/config.png)

### Update history and logs

![AAU logs](images/logs.png)

### Tray menu

![AAU tray menu](images/tray.png)

## Install

### Build and install from this repository

On Arch Linux, install the build tools, then run the installer as your normal user:

```bash
sudo pacman -S --needed git base-devel
git clone https://github.com/mtriam/automatic-arch-updater.git
cd automatic-arch-updater
./install.sh
```

The installer builds a package from the checked-out source and installs it with pacman. It does not run the tests or ShellCheck (the syntax checks and code guards of the build still run); if `./build.sh` has already passed for the same source, that build is reused. When you work on the code, use `./install.sh --test` to run the tests and ShellCheck before installing, or run `./build.sh` to test without installing. It may ask for your sudo password. It does not enable scheduled updates automatically; configure AAU first.

`packaging-git/PKGBUILD` builds the head of `main` instead of a release, for your own machines: `aau --local-add aau /path/to/packaging-git`, then `aau --local-update aau`. With the AUR auto-build (`strict` mode) the service then builds new commits after the cooldown; their code is not reviewed and the build runs no tests (only the syntax checks and code guards), so look at the GitHub checks of `main`, or build with `AAU_INSTALL_MODE=test makepkg` to run them. `makepkg` rewrites `pkgver` in that `PKGBUILD`, so use a clone that you do not commit from; that rewrite alone needs no new review. While new commits cool down, the Status tab of AAU Logs lists the package under **Info**, with the time the service can build from (the service records it in a round).

To also install and start the scheduled service immediately:

```bash
./install.sh --units
```

## First run

Open the configuration menu:

```bash
aau --config
```

In **General**, set **Automatic updates** to `yes` if you want the background service. Save with `W`. Saving this setting installs and starts the service; it runs on the configured interval, one hour by default.

To install or change the service interval directly, use:

```bash
aau --install          # default interval: 1 hour
aau --install 30m      # examples: 90s, 30m, 2h, 1d (minimum 60 seconds)
```

You can run one update interactively at any time:

```bash
aau
```

The first `aau` run opens configuration if no configuration has been saved yet. To inspect what a run would do without installing or changing anything:

```bash
aau --plan
aau --plan --manual
```

## Configure

AAU has one root-owned configuration file at `/etc/aau/aau.conf`. The interactive menu is the recommended way to edit it:

```bash
aau --config
```

The menu separates **General**, **Automatic**, **Alerts**, **Manual**, and **Rare** settings. It lets you configure update behavior, package-manager answers, AUR, Flatpak and AppImage, mirror checks, service restarts, cleanup, notifications, and desktop shortcuts. Values can differ between manual and automatic runs where that distinction matters. Saving asks for sudo because the service uses this configuration.

For a searchable reference to the settings and their defaults, see [Configuration reference](docs/configuration.md). The [CLI reference](docs/cli.md) lists commands, aliases, and environment-variable overrides.

Keys in **AAU Config** and **AAU Logs** are shown in upper case and work in either case; none needs Shift. (`K`, `J`, `H` and `L` in the log view are the one exception: in upper case they stand in for Shift+arrows.) In AAU Config, `D` sets the default of an option, `Z` pressed twice all defaults and `C` compares with the values from the opening of the menu; the values `all`, `notify` and `warn` are on `L`, `T` and `V`. In AAU Logs, `F` opens the warning rules, and on the AUR/Local tab `T` retries and `R` reloads.

You can also configure AAU without the menu:

```bash
aau --list                    # show current values
aau --get pm.install         # read one value
aau --set pm.install=yes     # change a value
aau --diff                    # compare with recommended values
aau --defaults                # write recommended defaults
```

See `aau-config --help` for advanced options, including setting values specific to the automatic service.

### Notifications on a phone or by mail

On a server, or when nobody is logged in to a desktop, the service can pass its notifications to a script of yours, `/etc/aau/notify-hook`. There is no such file by default. Two examples come with the package.

With [ntfy](https://ntfy.sh) (needs `curl` and the ntfy app, subscribed to your topic):

```bash
mkdir -p ~/.config/aau
(umask 077; echo "aau-$(openssl rand -hex 8)" > ~/.config/aau/ntfy-topic)
cat ~/.config/aau/ntfy-topic    # subscribe to this name in the app
sudo install -m 755 /usr/share/aau/examples/notify-hook-ntfy /etc/aau/notify-hook
aau --notify-test
```

On the public server the topic name works as a password, and the server sees the text (package and service names).

By mail: set up `~/.msmtprc` (mode 600) with your SMTP account as the default account, then:

```bash
mkdir -p ~/.config/aau
echo you@example.org > ~/.config/aau/mail-to
sudo install -m 755 /usr/share/aau/examples/notify-hook-msmtp /etc/aau/notify-hook
aau --notify-test
```

**Notify hook** (`nt.hook`, **Alerts** tab) says when it runs: `fallback` (default) only when the desktop cannot show the notification, `both`, `only`, or `off`. The other settings on that tab decide what is sent, whichever way it goes. With `fallback`, a logged-in desktop you are away from counts as delivered; choose `both` to reach the phone then. The restart question after a kernel update stays on the desktop.

For your own script: it gets the urgency (`normal` or `critical`) as `$1`, the title as `$2`, the text on stdin, and has 30 s; exit status 0 means sent. It runs as you, but must belong to root and be writable by root only. Keep passwords and tokens in files of yours, not in the script. To get only the urgent ones, add `[ "$1" = critical ] || exit 0`. To switch it off for good: `sudo rm /etc/aau/notify-hook`.

No hook can report a machine that is down or a service that does not run.

## Logs and maintenance

```bash
aau --doctor          # check installation and service status
aau --restart-services  # restart services still running old code
aau --history         # recent update runs
# a run (aau and the service) shows unread Arch news first, also with nothing to update: au.news ask / skip (service: stop / warn / skip)
aau news              # only the unread Arch news; marks them as seen, updates nothing
aau news new          # the unread ones in full, without the question
aau --log             # AAU Logs (aau-logs); in a pipe or redirected: the newest run log as text
aau --log 1           # the newest run log in a pager (2 = the one before; -f follows it)
aau --warnings        # recent warnings, errors, and stops (● = unread; --no-mark keeps them unread)
aau --refused         # AUR auto-build refusals and reasons
aau --accept-aur      # review and accept pending AUR recipes without building
aau --accept-build    # decide about auto-built packages held for changed config files
aau --ab-status       # why a package is (not) built automatically
aau-logs, key 5       # AUR/Local tab: every package from outside the repositories, auto-built or manual (Enter: details window), diff, log, retry, accept
aau --ab-retry PKG    # drop the 6 h pause after a failed or refused build
aau-logs --status     # Status tab: automatic updates, held and ignored packages, restarts, .pacnew (`D` diff, Enter pacdiff), rebuilds, orphans; `B` runs the service
aau --rollback -n     # preview a rollback
aau --held            # versions held after a rollback (release: aau --unhold PKG|all)
aau --help            # all commands
```

The same commands are also grouped by topic, for example `aau aur status`, `aau local list`, `aau config get pm.install`, `aau log history` or `aau service install 30m`. A group alone, such as `aau aur`, lists its commands (`aau config` and `aau log` open AAU Config and AAU Logs, like `aau --config` and `aau --log`; `aau log show` prints the newest run log). The `--options` keep working.

The package installs Tab completion for bash (needs `bash-completion`), zsh and fish: commands, options, package names and config keys.

The desktop applications **AAU Config** and **AAU Logs** are also available from your application menu. The tray icon provides quick access to status, pause/stop, configuration, and **Update now**. GNOME shows no tray icons by itself: install `gnome-shell-extension-appindicator`, log out and in, then run `gnome-extensions enable appindicatorsupport@rgcjonas.gmail.com`.

When the only objection to an auto-built package is changed files in `/etc` or `/boot`, AAU keeps that package for 7 days. `aau --accept-build` (and a manual `aau` run) shows the change and asks; `y` installs exactly the file that was checked, without building it again. The other checks are repeated first. A change that cannot be shown completely (a binary file, or more than 3000 lines) is not offered. While a package is kept, a manual run does not pass it to paru, also when you answer no.

`aau --accept-aur` shows what changed since the recorded recipe (in `less`, in color) and asks for confirmation before saving the recipe for strict mode. `p` shows the whole recipe (PKGBUILD and the other files, highlighted when `bat` is installed), `d` shows the diff again, `y` accepts and Enter skips. The whole recipe is shown unasked when there is nothing to compare with, the diff is cut or empty, or a binary file changed. The recorded recipe may come from the service, so it is not necessarily one you have read. The maintainer is shown at the top, and a change since the record is repeated next to the question. The review of a local recipe takes `p` (the whole recipe) and `d` (the changes) as well. After saving the config, `aau-config` goes straight back to the menu when the offered reviews went through. It covers pending regular and development updates, including allowlisted `-git` updates detected by AAU. Use `aau --accept-aur PACKAGE ...` to review specific installed AUR packages, including ones that are already up to date. The command uses sudo to save AAU's baselines without building or installing packages. The service still uses its configured allowlists, cooldown and build checks.

## Security

How AAU limits what the service can do on its own, how to undo an update, and how AUR packages are checked and (optionally) auto-built: see [docs/security.md](docs/security.md).

## Language

The tray applet includes Polish, German, French, Spanish, Portuguese (Brazilian), Italian, Turkish, Czech, Simplified Chinese, Hungarian, Japanese, Dutch, Russian, Ukrainian, Korean, Swedish, Indonesian, Traditional Chinese, Arabic, Vietnamese, Belarusian, Catalan, Hebrew, Galician, Kurdish (Kurmanji), Norwegian Nynorsk, Norwegian Bokmål, Romanian, Greek, Danish, and Finnish translations. It follows the desktop language (`LC_ALL`, `LC_MESSAGES`, `LANG`, and `LANGUAGE`) and falls back to English when a translation is unavailable. Set `AAU_LANG=de` to choose a language explicitly, or `AAU_LANG=C` to use English. The configuration menu and logs viewer are currently English-only.

Translation catalogs are installed with the package under `/usr/share/locale`.

Notifications sent by the background service are translated into Polish, German, French, Spanish, Portuguese (Brazilian), Italian, Turkish, Czech, Simplified Chinese, Hungarian, Japanese, Dutch, Russian, Ukrainian, Korean, Swedish, Indonesian, Traditional Chinese, Vietnamese, Catalan, Arabic, Belarusian, Hebrew, Galician, Kurdish (Kurmanji), Norwegian Nynorsk, Norwegian Bokmål, Romanian, Greek, Danish and Finnish; other languages fall back to English. The service runs with `LC_MESSAGES=C`, so their language is taken from `AAU_LANG`, else from your session (`systemctl --user show-environment`), else from `/etc/locale.conf`. Their catalogs live in `po/notify/`; to add a language, add `po/notify/<language>.po` with every message of `po/notify/aau-notify.pot`. Text that comes from pacman, paru or the update steps themselves (warnings, stop reasons, the restart prompt after a kernel update) is shown as it is.

## Remove

Stop and remove the scheduled service while keeping the installed programs and configuration:

```bash
aau --remove
```

To remove the package as well:

```bash
sudo pacman -R aau
```

Or, if you installed from a local checkout:

```bash
./install.sh --uninstall
```

Uninstalling the package leaves configuration and state data in place, including `/etc/aau` and `/var/lib/aau`. Remove those separately only if you no longer need them.

## Project

- Repository: <https://github.com/mtriam/automatic-arch-updater>
- License: GPL-3.0-only
