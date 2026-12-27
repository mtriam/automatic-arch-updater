# tests/tclrules.sh - sourced by tests/run.sh: every question text must be caught by ITS OWN rule first, with the
# regexes run by Tcl (the engine the expect part really uses), not only by grep -P as in aau-config --check
if command -v expect >/dev/null 2>&1; then
  rf="$TMPD/tcl-rules"; sf="$TMPD/tcl-samples"; : > "$rf"; : > "$sf"
  for ((i = 0; i < ${#K[@]}; i++)); do
    case "${T[i]}" in opt|text) continue ;; esac
    printf '%s\t%s\t%s\n' "$i" "${T[i]}" "$(item_regex "$i")" >> "$rf"
    while IFS= read -r t; do
      [ -n "$t" ] || continue
      sample=$(sed -E 's/%[0-9]*\$?[-0-9.]*(ll|l|z)?[sdiu]/X/g' <<<"$t")
      if [ "${T[i]}" = list ]; then sample="-> $sample (e.g. 1 3 5):"; else sample=":: $sample [Y/n]"; fi
      printf '%s\t%s\t%s\n' "$i" "${T[i]}" "$sample" >> "$sf"
    done < <(item_texts "$i")
  done
  read -r -d '' TCL_RULES <<'TCL' || true
proc readf {p} {
    set f [open $p]
    set d [split [string trimright [read $f] "\n"] "\n"]
    close $f
    return $d
}
set rules {}
foreach l [readf $env(RF)] {
    lassign [split $l "\t"] i k re
    lappend rules [list $i $k $re]
}
set bad 0
foreach l [readf $env(SF)] {
    lassign [split $l "\t"] i k s
    set hit -1
    foreach r $rules {
        lassign $r j kk re
        if {$kk ne $k} continue
        if {[regexp -nocase -- $re $s]} { set hit $j; break }
    }
    if {$hit != $i} {
        incr bad
        puts "item $i ($k): \"$s\" is caught by item $hit"
    }
}
exit [expr {$bad ? 1 : 0}]
TCL
  out=$(RF="$rf" SF="$sf" expect -c "$TCL_RULES" 2>&1); rc=$?
  if [ "$rc" = 0 ]; then ok; else bad "Tcl: every question text is caught by its own rule first" "no mismatch" "$out"; fi
else
  echo "skipping the Tcl regex tests (no expect)"
fi

if command -v expect >/dev/null 2>&1; then
  printf '%s\n' "$EXPECT_SCRIPT" > "$TMPD/download-retry.exp"
  build_rules > "$TMPD/download-retry.rules"
  cat > "$TMPD/download-retry-core" <<'CORE'
#!/usr/bin/env bash
printf '\004begin\004\n'
printf "error: failed retrieving file 'linux.pkg.tar.zst' from mirror.test : Recv failure: Connection timed out\n"
case "$RETRY_RESULT" in
  failed) printf '\004failed\004\n'; exit 1 ;;
  other-error) printf 'error: unrelated transaction error\n' ;;
esac
printf '\004ok\004\n'
printf '\033]3008;type=s'
sleep 0.05
printf 'ession\033\\No update available\n'
printf ':: Would you like to remove these stale download directories now? [Y/n] '
read -r answer
[[ $answer == y ]]
CORE
  chmod +x "$TMPD/download-retry-core"
  for retry_case in ok failed other-error; do
    out=$(AAU_AUTO=1 AAU_SQUEEZE=0 AAU_SUMMARY=1 AAU_LOG="$TMPD/download-retry.log" \
      AAU_STATUS="$TMPD/download-retry.status" AAU_RULES="$TMPD/download-retry.rules" \
      AAU_BIN="$TMPD/download-retry-core" RETRY_RESULT="$retry_case" \
      expect "$TMPD/download-retry.exp" 2>&1)
    rc=$?
    case "$retry_case" in
      ok)
        eq "recovered download allows automatic answer" 0 "$rc"
        [[ $out == *"No update available"* && $out != *"essionNo update available"* && $out != *'3008;'* ]] \
          && ok || bad "PAM session sequence is kept off the terminal" "clean output" "$out"
        ;;
      failed)
        eq "failed download preserves pacman exit code" 1 "$rc"
        [[ $out == *"1 warning(s)/error(s)"* ]] && ok || bad "failed download stays in summary" "one error" "$out"
        ;;
      other-error)
        eq "recovered download does not clear unrelated error" 3 "$rc"
        [[ $out == *"earlier warning/error (error: unrelated transaction error)"* ]] && ok || bad "stop names unrelated error" "unrelated transaction error" "$out"
        ;;
    esac
  done
fi

# a yes/no rule must not catch a longer question that only ENDS with its text
re=$(item_regex "$(idx_of pm.delete)")
grep -qiP -- "$re" <<<':: Do you want to delete it? [Y/n]' && ok || bad "rule catches its question after ::" "match" "$re"
grep -qiP -- "$re" <<<':: Other files too: do you want to delete it? [Y/n]' && bad "rule ignores a longer question" "no match" "$re" || ok
