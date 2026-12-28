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
# aau-logs: the tab bar
eq "logs tabs: positions, keys, switching" "status logs notices warnings aur  warnings 2 True" "$(python3 - <<'PY'
import importlib.machinery, importlib.util
from unittest.mock import patch
l = importlib.machinery.SourceFileLoader("logs", "src/aau-logs")
m = importlib.util.module_from_spec(importlib.util.spec_from_loader("logs", l)); l.exec_module(m)
hits = [m.tab_hit(100, a) for a, _ in m.tab_spans(100)]
with patch.object(m, "notifications_view", return_value="warnings"), \
        patch.object(m, "warnings_view", side_effect=["notices", "quit"]) as view:
    quit_ = m.tab_views(None)
print(*hits, m.tab_hit(100, 0), m.tab_key(ord("4")), view.call_count, quit_)
PY
)"
# clickable key hints: the config key lines
KL2="" KL3="" COL=0; KLC=(); build_keylines
KDRAW=("$KL1" "$KL2" "$KL3")
kc() { # column, line -> the resulting key
  KEY=$'\e[<0;'"$1;$2M"; key_click "$KEY"; printf '%q ' "$KEY"
}
got=$(kc 2 2; kc 4 2; kc 3 3; kc 7 3)
plain "$KL3"; p=" $PLAIN"   # ASCII only
for word in "save & quit" compare "all defaults"; do pre=${p%%"$word"*}; got+=$(kc "${#pre}" 4); done
want=$(printf '%q ' $'\e[A' $'\e[B' / / X C Z)
eq "mouse: key hints in config" "$want" "$got"
unset -f kc
# and in aau-logs
eq "logs: key hints" "True True True None" "$(python3 - <<'PY'
import importlib.machinery, importlib.util, curses
l = importlib.machinery.SourceFileLoader("logs", "src/aau-logs")
m = importlib.util.module_from_spec(importlib.util.spec_from_loader("logs", l)); l.exec_module(m)
m.HITS[1] = m.hint_areas([("↑ ↓", "entry"), ("f", "filter")], 3)
print(m.hint_hit(1, 1) == curses.KEY_UP, m.hint_hit(6, 1) == curses.KEY_DOWN,
      m.hint_hit(15, 1) == ord("f"), m.hint_hit(11, 1))
PY
)"
# pointer motion
HOVER=""; KDRAW=("$KL1" "$KL2" "$KL3")
hover_update 2 3; got=$HOVER
hl "$KL2" 0; plain "$HL"; a=$PLAIN; plain "$KL2"; [ "$a" = "$PLAIN" ] && got+=" same-text"
hover_update 2 3 || got+=" unchanged"
eq "mouse: hover" "k:3:0 same-text unchanged" "$got"
save_fn read_raw
read_raw() { KEY=${FEED[0]}; FEED=("${FEED[@]:1}"); }
FEED=($'\e[<35;2;3M' x); HOVERABLE=0 SKIP=0; read_key; got=$KEY
FEED=($'\e[<35;80;20M' $'\e[<35;2;3M'); HOVER=""; HOVERABLE=1; read_key; got+=" $KEY $HOVER"
HOVERABLE=0; HOVER=""
restore_fn read_raw
eq "mouse: motion is swallowed, the menu hears of a change" "x __hover k:3:0" "$got"
# the question on leaving
HOVER=""; ask_msg; plain "$MSG"; q=$PLAIN
PY=30; ask_spans 1; got=""
for e in "${PSPAN[@]}"; do
  read -r a z k <<<"$e"; got+="${q:a-1:z-a+1} "
done
ask_hit "${PSPAN[1]%% *}" 30 && got+=$HITKEY
ask_hit "${PSPAN[1]%% *}" 29 || got+=" miss"
eq "mouse: answers on leaving" "[y]es [n]o [c]ancel n miss" "$got"
# the hints of the boxes: footers of popup / find box, key line of the editors, "i full text"
fk() { # column, line -> the resulting key
  KEY=$'\e[<0;'"$1;$2M"; foot_click "$KEY"; printf '%q ' "$KEY"
}
COLS=100 ROWS=30 HOVER=""
FKEYS=("Enter: find|enter" "Esc: cancel|esc" "Ctrl-U: clear|ctrlu")
box_draw Find "Enter: find - Esc: cancel - Ctrl-U: clear" 50 x >/dev/null
got=""; for e in "${FSPAN[@]}"; do read -r l a z id <<<"$e"; got+=$(fk "$a" "$l")$(fk "$z" "$l"); done
want=$(printf '%q ' "" "" $'\e' $'\e' $'\x15' $'\x15')
eq "mouse: box footer" "$want" "$got"
FKEYS=()
FSPAN=(); edit_foot 20 120 "Enter|save" "Esc|cancel" "Ctrl-U|clear" "Ctrl-W|del word" "PgUp PgDn|preview" "←→ Home End|move"
plain "$FTXT"; p="    $PLAIN"; got=""
for w in save Esc "del word" PgUp preview Home End; do pre=${p%%"$w"*}; clen "$pre"; got+=$(fk $((CLEN + 1)) 20); done
want=$(printf '%q ' "" $'\e' $'\x17' $'\e[5~' $'\e[6~' $'\e[H' $'\e[F')
eq "mouse: editor keys" "$want" "$got"
INBOX=1; hover_update 5 20; got=$HOVER; hover_update 5 19; got+=" [$HOVER]"; INBOX=0
eq "mouse: hover in a box" "f:20:enter []" "$got"
IROW=29 IFIRST=10 ILAST=20; KEY=$'\e[<0;12;29M'; key_click "$KEY"; got=$KEY
hover_update 20 29; got+=" $HOVER"; IROW=0 HOVER="" FSPAN=()
eq "mouse: i full text" "i i" "$got"
unset -f fk
eq "logs AUR tab: parsing, order, unsafe names, states" "bad-git:✗ refused new-git:◷ cooldown ok-git:✓ no action" "$(python3 - <<'PY'
import importlib.machinery, importlib.util
l = importlib.machinery.SourceFileLoader("logs", "src/aau-logs")
m = importlib.util.module_from_spec(importlib.util.spec_from_loader("logs", l)); l.exec_module(m)
rows = m.ab_parse("ok-git\tok-git\t1\t1-1\tok\t\n../x\tx\t1\t1\tok\t\nnew-git\tnew-git\t1\t1-1\tnote\tcooling down\nbad-git\tbad-git\t1\t1-1\trefused\tchanged config file(s): ./etc/a\n")
print(" ".join(r["name"] + ":" + m.ab_state(r)[0] for r in rows))
PY
)"
