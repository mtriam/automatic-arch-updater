# tests/vaur.sh - sourced by tests/run.sh: the VAUR column of the AUR check (pacman and curl are stubs)
if command -v jq >/dev/null 2>&1; then
  mkdir -p "$TMPD/vbin"
  cat > "$TMPD/vbin/pacman" <<'EOF'
#!/bin/sh
case $1 in -Q) echo "$3 1-1" ;; -Qmq) printf '%s\n' good lag evil wait nope ;; -Slq) ;; *) exit 1 ;; esac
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
  for c in "good ok" "lag behind" "evil unsafe" "wait held" "nope missing"; do
    eq "vaur: ${c% *} is ${c#* }" "${c#* }" "$(awk -v p="${c% *}" '$2 == p {print $5}' <<<"$out")"
  done
  out=$(vrun --vaur good); eq "vaur: a safe, current package passes" 0 "$?"
fi
