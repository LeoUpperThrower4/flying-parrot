#!/bin/sh
# Build an application and a compressed read-only installation image. No network.
set -eu
cd "$(dirname "$0")"
[ "$#" -le 1 ] || { echo "usage: $0 [new-output-directory]" >&2; exit 2; }
out=${1:-dist/arm64}; mkdir -p "$(dirname "$out")"
if [ "$#" = 0 ] && [ -e "$out" ]; then out=$(mktemp -d dist/arm64.XXXXXX); else mkdir "$out"; fi
work=$(mktemp -d "$out/.package.XXXXXX"); trap 'rm -rf "$work"' EXIT
image=Flying-Parrot-arm64.dmg
mkdir "$work/root"
sh Scripts/build-app.sh "$work/root/Flying Parrot.app"
ln -s /Applications "$work/root/Applications"
sh Scripts/check-app.sh "$work/root/Flying Parrot.app"
# Preserve signed bundle metadata; makehybrid can synthesize FinderInfo on frameworks.
hdiutil create -fs HFS+ -volname 'Flying Parrot' -srcfolder "$work/root" -format UDZO "$work/$image"
hdiutil verify "$work/$image"
(cd "$work" && shasum -a 256 "$image" > SHA256SUMS)
mv "$work/root/Flying Parrot.app" "$work/$image" "$work/SHA256SUMS" "$out/"
printf 'Built %s/Flying Parrot.app\nBuilt %s/%s\n' "$out" "$out" "$image"
cat "$out/SHA256SUMS"
