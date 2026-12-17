#!/usr/bin/env bash
# build_deb.sh — build the .deb, and nothing else.
#
# Kept for the habit and for everything that still calls it: the same flags
# (--arch, --bundle-dir, --daemon-bin), the same result in the same place,
# build/kanshi-gui_<version>_<arch>.deb. The work moved to scripts/package.sh,
# which cuts the .deb, the .rpm, the AppImage and the tarball from one staged
# tree; this script asks it for the first of the four.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$HERE/.." && pwd)"

# Asked first, so that a bad flag fails before a ten-minute build, and so the
# file name is computed in exactly one place.
DEB_FILE="$("$HERE/package.sh" --formats deb --list-artifacts "$@")"

"$HERE/package.sh" --formats deb "$@"

# package.sh writes to build/dist/. The README, the release notes of every
# version so far and muscle memory say build/.
cp "$DEB_FILE" "$ROOT_DIR/build/"
echo "Package built: $ROOT_DIR/build/$(basename "$DEB_FILE")"
