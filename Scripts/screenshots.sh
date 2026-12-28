#!/bin/bash
# Opens each main screen in a simulator with sample data and saves a picture of it.
set -euo pipefail
xcodebuild build -project iRich.xcodeproj -scheme iRich -configuration Debug -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath build-sim ARCHS=arm64 CODE_SIGNING_ALLOWED=NO -quiet
device=$(xcrun simctl list devices available | grep -m1 -E "iPhone [0-9]+ Pro \(" | grep -oE "[0-9A-F-]{36}")
xcrun simctl boot "$device"
xcrun simctl bootstatus "$device" -b >/dev/null
xcrun simctl install "$device" build-sim/Build/Products/Debug-iphonesimulator/iRich.app
mkdir -p shots
shoot() { # look, language, name ending
  xcrun simctl ui "$device" appearance "$1"
  for screen in home entry stats accounts more; do
    xcrun simctl launch --terminate-running-process "$device" com.irich.app -demo -screen "$screen" -AppleLanguages "($2)" >/dev/null
    sleep 6
    xcrun simctl io "$device" screenshot "shots/$screen-$3.png" >/dev/null
  done
}
shoot light en light
shoot dark en dark
shoot light zh-Hans chinese
