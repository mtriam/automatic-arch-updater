# Security and undo

This page describes how AAU limits what it can do on its own, how to undo an
update, and (in more detail) how AUR packages are handled. It describes what the
code does; it is not a guarantee. AAU sits on top of pacman: package signatures,
repository trust and the contents of the packages you install are still your
responsibility.

Useful commands while reading:

```bash
aau --doctor        # installation, config permissions, service state, last runs
aau --plan          # what the service would do now, and where it would stop (installs nothing)
aau --plan --manual # the same for a run you start yourself
aau --refused       # what the AUR auto-build refused, and why
aau --config        # the risk meter (Risk) is in the header of the menu
```

## 1. General model

### Two parts, two privilege levels

The service is split in two:

- `aau-agent.service` runs as **your normal user**. It only starts the root part,
  runs the AUR/Flatpak part and sends notifications.
- `aau-run.service` runs as **root**, is a oneshot, and runs `/usr/lib/aau/aau-root`
  (owned by pacman, not by you).

A polkit rule lets your user **start** `aau-run.service` and nothing else (no stop,
no restart, no other unit). `aau --install` refuses to install the units if the
programs or their directories are not root-owned or are writable by others.

When aau runs as root it does not trust its caller: the `PATH` is reset, `HOME` is
`/root`, and anything that must run as you (AUR check, Arch news, Flatpak, AppImage) is started
through `runuser` in its own session without a controlling terminal.

`aau-run.service` is sandboxed as far as a package manager allows
(`systemd-analyze security aau-run.service`): `NoNewPrivileges`, `PrivateTmp`,
protected kernel logs, a capability bounding set, a system-call filter,
restricted address families, `UMask=0077`. Two things are deliberately **not**
restricted, because package hooks need them: `ProtectHome` and `RestrictNamespaces`.
`ProtectKernelTunables` is off for the same reason: hooks write to `/sys` and `/proc/sys`.
The agent unit is hardened too.

### Warning rules

`~/.config/aau/warn-ignore` (yours) only changes what the tray counts. `/etc/aau/warn-nostop`
lets the service go on after a matching `==> WARNING:`; it is used only if it is a regular
file owned by root and not writable by group or others. Errors are never exempt.

### The config is root-owned

All behaviour comes from one file, `/etc/aau/aau.conf`. It and `/etc/aau` must be
regular, owned by root and not writable by group or others; otherwise the service
**refuses to start**. Saving from `aau --config` goes through sudo and keeps the
previous file as `aau.conf.bak`. Anything that merely runs as your user cannot
change what the service answers.

### The service stops instead of guessing

Unattended means "answer what the config says, stop on everything else". The
service exits with code 3 ("needs you") and sends a notification when:

- a question is configured as `ask`/`stop` (PGP key import, package replacement,
  removal, corrupt-file deletion, provider choice; all default to stopping.
  `.pacnew` files default to `notify`: they are left for you and reported);
- pacman or paru asks a question that is **not in the config** (always a stop);
- a `==> WARNING:` / `==> ERROR:` line or pacman `error:` line appears. From that
  moment **no further question is answered** (plain `warning:` lines are recorded
  and reported, but do not stop the run; see `nt.pacwarn`);
- a password is requested (an expired sudo ticket, for example);
- new Arch Linux news appear (the default is to stop until you have read them with
  `aau`; `au.news = warn` or `skip` goes on without anyone having read them, `warn`
  reports their titles; failing to fetch the news is configurable with `au.newsfail`);
- the run is silent for longer than `AAU_AUTO_IDLE` (1200 s; six times longer while
  a pacman transaction is committing).

The same safe default applies to the rest of the config: the "recommended" values
are the cautious ones, and the menu shows the risk of every value
(safe / low / medium / high). The header line is the **maximum** over all options,
not an average, so one red option is never diluted by many safe ones.

### Safeguards around the update itself

- **Pre-flight** (before `pacman -Syu`): a `/boot` or ESP that is in fstab but not
  mounted, too little free space (`/`, boot partitions), a stale pacman lock. A
  running package manager, or (service only) a battery below 30 % while
  discharging, **postpones** the run (exit 4) instead of failing.
- **No partial upgrades.** The sync databases are copied before `-Sy` and put back
  if the run stops before `-Su` finished. When the AUR check cannot vouch for
  pending chaotic-aur updates, the whole update does not run.
- **Shutdown/sleep inhibitor** while pacman commits.
- **One run at a time** (`/run/aau.lock`): the service and your manual runs queue
  instead of colliding. Your user can read the lock file, so any process running as
  you can hold the lock or stop the agent and delay updates (it cannot change what
  the service installs or answers). While the agent runs, a held lock ends in the
  "no successful update" warning (`nt.stale`).
- **Mirror check (optional, `opt.hm`).** A root-owned copy of `hm` marks unhealthy
  mirrors in your existing lists with a `#UH#` prefix and restores them afterwards.
  It never adds mirrors, refuses symlinked lists, verifies that the only change is
  that prefix, and replaces all lists transactionally with rollback. What happens
  when lists cannot be fixed or the status is unavailable is configurable
  (go / warn / ask / stop, separately for manual and automatic runs).
- **Untrusted text** (Arch news, AUR build logs, refusal reasons) is shown in a
  "raw block": control characters are removed, anything that looks like a `[Y/n]`
  prompt is defused, and no answering rule is ever matched against it. Notification
  text is escaped, so it cannot inject markup.
- **Reboots.** Automatic reboot is off by default. With `au.reboot = yes` for the
  service, a logged-in user gets a notification with Restart now / Postpone /
  Cancel and the reboot is scheduled only after a countdown; if the buttons cannot
  be shown it does not reboot. With nobody logged in it restarts after a short
  delay (20 s).
- **Service restarts.** By default the service restarts nothing and reports the
  services still running old code (`au.services = skip`). `smart` restarts them
  except those on a protected list (display manager, login, network, ssh, ...);
  `all` is flagged as high risk.
- **Pausing.** The tray can pause the service for at most 7 days; a value further
  in the future in the user-owned pause file is ignored.
- **Logs** are private (`0700`/`0600`); the service logs are readable by your group.
  A "no successful update for ..." alert (`nt.stale`, 3 days by default) warns when
  the service silently stops succeeding.

### Notify hook

The agent runs `/etc/aau/notify-hook` (if present) as the normal user, never as root. It runs it only if the file and
its directory belong to root and nobody else can write to them, so a program of the user cannot replace it. Title and
text come partly from pacman and the network: they are passed as one argument and on stdin, without control
characters, and are never evaluated. A hook must treat them as data too. It is stopped after 30 s.

## 2. Undo (`aau --rollback`)

AAU can undo a completed pacman transaction, using what pacman itself logged in
`/var/log/pacman.log`:

```bash
aau --rollback -n        # only show the plan for the newest transaction
aau --rollback           # undo the newest completed transaction that changed packages
aau --rollback 3         # the 3rd newest
aau --rollback 2026-01-01T10:00:01+0100   # by the start timestamp from pacman.log
```

In **aau-logs** press `U` on an entry. A `↺` in the list marks transactions that can
be undone: **green** means libalpm accepted the rollback as a read-only transaction
(dependencies are consistent), **yellow** means that check was incomplete.

What it does:

| The transaction did | Undo does |
|---|---|
| upgraded / downgraded a package | installs the old version from the package cache (`pacman -U`) |
| removed a package | reinstalls it from the cache, else from the repositories (`pacman -S --needed`) |
| installed a package | removes it (`pacman -R`), last, because it may need the newer packages |

Safety checks, all done **before** anything is changed:

- every package must still be in the state the transaction left it in; if a package
  was changed afterwards the rollback is blocked and says which one;
- the exact old package file must exist (checked by name and version with
  `pacman -Qp`), otherwise nothing is changed;
- the dependency check through libalpm (when no repository reinstall is involved);
- the plan is shown and you are asked to confirm; `-n` stops after the plan;
- the aau lock is taken, so the service cannot start in the middle of the undo.

Limits to know about:

- It is not a snapshot. Configuration files, data, databases and anything that is
  not a package are not restored. For that, use filesystem snapshots (btrfs/LVM/
  Timeshift ...) in addition.
- It needs the old files. The cache cleanup (`au.cache`) keeps the newest `au.keepn`
  versions (3 by default) of installed packages, so older updates become impossible
  to undo; set it to 1 only if you do not care about undo. Packages built by the
  AUR auto-build are copied into pacman's cache for this reason.
- A rollback with several kinds of changes uses separate pacman transactions
  (restore, reinstall, remove); a failure in the middle can leave it partially
  applied, and AAU warns about it before asking.
- Afterwards the next run will update the same packages again. To stay on the old
  versions, add them to `IgnorePkg` in `/etc/pacman.conf`.
- Flatpak and AppImage updates are not covered.

## 3. AUR

The AUR is unreviewed user-submitted build code that runs as you (build) and ends up
as files owned by root (install). AAU therefore treats it much more cautiously than
repository packages. Everything below can be turned off completely with
**AUR / local package support** = no.

### Levels, from most to least cautious

| Level | Setting | What happens |
|---|---|---|
| 0 | `aur.master = no` | No paru, no AUR check, no auto-build, no AUR notices. |
| 1 | default for AUR | The service never builds AUR packages. It only reports "N AUR updates waiting". You run `aau`; paru shows you the build files and you accept them. With **Build AUR updates without review** (`pr.noreview = yes`, off by default) your manual runs build them unread; AAU then does not count them as reviewed for strict mode. |
| 2 | + package check (`ck.atoll`, `ck.vaur`, `ck.scan`, `ck.chaotic`) | Before an update, installed AUR and chaotic-aur packages are checked; problems hold packages back. Applies to manual and service runs. |
| 3 | `ab.enable = yes`, package in `strict` mode | The service builds allowlisted updates itself, and the recipe must be the one you last accepted. |
| 4 | `ab.enable = yes`, package in `normal` mode | The same, with all gates, but a changed recipe is not refused as such. |
| 5 | `ab.enable = yes`, package in `relaxed` mode | Baseline comparison and the check of the built package are skipped. Shown in the menu as **high** risk with builds from the AUR, **medium** with builds from VAUR. |

Auto-build is **off by default**, and so is AUR support. The Atoll, VAUR and
aur-scanner checks are on by default and take effect once AUR support or the
chaotic-aur check is on. A new config switches those two on when it finds paru or
a `[chaotic-aur]` repository.

### The package check (levels 1-2)

`aau --aurck [-v] [package ...]` runs it by hand; it also runs before an update when
relevant packages are pending (`AAU_AURCK=0` skips it). It runs as your normal user
in a clean environment with an empty temporary `HOME`, so your dotfiles cannot bend it.

- **Atoll check** (`ck.atoll`): the package must exist on the Atoll mirror and be
  served with content.
- **Auto-build of a local package** (one with a folder, `aau --local-add`): only in
  `strict` mode. `aau --accept-aur NAME` (sudo) shows `PKGBUILD`, the local files in
  `source`, `install` and `changelog`, and root records their hashes. The service
  reads them with your rights, not root's, compares them before anything of the recipe
  runs, and builds a copy in the sandbox. Any difference stops the build until you
  review again, with one exception: what `makepkg` writes after `pkgver()` (a new
  `pkgver` and `pkgrel=1`, with the checksums, the other files and the rest of
  `.SRCINFO` unchanged) is recorded as accepted. If the changed recipe gives nothing to build (literal `epoch`,
  `pkgver` and `pkgrel` not above the installed version, no `pkgver()`, no git source,
  no rebuild for changed libraries), this is shown in the AUR tab as waiting for review
  instead of being reported as refused. `aau --local-update NAME` asks for the review
  before it builds, and builds nothing if you say no. The scan, if on, comes before
  the review, so a recipe you refuse after it is not recorded. When the new commits change the
  `PKGBUILD` (not only its version), or an `*.install` file and no file besides the
  `PKGBUILD`, `.SRCINFO` and `*.install` files, this is the only
  question: they are pulled first, the changed files are listed, and the pull is
  undone if you say no. Other commits ask only whether to pull. A package that is not installed
  yet is reviewed after the install. From the review to the end of the install it holds
  the lock of the aau runs, so the service does not build the package at the same time. After saving the config, `aau-config` offers the reviews that are due
  (strict: new or changed; normal AUR packages: a first baseline). For that root keeps
  a readable copy of the accepted commit and hashes in `/var/lib/aau/reviewed`; it
  never decides about a build. Files the `PKGBUILD` reads in another way are not copied. Sources must
  be local files, `https` or `git+https`, with at most one git source that can move.
  The source code is **not** reviewed. A build starts for a higher `pkgver`/`pkgrel`,
  a new upstream commit (`ab.cooldown` applies) or changed libraries.
- **Local packages**: a foreign package that neither Atoll nor the AUR knows, and
  that was never seen there, is shown as `local` and is not checked (it is reported
  once). If it has a directory (`aau --local-add`) and the security scan is on, the
  recipe files there are scanned; a finding is shown in the check but does not hold
  back the AUR updates. One that disappears from the AUR, or a local name that later appears there,
  is a problem. The history is in `/var/lib/aau-aur-seen` (service) and
  `~/.local/state/aau/aur-seen` (manual runs); delete a line to start over for that
  name. A package removed from the AUR before the first run looks local.
- **VAUR check** (`ck.vaur`): a package that VAUR lists as unsafe or held, or does
  not have, is a problem.
- **aur-scanner** (`ck.scan`, off by default; command `aur-scan`, fails on `high` findings): scans
  the package. If `aur-scan` is not installed, the scan is skipped with a warning,
  here and in the auto-build.
- **chaotic-aur** (`ck.chaotic`): installed chaotic-aur packages are included.
- `ck.ignore` lists packages that skip these checks, all of them or the named ones
  (`foo:scan,vaur`). They still pass the other auto-build gates.

A package with a problem is **held back** (chaotic-aur: `pacman -Syu --ignore ...`,
with a warning about partial upgrades; AUR: not updated in that run). If the check
itself cannot run (curl, jq or git missing, no network, scanner timeout on everything), the
chaotic-aur update does not run at all rather than going on unverified. A timeout or
network error of the scanner is reported as "not scanned", not as a finding.

### Auto-build (levels 3-5)

Scope: only **installed** packages that are marked BUILD in **Packages**
(`ab.pkgs`, exact names, each with its own mode) can be updated; new packages are
never installed. For `-git` packages only https git sources are accepted and their
upstream code is never reviewed, so check trusted projects only. `-svn`, `-hg` and
similar are never auto-built.
AUR *dependencies* are never installed; repository dependencies only with
`ab.deps = yes`, and only when the system is fully upgraded.

Pipeline for each package, stopping at the first "no":

1. **Quiet machine.** Enough free memory (`ab.minmem`, 3 GB) and optionally a quiet
   CPU (`ab.cpuwait`). Waiting is not a failure and sends no notification; the agent
   looks again every `ab.retry` minutes.
2. **Cooldown** (`ab.cooldown`, 3 days). Counted from the moment root **first saw**
   the commit, never from the commit date, which the committer controls. For `-git`
   packages the upstream commit has to cool down as well.
3. **Baseline** (normal and strict). `/var/lib/aau/aur/<base>` (root-owned) stores
   the last accepted commit, **maintainer**, **source hosts**, the SHA-256 of every
   **`.install` script**, and which sources have no checksum (`SKIP`). A new
   maintainer, a new source host, a new or changed `.install`, or a new unchecksummed
   source is refused. There is no baseline until you update the package once with
   `aau`, or accept it with `aau --accept-aur PACKAGE` (it asks per package; nothing is
   built). It shows the diff against the recorded recipe first and the whole recipe on `p`; the
   whole recipe is shown unasked when there is no record, the diff is cut or empty, or a binary
   file changed. The record may come from the service, without anyone having read it.
4. **aur-scanner** on the package (`ck.scan`), then a re-check that the AUR
   repository did not change while scanning.
5. **Build as a separate user** (`aau-build`, no login, no sudo): clean environment,
   no terminal. Reading the recipe already runs its top level, so the home of the
   build user is emptied and the repository cloned again before the scan and the
   build. Sources are downloaded first (with network), then the facts of the
   PKGBUILD are collected **again**; if they differ the build is refused. Compilation
   runs in an **empty network namespace** (loopback only), at idle CPU/IO priority,
   with time limits. When it ends, every process of the build user is killed and the
   result is read by root only afterwards.
   Every command of the build user (git, makepkg, aur-scan, unpacking) runs in its
   own transient systemd unit: read-only system, no `/home`, no `/var/lib/aau`, an
   empty `/run` (no D-Bus) apart from the resolver files, no capabilities, limits
   for memory (80 %), tasks and file size. With network, localhost and private
   IPv4 / ULA IPv6 ranges are blocked. With nss-resolve no name server is
   excepted; without it only non-loopback name servers of `/etc/resolv.conf`
   are (all ports of those), so a local resolver does not work there.
   Not covered: the total disk use, hosts
   of your LAN with public IPv6 addresses, and the world-readable rest of the system.
6. **Check of the built package** (normal and strict), by comparing it with what is
   installed: no new setuid/setgid bit (only one the installed file already has, for the same
   owner or group, with no extra permissions) and no new or changed file capability
   (`security.capability` extended attribute); no
   device node, fifo or other special file; no path listed twice; a hard link only
   as an identical copy of a file of the same package; no new file owned by a
   normal user or writable by everyone; no library that claims the SONAME of a
   library of another package (`ldconfig` would repoint it) and no new library
   link that leads out of the package; no
   absolute, `//`, `./` or `..` path and no file below a symlink of the same
   package; no new file in sensitive places (`etc/`,
   `boot/`, pacman hooks, systemd units, udev, polkit, D-Bus policy, sysusers/tmpfiles,
   modules ..., and files that run by themselves when a program starts: a new `*.pth`,
   `sitecustomize.py` or `usercustomize.py` in Python's `site-packages`, a new fish
   `vendor_conf.d` snippet, and a new `usr/bin/checkrebuild`, `msgunfmt` or `gettext`: the root part
   runs those by name when they exist); new files only in harmless locations or in directories the package
   already used; hooks, units and rules that already exist must be byte-identical;
   entries in `etc/` and `boot/` are read directly from the new archive. Content,
   type, ownership, mode and link targets must match the installed package's
   recorded mtree. The new mtree must match the archive for future upgrades.
   Local edits do not count as changes. A `.INSTALL` scriptlet must be
   **identical** to the installed one, or to the script you accepted with the recipe
   (`aau --accept-aur`; a later change needs a new review). No new `Provides`, `Conflicts With` or
   `Replaces` entries are allowed, and new dependencies must already be installed.
   The contents of other files (programs, libraries, helpers) are not compared: an
   update changes them. An unchanged `.INSTALL`, hook or unit that runs such a file
   runs the new version as root.
7. **Integrity and identity.** The file is hashed before the checks, after them and
   after copying into the root-owned `/var/lib/aau/pkgs`; any difference refuses it.
   Only a package that is foreign (AUR) and on an allowlist is accepted, and its
   version must be newer than the installed one. For `-git` packages the built
   commit must be the upstream HEAD that was checked.
8. **Install** with `pacman -U` as root, behind the same pre-flight and inhibitor as
   any update. The baseline is updated only after a successful install; a failed
   build is not retried for 6 hours.

### Source (`ab.source`)

- **vaur** (default): build files and versions come from VAUR (vaur.butterfly.so), an
  AI-reviewed copy of the AUR run by a third party. Packages it lists as unsafe or held,
  or does not have, are not built. It can lag the AUR, and there is no fallback to it.
  aur-scanner scans the downloaded files.
- **aur**: the AUR itself.

All gates above apply to both. Manual runs use the same source: aau passes it to paru
(`--aururl`, `--aurrpcurl`), whatever `paru.conf` says, and moves aside cached clones of the
other source. `paru` typed by hand follows `paru.conf`.

If the AUR check objects to some packages in a manual run, only those (and pending packages
tied to them by a dependency) are held back. An aur-scanner finding, or a check that could
not run, still skips all AUR updates.

### Modes (per package)

In `ab.pkgs`: `foo bar:strict baz-git:relaxed` (no suffix = normal). Packages of one
pkgbase are built together and use the strictest of their modes.

- **normal** (default): every gate above.
- **relaxed**: no baseline comparison and no check of the built package. aur-scanner
  (if enabled), cooldown, version/integrity checks and the build isolation stay.
  Baselines are not updated in this mode, so after going back to normal a package
  can be refused until you have reviewed it.
- **strict**: everything in normal, plus an exact comparison of the reviewed
  recipe files, including `.SRCINFO`. The service reads the files as data and
  checks them before starting the build and again after preparation. A plain
  version bump passes without a new review: literal `pkgver=` / `pkgrel=` lines,
  the same values in `.SRCINFO` (also inside sources and version relations) and,
  only with a new `pkgver`, new hex checksums. Any other recipe edit needs a
  review. For VCS packages, makepkg
  can still update its generated package version during preparation. Use
  `aau --accept-aur PACKAGE` to review a recipe, or review and install it manually
  with `aau`. The manual review marker is valid for two days and used once. Strict
  records from earlier versions require a fresh review.

### Refusals

A refusal on security grounds is loud on purpose: a **critical notification**, a warning in
`aau --warnings`, and a line in `aau --refused`. Nothing is installed. Review the
package (AUR page, diff), then update it with `aau`, or take it off the allowlist.
"Not now" reasons (cooling down, build failed, scanner could not reach AUR) are
reported as notes and are not security refusals.

### What this does **not** protect against

- Malicious **upstream** code behind an unchanged source address. The scanner reads
  the PKGBUILD, not the program being compiled; for `-git` packages the upstream is
  not reviewed at all.
- A compromise that does not trip a gate: only the **host** of a source is compared,
  not its path, so a new repository on the same host passes (cooldown and scanner are
  the other gates).
- Code that runs when you start the new program. The gates restrict what the
  package may install into root-run places; they do not make an unreviewed program
  safe to execute.
- **Host, `SKIP` and `.install` gates against a deliberate bypass (normal).** The source hosts, the unchecksummed sources and the names of the
  `.install` scripts come from `makepkg --printsrcinfo`, which is bash that first
  **sources the PKGBUILD**. Code in the PKGBUILD can redefine `printf` or the helper
  functions of makepkg and so leave a new host, a source without a checksum or an
  `install=` line out of that output. This follows from how bash works; it has not
  been tried against a real makepkg. These gates catch careless or unsophisticated
  changes; they do **not** stop a maintainer who sets out to evade them. Not based
  on that output: the maintainer (from the AUR, not from the PKGBUILD), the cooldown
  and the check of the built package (gate 6, not in relaxed mode), which compares
  the `.INSTALL` that is really in the package. Gate 6 does not see where the sources
  came from.
- **A recipe that lies about itself.** The facts behind the baseline and the strict
  fingerprint (the hashes of `build()`, `package()`, variables, sources) are computed by
  *running* the PKGBUILD in a shell and asking that shell about its own functions. A
  PKGBUILD can define functions named like the shell commands used for that
  (`declare`, `compgen`, `sha256sum` ...) and so report the fingerprint of the recipe
  you accepted while its `package()` does something else. This was reproduced for the
  function fingerprints; commands run at top level do show up in the trace and are
  not hidden that way. The check of the **built package** (gate 6) and the
  cooldown do not rely on what the recipe says about itself, so they still apply, but
  **strict mode is a review aid against careless changes, not a guarantee against a
  maintainer who is working to evade it.** Only list packages whose maintainers you
  trust.
- **Your own changes in the folder of a local package.** The accepted recipe limits what
  the **service** builds, not what runs under your account. `aau logs` (tabs AUR and
  Status), `aau --local-status`, `--local-add` and `--local-check` run
  `makepkg --printsrcinfo` there with your rights: the top-level commands of the PKGBUILD
  run, reviewed or not. So after your own `git pull` or an edit, an unreviewed PKGBUILD
  can run as soon as one of these reads the folder. Without auto-build, and for a package
  that is not installed yet, `aau --local-update` also builds what is there; after a
  manual pull it does not show you those changes again. A file that the PKGBUILD reads
  but does not name in `source`, `install` or `changelog` is never part of the review.
  Treat such a folder like one where you run `makepkg` yourself: read the changes before
  you pull them (`git fetch`, then `git diff HEAD...@{u}`).
  `aau --local-update` with auto-build pulls a changed recipe before it asks: until you
  answer, another `aau logs` window can run it, and it stays in the folder if the command
  is killed (`kill -9`, power loss) or the pull cannot be undone.

### A sensible setup

1. Keep AUR at level 1 for anything you do not use every day; review with `aau`.
2. Switch on the package check (`ck.scan`, `ck.atoll`) if you use AUR or chaotic-aur.
3. If you use auto-build, use **strict**, list only packages and projects you trust,
   keep the cooldown at 3 days or more, keep the scanner on, and read `aau --refused`.
4. Avoid `relaxed`, `ab.deps = yes` and relaxed packages unless you accept the risk
   the menu shows for them.
