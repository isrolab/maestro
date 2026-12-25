#!/bin/bash
# Generates Maestro.xcodeproj from project.yml and puts the committed Package.resolved in it, so every build
# uses the pinned package revisions. Used by build.sh, build-ios.sh and test.sh.
set -euo pipefail
cd "$(dirname "$0")/.."
command -v xcodegen >/dev/null || { echo "Install XcodeGen first: brew install xcodegen" >&2; exit 1; }
xcodegen generate -q
mkdir -p Maestro.xcodeproj/project.xcworkspace/xcshareddata/swiftpm
cp Package.resolved Maestro.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved
