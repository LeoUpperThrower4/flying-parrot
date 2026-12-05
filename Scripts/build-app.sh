#!/bin/sh
# No network or weights. Refuse to overwrite an existing application.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd); cd "$root"
out=${1:-"$root/dist/Flying Parrot.app"}; [ "$#" -le 1 ] && [ ! -e "$out" ] || { echo 'Pass a new .app path (existing destinations are not replaced).' >&2; exit 2; }
[ "$(uname -m)" = arm64 ] || { echo 'Build on Apple Silicon.' >&2; exit 1; }
mkdir -p "$(dirname "$out")"; tmp=$(mktemp -d "$(dirname "$out")/.parrot-build.XXXXXX"); trap 'rm -rf "$tmp"' EXIT
app="$tmp/Flying Parrot.app"; input="$app/Contents/Helpers/ParrotInput.app"
# Metal chooses its default shader language from the main executable's linked
# SDK. Don't let SwiftPM stamp the deployment target as the SDK too: MSL 3.0
# omits BF16 kernels that whisper.cpp requests on newer GPUs.
sdk=$(xcrun --sdk macosx --show-sdk-version)
[ "${sdk%%.*}" -ge 14 ] || { echo 'Building the app requires macOS SDK 14 or later.' >&2; exit 1; }
swift build -c release --product FlyingParrotApp --jobs 2 --sdk "$(xcrun --sdk macosx --show-sdk-path)" \
  -Xlinker -platform_version -Xlinker macos -Xlinker 13.3 -Xlinker "$sdk"
swift build -c release --product ParrotInput --jobs 2
bin=$(swift build -c release --show-bin-path)
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$input/Contents/MacOS" "$input/Contents/Resources"
cp "$bin/FlyingParrotApp" "$app/Contents/MacOS/"; cp "$bin/ParrotInput" "$input/Contents/MacOS/"
cp App/Info.plist "$app/Contents/Info.plist"; cp App/Input-Info.plist "$input/Contents/Info.plist"
cp App/Parrot.icns "$app/Contents/Resources/Parrot.icns"
cp App/Input.tiff "$input/Contents/Resources/Input.tiff"
cp LICENSE "$app/Contents/Resources/LICENSE.txt"
# SwiftPM may leave Xcode and product-directory search paths. Only the
# system Swift libraries and our deliberately embedded framework belong here.
for exe in "$app/Contents/MacOS/FlyingParrotApp" "$input/Contents/MacOS/ParrotInput"; do
  otool -l "$exe" | sed -n '/cmd LC_RPATH/{n;n;s/^ *path //;s/ (offset [0-9]*)$//;p;}' > "$tmp/rpaths"
  while IFS= read -r path; do
    case "$path" in /usr/lib/swift) ;; *) install_name_tool -delete_rpath "$path" "$exe" ;; esac
  done < "$tmp/rpaths"
done
sh Scripts/embed-runtime.sh "$app"
sh Scripts/embed-reviewer.sh "$app"
codesign --force --sign - --timestamp=none "$input"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict --deep "$app"
mv "$app" "$out"; printf 'Built %s\n' "$out"
