#!/usr/bin/env bash
# Set up the Decky Loader auto-updater on a Steam Deck. Run once with sudo.
set -euo pipefail

[[ $EUID -eq 0 ]] || { echo "Run with sudo: sudo bash install.sh" >&2; exit 1; }
files=(decky-autoupdate.sh decky-autoupdate.service decky-autoupdate.timer atomic-update-keep.conf)
url=https://raw.githubusercontent.com/brunoccst/decky-loader-autoupdate/main

# Run from a checkout: use its files. Piped from curl: download them.
src=""
[[ -n ${BASH_SOURCE[0]:-} ]] && src=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
if [[ -z $src || ! -f $src/decky-autoupdate.sh ]]; then
    src=$(mktemp -d)
    trap 'rm -rf "$src"' EXIT
    for f in "${files[@]}"; do
        curl -fsSL "$url/$f" -o "$src/$f"
    done
fi

install -D -m 755 "$src/decky-autoupdate.sh" /etc/decky-autoupdate/decky-autoupdate.sh
install -D -m 644 "$src/decky-autoupdate.service" /etc/systemd/system/decky-autoupdate.service
install -D -m 644 "$src/decky-autoupdate.timer" /etc/systemd/system/decky-autoupdate.timer
install -D -m 644 "$src/atomic-update-keep.conf" /etc/atomic-update.conf.d/decky-autoupdate.conf

systemctl daemon-reload
systemctl enable --now decky-autoupdate.timer
echo "Installed. Running one check now..."
systemctl start decky-autoupdate.service || echo "The check failed, see below."
journalctl -u decky-autoupdate -n 20 --no-pager
