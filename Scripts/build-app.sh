#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --product StereoPort
bin=$(swift build -c release --show-bin-path)
mkdir -p dist
stage=$(mktemp -d .build/stereoport.XXXXXXXX)
trap 'rm -rf "$stage"' EXIT
app="$stage/StereoPort.app"
mkdir -p "$app/Contents/"{MacOS,Resources} "$stage/AppIcon.iconset"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp "$bin/StereoPort" "$app/Contents/MacOS/"
cp -R Sources/StereoPort/Web "$app/Contents/Resources/"
swift Scripts/Icon.swift "$stage/AppIcon.iconset"
iconutil -c icns "$stage/AppIcon.iconset" -o "$app/Contents/Resources/AppIcon.icns"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict "$app"
rm -rf dist/StereoPort.app
mv "$app" dist/
echo "Built $PWD/dist/StereoPort.app"
