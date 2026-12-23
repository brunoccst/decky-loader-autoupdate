#!/usr/bin/env bash
# Install a new Decky Loader release, using Decky's official installer.
# Runs as root from decky-autoupdate.service. Variables below can be overridden for tests.
set -euo pipefail

DECK_USER="${DECK_USER:-deck}"
DECK_HOME="${DECK_HOME:-/home/$DECK_USER}"
STATE_DIR="${STATE_DIR:-/etc/decky-autoupdate}"
LOCK_FILE="${LOCK_FILE:-/run/decky-autoupdate.lock}"
SETTLE_SECONDS="${SETTLE_SECONDS:-15}"

VERSION_FILE="$DECK_HOME/homebrew/services/.loader.version"
SETTINGS_FILE="$DECK_HOME/homebrew/settings/loader.json"
PENDING="$STATE_DIR/pending"
API_URL="https://api.github.com/repos/SteamDeckHomebrew/decky-loader/releases"
INSTALLER_URL="https://raw.githubusercontent.com/SteamDeckHomebrew/decky-installer/main/cli"

log() { echo "$*"; }
fail() { echo "ERROR: $*" >&2; exit 1; }

# True when version $1 is newer than $2. "~" makes v1.0.0-pre1 sort before v1.0.0.
newer() {
    local tilde='~' a b
    a=${1/-/$tilde}
    b=${2/-/$tilde}
    [[ $a != "$b" && $(printf '%s\n' "$a" "$b" | sort -V | tail -n1) == "$a" ]]
}

game_running() { pgrep -f 'SteamLaunch AppId=' >/dev/null; }

# Same choice as Decky's installer, so the version we expect is the one it installs.
target_version() {
    local releases=$1 channel=$2 stable pre
    stable=$(jq -r 'first(.[] | select(.prerelease == false)).tag_name // empty' <<<"$releases")
    pre=$(jq -r 'first(.[] | select(.prerelease == true)).tag_name // empty' <<<"$releases")
    if [[ $channel == 1 && -n $pre ]] &&
        [[ $(printf '%s\n' "${pre%-*}" "${stable%-*}" | sort -V | tail -n1) != "${stable%-*}" ]]; then
        echo "$pre"
    else
        echo "$stable"
    fi
}

# The installer switches Decky's update channel to match what it installed. Put the old one back.
restore_channel() {
    [[ -f $SETTINGS_FILE ]] || return 0
    # As the Deck user: the file is theirs, so root never writes through it.
    # shellcheck disable=SC2016
    runuser -u "$DECK_USER" -- bash -c '
        new=$(jq --argjson branch "$2" ".branch = \$branch" "$1") && printf "%s\n" "$new" >"$1"
    ' _ "$SETTINGS_FILE" "$1" || log "Could not restore the update channel."
}

main() {
    exec 9>"$LOCK_FILE"
    flock -n 9 || { log "Another run is active."; return 0; }

    local installed="" channel=0 releases target script name=install_release.sh
    [[ -f $VERSION_FILE ]] && installed=$(<"$VERSION_FILE")
    # Decky's uninstaller removes the binary but leaves the version file. Without the binary, and
    # with no interrupted install of ours, Decky is not installed. Leave it that way.
    if [[ ! -f ${VERSION_FILE%/*}/PluginLoader && ! -e $PENDING ]]; then
        log "Decky Loader is not installed. Nothing to do."
        return 0
    fi

    if [[ -f $SETTINGS_FILE ]]; then
        channel=$(jq -r '.branch // 0' "$SETTINGS_FILE" 2>/dev/null) || channel=0
    fi
    case $channel in
        0) ;;
        1) name=install_prerelease.sh ;;
        *) log "Decky is on a testing build (branch $channel). Not touching it."; return 0 ;;
    esac

    if ! releases=$(curl -fsSL --max-time 30 "$API_URL"); then
        log "GitHub is unreachable or rate-limited. Will retry."
        return 0
    fi
    target=$(target_version "$releases" "$channel") || fail "Unexpected answer from GitHub."
    [[ -n $target ]] || fail "No release found."

    if [[ ! -e $PENDING ]] && ! newer "$target" "$installed"; then
        log "Decky $installed is up to date."
        return 0
    fi
    if game_running; then
        log "Decky $target is available. A game is running, will retry."
        return 0
    fi

    work=$(mktemp -d)
    trap 'rm -rf "$work"' EXIT
    script="$work/$name"
    curl -fsSL --max-time 60 "$INSTALLER_URL/$name" -o "$script" || fail "Could not download Decky's installer."
    [[ $(head -n1 "$script") == '#!'* ]] || fail "Decky's installer does not look like a script."

    log "Installing Decky $target (installed: ${installed:-unknown})."
    : >"$PENDING"
    local status=0
    SUDO_USER="$DECK_USER" bash "$script" || status=$?
    restore_channel "$channel"
    sleep "$SETTLE_SECONDS"

    [[ $status == 0 ]] || fail "Decky's installer failed with status $status. Will retry."
    [[ -f $VERSION_FILE && $(<"$VERSION_FILE") == "$target" ]] || fail "Decky $target was not installed. Will retry."
    systemctl is-active --quiet plugin_loader || fail "Decky $target installed but is not running. Will retry."
    rm -f "$PENDING"
    log "Decky $target installed and running."
}

main "$@"
