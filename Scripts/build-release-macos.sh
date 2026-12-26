#!/bin/bash
# Build an ad hoc Apple Silicon bundle in a fresh destination. Never install or launch it.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# != 1 || "${1:-}" != /*.app || -e "$1" || -L "$1" ]]; then
    echo "Expected a new absolute path ending in .app" >&2
    exit 2
fi
[[ "$(uname -s)" == Darwin ]] || { echo "A macOS runner is required" >&2; exit 1; }
if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app/Contents/Developer ]]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

name=SwiftTick
destination="$1"
parent="$(dirname "$destination")"
mkdir -p "$parent"
stage="$(mktemp -d "$parent/.$name.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
app="$stage/$name.app"
bin="$app/Contents/MacOS"
resources="$app/Contents/Resources"
mkdir -p "$bin" "$resources"

swift build --arch arm64 -c release
products="$(swift build --arch arm64 -c release --show-bin-path)"
install -m 755 "$products/$name" "$bin/$name"
install -m 755 "$products/swifttick-mcp" "$bin/swifttick-mcp"

install -m 644 Resources/Info.plist "$app/Contents/Info.plist"
plutil -lint "$app/Contents/Info.plist"
[[ "$(plutil -extract CFBundleExecutable raw "$app/Contents/Info.plist")" == "$name" ]]

iconset="$stage/AppIcon.iconset"
mkdir -p "$iconset"
swift Scripts/GenerateIcon.swift "$iconset"
iconutil -c icns "$iconset" -o "$resources/AppIcon.icns"

codesign --force --sign - --timestamp=none --options runtime "$bin/swifttick-mcp"
codesign --force --sign - --timestamp=none --options runtime "$app"
codesign --verify --deep --strict "$app"
for binary in "$bin"/*; do
    [[ "$(lipo -archs "$binary")" == arm64 ]] || { echo "Unexpected architecture" >&2; exit 1; }
done
mv "$app" "$destination"
printf 'Built %s\n' "$destination"
