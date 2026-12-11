#!/bin/bash
# Builds TrackPool.app and puts it in ~/Applications.
set -euo pipefail
cd "$(dirname "$0")"

echo "▸ Compiling (release)…"
swift build -c release

APP="build/TrackPool.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/TrackPool" "$APP/Contents/MacOS/TrackPool"
[ -f Resources/AppIcon.icns ] || swift scripts/make-icon.swift
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>TrackPool</string>
  <key>CFBundleDisplayName</key><string>TrackPool</string>
  <key>CFBundleIdentifier</key><string>app.trackpool.TrackPool</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleExecutable</key><string>TrackPool</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.music</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

codesign --force --sign - "$APP" >/dev/null 2>&1 || true

mkdir -p "$HOME/Applications"
rm -rf "$HOME/Applications/TrackPool.app"
cp -R "$APP" "$HOME/Applications/"
echo "✓ Built: ~/Applications/TrackPool.app"
echo "  Open it with:  open ~/Applications/TrackPool.app"
