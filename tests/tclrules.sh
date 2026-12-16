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
