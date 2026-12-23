#!/usr/bin/env bash
# Remove the auto-updater. Decky Loader itself is not touched.
set -euo pipefail

[[ $EUID -eq 0 ]] || { echo "Run with sudo: sudo bash uninstall.sh" >&2; exit 1; }
systemctl disable --now decky-autoupdate.timer 2>/dev/null || true
rm -f /etc/systemd/system/decky-autoupdate.service /etc/systemd/system/decky-autoupdate.timer \
    /etc/atomic-update.conf.d/decky-autoupdate.conf
rm -rf /etc/decky-autoupdate
systemctl daemon-reload
echo "Removed."
