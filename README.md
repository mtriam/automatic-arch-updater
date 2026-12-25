# Automatic Arch Updater (AAU)

AAU automates Arch Linux system updates while keeping important decisions visible and configurable. It can update repository packages, optionally update AUR, Flatpak and AppImage packages, check package and mirror health, notify you about results, and keep logs you can inspect or use to roll back a pacman transaction.

AAU is designed for Arch Linux with systemd. Updates can be started manually or run on a schedule by the background service.

## What it does

- **Repository updates:** runs pacman updates and lets you choose how AAU answers pacman prompts. The default service configuration installs repository updates automatically. **When to update** (Automatic tab) can postpone the service's updates on battery power (default: below 30%) or require AC power; a manual run is never held back.
- **AUR updates:** manual runs use `paru` and let you review build files. **Build AUR updates without review** (off by default, high risk) skips that review in manual runs. A built-in check can hold back packages with problems.
- **Optional AUR auto-builds:** allowlisted packages can be built by the service only when explicitly enabled. Supported checks include [aur-scanner](https://github.com/KiefStudioMA/ks-aur-scanner), verification that packages have passed [Atoll's security checks](https://atoll.seafoam-labs.org/?security=verified), and AAU's own tests after building. These safeguards reduce risk but do not replace manual review. The **Automatic AUR build mode** setting chooses how strict AAU's own gates are: `normal` (default) applies all of them; `relaxed` skips the baseline comparison and the check of the built package, but keeps aur-scanner (if enabled), the cooldown, and the version and integrity checks. `strict` additionally refuses any change of the build recipe itself (functions, variables, sources, patches, top-level commands) compared to the last accepted one. Strict can take over a changed recipe after you review and install that version with a manual `aau` run, or when you explicitly trust it with `aau --accept-aur`. Builds start only while the machine is quiet: **When to build** (Automatic tab) sets the free memory needed and, optionally, CPU limits (busiest core, whole CPU, measured over a few seconds). It also holds the AC-power and minimum-battery conditions for builds (default: AC power is not required; on battery a build waits below 40 %). A build that has to wait is postponed, not failed, and the service looks at the machine again after the retry interval.
- **Flatpak updates:** updates installed Flatpak applications when Flatpak is available.
- **AppImage updates (optional):** with [Shelly](https://github.com/Seafoam-Labs/Shelly-ALPM) installed, **Update AppImages** (Manual and Automatic tabs, off by default) runs `shelly upgrade appimage` as your user after the Flatpak step. Without Shelly the setting is greyed out, but it keeps its value. Pending updates are counted and listed before the run (`shelly list-updates appimage`), what was updated is reported in the notification ("Updated 2 AppImage(s): ..."), and the output goes to the run log; a failed update is reported as a warning. AppImages are not sandboxed and not reviewed by AAU.
- **Service and mirror handling:** optionally checks mirror health and can smart-restart services still using old files, using protected and allowed lists.
- **Notifications and logs:** reports results and action-needed events. Browse run history, warnings, and detailed logs in the terminal or desktop apps.
- **Rollback:** inspect a rollback plan or undo a completed pacman transaction while the required package versions are available.
- **Tray controls:** check status, pause or stop automatic updates, open logs and configuration, or start an update.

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

The installer builds a package from the checked-out source and installs it with pacman. If `./build.sh` has already passed for the same source, the installer reuses that tested build; otherwise, it builds and tests it. It may ask for your sudo password. It does not enable scheduled updates automatically; configure AAU first.

To also install and start the scheduled service immediately:

```bash
./install.sh --units
```

## First run

Open the configuration menu:

```bash
aau --config
```

In **General**, set **Automatic updates** to `yes` if you want the background service. Save with `w`. Saving this setting installs and starts the service; it runs on the configured interval, one hour by default.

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

You can also configure AAU without the menu:

```bash
aau --list                    # show current values
aau --get pm.install         # read one value
aau --set pm.install=yes     # change a value
aau --diff                    # compare with recommended values
aau --defaults                # write recommended defaults
```

See `aau-config --help` for advanced options, including setting values specific to the automatic service.

## Logs and maintenance

```bash
aau --doctor          # check installation and service status
aau --restart-services  # restart services still running old code
aau --history         # recent update runs
aau --log             # open the latest detailed log
aau --warnings        # recent warnings, errors, and stops (● = unread; --no-mark keeps them unread)
aau --refused         # AUR auto-build refusals and reasons
aau --accept-aur      # review and accept pending AUR recipes without building
aau --ab-status       # why a package is (not) built automatically
aau --log, key 4      # AUR tab: state of every auto-built package (Enter: details window), diff, log, retry, accept
aau --ab-retry PKG    # drop the 6 h pause after a failed or refused build
aau --log, key 5      # Status tab: automatic updates, held and ignored packages, restarts, .pacnew, rebuilds, orphans
aau --rollback -n     # preview a rollback
aau --held            # versions held after a rollback (release: aau --unhold PKG|all)
aau --help            # all commands
```

The desktop applications **AAU Config** and **AAU Logs** are also available from your application menu. The tray icon provides quick access to status, pause/stop, logs, configuration, and **Run AAU Update**.

`aau --accept-aur` shows each PKGBUILD with the other files of the recipe and asks for confirmation before saving its recipe for strict mode. Enter `y` to accept or press Enter to skip. It covers pending regular and development updates, including allowlisted `-git` updates detected by AAU. Use `aau --accept-aur PACKAGE ...` to review specific installed AUR packages, including ones that are already up to date. The command uses sudo to save AAU's baselines without building or installing packages. The service still uses its configured allowlists, cooldown and build checks.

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
