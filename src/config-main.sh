
# ===================================================================== main (upd-config)
usage() {
  cat <<'EOT'
upd-config             menu: choose what upd answers for every question (same as: upd --config)
upd-config --defaults  write the recommended defaults, no menu (switches on what it finds here: paru, chaotic-aur, aur-scan)
upd-config --list      show every question with its current setting
upd-config --get KEY[@service]            print one value
upd-config --set KEY=VALUE [KEY@service=VALUE ...]   change values and save (asks for sudo)
upd-config --diff      what differs from the recommended values
upd-config --undescribed [--catalog]  list questions that still have no description (should be none; --catalog = only the built-in catalog)
upd-config --check     self-test of the rule order only (not of the expect run)
upd-config --help      this text

The config is /etc/upd/upd.conf (root-owned; saving it asks for sudo, the previous file stays as upd.conf.bak).
Menu: w saves and stays, x saves and quits, q / Esc quits. / finds an option, i shows the full text, ? folds the panel.
UPD_CONFIG_MOUSE=0 leaves the mouse to the terminal (no wheel in the menu).
EOT
}

case "${1:-}" in
  -h|--help) usage; exit 0 ;;
  -V|--version) echo "upd-config $UPD_VERSION"; exit 0 ;;
  ""|-c|--config)
    conf_exists || echo "No configuration yet - w = save, the defaults are recommended."
    load_catalog; collect_extras; load_config
    tui; rc=$?
    [ "$rc" = 0 ] && restart_after_config
    exit $rc ;;
  --defaults)
    load_catalog; collect_extras
    detect_defaults
    [ -z "$DETECTED" ] || echo "Detected here and switched on: $DETECTED"
    save_config && { echo "Saved: $CONF"; exit 0; }
    echo "Could not save $CONF" >&2; exit 1 ;;
  -l|--list) load_catalog; collect_extras; load_config; init_svc_item; list_items; exit 0 ;;
  --get)  load_catalog; collect_extras; load_config; init_svc_item; cli_get "${2:-}"; exit $? ;;
  --set)  shift; load_catalog; collect_extras; load_config; init_svc_item; cli_set "$@"; exit $? ;;
  --diff) load_catalog; collect_extras; load_config; init_svc_item; cli_diff; exit $? ;;
  --check)   load_catalog; collect_extras; load_config; check_rules; exit $? ;;
  --undescribed) load_catalog; collect_extras; load_config; undescribed "${2:-}"; exit $? ;;
  *) usage >&2; exit 1 ;;
esac
