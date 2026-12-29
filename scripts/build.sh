#!/bin/bash
# Builds Maestro (Release, universal) into build/Release/Maestro.app.
#   scripts/build.sh             build only
#   scripts/build.sh --install   also quit the running Maestro and copy the app to /Applications
# The full log is in build/xcodebuild.log.
set -euo pipefail
cd "$(dirname "$0")/.."
scripts/generate.sh
mkdir -p build
# SwiftTerm ships a build-info plugin (writes version/terminfo source files only).
if ! xcodebuild -project Maestro.xcodeproj -scheme Maestro -configuration Release -destination "generic/platform=macOS" \
     -derivedDataPath build/DerivedData -skipPackagePluginValidation -onlyUsePackageVersionsFromResolvedFile \
     build > build/xcodebuild.log 2>&1; then
  grep -E "error:" build/xcodebuild.log || true
  echo "BUILD FAILED (full log: build/xcodebuild.log)"
  exit 1
fi
grep -E "warning:" build/xcodebuild.log | grep -v "xcodebuild\[\|appintentsmetadataprocessor" | sort -u || true
echo "BUILD SUCCEEDED"
rm -rf "build/Release" && mkdir -p build/Release
cp -R "build/DerivedData/Build/Products/Release/Maestro.app" build/Release/
echo "Built: $(pwd)/build/Release/Maestro.app ($(lipo -archs build/Release/Maestro.app/Contents/MacOS/Maestro))"

if [ "${1:-}" = "--install" ]; then
  APP=/Applications/Maestro.app
  # Only the installed app counts (by its path): a Debug copy or the test host has the same process name.
  running() { pgrep -f "^$APP/Contents/MacOS/Maestro( |$)" >/dev/null; }
  # Ask Maestro to quit (it may ask you to confirm when instances run), then wait until it is really gone:
  # replacing the app while it runs leaves a broken copy running.
  if running; then
    osascript -e "tell application \"$APP\" to quit" 2>/dev/null || true
    for _ in $(seq 1 40); do
      running || break
      sleep 0.5
    done
  fi
  if running; then
    echo "Maestro is still running (did it ask to confirm quitting?): not installed. Quit it and run again." >&2
    exit 1
  fi
  # Copy next to the old app first, then swap: a failed copy leaves the installed app as it was.
  rm -rf "$APP.new" "$APP.old"
  if ! ditto "build/Release/Maestro.app" "$APP.new"; then
    rm -rf "$APP.new"
    echo "Copy to /Applications failed: the installed app is unchanged." >&2
    exit 1
  fi
  if [ -d "$APP" ]; then mv "$APP" "$APP.old"; fi
  if ! mv "$APP.new" "$APP"; then
    if [ -d "$APP.old" ]; then mv "$APP.old" "$APP"; fi
    echo "Could not move the new app in place: the installed app is unchanged." >&2
    exit 1
  fi
  rm -rf "$APP.old"
  echo "Installed: $APP"
fi
