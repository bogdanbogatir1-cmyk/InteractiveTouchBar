#!/bin/zsh
# Builds TouchPlus.app next to this script. Needs Command Line Tools (xcode-select --install).
set -e
cd "$(dirname "$0")"
APP=TouchPlus.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"

swiftc -O -import-objc-header Bridging.h main.swift Crab.swift SMC.swift \
  -framework AppKit -framework IOKit -framework ServiceManagement -framework Carbon \
  -o "$APP/Contents/MacOS/TouchPlus"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>ua.touchplus.app</string>
  <key>CFBundleName</key><string>TouchPlus</string>
  <key>CFBundleExecutable</key><string>TouchPlus</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
</dict>
</plist>
PLIST

codesign --force --sign - -r='designated => identifier "ua.touchplus.app"' "$APP"
echo "Готово: $(pwd)/$APP"
