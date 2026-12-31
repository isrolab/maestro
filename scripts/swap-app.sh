#!/bin/bash
# Puts a built app in the place of an installed one (used by build.sh --install; the app must not be running).
#   scripts/swap-app.sh <built .app> <installed .app>
# Copies next to the installed app first, then swaps, so that at every moment a complete app is there, as <installed> or
# <installed>.old. If an earlier run was interrupted between the two, its .old is the only copy: it is put back first.
set -euo pipefail
NEW="${1:?usage: scripts/swap-app.sh <built .app> <installed .app>}"
APP="${2:?usage: scripts/swap-app.sh <built .app> <installed .app>}"
if [ ! -d "$NEW" ]; then echo "Nothing to install: $NEW isn't there." >&2; exit 1; fi
if [ ! -d "$APP" ] && [ -d "$APP.old" ]; then
  mv "$APP.old" "$APP"
  echo "An earlier install was interrupted: the app it had set aside is back."
fi
rm -rf "$APP.new" "$APP.old"
if ! ditto "$NEW" "$APP.new"; then
  rm -rf "$APP.new"
  echo "Copy to $(dirname "$APP") failed: the installed app is unchanged." >&2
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
