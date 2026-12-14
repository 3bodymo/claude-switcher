#!/bin/bash
# Render the README screenshots into docs/ from made-up accounts.
set -euo pipefail
cd "$(dirname "$0")/.."
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
swiftc -parse-as-library scripts/screenshots.swift \
  $(ls Sources/*.swift | grep -v BesideApp.swift) \
  -o "$out/screenshots"
"$out/screenshots"
