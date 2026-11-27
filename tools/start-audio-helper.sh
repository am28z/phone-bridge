#!/usr/bin/env bash
# Starts the Phone Bridge call-audio helper on the Android gateway as the shell user.
# The helper keeps running after the USB cable is unplugged, until the phone restarts.
# Usage: tools/start-audio-helper.sh [adb serial]
set -euo pipefail
ADB=(adb); [ -n "${1:-}" ] && ADB=(adb -s "$1")
PKG=io.github.am28z.phonebridge
APK="$("${ADB[@]}" shell pm path "$PKG" | head -1 | cut -d: -f2 | tr -d '\r')"
if [ -z "$APK" ]; then echo "Phone Bridge is not installed on the phone." >&2; exit 1; fi
# Stop an earlier helper, then start a detached one that survives the adb session.
"${ADB[@]}" shell "pkill -f bridge.audio.AudioHelper" 2>/dev/null || true
"${ADB[@]}" shell "CLASSPATH=$APK nohup app_process /system/bin io.github.am28z.phonebridge.bridge.audio.AudioHelper > /data/local/tmp/phonebridge-helper.log 2>&1 &"
sleep 2
"${ADB[@]}" shell cat /data/local/tmp/phonebridge-helper.log
