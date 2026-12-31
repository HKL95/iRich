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
if [ "${PART:-1}" = 1 ]; then
  shoot light en light
  shoot dark en dark
  shoot light zh-Hans chinese
fi

# Gives the simulator a face to recognise, for the unlock test.
xcrun simctl spawn "$device" notifyutil -s com.apple.BiometricKit.enrollmentChanged 1
xcrun simctl spawn "$device" notifyutil -p com.apple.BiometricKit.enrollmentChanged

# Then use the app like a person would. A failed step fails the build, after its pictures are saved.
xcrun simctl ui "$device" appearance light
# GitHub runs three parts at once: parts 2 and 3 have the classes named here, and part 1 has all others. Without PART, everything runs.
second=" AccountsTests ClaimsTests WallpaperTests "
third=" LiveCardsTests DepthTests "
inPart() { # whether this part runs the test, by the name of its class
  [ -z "${PART:-}" ] && return 0
  local class; class=$(cut -d/ -f2 <<<"$1")
  if [[ "$second" == *" $class "* ]]; then [ "$PART" = 2 ]
  elif [[ "$third" == *" $class "* ]]; then [ "$PART" = 3 ]
  else [ "$PART" = 1 ]; fi
}
# On a branch, a line such as "Only-tests: iRichTests/DepthTests/testLending" in the commit message runs just that test.
names=()
if [ "${GITHUB_REF:-}" != refs/heads/main ]; then
  while read -r name; do names+=("$name"); done < <(git log -1 --format=%B | sed -n 's/^Only-tests: *//p')
fi
only=()
if [ ${#names[@]} -gt 0 ]; then
  for name in "${names[@]}"; do if inPart "$name"; then only+=("-only-testing:$name"); fi; done
  if [ ${#only[@]} = 0 ]; then echo "No tests in this part."; exit 0; fi
elif [ -n "${PART:-}" ]; then
  case "$PART" in
    2) for class in $second; do only+=("-only-testing:iRichTests/$class"); done ;;
    3) for class in $third; do only+=("-only-testing:iRichTests/$class"); done ;;
    *) for class in $second $third; do only+=("-skip-testing:iRichTests/$class"); done ;;
  esac
fi
TEST_RUNNER_SHOTS="$PWD/shots" xcodebuild test-without-building -project iRich.xcodeproj -scheme iRich \
  -destination "id=$device" -derivedDataPath build-sim ${only[@]+"${only[@]}"} 2>&1 | grep -E "error:|Test Case .*(passed|failed)|\*\*" | tee tests.log
# A run without a single test must not count as passed.
grep -q "Test Case .* passed" tests.log
