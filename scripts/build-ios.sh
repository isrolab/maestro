#!/bin/bash
# Builds the iPhone and iPad app (target MaestroMobile).
#   scripts/build-ios.sh                      simulator build → build/ios/Build/Products/Debug-iphonesimulator/Maestro.app
#   scripts/build-ios.sh --device TEAMID      signed Release build for devices (automatic signing; Xcode must be
#                                             signed in to that team's Apple Account), installed on every
#                                             connected or paired iPhone / iPad
# The full log is in build/ios.log.
set -euo pipefail
cd "$(dirname "$0")/.."
scripts/generate.sh
mkdir -p build
# grep finds nothing in some failures (signing, no simulator…): then the end of the log.
failed() {
  local errors
  errors=$(grep -E "error:" build/ios.log | sort -u | head -20 || true)
  echo "${errors:-$(tail -15 build/ios.log)}"
  echo "BUILD FAILED (build/ios.log)"
  exit 1
}

if [[ "${1:-}" == "--device" ]]; then
  TEAM="${2:?usage: scripts/build-ios.sh --device TEAMID}"
  if ! xcodebuild -project Maestro.xcodeproj -scheme MaestroMobile -configuration Release \
       -destination 'generic/platform=iOS' -derivedDataPath build/ios -onlyUsePackageVersionsFromResolvedFile \
       DEVELOPMENT_TEAM="$TEAM" -allowProvisioningUpdates build > build/ios.log 2>&1; then
    failed
  fi
  APP=build/ios/Build/Products/Release-iphoneos/Maestro.app
  echo "Built: $APP"
  # Install on each real (not simulated) iPhone / iPad paired with this Mac.
  xcrun devicectl list devices --json-output build/devices.json > /dev/null
  DEVICES=$(python3 -c 'import json; d=json.load(open("build/devices.json"))
for x in d["result"]["devices"]:
    if x.get("hardwareProperties",{}).get("reality") == "physical": print(x["identifier"])')
  if [ -z "$DEVICES" ]; then
    echo "No paired iPhone or iPad found: pair one in Xcode › Window › Devices and Simulators, then run again."
    exit 0
  fi
  for id in $DEVICES; do
    xcrun devicectl device install app --device "$id" "$APP" && echo "Installed on $id"
  done
else
  if ! xcodebuild -project Maestro.xcodeproj -scheme MaestroMobile -configuration Debug \
       -destination 'generic/platform=iOS Simulator' -derivedDataPath build/ios -onlyUsePackageVersionsFromResolvedFile \
       build > build/ios.log 2>&1; then
    failed
  fi
  echo "Built: build/ios/Build/Products/Debug-iphonesimulator/Maestro.app"
fi
