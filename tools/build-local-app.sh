#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
swift build --product IntervalRoom "$@"
products="$(swift build --show-bin-path "$@")"
destination="$PWD/.build/ERG Intervals.app"
staging="$(mktemp -d "$PWD/.build/app-stage.XXXXXX")"
trap 'rm -rf "$staging"' EXIT
bundle="$staging/ERG Intervals.app"

mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
cp "$products/IntervalRoom" "$bundle/Contents/MacOS/IntervalRoom"
for resource in IntervalRoom_IntervalRoomCore.bundle IntervalRoom_IntervalRoomUI.bundle; do
    ditto "$products/$resource" "$bundle/Contents/Resources/$resource"
done
cp macOS/IntervalRoom.icns "$bundle/Contents/Resources/"
cp macOS/Info.plist "$bundle/Contents/Info.plist"
plutil -replace CFBundleExecutable -string IntervalRoom "$bundle/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string org.intervalroom.mac "$bundle/Contents/Info.plist"
codesign --force --sign - --entitlements macOS/IntervalRoom.entitlements "$bundle"
if [[ -d "$destination" ]]; then
    mv "$destination" "$staging/previous.app"
fi
if ! mv "$bundle" "$destination"; then
    if [[ -d "$staging/previous.app" ]]; then
        mv "$staging/previous.app" "$destination"
    fi
    exit 1
fi
echo "$destination"
