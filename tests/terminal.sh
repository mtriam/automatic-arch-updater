# tests/terminal.sh - sourced by tests/run.sh: find_terminal, term_argv (terminal for the notification buttons)
unset AAU_TERMINAL TERMINAL
mkdir -p "$TMPD/tbin"
mk()   { printf '#!/bin/sh\n' > "$TMPD/tbin/$1"; chmod +x "$TMPD/tbin/$1"; }
ft()   { ( export PATH="$TMPD/tbin"; find_terminal ); }
ft_bad() { ( export PATH="$TMPD/tbin"; AAU_TERMINAL=no-such-terminal find_terminal ); }
ta()   { term_argv "$@"; echo "${TERM_ARGV[*]}"; }

mk foot; mk kitty; mk xterm
eq "terminal: foot comes first" "$TMPD/tbin/foot" "$(ft)"
rm "$TMPD/tbin/foot"
eq "terminal: the next one" "$TMPD/tbin/kitty" "$(ft)"
rm "$TMPD/tbin/kitty"
eq "terminal: xterm as the last resort" "$TMPD/tbin/xterm" "$(ft)"
eq "terminal: AAU_TERMINAL wins and keeps its options" "$TMPD/tbin/xterm -fa mono" "$(AAU_TERMINAL='xterm -fa mono' ft)"
rc_is "terminal: AAU_TERMINAL that does not exist" 1 ft_bad
rm "$TMPD/tbin/xterm"
rc_is "terminal: none found" 1 ft

eq "term_argv: foot"                  "foot -e aau --x"           "$(ta foot aau --x)"
eq "term_argv: options are kept"      "foot --app-id aau -e a b"  "$(ta 'foot --app-id aau' a b)"
eq "term_argv: kitty needs no -e"     "kitty a b"                 "$(ta kitty a b)"
eq "term_argv: wezterm"               "wezterm start -- a"        "$(ta wezterm a)"
eq "term_argv: gnome-terminal"        "gnome-terminal -- a"       "$(ta gnome-terminal a)"
eq "term_argv: absolute path"         "/usr/bin/kitty a"          "$(ta /usr/bin/kitty a)"

mk xterm; mk kitty
eq "terminal: TERMINAL is used when AAU_TERMINAL is not set" "$TMPD/tbin/xterm" "$(TERMINAL=xterm ft)"
eq "terminal: AAU_TERMINAL wins over TERMINAL" "$TMPD/tbin/kitty" "$(AAU_TERMINAL=kitty TERMINAL=xterm ft)"
printf '#!/bin/sh\necho /usr/share/applications/foot.desktop\n' > "$TMPD/tbin/xdg-terminal-exec"
chmod +x "$TMPD/tbin/xdg-terminal-exec"
eq "terminal: xdg-terminal-exec before the list" "$TMPD/tbin/xdg-terminal-exec" "$(AAU_TERMINAL= TERMINAL= ft)"
eq "term_argv: xdg-terminal-exec" "xdg-terminal-exec a b" "$(ta xdg-terminal-exec a b)"
rm -f -- "$TMPD/tbin/xdg-terminal-exec"
eq "term_argv: xfce4-terminal" "xfce4-terminal --disable-server --execute a b" "$(ta xfce4-terminal a b)"
