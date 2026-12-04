#!/bin/bash
# Builds build/Glimpse.app
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release
BIN="$(swift build -c release --show-bin-path)"
APP="build/Glimpse.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/Glimpse" "$APP/Contents/MacOS/Glimpse"
cp "Resources/Glimpse.icns" "$APP/Contents/Resources/Glimpse.icns"
cp -R Resources/*.lproj "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Glimpse</string>
  <key>CFBundleExecutable</key><string>Glimpse</string>
  <key>CFBundleIdentifier</key><string>dev.local.glimpse</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.3</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key><array><string>en</string><string>ru</string></array>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleIconFile</key><string>Glimpse</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSCameraUsageDescription</key><string>Shows your camera in screen recordings when you turn that option on.</string>
  <key>NSMicrophoneUsageDescription</key><string>Records your voice in screen recordings when you turn that option on.</string>
  <key>CFBundleDocumentTypes</key><array><dict><key>CFBundleTypeName</key><string>Image</string><key>CFBundleTypeRole</key><string>Editor</string><key>LSHandlerRank</key><string>Alternate</string><key>LSItemContentTypes</key><array><string>public.image</string></array></dict></array>
</dict></plist>
PLIST
# Stable identity if Scripts/setup-signing.sh was run (permissions then survive rebuilds), else ad-hoc.
KC="$PWD/.signing/glimpse-signing.keychain-db"
if [ -f "$KC" ] && security unlock-keychain -p "$(cat "$PWD/.signing/pass")" "$KC" 2>/dev/null \
   && codesign --force --keychain "$KC" --sign "Glimpse Local Signing" "$APP" >/dev/null 2>&1; then
  echo "built $APP (signed with the local identity)"
else
  codesign --force --sign - "$APP" >/dev/null 2>&1
  echo "built $APP (ad-hoc signed — run Scripts/setup-signing.sh to keep permissions across rebuilds)"
fi
