#!/bin/bash
# Compile the non-UI sources with tests/Checks.swift and run the checks.
set -euo pipefail
cd "$(dirname "$0")/.."
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
swiftc -parse-as-library tests/Checks.swift \
  Sources/{Sessions,ProfileDisk,Models,Rules,Launcher,Shell}.swift \
  -o "$out/checks"
"$out/checks"
