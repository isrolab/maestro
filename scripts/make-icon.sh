#!/bin/sh
# Regenerates the app icon at every size from scripts/make-icon.swift.
set -eu
cd "$(dirname "$0")/.."
dir=Maestro/Assets.xcassets/AppIcon.appiconset
swift scripts/make-icon.swift "$dir/icon_1024.png"
for s in 16 32 64 128 256 512; do sips -z $s $s "$dir/icon_1024.png" --out "$dir/icon_$s.png" >/dev/null; done
echo "Icon sizes written to $dir"
