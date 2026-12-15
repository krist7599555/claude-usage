#!/bin/bash
# Builds dist/ClaudeUsage.app (menu bar only) and checks it.
set -euo pipefail
cd "$(dirname "$0")"
VERSION=${VERSION:-1.2.1}
APP=dist/ClaudeUsage.app
rm -rf dist && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp AppIcon.icns "$APP/Contents/Resources/"
swiftc -O -parse-as-library main.swift -o "$APP/Contents/MacOS/ClaudeUsage"
"$APP/Contents/MacOS/ClaudeUsage" --check
cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Claude Usage</string>
  <key>CFBundleIdentifier</key><string>local.claude-usage</string>
  <key>CFBundleExecutable</key><string>ClaudeUsage</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
</dict>
</plist>
EOF
codesign --force -s - "$APP"
# A drag-to-Applications disk image.
mkdir dist/dmg && cp -R "$APP" dist/dmg/ && ln -s /Applications dist/dmg/Applications
hdiutil create -quiet -volname "Claude Usage" -srcfolder dist/dmg -format UDZO "dist/ClaudeUsage-$VERSION.dmg"
rm -rf dist/dmg
echo "Built $APP and dist/ClaudeUsage-$VERSION.dmg"
