# tests/gate.sh - sourced by tests/run.sh: ab_pkg_gate with stubs (no root, no network, no real bsdtar)
PK="$TMPD/pk"; GDB="$TMPD/db"; INST="$TMPD/installed"

save_fn ab_run
ab_run() { [ "${1:-}" = -n ] && shift; "$@"; }
bsdtar() {
  case "$1" in
    -cf)  # "bsdtar -cf - --format=pax @pkg": the package as a pax stream (a prepared one when a test wants xattrs)
          if [ -f "$PK/_caps.tar" ]; then cat -- "$PK/_caps.tar"
          else
            (cd "$PK/files" && find . -mindepth 1 -printf '%P\0' |
              tar --null --no-recursion --owner=0 --group=0 -cf - -T -)
          fi ;;
    -tf)  if [ -f "$PK/_lst" ]; then cat -- "$PK/_lst"; else find "$2/files" -type f -printf '%P\n' 2>/dev/null | sort; fi ;;
    -tvf) find "$2/files" -type f -printf '%M 1 root root %s Jan 1 00:00 %P\n' 2>/dev/null ;;
    -xOf) cat -- "$2/files/$3" 2>/dev/null ;;
  esac
}
pacman-conf() { echo "$GDB/"; }
pacman() {
  case "$1" in
    -Ql)  cat "$PK/_ql" 2>/dev/null ;;
    -Qi)  cat "$PK/_qi" 2>/dev/null ;;
    -Qpi) cat "$PK/_qpi" 2>/dev/null ;;
    -Q)   echo "pkg 1.0-1" ;;
    -Qmq) echo pkg ;;
    -T)   shift 2; local d n
          for d in "$@"; do n=${d%%[<>=]*}; grep -qxF -- "$n" "$INST" || echo "$d"; done ;;
  esac
}

addf() { # path [mode] [content]  - a file in the package being built
  mkdir -p "$PK/files/$(dirname "$1")"
  printf '%s' "${3:-data}" > "$PK/files/$1"
  chmod "${2:-644}" "$PK/files/$1"
}
oldf() { printf 'pkg /%s\n' "$1" >> "$PK/_ql"; }   # a file that is already installed
capf() { # path - the package carries a file capability on that path (a pax xattr header, as bsdtar reads it)
  python3 - "$PK/_caps.tar" "$1" <<'PY'
import io, sys, tarfile
t = tarfile.open(sys.argv[1], "w", format=tarfile.PAX_FORMAT)
ti = tarfile.TarInfo(sys.argv[2]); ti.mode = 0o755; ti.size = 4
ti.pax_headers = {"SCHILY.xattr.security.capability": "\x01\x00\x00\x02" + "\x00" * 16}
t.addfile(ti, io.BytesIO(b"ELF\n")); t.close()
PY
}

mkpkg() {
  rm -rf "$PK" "$GDB"; mkdir -p "$PK/files" "$GDB/local/pkg-1.0-1"
  : > "$PK/_ql"; : > "$INST"
  Q_OP=None; Q_OC=None; Q_OR=None; Q_OD=None
  Q_NP=None; Q_NC=None; Q_NR=None; Q_ND=None
  addf usr/bin/foo 755; oldf usr/bin/foo
}
writeq() {
  printf 'Name : pkg\nProvides : %s\nConflicts With : %s\nReplaces : %s\nDepends On : %s\n' \
    "$Q_OP" "$Q_OC" "$Q_OR" "$Q_OD" > "$PK/_qi"
  printf 'Name : pkg\nProvides : %s\nConflicts With : %s\nReplaces : %s\nDepends On : %s\n' \
    "$Q_NP" "$Q_NC" "$Q_NR" "$Q_ND" > "$PK/_qpi"
}
gate()   { writeq; AB_WHY=""; ab_pkg_gate "$PK" pkg >/dev/null 2>&1; GRC=$?; }
accept() { gate; if [ "$GRC" = 0 ]; then ok; else bad "gate: $1" "rc=0" "rc=$GRC why=[$AB_WHY]"; fi; }
refuse() { gate; if [ "$GRC" = 1 ] && [[ $AB_WHY == *"$2"* ]]; then ok; else bad "gate: $1" "rc=1, why contains [$2]" "rc=$GRC why=[$AB_WHY]"; fi; }

_mt() { # path [previous content] [mode]
  local digest
  digest=$(printf '%s' "${2:-data}" | sha256sum | cut -d' ' -f1)
  {
    printf '#mtree\n/set uid=0 gid=0 type=dir mode=755\n./%s\n' "${1%%/*}"
    printf './%s type=file mode=%s sha256digest=%s\n' "$1" "${3:-644}" "$digest"
  } | gzip > "$GDB/local/pkg-1.0-1/mtree"
  cp "$GDB/local/pkg-1.0-1/mtree" "$PK/files/.MTREE"
}

# --- base
mkpkg; accept "clean package"
mkpkg; addf .hidden/file; refuse "new hidden top-level path" "outside the allowed locations"
mkpkg; rm -rf "$PK/files"; mkdir -p "$PK/files"; refuse "empty file list" "cannot list"

# --- setuid / setgid
mkpkg; addf usr/bin/evil-xyz 4755; refuse "new setuid" "new setuid/setgid file usr/bin/evil-xyz"
mkpkg; addf usr/bin/evil-xyz 2755; refuse "new setgid" "new setuid/setgid"
mkpkg; addf "usr/bin/my tool" 4755; refuse "setuid with a space in the name" "usr/bin/my tool"

# --- a build refused only for its config is kept, and installed after "y" without another build
AB_HELD="$TMPD/held-g"; AB_DIR="$TMPD/abdir"; AB_STATE="$TMPD/abstate"; mkdir -p "$AB_STATE" "$AB_DIR"
AAU_AB_PKGS=pkg
save_fn ab_home_reset; save_fn pm_run; save_fn update_preflight; save_fn ab_cache_keep; save_fn getent
getent() { :; }
ab_home_reset() { rm -rf "$AB_DIR"; mkdir -p "$AB_DIR/out"; }
update_preflight() { :; }; ab_cache_keep() { :; }
pm_run() { echo "$*" >> "$TMPD/pm-calls"; }
cfgpkg() { # a package whose only difference is the content of a config file
  mkpkg; addf etc/app.conf 644 new; oldf etc/app.conf; _mt etc/app.conf old
  cp "$GDB/local/pkg-1.0-1/mtree" "$TMPD/mtree.old"; _mt etc/app.conf new
  cp "$TMPD/mtree.old" "$GDB/local/pkg-1.0-1/mtree"; writeq
  tar -C "$PK" -cf "$TMPD/pkg-2-1-any.pkg.tar.zst" files
}
# the stubbed bsdtar reads the files of "$PK", whatever copy it is given
eval "$(declare -f bsdtar | sed '1s/bsdtar/bsdtar_pk/')"
bsdtar() {
  case "$1" in
    -cf) bsdtar_pk "$1" "$2" "$3" "@$PK" ;;
    -xOf)
      case "${MOCK_CONFIG_READ:-}" in
        failed) return 1 ;;
        wrong) printf 'different'; return 0 ;;
      esac
      bsdtar_pk "$1" "$PK" "${3:-}" ;;
    *) bsdtar_pk "$1" "$PK" "${3:-}" ;;
  esac
}
cfgpkg; : > "$TMPD/pm-calls"
heldtest=$TMPD/pkg-2-1-any.pkg.tar.zst
heldsha=$(sha256sum < "$heldtest" | cut -d' ' -f1)
AB_WHY="changed config file(s): ./etc/app.conf"
ab_hold "$heldtest" pkg pkg "$(printf '%064d' 0)" >/dev/null
eq "kept: the archive must match the checked digest" "" "$(ab_held_list)"
ab_hold "$heldtest" pkg pkg "$heldsha" >/dev/null
eq "kept: config-only refusal keeps the package" pkg "$(ab_held_list)"
for kind in failed wrong; do
  out=$(MOCK_CONFIG_READ=$kind STATE_DIR="$TMPD" ab_accept_build pkg <<<"y"); rc=$?
  eq "kept: $kind config read prevents offering install" "1 0 0" \
     "$rc $(grep -c 'with these changes?' <<<"$out") $(wc -l < "$TMPD/pm-calls")"
done
eq "kept: a stricter mode invalidates the older build" "" "$(AAU_AB_PKGS=pkg:strict ab_held_list)"
out=$(STATE_DIR="$TMPD" ab_accept_build pkg <<<"n"); rc=$?
eq "kept: answering no" "10 0" "$rc $(wc -l < "$TMPD/pm-calls")"
eq "kept: the new content is on the screen" 1 "$(grep -c "^+new" <<<"$out")"
STATE_DIR="$TMPD" ab_accept_build pkg <<<"y" >/dev/null; rc=$?
eq "kept: yes installs the kept file once" "0 1" "$rc $(grep -c 'pacman -U' "$TMPD/pm-calls")"
eq "kept: gone after the installation" "" "$(ab_held_list)"
cfgpkg; addf usr/bin/evil-xyz 4755
ab_hold "$heldtest" pkg pkg "$(sha256sum < "$heldtest" | cut -d' ' -f1)" >/dev/null
eq "kept: another objection, nothing kept" "" "$(ab_held_list)"
# a changed config file together with an install script that was accepted with the recipe
cfgpkg; addf .INSTALL 644 "echo new"; printf '%s' "echo hi" > "$GDB/local/pkg-1.0-1/install"
tar -C "$PK" -cf "$heldtest" files
heldsha=$(sha256sum < "$heldtest" | cut -d' ' -f1)
AB_WHY="changed config file(s): ./etc/app.conf"
ab_hold "$heldtest" pkg pkg "$heldsha" >/dev/null
eq "kept: an install script nobody reviewed, nothing kept" "" "$(ab_held_list)"
AB_INSTALL_OK="$(printf '%s' "echo new" | sha256sum | cut -d' ' -f1) "
ab_hold "$heldtest" pkg pkg "$heldsha" >/dev/null
AB_INSTALL_OK=""
eq "kept: a reviewed install script and a changed config" pkg "$(ab_held_list)"
: > "$TMPD/pm-calls"
STATE_DIR="$TMPD" ab_accept_build pkg <<<"y" >/dev/null; rc=$?
eq "kept: it is installed after yes" "0 1" "$rc $(grep -c 'pacman -U' "$TMPD/pm-calls")"
out=$(
  manifest() {
    printf '#mtree\n./etc/tool type=link mode=777 uid=0 gid=0 link=%s\n' "$1" |
      gzip | python3 -I -c "$AB_PACKAGE_PY" installed | cut -f2-
  }
  AB_CONF_OLD=$(manifest ../tool-old)
  AB_CONF_NEW=$(manifest ../tool-new)
  ab_conf_show "$PK" | awk -F '\t' '/^[-+] / { print $NF }'
)
eq "kept: symlink review shows both targets" $'"../tool-old"\n"../tool-new"' "$out"
eval "$(declare -f bsdtar_pk | sed '1s/bsdtar_pk/bsdtar/')"
restore_fn ab_home_reset; restore_fn pm_run; restore_fn update_preflight; restore_fn ab_cache_keep; unset -f getent bsdtar_pk
unset AAU_AB_PKGS

# The manual client offers kept packages only after the ordinary run releases its lock.
out=$(
  lock=$TMPD/manual-kept.lock
  st_get() { echo pkg; }
  held_offer() { flock -n "$lock" printf '%s\n' "$*"; }
  AUTO=0; EXPECT_SCRIPT=; LOG=$TMPD/manual-kept.log
  : > "$lock"
  eval "$(sed -n '/^if \[ -e \/run\/aau\.lock \] && command -v flock.*then$/,/^# 75 =/p' src/client.sh |
    sed -e "s|/run/aau.lock|$lock|g" -e 's/expect -c "\$EXPECT_SCRIPT"/true/g')"
)
eq "kept: the manual offer can acquire the same lock" pkg "$out"

# --- shell completions
AB_ZSH_STOCK="$TMPD/zsh-stock"; AB_FISH_STOCK="$TMPD/fish-stock"
mkdir -p "$AB_ZSH_STOCK/Unix" "$AB_FISH_STOCK"; : > "$AB_ZSH_STOCK/Unix/_sudo"; : > "$AB_FISH_STOCK/ls.fish"
z=usr/share/zsh/site-functions
mkpkg; addf "$z/_foo" 644 '#compdef foo'; accept "zsh completion of the package's own command"
mkpkg; addf "$z/_sudo";                     refuse "zsh file shadows a stock one" "takes over"
mkpkg; addf "$z/_zzz" 644 '#compdef sudo';  refuse "zsh compdef of another command" "takes over"
mkpkg; addf usr/share/fish/vendor_completions.d/ls.fish; refuse "fish completion shadows a stock one" "takes over"
mkpkg; addf usr/share/fish/vendor_functions.d/ls.fish;   refuse "new fish function" "sensitive"

# --- sensitive locations (AB_SENS_RE)
mkpkg; addf etc/evil.conf;                          refuse "new file in etc/" "sensitive"
mkpkg; addf usr/share/libalpm/hooks/x.hook;         refuse "new libalpm hook" "sensitive"
mkpkg; addf usr/lib/systemd/system/x.service;       refuse "new systemd unit" "sensitive"
mkpkg; addf usr/lib/udev/rules.d/70-x.rules;        refuse "new udev rule" "sensitive"
mkpkg; addf etc/evil.conf; oldf etc/evil.conf;      _mt etc/evil.conf; accept "file in etc/ was already in the package"
mkpkg; addf usr/share/doc/pkg/etc/readme;           accept "etc/ in the middle of a path does not count"
mkpkg; addf usr/share/dbus-1/system.d/x.conf;       refuse "new dbus policy" "sensitive"
mkpkg; addf usr/share/dbus-1/system-services/x.service; refuse "new dbus service" "sensitive"

# --- commands that the root part runs by name when they exist (optional dependencies): root's PATH ends in /usr/bin
mkpkg; addf usr/bin/checkrebuild 755;                  refuse "new usr/bin/checkrebuild (root runs it by name)" "usr/bin/checkrebuild"
mkpkg; addf usr/bin/msgunfmt 755;                      refuse "new usr/bin/msgunfmt (root runs it by name)" "usr/bin/msgunfmt"
mkpkg; addf usr/bin/gettext 755;                       refuse "new usr/bin/gettext (root runs it by name)" "usr/bin/gettext"
mkpkg; addf usr/bin/checkrebuild 755; oldf usr/bin/checkrebuild; accept "a checkrebuild that the package already shipped"
mkpkg; addf usr/bin/pkg-helper 755;                    accept "an ordinary new program in usr/bin"
mkpkg; addf usr/bin/gettext-tool 755;                  accept "a name that only starts like one of them"

# --- file capabilities (xattr security.capability): setuid one level down, invisible in bsdtar -tv
mkpkg; addf usr/bin/evil-cap 755; capf usr/bin/evil-cap;  refuse "new file capability" "new file capability on usr/bin/evil-cap"
mkpkg; addf usr/bin/evil-cap 755; capf usr/bin/evil-cap; oldf usr/bin/evil-cap; refuse "capability on a file the system does not have capable" "new file capability"
mkpkg; accept "no capability anywhere (empty pax stream is fine)"

# --- a capability must be exactly the installed one (the reader of the installed file is mocked)
_cap_py=$AB_CAP_PY
AB_ROOT="$TMPD/sroot"; mkdir -p "$AB_ROOT/usr/bin"
: > "$AB_ROOT/usr/bin/cap-tool"
AB_CAP_PY='print("01000002" + "00" * 16)'
mkpkg; addf usr/bin/cap-tool 755; oldf usr/bin/cap-tool; capf usr/bin/cap-tool
accept "the same capability as the installed file"
AB_CAP_PY='print("01000002" + "20" + "00" * 15)'
refuse "another capability than the installed one" "new file capability"
AB_CAP_PY='print("01000002" + "00" * 16)'
mv "$AB_ROOT/usr/bin/cap-tool" "$AB_ROOT/usr/bin/cap-target"
ln -s cap-target "$AB_ROOT/usr/bin/cap-tool"
refuse "a symlink does not lend its target's capability" "new file capability"
AB_CAP_PY=$_cap_py

# --- set-id bits one by one, against a fake root
: > "$AB_ROOT/usr/bin/owner"; chmod 4755 "$AB_ROOT/usr/bin/owner"
: > "$AB_ROOT/usr/bin/grp"; chmod 2755 "$AB_ROOT/usr/bin/grp"
ln -sf grp "$AB_ROOT/usr/bin/lnk"
sid() { ab_setid_gate "$(printf 'suid\t%s\t%s\t%s\t%s\n' "$1" "$(id -u)" "$(id -g)" "$2")"; }
rc_is "set-id: the same setuid bit and owner"      0 sid usr/bin/owner 4755
rc_is "set-id: the same setgid bit"               0 sid usr/bin/grp 2755
rc_is "set-id: setgid must not become setuid"     1 sid usr/bin/grp 4755
rc_is "set-id: no wider permissions"              1 sid usr/bin/grp 2777
rc_is "set-id: a symlink does not lend its bits"  1 sid usr/bin/lnk 2755
AB_ROOT=""

# --- a member below a symlink of the same package
mkpkg
python3 - "$PK/_caps.tar" <<'PY'
import io, sys, tarfile
t = tarfile.open(sys.argv[1], "w", format=tarfile.PAX_FORMAT)
ln = tarfile.TarInfo("usr/share/pkg/d"); ln.type = tarfile.SYMTYPE; ln.linkname = "/etc/cron.d"; t.addfile(ln)
f = tarfile.TarInfo("usr/share/pkg/d/job"); f.size = 1; t.addfile(f, io.BytesIO(b"x"))
t.close()
PY
refuse "file below a symlink of the package" "below a symlink"

# --- paths spelled in a way the regexes do not expect
mkpkg; printf 'usr/bin/foo\nusr/lib/python3.13/site-packages//evil.pth\n' > "$PK/_lst"; refuse "double slash" "unusual path"
mkpkg; printf 'usr/bin/foo\n./etc/cron.d/x\n' > "$PK/_lst";    refuse "./ prefix" "unusual path"
mkpkg; printf 'usr/bin/foo\nusr/../etc/cron.d/x\n' > "$PK/_lst"; refuse ".. component" "unusual path"
mkpkg; printf 'usr/bin/foo\n/etc/cron.d/x\n' > "$PK/_lst";      refuse "absolute path" "unusual path"
mkpkg; addf usr/share/doc/pkg/.hidden-notes;                      accept "a dot at the start of a file name is not a dot component"
mkpkg; addf usr/share/doc/pkg/a..b;                               accept "two dots inside a file name are fine"

# --- files that run by themselves when a program starts (new ones only)
mkpkg; addf usr/lib/python3.13/site-packages/evil.pth;            refuse "new .pth in site-packages" "sensitive"
mkpkg; addf usr/lib/python3.13/site-packages/sitecustomize.py;    refuse "new sitecustomize.py" "sensitive"
mkpkg; addf usr/lib/python3.13/site-packages/usercustomize.py;    refuse "new usercustomize.py" "sensitive"
mkpkg; addf usr/share/fish/vendor_conf.d/x.fish;                  refuse "new fish vendor_conf.d snippet" "sensitive"
mkpkg; addf usr/lib/python3.13/site-packages/mod/__init__.py;     accept "a normal new python module"
mkpkg; addf usr/lib/python3.13/site-packages/mod/x.pth;           accept ".pth deeper in a module directory is data, not startup code"
mkpkg; addf usr/lib/python3.13/site-packages/old.pth; oldf usr/lib/python3.13/site-packages/old.pth; accept "a .pth the package already had"
mkpkg; addf usr/share/fish/vendor_completions.d/x.fish;           accept "fish completions are loaded on demand"

# --- changed hook/unit (on a real system file)
dbf=$(find /usr/share/dbus-1/system.d -maxdepth 1 -type f 2>/dev/null | head -n 1)
if [ -n "$dbf" ]; then
  mkpkg; addf "${dbf#/}" 644 "changed-content"; oldf "${dbf#/}"
  refuse "changed dbus policy" "changed hook/unit/rule"
else echo "skipping: no policies in /usr/share/dbus-1/system.d"; fi
sysf=$(find /usr/lib/systemd/system -maxdepth 1 -type f 2>/dev/null | head -n 1)
if [ -n "$sysf" ]; then
  mkpkg; addf "${sysf#/}" 644 "changed-content"; oldf "${sysf#/}"
  refuse "changed systemd unit" "changed hook/unit/rule"
else echo "skipping: no units in /usr/lib/systemd/system"; fi

# --- .INSTALL (runs as root)
mkpkg; addf .INSTALL 644 "echo hi"; printf '%s' "echo hi" > "$GDB/local/pkg-1.0-1/install"
accept ".INSTALL identical"
mkpkg; addf .INSTALL 644 "echo evil"; printf '%s' "echo hi" > "$GDB/local/pkg-1.0-1/install"
refuse ".INSTALL changed" ".INSTALL"
mkpkg; addf .INSTALL 644 "echo hi"
refuse ".INSTALL new (the installed version had none)" ".INSTALL"
h=$(printf '%s' "echo new" | sha256sum | cut -d' ' -f1)
mkpkg; addf .INSTALL 644 "echo new"
AB_INSTALL_OK="$h " ; accept ".INSTALL as reviewed with a local recipe"
mkpkg; addf .INSTALL 644 "echo evil"
refuse ".INSTALL other than the reviewed one" ".INSTALL"
AB_INSTALL_OK=""

# --- package relations
mkpkg; Q_OP="libx"; Q_NP="libx"; accept "Provides unchanged"
mkpkg; Q_NP="libx"; refuse "new Provides" "Provides"
mkpkg; Q_NC="other"; refuse "new Conflicts With" "Conflicts With"
mkpkg; Q_NR="sudo"; refuse "new Replaces" "Replaces"
mkpkg; Q_OP="a"; Q_NP="a  b"; refuse "extra Provides next to the old ones" "'Provides': b"

# --- dependencies
mkpkg; Q_OD="bash"; Q_ND="bash"; accept "Depends unchanged"
mkpkg; Q_ND="libfoo"; refuse "new dependency that is not installed" "not installed"
mkpkg; Q_ND="libfoo>=2"; refuse "new dependency with a version" "libfoo"
mkpkg; Q_ND="libfoo"; echo libfoo > "$INST"; accept "new dependency that is already installed"
mkpkg; Q_ND='x$(id)'; refuse "strange dependency names" "unusual dependency names"

# --- allowlist of new files
mkpkg; addf usr/lib/systemd/system-generators/g 755;  refuse "new systemd generator" "sensitive"
mkpkg; addf usr/local/bin/x 755;                      refuse "new file in usr/local" "sensitive"
mkpkg; addf usr/lib/evildir/x 755;                    refuse "new file outside the list" "outside the allowed"
mkpkg; addf usr/lib/pkg/x 755;                        accept "new file in usr/lib/<package name>"
mkpkg; addf usr/share/doc/pkg/new.md;                 accept "new file in usr/share/doc"
mkpkg; addf usr/lib/foo/a; oldf usr/lib/foo/a; addf usr/lib/foo/b; accept "new file in a directory the package already had"

# --- compare actual entries with the installed config manifest
mkpkg; addf etc/c.conf; oldf etc/c.conf; _mt etc/c.conf
accept "same configuration shipped in the archive"
rm "$PK/files/.MTREE"
refuse "configuration requires matching package metadata for the next upgrade" "package mtree"
mkpkg; addf etc/c.conf 644 'new setting'; oldf etc/c.conf; _mt etc/c.conf
refuse "different configuration bytes" "changed config"
mkpkg; addf etc/c.conf 600; oldf etc/c.conf; _mt etc/c.conf
refuse "different configuration permissions" "changed config"
mkpkg; mkdir -p "$PK/files/etc"; ln -s existing.conf "$PK/files/etc/c.conf"; oldf etc/c.conf; _mt etc/c.conf
refuse "a configuration file became a symlink" "changed config"
mkpkg; addf boot/config 644 'new setting'; oldf boot/config; _mt boot/config
refuse "different boot configuration bytes" "changed config"
mkpkg; oldf etc/c.conf; _mt etc/c.conf
refuse "removed configuration file" "changed config"
mkpkg; addf etc/c.conf; oldf etc/c.conf
refuse "no mtree for the installed package" "cannot compare"

# --- entry types, hard links, owners and library names (a crafted pax stream, as bsdtar would write it)
entf() { # python list of (path, type, link, mode, uid, soname)
  python3 - "$PK/_caps.tar" "$1" <<'PY'
import io, struct, sys, tarfile as T
def elf(soname):   # the smallest ELF64 with a DT_SONAME
    names = b"\0" + soname.encode() + b"\0"
    head = b"\x7fELF\x02\x01\x01" + b"\0" * 9 + struct.pack("<HHIQQQIHHHHHH", 3, 62, 1, 0, 64, 0, 0, 64, 56, 2, 0, 0, 0)
    dyn = 64 + 2 * 56
    text = dyn + 48
    load = struct.pack("<IIQQQQQQ", 1, 4, 0, 0, 0, text + len(names), text + len(names), 8)
    pdyn = struct.pack("<IIQQQQQQ", 2, 4, dyn, dyn, dyn, 48, 48, 8)
    return head + load + pdyn + struct.pack("<qQqQqQ", 5, text, 14, 1, 0, 0) + names
with T.open(sys.argv[1], "w", format=T.PAX_FORMAT) as t:
    for path, kind, link, mode, uid, soname in eval(sys.argv[2]):
        i = T.TarInfo(path); i.type = getattr(T, kind); i.linkname = link; i.mode = mode; i.uid = uid
        data = elf(soname) if soname else b""
        i.size = len(data); t.addfile(i, io.BytesIO(data) if data else None)
PY
}
ab_ldcache() { echo 'libfoo.so.1 /usr/lib/libfoo.so.1'; }
AB_ROOT="$TMPD/root"; rm -rf "$AB_ROOT"; mkdir -p "$AB_ROOT/usr/lib" "$AB_ROOT/usr/bin"
: > "$AB_ROOT/usr/lib/libfoo.so.1.0"; ln -s libfoo.so.1.0 "$AB_ROOT/usr/lib/libfoo.so.1"
ent() { mkpkg; entf "$1"; }
ent '[("usr/share/pkg/disk","BLKTYPE","",0o666,0,"")]';  refuse "a block device" "special file"
ent '[("usr/share/pkg/p","FIFOTYPE","",0o644,0,"")]';    refuse "a fifo" "special file"
ent '[("usr/share/pkg/h","LNKTYPE","etc/shadow",0o644,0,"")]'; refuse "hard link to a system file" "hard link"
ent '[("usr/bin/a","REGTYPE","",0o755,0,""),("usr/bin/b","LNKTYPE","usr/bin/a",0o755,0,"")]'
accept "hard link inside the package"
ent '[("usr/bin/a","REGTYPE","",0o755,0,""),("usr/bin/b","LNKTYPE","usr/bin/a",0o777,0,"")]'
refuse "hard link with other permissions" "hard link"
ent '[("usr/bin/a","REGTYPE","",0o755,0,""),("usr/bin/a","REGTYPE","",0o755,0,"")]'; refuse "a path twice" "twice"
ent '[("usr/bin/new","REGTYPE","",0o755,1234,"")]';      refuse "a new file of a normal user" "non-root"
ent '[("usr/bin/new","REGTYPE","",0o777,0,"")]';         refuse "a new world-writable file" "world-writable"
ent '[("usr/lib/libevil.so.9","REGTYPE","",0o755,0,"libfoo.so.1")]'; oldf usr/lib/other
refuse "new library with the SONAME of another one" "takes over libfoo.so.1"
ent '[("usr/lib/libfoo.so.1.1","REGTYPE","",0o755,0,"libfoo.so.1")]'; oldf usr/lib/libfoo.so.1.0
accept "the package's own library, new version"
ent '[("usr/lib/pkg/libfoo.so.1","REGTYPE","",0o755,0,"libfoo.so.1")]'; accept "a private copy outside the loader path"
ent '[("usr/lib/libx.so","SYMTYPE","/tmp/evil.so",0o777,0,"")]';  refuse "library link out of the package" "points outside"
ent '[("usr/lib/pkg/blob.so","REGTYPE","",0o755,0,"libfoo.so.1"),("usr/lib/libq.so","SYMTYPE","pkg/blob.so",0o777,0,"")]'
refuse "link to a private file that claims a system SONAME" "takes over"
rm -f "$PK/_caps.tar"; unset -f ent entf ab_ldcache; AB_ROOT=""

unset -f bsdtar pacman-conf pacman
restore_fn ab_run

# the report names what paru updated and the kept builds installed after it
(
  AAU_STATUS=$TMPD/held-status; : > "$AAU_STATUS"; V=1
  pacman() { echo "$3 $V"; }; as_root() { V=2; }; cinfo() { :; }
  st aur_updated 2; st aur_names "aaa bbb"
  held_offer kept-pkg
  echo "$(st_get aur_updated) $(st_get aur_names)"
) > "$TMPD/held-report" 2>&1
eq "kept: the report keeps the names of the other AUR updates" "3 aaa bbb kept-pkg" "$(cat "$TMPD/held-report")"
