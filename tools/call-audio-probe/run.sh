#!/usr/bin/env bash
# Runs one probe mode on the connected phone as the shell user.
# Usage: ./run.sh <mode> [adb serial]   (modes are listed in src/Probe.java)
set -euo pipefail
cd "$(dirname "$0")"
MODE="${1:?mode}"
SERIAL="${2:-}"
ADB=(adb); [ -n "$SERIAL" ] && ADB=(adb -s "$SERIAL")
"${ADB[@]}" push out/probe.dex /data/local/tmp/probe.dex >/dev/null
"${ADB[@]}" shell CLASSPATH=/data/local/tmp/probe.dex app_process /system/bin Probe "$MODE"
case "$MODE" in rec-*) "${ADB[@]}" pull "/data/local/tmp/$MODE.wav" "out/$MODE.wav" >/dev/null && echo "saved out/$MODE.wav";; esac
