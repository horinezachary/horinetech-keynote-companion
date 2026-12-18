#!/bin/sh
# Renders Resources/AppIcon.svg into Resources/AppIcon.icns, which scripts/build-app.sh copies
# into the app. Run it after changing the drawing, and commit both files.
set -eu

cd "$(dirname "$0")/.."
SET="$(mktemp -d)/AppIcon.iconset"
mkdir "$SET"
for size in 16 32 128 256 512; do
    # No 16 and 32 at 1x: with them, macOS 26 and later draws those sizes shrunk on a grey tile.
    # Without them it scales a larger image down.
    [ "$size" -lt 128 ] ||
        sips -s format png -z "$size" "$size" Resources/AppIcon.svg --out "$SET/icon_${size}x${size}.png" >/dev/null
    sips -s format png -z "$((size * 2))" "$((size * 2))" Resources/AppIcon.svg --out "$SET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$SET" -o Resources/AppIcon.icns
rm -rf "$(dirname "$SET")"
echo "Wrote Resources/AppIcon.icns"
