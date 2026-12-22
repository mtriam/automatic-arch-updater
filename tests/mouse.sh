# tests/mouse.sh - sourced by tests/run.sh after the config tests: clicks in the config menu
save_fn cycle; save_fn tui_edit_text; save_fn tab_set
  cycle() { echo "cycle $1 $2" >> "$TMPD/mouse.calls"; }
  tui_edit_text() { echo "edit $1" >> "$TMPD/mouse.calls"; }
  tab_set() { echo "tab $1" >> "$TMPD/mouse.calls"; }
  : > "$TMPD/mouse.calls"
  TABID=${TABLIST[0]}; tabbar
  # every recorded tab range covers its own title on the drawn line
  plain=$(printf ' AAU Config  %s' "$TB" | sed 's/\x1b\[[0-9;]*m//g')
  n=0
  for e in "${TABX[@]}"; do
    read -r a z t <<<"$e"
    [[ ${plain:a-1:z-a+1} == *"${TAB_TITLE[$t]}"* ]] && n=$((n + 1))
  done
  eq "mouse: tab positions" "${#TABX[@]}" "$n"
  read -r a z t <<<"${TABX[1]}"; mouse_click $'\e[<0;'"$a;1M"
  RTYPE=(h i i); RREF=(x 0 1); ITEMROWS=(1 2); CUR=0; TOP=0; LVP=10; T=(opt text)
  mouse_click $'\e[<0;5;7M'    # section title: nothing
  mouse_click $'\e[<0;5;9M'    # second option: only selects
  eq "mouse: a click selects" 1 "$CUR"
  mouse_click $'\e[<0;5;9M'    # selected text option: editor
  mouse_click $'\e[<2;5;9M'    # right button: backwards
  mouse_click $'\e[<0;5;8M'; mouse_click $'\e[<0;5;8M'
  mouse_click $'\e[<0;5;30M'   # below the list: nothing
  eq "mouse: clicks" "tab $t edit 1 cycle 1 -1 cycle 0 1" "$(j < "$TMPD/mouse.calls")"
restore_fn cycle; restore_fn tui_edit_text; restore_fn tab_set
