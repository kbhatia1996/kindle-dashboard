#!/bin/sh
# Copy the plugin onto a USB-mounted Kindle and verify the copy.
# Usage: scripts/install.sh [path-to-mounted-kindle]   (default: /Volumes/Kindle)
#
# Your settings (koreader/settings/mydashboard_config.lua and mydashboard_data.lua)
# live outside the plugin folder and are never touched, so this is safe to re-run to update.

set -eu

KINDLE="${1:-/Volumes/Kindle}"
SRC="$(cd "$(dirname "$0")/.." && pwd)/mydashboard.koplugin"
DEST="$KINDLE/koreader/plugins/mydashboard.koplugin"

if [ ! -d "$KINDLE/koreader/plugins" ]; then
    echo "Could not find koreader/plugins under $KINDLE." >&2
    echo "Plug the Kindle in over USB, install KOReader first, or pass the mount path." >&2
    exit 1
fi

# Stop macOS writing "._*" AppleDouble files onto the Kindle's FAT filesystem.
export COPYFILE_DISABLE=1

rm -rf "$DEST"
cp -R "$SRC" "$DEST"
find "$DEST" \( -name '._*' -o -name '.DS_Store' \) -delete

if diff -r "$SRC" "$DEST"; then
    echo "Installed and verified: $DEST"
else
    echo "Verification failed: the copy on the Kindle differs from the source." >&2
    exit 1
fi

sync
echo "Now fully quit and reopen KOReader."
