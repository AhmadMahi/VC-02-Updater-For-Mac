#!/bin/bash
# Builds VC02Updater.app and VC02Updater.dmg next to this script, then opens the DMG.
set -euo pipefail
cd "$(dirname "$0")"

if ! xcode-select -p >/dev/null 2>&1; then
  echo "Apple's command line tools are needed. Run: xcode-select --install"
  exit 1
fi

swift build -c release --product VC02Updater
APP="VC02Updater.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
cp "$(swift build -c release --show-bin-path)/VC02Updater" "$APP/Contents/MacOS/"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>VC02Updater</string>
  <key>CFBundleDisplayName</key><string>VC02 Updater</string>
  <key>CFBundleIdentifier</key><string>local.vc02updater</string>
  <key>CFBundleExecutable</key><string>VC02Updater</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST
codesign --force --sign - "$APP"

# Disk image with the app and an Applications shortcut to drag it onto.
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "VC02 Updater" -srcfolder "$STAGE" -ov -format UDZO VC02Updater.dmg
echo "Built $(pwd)/VC02Updater.dmg"
open VC02Updater.dmg
