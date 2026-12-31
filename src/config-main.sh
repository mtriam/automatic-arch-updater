
# load_config for the command line: say what of the file is not used (a save writes the defaults there)
load_config_told() {
  load_config || return
  [ -z "$CONF_INVALID" ] || echo "aau-config: $(conf_invalid_text)" >&2
}

# ===================================================================== main (aau-config)
usage() {
  cat <<'EOT'
aau-config             menu: choose what aau answers for every question (same as: aau --config)
aau-config --defaults  write the recommended defaults, no menu (switches on AUR and chaotic-aur if found here; the package checks are on)
aau-config --list      show every question with its current setting
aau-config --get KEY[@service]            print one value
aau-config --set KEY=VALUE [KEY@service=VALUE ...]   change values and save (asks for sudo)
aau-config --diff      what differs from the recommended values
aau-config --undescribed [--catalog]  list questions that still have no description (should be none; --catalog = only the built-in catalog)
aau-config --check [--catalog]  self-test of the rule order (--catalog checks the built-in rules)
aau-config --help      this text

The config is /etc/aau/aau.conf (root-owned; saving it asks for sudo, the previous file stays as aau.conf.bak).
Menu: W saves and stays, X saves and quits, Q / Esc quits. F or / finds an option, I shows the full text, D sets the
default of an option, Z Z all defaults, C compares with the values from the opening, ? folds the panel. No key needs Shift.
Desktop launchers in General are applied when saved; the tray is the only item configured to autostart.
One menu window per session: a new aau-config takes over, with the unsaved changes (AAU_ONE_WINDOW=0 = off).
The General tab controls the mouse in config and logs. AAU_CONFIG_MOUSE=0 disables it for this run.
EOT
}

case "${1:-}" in
  -h|--help) usage; exit 0 ;;
  -V|--version) echo "aau-config $AAU_VERSION"; exit 0 ;;
  ""|-c|--config)
    conf_exists || echo "No configuration yet - W = save, the defaults are recommended."
    if [ -t 1 ]; then STAGES=1; foreign_prefetch; fi
    stage "loading options"
    load_catalog
    stage "reading pacman and paru questions"
    collect_extras
    stage "reading settings"
    conf_stamp; CONF_STAMP=$CONF_NOW   # saving checks that nobody else wrote the file meanwhile
    load_config
    tui; rc=$?
    [ "$rc" = 0 ] && restart_after_config
    case $rc in 1|3|4) rc=0 ;; esac   # not saved, moved or busy is not an error (2 = no terminal stays one)
    exit $rc ;;
  --defaults)
    load_catalog; collect_extras
    detect_defaults
    fill_service_defaults
    [ -z "$DETECTED" ] || echo "Detected here and switched on: $DETECTED"
    save_config || { echo "Could not save $CONF" >&2; exit 1; }
    sync_desktop_entries || { echo "Settings saved, but desktop entries could not be updated" >&2; exit 1; }
    echo "Saved: $CONF"; exit 0 ;;
  --migrate)   # package upgrade: rewrite an old config once (ab.allow, ab.vcs, ab.mode -> ab.pkgs)
    conf_exists || exit 0
    grep -qE $'\tab\\.(allow|vcs)$' "$CONF" || exit 0
    load_catalog; collect_extras; load_config
    save_config || { echo "Could not save $CONF" >&2; exit 1; }
    echo "aau: converted the auto-build lists to \"Packages to build\" (old file: $CONF.bak)"; exit 0 ;;
  --apply-desktop)
    load_catalog; collect_extras
    if conf_exists; then load_config; else init_svc_item; fi
    sync_desktop_entries; exit $? ;;
  -l|--list) load_catalog; collect_extras; load_config_told; init_svc_item; list_items; exit 0 ;;
  --get)  load_catalog
          # reading the translations of pacman and paru takes most of the time: only their questions need it
          [[ ${2:-} != x.* ]] || collect_extras
          load_config_told; init_svc_item; cli_get "${2:-}"; exit $? ;;
  --set)  shift; load_catalog; collect_extras; conf_stamp; CONF_STAMP=$CONF_NOW; load_config_told; init_svc_item; cli_set "$@"; exit $? ;;
  --diff) load_catalog; collect_extras; load_config_told; init_svc_item; cli_diff; exit $? ;;
  --check|--undescribed)
    load_catalog
    if [ "${2:-}" != --catalog ]; then collect_extras; load_config; fi
    if [ "$1" = --check ]; then check_rules; else undescribed "${2:-}"; fi
    exit $? ;;
  *) usage >&2; exit 1 ;;
esac
