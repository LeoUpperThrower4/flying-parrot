#!/bin/sh
# Staging only: the caller signs the OUTER app after this step.
set -eu
[ "$#" = 1 ] || { echo 'usage: sh Scripts/embed-runtime.sh path/to/clean-staged.app' >&2; exit 2; }
app=${1%/}
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
source="$root/Vendor/whisper.xcframework/macos-arm64_x86_64/whisper.framework"
[ -d "$app/Contents/MacOS" ] && [ -f "$app/Contents/Info.plist" ] || { echo 'missing staged app' >&2; exit 1; }
name=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$app/Contents/Info.plist")
exe="$app/Contents/MacOS/$name"
lipo "$exe" -verify_arch arm64
expected='54261622705edc2702fbb24503f9c525bd9cc31715396666ec6b157635464036'
[ "$(shasum -a 256 "$source/whisper" | awk '{print $1}')" = "$expected" ] || { echo 'unexpected engine hash' >&2; exit 1; }
otool -arch arm64 -L "$exe" | grep -Fq '@rpath/whisper.framework/Versions/Current/whisper ' || { echo 'app executable must link FlyingParrotRuntime/whisper' >&2; exit 1; }
fw="$app/Contents/Frameworks/whisper.framework"
[ ! -e "$fw" ] || { echo 'expected clean staging area; framework already present' >&2; exit 1; }
mkdir -p "$app/Contents/Frameworks" "$app/Contents/Resources"
ditto "$source" "$fw"
lipo "$source/whisper" -thin arm64 -output "$fw/Versions/A/whisper"
codesign --force --sign - --timestamp=none "$fw"
if ! otool -arch arm64 -l "$exe" | grep -Fq 'path @executable_path/../Frameworks (offset '; then
    install_name_tool -add_rpath '@executable_path/../Frameworks' "$exe"
fi
ditto "$root/Sources/FlyingParrotRuntime/Notices" "$app/Contents/Resources/ThirdPartyNotices"
