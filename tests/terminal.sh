# tests/terminal.sh - sourced by tests/run.sh: find_terminal, term_argv (terminal for the notification buttons)
unset UPD_TERMINAL
mkdir -p "$TMPD/tbin"
mk()   { printf '#!/bin/sh\n' > "$TMPD/tbin/$1"; chmod +x "$TMPD/tbin/$1"; }
ft()   { ( export PATH="$TMPD/tbin"; find_terminal ); }
ft_bad() { ( export PATH="$TMPD/tbin"; UPD_TERMINAL=no-such-terminal find_terminal ); }
ta()   { term_argv "$@"; echo "${TERM_ARGV[*]}"; }

mk foot; mk kitty; mk xterm
eq "terminal: foot comes first" "$TMPD/tbin/foot" "$(ft)"
rm "$TMPD/tbin/foot"
eq "terminal: the next one" "$TMPD/tbin/kitty" "$(ft)"
rm "$TMPD/tbin/kitty"
eq "terminal: xterm as the last resort" "$TMPD/tbin/xterm" "$(ft)"
eq "terminal: UPD_TERMINAL wins and keeps its options" "$TMPD/tbin/xterm -fa mono" "$(UPD_TERMINAL='xterm -fa mono' ft)"
rc_is "terminal: UPD_TERMINAL that does not exist" 1 ft_bad
rm "$TMPD/tbin/xterm"
rc_is "terminal: none found" 1 ft

eq "term_argv: foot"                  "foot -e upd --x"           "$(ta foot upd --x)"
eq "term_argv: options are kept"      "foot --app-id upd -e a b"  "$(ta 'foot --app-id upd' a b)"
eq "term_argv: kitty needs no -e"     "kitty a b"                 "$(ta kitty a b)"
eq "term_argv: wezterm"               "wezterm start -- a"        "$(ta wezterm a)"
eq "term_argv: gnome-terminal"        "gnome-terminal -- a"       "$(ta gnome-terminal a)"
eq "term_argv: absolute path"         "/usr/bin/kitty a"          "$(ta /usr/bin/kitty a)"
