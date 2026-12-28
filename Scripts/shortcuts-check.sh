#!/bin/bash
# Checks that iRich shows up in Apple's Shortcuts app, both as built and after
# the Info.plist changes that SideStore makes when it signs an app again.
set -uo pipefail
common=(-project iRich.xcodeproj -configuration Debug -derivedDataPath build-sim ARCHS=arm64 CODE_SIGN_IDENTITY=- -quiet)
xcodebuild build -scheme iRich -destination 'generic/platform=iOS Simulator' "${common[@]}" || exit 1
xcodebuild build-for-testing -scheme InShortcuts -destination 'generic/platform=iOS Simulator' "${common[@]}" || exit 1
kind=$(xcrun simctl list devices available | grep -m1 -oE "iPhone [0-9]+ Pro ")
failed=0
for copy in built sidestore; do
  app="$PWD/$copy.app"
  cp -R build-sim/Build/Products/Debug-iphonesimulator/iRich.app "$app"
  rm -rf "$app/Watch"
  if [ "$copy" = sidestore ]; then
    old=com.irich.app new=com.irich.app.ABCDE12345
    for plist in "$app/Info.plist" "$app/PlugIns/iRichWidgets.appex/Info.plist"; do
      id=$(plutil -extract CFBundleIdentifier raw "$plist")
      plutil -replace CFBundleIdentifier -string "${id/$old/$new}" "$plist"
      plutil -remove DTXcode "$plist"; plutil -remove DTXcodeBuild "$plist"
      rm -rf "$(dirname "$plist")/_CodeSignature"
    done
    codesign -f -s - "$app/PlugIns/iRichWidgets.appex"
    codesign -f -s - "$app"
  fi
  id=$(plutil -extract CFBundleIdentifier raw "$app/Info.plist")
  device=$(xcrun simctl create "$copy" "${kind% }")
  xcrun simctl boot "$device" && xcrun simctl bootstatus "$device" -b >/dev/null
  xcrun simctl install "$device" "$app"
  xcrun simctl launch "$device" "$id"
  sleep 20
  mkdir -p "shots-$copy"
  echo "== $copy ($id)"
  TEST_RUNNER_SHOTS="$PWD/shots-$copy" xcodebuild test-without-building -project iRich.xcodeproj -scheme InShortcuts \
    -destination "id=$device" -derivedDataPath build-sim 2>&1 | grep -E "error:|SEEN|Test Case .*(passed|failed)|\*\*"
  [ "${PIPESTATUS[0]}" = 0 ] || failed=1
  xcrun simctl spawn "$device" log show --last 10m --style compact --predicate 'process == "linkd" OR subsystem == "com.apple.appintents"' 2>/dev/null | grep -i irich | cut -c1-400 | sort -u -k5 | head -40
  xcrun simctl shutdown "$device"
done
exit $failed
