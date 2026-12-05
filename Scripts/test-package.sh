#!/bin/sh
# Verify the actual DMG read-only; do not launch the app or trigger onboarding.
set -eu
[ "$#" -eq 1 ] || { echo 'usage: sh Scripts/test-package.sh path/to/Flying-Parrot-arm64.dmg' >&2; exit 2; }
image=$1
work=$(mktemp -d); volume="$work/volume"; mkdir "$volume"
trap 'rmdir "$volume" "$work" 2>/dev/null || :' EXIT
hdiutil verify "$image"
hdiutil attach -nobrowse -readonly -mountpoint "$volume" "$image"
trap 'hdiutil detach "$volume" && rmdir "$volume" "$work"' EXIT
[ "$(readlink "$volume/Applications")" = /Applications ]
sh "$(dirname "$0")/check-app.sh" "$volume/Flying Parrot.app"
hdiutil detach "$volume"
trap 'if [ -d "$volume" ]; then rmdir "$volume"; fi; rmdir "$work"' EXIT
echo 'DMG: verified, mounted, signatures/arm64/minOS/links/notices checked, detached.'
