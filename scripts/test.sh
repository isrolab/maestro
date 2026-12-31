#!/bin/bash
# Runs the unit tests (target MaestroTests, Swift Testing). The test host is a Debug Maestro.app that starts
# nothing (no windows, hooks or instances: see MaestroMain), so it is safe while the installed app runs.
#   scripts/test.sh            all tests; full log in build/test.log (derived data: build/TestData, or
#                              ~/Library/Caches/Maestro/TestData-<hash> when the repo is in Documents, Desktop or Downloads)
#   scripts/test.sh -only-testing:MaestroTests/GitTests     extra xcodebuild arguments
set -euo pipefail
cd "$(dirname "$0")/.."
scripts/generate.sh
mkdir -p build
# The test host is a freshly signed app: run from ~/Documents, ~/Desktop or ~/Downloads (protected folders), macOS asks
# for access to that folder at every run. Its derived data then goes to ~/Library/Caches (one folder per checkout);
# the log stays in build/test.log.
DATA=build/TestData
case "$(pwd -P)/" in
  "$HOME/Documents/"*|"$HOME/Desktop/"*|"$HOME/Downloads/"*)
    DATA="$HOME/Library/Caches/Maestro/TestData-$(pwd -P | shasum | cut -c1-8)" ;;
esac
if xcodebuild -project Maestro.xcodeproj -scheme Maestro -configuration Debug -destination 'platform=macOS' \
     -derivedDataPath "$DATA" -skipPackagePluginValidation -onlyUsePackageVersionsFromResolvedFile \
     test "$@" > build/test.log 2>&1; then
  grep -E "Test run with .* passed|✔ Test run" build/test.log | tail -1 || true
  echo "TESTS PASSED (log: build/test.log)"
else
  # Not the app's own log lines; when nothing is left (xcodebuild couldn't start…), the end of the log.
  errors=$(grep -E "✘|error:|failed" build/test.log | grep -v "^note:\|\] \[Connection\]\|\] \[files\]" | sort -u | head -40 || true)
  echo "${errors:-$(tail -15 build/test.log)}"
  echo "TESTS FAILED (log: build/test.log)"
  exit 1
fi
