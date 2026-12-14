#!/bin/bash
# Build Beside.app on a Mac. Needs the Xcode command line tools (swiftc, xcrun).
set -euo pipefail

cd "$(dirname "$0")"

if [[ "$(uname)" != "Darwin" ]]; then
  echo "Beside builds on a Mac. This script needs the macOS SDK and swiftc."
  exit 1
fi

SDK="$(xcrun --sdk macosx --show-sdk-path)"
APP="dist/Beside.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" dist
cp Resources/Info.plist "$APP/Contents/Info.plist"

if command -v sips >/dev/null && command -v iconutil >/dev/null && [[ -f Resources/Icon.png ]]; then
  ICONSET="dist/Icon.iconset"
  rm -rf "$ICONSET"
  mkdir -p "$ICONSET"
  for size in 16 32 128 256 512; do
    sips -z "$size" "$size" Resources/Icon.png --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
    double=$((size * 2))
    sips -z "$double" "$double" Resources/Icon.png --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
  done
  iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/Icon.icns"
  rm -rf "$ICONSET"
fi

compile_arch() {
  local arch="$1"
  swiftc \
    -sdk "$SDK" \
    -target "${arch}-apple-macosx13.0" \
    -swift-version 5 \
    -O \
    -parse-as-library \
    -framework AppKit \
    -framework SwiftUI \
    -framework ServiceManagement \
    -framework CoreServices \
    -o "dist/Beside-${arch}" \
    Sources/*.swift
}

built=()
for arch in arm64 x86_64; do
  echo "Compiling ${arch}…"
  if compile_arch "$arch"; then
    built+=("dist/Beside-${arch}")
  else
    echo "Skipped ${arch}."
  fi
done

if [[ ${#built[@]} -eq 0 ]]; then
  echo "swiftc failed for every architecture."
  exit 1
elif [[ ${#built[@]} -eq 1 ]]; then
  mv "${built[0]}" "$APP/Contents/MacOS/Beside"
else
  lipo -create "${built[@]}" -output "$APP/Contents/MacOS/Beside"
  rm -f "${built[@]}"
fi

chmod +x "$APP/Contents/MacOS/Beside"
codesign --force --sign - "$APP"

echo
echo "Built ${APP}"
echo "Open it with: open \"${APP}\""
echo "The icon appears in the menu bar. There is no Dock icon."
