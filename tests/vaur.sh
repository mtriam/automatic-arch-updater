# tests/vaur.sh - sourced by tests/run.sh: the VAUR column of the AUR check (pacman and curl are stubs)
if command -v jq >/dev/null 2>&1; then
  mkdir -p "$TMPD/vbin"
  cat > "$TMPD/vbin/pacman" <<'EOF'
#!/bin/sh
case $1 in -Q) echo "$3 1-1" ;; -Qmq) printf '%s\n' good lag evil wait nope ;; -Qm) printf '%s 1-1\n' good lag evil wait nope ;; -Slq) ;; *) exit 1 ;; esac
EOF
  cat > "$TMPD/vbin/curl" <<'EOF'
#!/bin/sh
all="$*"
case $all in
  *aur.test/rpc*) v=2-1; case $all in *vaur.test*) v=1-1 ;; esac
    if [ "$v" = 1-1 ]; then r='{"Name":"good","Version":"1-1"},{"Name":"lag","Version":"1-1"}'
    else r='{"Name":"good","Version":"1-1"},{"Name":"lag","Version":"2-1"},{"Name":"evil","Version":"1-1"},{"Name":"wait","Version":"1-1"},{"Name":"nope","Version":"1-1"}'; fi
    printf '{"type":"multiinfo","results":[%s]}' "$r" ;;
  */api/packages/evil*) printf '{"Status":"unsafe","Score":8,"Findings":["bad thing"]}\n200' ;;
  */api/packages/wait*) printf '{"Status":"held","Score":3}\n200' ;;
  */api/packages/*) printf '{"error":"Package not found"}\n404' ;;
  *) exit 22 ;;
esac
EOF
  chmod +x "$TMPD/vbin/pacman" "$TMPD/vbin/curl"
  eval "$(sed -n "/^read -r -d '' AURCK_SH <<'AURCKEOF'/,/^AURCKEOF/p" src/aurck.sh)"
  vrun() { PATH="$TMPD/vbin:$PATH" HOME="$TMPD" NO_COLOR=1 AURCK_SCAN=0 AURCK_ATOLL=0 ATOLL_CHAOTIC=0 AURCK_VAUR_URL=http://vaur.test \
    AURCK_AUR_URL=http://aur.test ATOLL_IGNORE=/dev/null bash -c "$AURCK_SH" aurck "$@" 2>&1; }
  out=$(vrun --vaur good lag evil wait nope); rc=$?
  eq "vaur: problems = exit 1" 1 "$rc"
  eq "vaur: Atoll off hides its column" "PACKAGE FROM VAUR" "$(awk 'NR == 1 {print $1, $2, $3}' <<<"$out")"
  for c in "good ok" "lag behind" "evil unsafe" "wait held" "nope missing"; do
    eq "vaur: ${c% *} is ${c#* }" "${c#* }" "$(awk -v p="${c% *}" '$2 == p {print $4}' <<<"$out")"
  done
  out=$(vrun --vaur good); eq "vaur: a safe, current package passes" 0 "$?"
  out=$(AURCK_VAUR_BEHIND_OK=1 vrun --vaur good lag); eq "vaur: behind passes for builds from VAUR" 0 "$?"
  out=$(AURCK_VAUR_BEHIND_OK=1 vrun --vaur good evil); eq "vaur: unsafe still fails for builds from VAUR" 1 "$?"
  # "Packages not to check" with ":checks" skips single checks
  printf '#!/bin/sh\nfor a; do n=$a; done\n[ "$n" != evil ]\n' > "$TMPD/vbin/aur-scan"; chmod +x "$TMPD/vbin/aur-scan"
  vskip() { AAU_AURCK_IGNORE="$1" AURCK_SCAN=1 PATH="$TMPD/vbin:$PATH" HOME="$TMPD" NO_COLOR=1 AURCK_ATOLL="${AT:-0}" ATOLL_CHAOTIC=0 AURCK_VAUR=1 \
    AURCK_VAUR_URL=http://vaur.test AURCK_AUR_URL=http://aur.test ATOLL_IGNORE=/dev/null bash -c "$AURCK_SH" aurck 2>&1; }
  vcols() { awk -v p="$2" '$2 == p {print $4, $5}' <<<"$1"; }   # no ATOLL column: that check is off here
  cp "$TMPD/vbin/aur-scan" "$TMPD/vbin/aur-scan.ok"
  printf '#!/bin/sh\nprintf "[HIGH] x: network error \\033]52;c;eA==\\007\\n"\nexit 1\n' > "$TMPD/vbin/aur-scan"
  out=$(vskip 'lag wait nope good'); rc=$?
  eq "scan: a finding that quotes a network error is a problem" "1 FAIL(1)" "$rc $(awk '$2 == "evil" {print $5}' <<<"$out")"
  eq "scan: no control characters from the report" 0 "$(LC_ALL=C tr -cd '\007\033' <<<"$out" | wc -c)"
  mv "$TMPD/vbin/aur-scan.ok" "$TMPD/vbin/aur-scan"
  out=$(vskip 'evil:scan lag wait nope')
  eq "skip: only the scan is skipped" "unsafe skip" "$(vcols "$out" evil)"
  out=$(vskip 'evil:vaur lag wait nope')
  eq "skip: only VAUR is skipped" "skip FAIL(1)" "$(vcols "$out" evil)"
  out=$(vskip 'ev*:scan,vaur lag wait nope'); eq "skip: two checks of a glob, the rest passes" 0 "$?"
  eq "skip: both columns say so" "skip skip" "$(vcols "$out" evil)"
  out=$(vskip 'evil:scan evil:vaur,atoll lag wait nope')
  eq "skip: entries add up to the whole package" "" "$(vcols "$out" evil)"
  out=$(AT=1 vskip '*:atoll evil lag wait nope')
  eq "vaur: Atoll on keeps its column" "PACKAGE FROM ATOLL VAUR SCAN" "$(awk 'NR == 1 {print $1, $2, $3, $4, $5}' <<<"$out")"
  eq "skip: no Atoll request for a skipped package" "skip ok ok" "$(awk '$2 == "good" {print $4, $5, $6}' <<<"$out")"
  out=$(vskip 'evil:scna lag wait nope')
  eq "skip: a misspelled check skips nothing" "unsafe FAIL(1)" "$(vcols "$out" evil)"
  unset -f vskip vcols

  # "lag" has two version strings: with real git repositories the files decide
  vrepo() { # side pkgver-in-SRCINFO PKGBUILD-line
    local d="$TMPD/vgit/$1.test/lag.git"
    rm -rf "$d"; mkdir -p "$d"; git -C "$d" init -q
    printf '%s\n' "$3" > "$d/PKGBUILD"; printf 'pkgver = %s\n' "$2" > "$d/.SRCINFO"
    git -C "$d" add -A; git -C "$d" -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -qm x
  }
  vlag() { PATH="$TMPD/vbin:$PATH" HOME="$TMPD" NO_COLOR=1 AURCK_SCAN=0 AURCK_ATOLL=0 ATOLL_CHAOTIC=0 ATOLL_IGNORE=/dev/null \
    AURCK_VAUR_URL="file://$TMPD/vgit/vaur.test" AURCK_AUR_URL="file://$TMPD/vgit/aur.test" \
    bash -c "$AURCK_SH" aurck --vaur lag 2>&1 | awk '$2 == "lag" {print $4}'; }
  vrepo vaur 1 pkgver=1; vrepo aur 2 pkgver=1
  eq "vaur: only .SRCINFO differs = ok" ok "$(vlag)"
  vrepo aur 2 pkgver=2
  eq "vaur: another PKGBUILD = behind" behind "$(vlag)"
  unset -f vrepo vlag
fi

# which pending updates a failed check keeps back
(
  pacman() {
    case ${!#} in
      portal) printf 'Depends On      : comp>=1  glibc\nProvides        : None\n' ;;
      comp-git) printf 'Depends On      : glibc\nProvides        : comp=1\n' ;;
      *) printf 'Depends On      : glibc\nProvides        : None\n' ;;
    esac
  }
  up=$'comp-git 1 -> 2\nportal 1 -> 2\nother 1 -> 2'
  AURCK_INFRA=0; AURCK_OUT=""
  AURCK_BAD="comp-git "; aurck_keep "$up"; eq "keep: the package and what needs it" "comp-git portal" "$HOLD_AUR"
  AURCK_BAD="portal ";   aurck_keep "$up"; eq "keep: the package and what it needs" "comp-git portal" "$HOLD_AUR"
  AURCK_BAD="other ";    aurck_keep "$up"; eq "keep: only the unrelated one" "other" "$HOLD_AUR"
  AURCK_BAD="notpending "; aurck_keep "$up"; eq "keep: nothing pending is affected" "" "$HOLD_AUR"
  # split packages: one PKGBUILD for every package of a pkgbase
  ab_base_of() { case $1 in other|other-docs|other-gone) echo other-base ;; *) echo "$1" ;; esac; }
  split=$'other 1 -> 2\nother-docs 1 -> 2\nportal 1 -> 2'
  AURCK_BAD="other ";      aurck_keep "$split"; eq "keep: the other packages of the pkgbase" "other other-docs" "$HOLD_AUR"
  AURCK_BAD="other-gone "; aurck_keep "$split"; eq "keep: pkgbase of a package with no update" "other other-docs" "$HOLD_AUR"
  AURCK_BAD="comp-git ";   aurck_keep "$split"; eq "keep: an unrelated pkgbase holds nothing" "" "$HOLD_AUR"
  AURCK_OUT='--- aur-scan: other ---'; rc_is "keep: an aur-scan finding skips all" 1 aurck_keep "$up"
  AURCK_OUT=""; AURCK_INFRA=1; rc_is "keep: a failed check skips all" 1 aurck_keep "$up"
  printf '%s %s\n' "$PASS" "$FAIL" > "$TMPD/keep.count"
)
read -r PASS FAIL < "$TMPD/keep.count"
