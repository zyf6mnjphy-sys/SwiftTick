#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release
bin_dir="$(swift build -c release --show-bin-path)"
bundle="$PWD/dist/SwiftTick.app"
mkdir -p dist Resources
swift Scripts/GenerateIcon.swift dist/AppIcon.iconset
iconutil -c icns dist/AppIcon.iconset -o Resources/AppIcon.icns
if [[ -d "$bundle" ]]; then rm -rf "$bundle"; fi
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
install -m 755 "$bin_dir/SwiftTick" "$bundle/Contents/MacOS/SwiftTick"
install -m 755 "$bin_dir/swifttick-mcp" "$bundle/Contents/MacOS/swifttick-mcp"
cp Resources/Info.plist "$bundle/Contents/Info.plist"
cp Resources/AppIcon.icns "$bundle/Contents/Resources/AppIcon.icns"
plutil -lint "$bundle/Contents/Info.plist"

bash ./sign-mac-app.sh "$bundle" /Applications/SwiftTick.app --helper swifttick-mcp --options runtime --timestamp=none

# Replace only our own bundle after the new build is signed and verified.
if pgrep -x SwiftTick >/dev/null; then
    pkill -TERM -x SwiftTick || true
    for attempt in {1..30}; do
        if ! pgrep -x SwiftTick >/dev/null; then break; fi
        sleep 0.1
    done
    if pgrep -x SwiftTick >/dev/null; then
        echo "SwiftTick is still running; close it before installation." >&2
        exit 1
    fi
fi
staging="/Applications/.SwiftTick-install-$$.app"
trap 'if [[ -d "$staging" ]]; then rm -rf "$staging"; fi' EXIT
ditto "$bundle" "$staging"
codesign --verify --deep --strict "$staging"
if [[ -d /Applications/SwiftTick.app ]]; then
    if [[ -d dist/SwiftTick.previous.app ]]; then rm -rf dist/SwiftTick.previous.app; fi
    mv /Applications/SwiftTick.app dist/SwiftTick.previous.app
fi
mv "$staging" /Applications/SwiftTick.app
codesign --verify --deep --strict --verbose=2 /Applications/SwiftTick.app
open -g -a /Applications/SwiftTick.app
echo "Installed and launched /Applications/SwiftTick.app"
