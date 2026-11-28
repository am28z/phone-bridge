#!/usr/bin/env bash
# Builds "Phone Bridge Link Test.app" next to this script. macOS lets only an app bundle with a
# Bluetooth usage description use Bluetooth, and asks for permission the first time it runs.
# Usage: tools/link-test-mac/build.sh
#   open -n "tools/link-test-mac/build/Phone Bridge Link Test.app" --args 600 /tmp/link.log both
set -euo pipefail
cd "$(dirname "$0")"
APP="build/Phone Bridge Link Test.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
swiftc -O main.swift -o "$APP/Contents/MacOS/linktest"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>io.github.am28z.phonebridge.linktest</string>
  <key>CFBundleName</key><string>Phone Bridge Link Test</string>
  <key>CFBundleExecutable</key><string>linktest</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSUIElement</key><true/>
  <key>NSBluetoothAlwaysUsageDescription</key><string>Phone Bridge Link Test connects to your two test phones over Bluetooth to measure how stable the link is.</string>
</dict>
</plist>
PLIST
codesign -s - --force "$APP" >/dev/null 2>&1
echo "$APP"
