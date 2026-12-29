#!/bin/bash
# Runs the installed Maestro in the demo home made by make-demo.py, for documentation screenshots:
#   scripts/demo/run-demo.sh <fake-home> [Maestro launch options]   e.g. --project <fake-home>/Code/acme-shop --instances 4
# Set MAESTRO_SNAPSHOT_DIR to get PNGs of the windows. Your own Maestro must be closed: both share the same
# settings (UserDefaults), so yours are saved first and put back when the demo quits.
set -euo pipefail
if [ $# -lt 1 ] || [ ! -d "$1" ]; then
  echo "usage: scripts/demo/run-demo.sh <fake-home made by make-demo.py> [Maestro launch options]" >&2
  exit 1
fi
DEMO="$(cd "$1" && pwd -P)"; shift
[ -f "$DEMO/.maestro-demo" ] || echo "Note: $DEMO has no .maestro-demo marker (made by an older make-demo.py?)." >&2
if pgrep -xq Maestro; then echo "Quit Maestro first (the demo shares its settings)."; exit 1; fi
SAVED="$DEMO/.your-maestro-settings.plist"
# Never delete settings without a backup: when they exist and can't be exported, stop here.
HAD_SETTINGS=0
if defaults read com.isrolab.maestro >/dev/null 2>&1; then
  if ! defaults export com.isrolab.maestro "$SAVED.tmp" || [ ! -s "$SAVED.tmp" ]; then
    rm -f "$SAVED.tmp"
    echo "Could not save your Maestro settings (defaults export failed): demo not started." >&2
    exit 1
  fi
  mv -f "$SAVED.tmp" "$SAVED"
  HAD_SETTINGS=1
  echo "Your Maestro settings are saved in $SAVED (put back when the demo quits;"
  echo "by hand: defaults import com.isrolab.maestro \"$SAVED\")."
fi
restore() {
  defaults delete com.isrolab.maestro 2>/dev/null || true
  if [ "$HAD_SETTINGS" = 1 ]; then defaults import com.isrolab.maestro "$SAVED" && echo "Your Maestro settings are back."; fi
}
trap restore EXIT
defaults delete com.isrolab.maestro 2>/dev/null || true
defaults write com.isrolab.maestro restoreInstances -bool false
defaults write com.isrolab.maestro notifications -bool false
rm -f "$DEMO/.demo-counter"; rmdir "$DEMO/.demo-lock" 2>/dev/null || true
HOME="$DEMO" CFFIXED_USER_HOME="$DEMO" ZDOTDIR="$DEMO" SHELL=/bin/zsh MAESTRO_COMPUTER_NAME="${MAESTRO_COMPUTER_NAME:-Studio Mac}" \
  /Applications/Maestro.app/Contents/MacOS/Maestro "$@"
