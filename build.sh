#!/bin/bash
# Builds TrackPool.app and puts it in ~/Applications.
set -euo pipefail
cd "$(dirname "$0")"

[ -f /opt/homebrew/opt/lame/lib/libmp3lame.dylib ] || { echo "Needs LAME to build:  brew install lame"; exit 1; }

echo "▸ Compiling (release)…"
swift build -c release

APP="build/TrackPool.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
BIN="$APP/Contents/MacOS/TrackPool"
cp "$(swift build -c release --show-bin-path)/TrackPool" "$BIN"

# Self-contained: bundle LAME (and the mpg123 it links) and point the binary at the bundled copies.
echo "▸ Bundling libraries…"
FW="$APP/Contents/Frameworks"
bundle_dylib() {   # $1 = file that links it, $2 = install name it uses
  local name; name="$(basename "$2")"
  [ -f "$FW/$name" ] || { cp -L "$2" "$FW/$name"; chmod u+w "$FW/$name"; install_name_tool -id "@rpath/$name" "$FW/$name" 2>/dev/null
                          for dep in $(otool -L "$FW/$name" | awk 'NR>1 {print $1}' | grep -E '^/(opt/homebrew|usr/local)/'); do
                            bundle_dylib "$FW/$name" "$dep"; done; }
  install_name_tool -change "$2" "@rpath/$name" "$1" 2>/dev/null
}
for dep in $(otool -L "$BIN" | awk 'NR>1 {print $1}' | grep -E '^/(opt/homebrew|usr/local)/'); do bundle_dylib "$BIN" "$dep"; done
install_name_tool -add_rpath "@executable_path/../Frameworks" "$BIN" 2>/dev/null || true
if otool -L "$BIN" "$FW"/*.dylib | grep -qE '^\s+/(opt/homebrew|usr/local)/'; then echo "✗ Homebrew paths left in the bundle"; exit 1; fi

# The bundled libraries decide the oldest macOS the app can run on.
MINOS=14.0
for f in "$FW"/*.dylib; do
  v="$(vtool -show-build "$f" 2>/dev/null | awk '/minos/ {print $2; exit}')"
  [ -n "$v" ] && [ "$(printf '%s\n%s\n' "$MINOS" "$v" | sort -V | tail -1)" = "$v" ] && MINOS="$v"
done

# Inter (SIL OFL) and the third-party licences.
mkdir -p "$APP/Contents/Resources/Fonts"
cp Resources/Fonts/*.otf "$APP/Contents/Resources/Fonts/"
cp -R Resources/Licences "$APP/Contents/Resources/"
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
  <key>LSMinimumSystemVersion</key><string>$MINOS</string>
  <key>ATSApplicationFontsPath</key><string>Fonts</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.music</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

# Sign the libraries first, then the app (inside-out). With a fixed certificate, macOS keeps
# permissions (network volume access etc.) across rebuilds; ad-hoc signatures change with every build.
SIGN_ID="${TRACKPOOL_SIGN_IDENTITY:-TrackPool Signing}"
if security find-identity -p codesigning | grep -q "\"$SIGN_ID\""; then
  echo "▸ Signing with \"$SIGN_ID\""
else
  echo "▸ Ad-hoc signing (no \"$SIGN_ID\" certificate; macOS will ask for permissions again after each build)"
  SIGN_ID="-"
fi
for f in "$FW"/*.dylib; do codesign --force --sign "$SIGN_ID" "$f" >/dev/null; done
codesign --force --sign "$SIGN_ID" "$APP" >/dev/null

mkdir -p "$HOME/Applications"
rm -rf "$HOME/Applications/TrackPool.app"
cp -R "$APP" "$HOME/Applications/"
echo "✓ Built: ~/Applications/TrackPool.app (self-contained, macOS $MINOS+)"
echo "  Open it with:  open ~/Applications/TrackPool.app"
