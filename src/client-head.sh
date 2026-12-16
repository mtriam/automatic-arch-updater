#!/usr/bin/env bash
# shellcheck disable=SC2053,SC2178,SC2128,SC2100,SC2034,SC2329,SC2012,SC2015,SC2001,SC2018,SC2217,SC2119,SC2120
# SC2034/SC2329 stay disabled: common.sh and conflib.sh are shared by several binaries (each uses only part of them),
# and a trap is not seen as a call. SC2053 = intentional glob match. Review the rest of the list, do not extend it.
# aau - system update with answers driven by ONE config file. The update steps are
# built in (they replace arch-update): updates list, Arch news, pacman -Syu, AUR via
# paru, Flatpak, service restarts, orphans, cache, pacnew, reboot.
#
# One config (/etc/aau/aau.conf, root-owned), two ways to run the same steps:
#   - the background service (aau-agent.service as you + aau-run.service as root, every 1h by
#     default) answers yes/no/skip as configured and STOPS + notifies when it meets "ask" (or a
#     warning, or new Arch news). It never builds AUR packages through paru: it only reports that they wait
#     (opt-in exception: the AUR auto-build of allowlisted packages, see aau --config);
#   - you run "aau" and answer exactly those "ask" questions yourself (and build AUR).
#
#   aau                run it yourself (first run: opens the setup menu)
#   aau --install [30m] install and start the service; an interval is saved to the config
#   aau --remove       stop and remove the service
#   aau --config       menu: choose what aau answers for every question
#   aau-tray           desktop tray applet: service state, logs, config, manual update
#   aau --defaults     write the recommended defaults, no menu
#   aau --list         show every question with its current setting
#   aau --check        self-test of the rule order only (not of the expect run)
#   aau --log / --history / --warnings   look at the logs of manual and service runs
#   aau --aurck [-v] [pkg]  the built-in AUR check (also runs before every update; AAU_AURCK=0 skips it;
#                      chaotic-aur packages are checked too; if the check fails, those with a
#                      pending update are held back from pacman -Syu)
#   aau --agent [--every 30m]   what aau-agent.service runs (normal user); the root part is aau-run.service
#
# Install:  ./install.sh [--units]  builds the package from this tree (./build.sh) and installs it with pacman;
#           then: aau --install
# Needs:    expect, pacman-contrib (checkupdates, paccache, pacdiff), python3 (Arch news),
#           gettext (msgunfmt) for the localized pacman/paru questions, polkit, systemd,
#           tray applet: python-gobject and libayatana-appindicator (GNOME Shell also needs AppIndicator support),
#           optional: paru (AUR), flatpak, libnotify (notify-send)
# Run as:   your user (steps needing root use sudo)
# Logs:     ~/.local/state/aau/ (service: /var/lib/aau/, readable for your group), last 10 runs, last.log = newest
# Debug:    AAU_DEBUG=1 aau   (expect internals -> ~/.local/state/aau/aau.debug)

AAU_VERSION="@VERSION@"   # stamped by build.sh

