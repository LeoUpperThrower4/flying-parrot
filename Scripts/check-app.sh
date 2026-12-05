#!/bin/sh
# Check both staged and mounted bundles without invoking onboarding.
set -eu
[ "$#" -eq 1 ] || exit 2
app=$1; helper="$app/Contents/Helpers/ParrotInput.app"; fw="$app/Contents/Frameworks/whisper.framework"
for bundle in "$app" "$helper" "$fw"; do
  codesign --verify --strict --deep "$bundle"
  codesign -dv "$bundle" 2>&1 | grep -qx 'Signature=adhoc'
done
engine='@rpath/whisper.framework/Versions/Current/whisper'
exe="$app/Contents/MacOS/FlyingParrotApp"
# Check the host executable, not whisper.framework: Metal uses the host SDK.
sdk=$(xcrun vtool -show-build "$exe" | awk '$1 == "sdk" { print $2 }')
[ "${sdk%%.*}" -ge 14 ] || { echo "Host SDK $sdk is too old for Whisper's BF16 Metal kernels." >&2; exit 1; }
otool -L "$exe" | grep -Fq "$engine "
otool -l "$exe" | grep -Fq 'path @executable_path/../Frameworks (offset '
review="$app/Contents/Helpers/GemmaReview"
otool -L "$review" | grep -Fq '@rpath/libllama.1.dylib '
for file in "$exe" "$helper/Contents/MacOS/ParrotInput" "$fw/whisper" "$review" "$app/Contents/Frameworks/"*.dylib; do
  [ "$(lipo -archs "$file")" = arm64 ]; xcrun vtool -show-build "$file" | grep -Eq 'minos 13\.3(\.0)?$'
  otool -L "$file" | tail -n +2 | sed -E 's/^[[:space:]]*//; s/ \(compatibility version .*//' | while IFS= read -r lib; do
    case "$lib" in /System/Library/*|/usr/lib/*|"$engine") ;;
      @rpath/lib*.dylib) [ -f "$app/Contents/Frameworks/${lib#@rpath/}" ] ;;
      *) echo "Unexpected dependency: $lib" >&2; exit 1 ;; esac
  done
  otool -l "$file" | sed -n '/cmd LC_RPATH/{n;n;s/^ *path //;s/ (offset [0-9]*)$//;p;}' | while IFS= read -r path; do
    case "$path" in /usr/lib/swift|'@loader_path'|'@executable_path/../Frameworks') ;; *) echo "Unexpected rpath: $path" >&2; exit 1 ;; esac
  done
done
[ -s "$app/Contents/Resources/LICENSE.txt" ]; [ -s "$app/Contents/Resources/ThirdPartyNotices/Components.txt" ]
[ -s "$app/Contents/Resources/ThirdPartyNotices/llama.cpp-LICENSE.txt" ]
[ -z "$(find "$app" \( -name '*.bin' -o -name '*.gguf' \) -print)" ]
