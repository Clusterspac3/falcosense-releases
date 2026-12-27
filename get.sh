#!/bin/sh
# FalcoSense one-line installer/updater for Raspberry Pi (64-bit Raspberry Pi OS).
#
#   curl -fsSL https://raw.githubusercontent.com/Clusterspac3/falcosense-releases/main/get.sh | sudo bash
#
# Fresh machine  -> downloads the install package from the latest GitHub Release, verifies its SHA-256, runs install.sh.
# Already there  -> downloads the signed .fsupdate and hands it to the installed updater (health gate + automatic rollback).
#
# Options (environment variables, pass through sudo with: sudo env VAR=x bash):
#   FALCOSENSE_VERSION=1.2.0   install a specific release instead of the latest
#   FALCOSENSE_TOKEN=ghp_...   GitHub token with read access - REQUIRED while the repo is private
#   FALCOSENSE_REPO=owner/name override the repository
#   FALCOSENSE_ROLLBACK=1      undo the last update (keeps your current data)
#   FALCOSENSE_RESTORE_DATA=1  with ROLLBACK: also put the data back to how it was before that update
# Everything is wrapped in main() so a truncated download can never run half a script.
main() {
    set -eu
    REPO="${FALCOSENSE_REPO:-Clusterspac3/falcosense-releases}"
    VERSION="${FALCOSENSE_VERSION:-latest}"
    TOKEN="${FALCOSENSE_TOKEN:-}"
    INSTALL_DIR="/opt/falcosense"

    [ "$(id -u)" -eq 0 ] || { echo "Run as root:  curl -fsSL <url> | sudo bash"; exit 1; }
    [ "$(uname -s)" = Linux ] && [ "$(uname -m)" = aarch64 ] || { echo "This installer is for 64-bit Raspberry Pi OS (aarch64). Found $(uname -s)/$(uname -m)."; exit 1; }
    for c in curl sha256sum unzip; do command -v "$c" >/dev/null || { echo "Missing '$c' - install it: sudo apt-get install -y $c"; exit 1; }; done

    if [ "${FALCOSENSE_ROLLBACK:-}" = 1 ]; then
        grep -q -- '--rollback' "$INSTALL_DIR/bin/update.sh" 2>/dev/null \
            || { echo "This installation has no rollback yet (it comes with the next update)."; exit 1; }
        if [ "${FALCOSENSE_RESTORE_DATA:-}" = 1 ]; then exec bash "$INSTALL_DIR/bin/update.sh" --rollback --with-data
        else exec bash "$INSTALL_DIR/bin/update.sh" --rollback; fi
    fi

    API="https://api.github.com/repos/$REPO/releases"
    [ "$VERSION" = latest ] && API="$API/latest" || API="$API/tags/v${VERSION#v}"
    WORK="$(mktemp -d /var/tmp/falcosense-get.XXXXXX)"
    trap 'rm -rf "$WORK"' EXIT
    cd "$WORK"

    gh_curl() { # $1 = url, $2 = output, $3 = accept header
        if [ -n "$TOKEN" ]; then curl -fSL -H "Authorization: Bearer $TOKEN" -H "Accept: $3" -o "$2" "$1"
        else curl -fSL -H "Accept: $3" -o "$2" "$1"; fi
    }

    echo "Looking up release ($VERSION) in $REPO..."
    gh_curl "$API" release.json "application/vnd.github+json" || {
        echo "Could not read the release. If the repo is private set FALCOSENSE_TOKEN; otherwise check the version/network."; exit 1; }

    # Asset name -> API download URL (assets endpoint works for private repos with Accept: octet-stream).
    asset_url() { python3 - "$1" <<'PY'
import json,sys,re
r=json.load(open("release.json"))
for a in r["assets"]:
    if re.search(sys.argv[1], a["name"]): print(a["url"]); break
PY
    }
    asset_name() { python3 - "$1" <<'PY'
import json,sys,re
r=json.load(open("release.json"))
for a in r["assets"]:
    if re.search(sys.argv[1], a["name"]): print(a["name"]); break
PY
    }
    command -v python3 >/dev/null || { echo "python3 is required (it ships with Raspberry Pi OS)."; exit 1; }

    if [ -d "$INSTALL_DIR/api" ] && [ -x "$INSTALL_DIR/bin/update.sh" ]; then
        MODE=update; PATTERN='linux-arm64\.fsupdate$'
    else
        MODE=install; PATTERN='raspberrypi-install\.zip$'
    fi
    PKG_NAME="$(asset_name "$PATTERN")"; PKG_URL="$(asset_url "$PATTERN")"
    SUMS_URL="$(asset_url '^SHA256SUMS\.txt$')"
    [ -n "$PKG_NAME" ] && [ -n "$SUMS_URL" ] || { echo "Release has no $MODE package / SHA256SUMS.txt."; exit 1; }

    echo "Downloading $PKG_NAME..."
    gh_curl "$PKG_URL" "$PKG_NAME" "application/octet-stream"
    gh_curl "$SUMS_URL" SHA256SUMS.txt "application/octet-stream"
    EXPECT="$(grep -F "  $PKG_NAME" SHA256SUMS.txt | cut -d' ' -f1)"
    ACTUAL="$(sha256sum "$PKG_NAME" | cut -d' ' -f1)"
    [ -n "$EXPECT" ] && [ "$EXPECT" = "$ACTUAL" ] || { echo "CHECKSUM MISMATCH for $PKG_NAME - refusing to continue."; exit 1; }
    echo "Checksum OK."

    if [ "$MODE" = update ]; then
        echo "Existing install found - applying signed update (automatic rollback if the new version is unhealthy)..."
        # Use the updater that ships in the new package (it may protect more than the installed
        # one), but only after the installed updater has verified the package's signature.
        UPDATER="$INSTALL_DIR/bin/update.sh"
        bash "$UPDATER" --check "$WORK/$PKG_NAME" >/dev/null || { echo "The package failed verification."; exit 1; }
        if unzip -q -j "$PKG_NAME" payload/bin/update.sh payload/bin/fs-status.py -d "$WORK/updater"; then
            UPDATER="$WORK/updater/update.sh"
        fi
        bash "$UPDATER" "$WORK/$PKG_NAME"
    else
        echo "Fresh install..."
        unzip -q "$PKG_NAME" -d pkg
        cd pkg/*/
        bash ./install.sh
    fi
}
main "$@"
