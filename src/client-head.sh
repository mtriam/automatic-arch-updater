#!/usr/bin/env bash
# shellcheck disable=SC2053,SC2178,SC2128,SC2100,SC2034,SC2329,SC2012,SC2015,SC2001,SC2018,SC2217,SC2119,SC2120
# SC2034/SC2329 stay disabled: common.sh and conflib.sh are shared by several binaries (each uses only part of them),
# and a trap is not seen as a call. SC2053 = intentional glob match. Review the rest of the list, do not extend it.
# upd - system update with answers driven by ONE config file. The update steps are
# built in (they replace arch-update): updates list, Arch news, pacman -Syu, AUR via
# paru, Flatpak, service restarts, orphans, cache, pacnew, reboot.
#
# One config (/etc/upd/upd.conf, root-owned), two ways to run the same steps:
#   - the background service (upd-agent.service as you + upd-run.service as root, every 1h by
#     default) answers yes/no/skip as configured and STOPS + notifies when it meets "ask" (or a
#     warning, or new Arch news). It never builds AUR packages through paru: it only reports that they wait
#     (opt-in exception: the AUR auto-build of allowlisted packages, see upd --config);
#   - you run "upd" and answer exactly those "ask" questions yourself (and build AUR).
#
#   upd                run it yourself (first run: opens the setup menu)
#   upd --install [30m] install and start the service; an interval is saved to the config
#   upd --remove       stop and remove the service
#   upd --config       menu: choose what upd answers for every question
#   upd --defaults     write the recommended defaults, no menu
#   upd --list         show every question with its current setting
#   upd --check        self-test of the rule order only (not of the expect run)
#   upd --log / --history / --warnings   look at the logs of manual and service runs
#   upd --aurck [-v] [pkg]  the built-in AUR check (also runs before every update; UPD_AURCK=0 skips it;
#                      chaotic-aur packages are checked too; if the check fails, those with a
#                      pending update are held back from pacman -Syu)
#   upd --agent [--every 30m]   what upd-agent.service runs (normal user); the root part is upd-run.service
#
# Install:  ./deploy.sh [--units]   builds upd and upd-root from src/ and installs both (root-owned);
#           then: upd --install
# Needs:    expect, pacman-contrib (checkupdates, paccache, pacdiff), python3 (Arch news),
#           gettext (msgunfmt) for the localized pacman/paru questions, polkit, systemd,
#           optional: paru (AUR), flatpak, libnotify (notify-send)
# Run as:   your user (steps needing root use sudo)
# Logs:     ~/.local/state/upd/ (service: /var/lib/upd/, readable for your group), last 10 runs, last.log = newest
# Debug:    UPD_DEBUG=1 upd   (expect internals -> ~/.local/state/upd/upd.debug)

UPD_VERSION="@VERSION@"   # stamped by deploy.sh

