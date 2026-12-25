#!/bin/bash
# Runs the unit tests (target MaestroTests, Swift Testing). The test host is a Debug Maestro.app that starts
# nothing (no windows, hooks or instances: see MaestroMain), so it is safe while the installed app runs.
#   scripts/test.sh            all tests; full log in build/test.log
#   scripts/test.sh -only-testing:MaestroTests/GitTests     extra xcodebuild arguments
set -euo pipefail
cd "$(dirname "$0")/.."
scripts/generate.sh
mkdir -p build
if xcodebuild -project Maestro.xcodeproj -scheme Maestro -configuration Debug -destination 'platform=macOS' \
     -derivedDataPath build/TestData -skipPackagePluginValidation -onlyUsePackageVersionsFromResolvedFile \
     test "$@" > build/test.log 2>&1; then
  grep -E "Test run with .* passed|✔ Test run" build/test.log | tail -1 || true
  echo "TESTS PASSED (log: build/test.log)"
else
  grep -E "✘|error:|failed" build/test.log | grep -v "^note:" | sort -u | head -40
  echo "TESTS FAILED (log: build/test.log)"
  exit 1
fi
