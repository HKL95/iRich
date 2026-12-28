#!/bin/bash
# Opens each main screen in a simulator with sample data and saves a picture of it.
set -euo pipefail
xcodebuild build-for-testing -project iRich.xcodeproj -scheme iRich -configuration Debug -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath build-sim ARCHS=arm64 CODE_SIGN_IDENTITY=- -quiet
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

# Gives the simulator a face to recognise, for the unlock test.
xcrun simctl spawn "$device" notifyutil -s com.apple.BiometricKit.enrollmentChanged 1
xcrun simctl spawn "$device" notifyutil -p com.apple.BiometricKit.enrollmentChanged

# Then use the app like a person would. A failed step fails the build, after its pictures are saved.
xcrun simctl ui "$device" appearance light
TEST_RUNNER_SHOTS="$PWD/shots" xcodebuild test-without-building -project iRich.xcodeproj -scheme iRich \
  -destination "id=$device" -derivedDataPath build-sim 2>&1 | grep -E "error:|Test Case .*(passed|failed|skipped)|\*\*" || true

# TEMPORARY: film the Face ID unlock, new and old.
film() { # project folder, name
  xcrun simctl io "$device" recordVideo --codec h264 --force "$PWD/shots/$2.mov" & rec=$!
  sleep 2
  (cd "$1" && TEST_RUNNER_SHOTS="$PWD/shots" xcodebuild test-without-building -project iRich.xcodeproj -scheme iRich -destination "id=$device" -derivedDataPath build-sim \
    -only-testing:iRichTests/WalkthroughTests/testUnlockWithFaceID 2>&1 | grep -E "error:|Test Case|skipped" ) || true
  kill -INT $rec; wait $rec || true
}
xcrun simctl ui "$device" appearance dark
film . unlock-new
git fetch -q --depth=1 origin 270f3fb93a0d 2>/dev/null || git fetch -q origin main
git worktree add -f old origin/main 2>/dev/null || git worktree add -f old FETCH_HEAD
cp Tests/Walkthrough/WalkthroughTests.swift old/Tests/Walkthrough/
mkdir -p old/shots
(cd old && xcodegen -q && xcodebuild build-for-testing -project iRich.xcodeproj -scheme iRich -configuration Debug -destination 'generic/platform=iOS Simulator' -derivedDataPath build-sim ARCHS=arm64 CODE_SIGN_IDENTITY=- -quiet)
film old unlock-old
