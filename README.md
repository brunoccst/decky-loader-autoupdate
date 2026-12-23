# decky-loader-autoupdate

Installs new Decky Loader releases by itself, in Game Mode. It follows the update channel set in Decky
(stable or pre-release) and leaves testing builds alone. It waits while a game is running.
Not tested on a real Steam Deck yet.

## Setup (once, Desktop Mode, Konsole)

Run (Bash, because the Deck has no PowerShell):

    curl -fsSL https://raw.githubusercontent.com/brunoccst/decky-loader-autoupdate/main/install.sh | sudo bash

The `deck` user needs a sudo password (`passwd` sets one).

## Check

    systemctl list-timers decky-autoupdate.timer
    journalctl -u decky-autoupdate

## Remove

    curl -fsSL https://raw.githubusercontent.com/brunoccst/decky-loader-autoupdate/main/uninstall.sh | sudo bash

## Trust

Each update downloads Decky's official installer from GitHub and runs it as root without asking.

## Test

    python3 -m unittest test_autoupdate -v
