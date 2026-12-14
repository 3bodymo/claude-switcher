#!/bin/bash
# Install or update Beside from the latest GitHub release:
#   curl -fsSL https://raw.githubusercontent.com/3bodymo/claude-switcher/main/install.sh | bash
set -euo pipefail

REPO="3bodymo/claude-switcher"
URL="https://github.com/$REPO/releases/latest/download/Beside.zip"

[[ "$(uname)" == "Darwin" ]] || { echo "Beside runs on macOS only."; exit 1; }

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

echo "Downloading Beside…"
curl -fsSL "$URL" -o "$tmp/Beside.zip"
ditto -x -k "$tmp/Beside.zip" "$tmp"

dest="/Applications"
[[ -w "$dest" ]] || { dest="$HOME/Applications"; mkdir -p "$dest"; }

pkill -x Beside 2>/dev/null || true
rm -rf "$dest/Beside.app"
ditto "$tmp/Beside.app" "$dest/Beside.app"
xattr -dr com.apple.quarantine "$dest/Beside.app" 2>/dev/null || true

open "$dest/Beside.app"
echo "Installed to $dest/Beside.app. Look for the ring icon in the menu bar."
