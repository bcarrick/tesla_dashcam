#!/bin/bash
# Build "Tesla Dashcam.app", a native macOS front end for the tesla_dashcam CLI.
#
#   ./build.sh             build into gui/macos/build/
#   ./build.sh --install   build, then copy the app into /Applications
set -euo pipefail

cd "$(dirname "$0")"
APP_NAME="Tesla Dashcam"
APP="build/${APP_NAME}.app"
ICON="../../bundles/MacOS/tesla_dashcam.icns"
REPO="$(cd ../.. && pwd)"  # default source folder for "run from source"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "Compiling…"
swiftc -O -parse-as-library \
    -target "$(uname -m)-apple-macos14.0" \
    TeslaDashcamGUI.swift \
    -o "$APP/Contents/MacOS/TeslaDashcamGUI"

if [ -f "$ICON" ]; then
    cp "$ICON" "$APP/Contents/Resources/AppIcon.icns"
fi

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>               <string>${APP_NAME}</string>
    <key>CFBundleDisplayName</key>        <string>${APP_NAME}</string>
    <key>CFBundleIdentifier</key>         <string>local.tesla-dashcam.gui</string>
    <key>CFBundleExecutable</key>         <string>TeslaDashcamGUI</string>
    <key>CFBundleIconFile</key>           <string>AppIcon</string>
    <key>CFBundlePackageType</key>        <string>APPL</string>
    <key>CFBundleShortVersionString</key> <string>1.0</string>
    <key>CFBundleVersion</key>            <string>1</string>
    <key>LSMinimumSystemVersion</key>     <string>14.0</string>
    <key>NSHighResolutionCapable</key>    <true/>
    <key>TDRepoPath</key>                 <string>${REPO}</string>
    <key>NSRemovableVolumesUsageDescription</key>
    <string>Tesla Dashcam reads clips from your TeslaCam USB drive.</string>
</dict>
</plist>
PLIST

codesign --force --sign - "$APP" >/dev/null
echo "Built: $(pwd)/$APP"

if [ "${1:-}" = "--install" ]; then
    rm -rf "/Applications/${APP_NAME}.app"
    cp -R "$APP" "/Applications/"
    echo "Installed: /Applications/${APP_NAME}.app"
fi
