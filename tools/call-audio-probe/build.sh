#!/usr/bin/env bash
# Builds probe.dex from src/Probe.java with the Android SDK.
set -euo pipefail
cd "$(dirname "$0")"
SDK="${ANDROID_HOME:?set ANDROID_HOME}"
JAR="$SDK/platforms/android-36/android.jar"
D8="$(ls -d "$SDK"/build-tools/* | sort -V | tail -1)/d8"
rm -rf out && mkdir -p out/classes
javac --release 11 -cp "$JAR" -d out/classes src/Probe.java
"$D8" --min-api 31 --lib "$JAR" --output out out/classes/*.class
mv out/classes.dex out/probe.dex
echo "built out/probe.dex"
