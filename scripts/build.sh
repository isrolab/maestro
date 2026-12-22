#!/bin/sh
# Builds Maestro (Release) into build/Release/Maestro.app
set -e
cd "$(dirname "$0")/.."
command -v xcodegen >/dev/null || { echo "Install XcodeGen first: brew install xcodegen"; exit 1; }
xcodegen generate -q
mkdir -p build
# SwiftTerm ships a build-info plugin (writes version/terminfo source files only).
xcodebuild -project Maestro.xcodeproj -scheme Maestro -configuration Release -destination "generic/platform=macOS" \
  -derivedDataPath build/DerivedData -skipPackagePluginValidation build > build/xcodebuild.log 2>&1 \
  || { grep -E "error:" build/xcodebuild.log; echo "BUILD FAILED (full log: build/xcodebuild.log)"; exit 1; }
grep -E "warning:" build/xcodebuild.log | grep -v "xcodebuild\[\|appintentsmetadataprocessor" | sort -u || true
echo "BUILD SUCCEEDED"
rm -rf "build/Release" && mkdir -p build/Release
cp -R "build/DerivedData/Build/Products/Release/Maestro.app" build/Release/
echo "Built: $(pwd)/build/Release/Maestro.app ($(lipo -archs build/Release/Maestro.app/Contents/MacOS/Maestro))"

# scripts/build.sh --install : also copy to /Applications (quits the app first)
if [ "$1" = "--install" ]; then
  osascript -e 'quit app "Maestro"' 2>/dev/null || true
  sleep 2
  rm -rf "/Applications/Maestro.app"
  ditto "build/Release/Maestro.app" "/Applications/Maestro.app"
  echo "Installed: /Applications/Maestro.app"
fi
