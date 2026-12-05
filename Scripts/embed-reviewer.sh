#!/bin/sh
# Build the offline helper; no developer tools are needed on the user's Mac.
set -eu
app=$1
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
vendor="$root/Vendor/gemma"
(cd "$vendor" && shasum -a 256 -c SHA256SUMS)
mkdir -p "$app/Contents/Helpers" "$app/Contents/Frameworks" "$app/Contents/Resources/ThirdPartyNotices"
for lib in "$vendor"/*.dylib; do
  cp "$lib" "$app/Contents/Frameworks/"
  codesign --force --sign - --timestamp=none "$app/Contents/Frameworks/${lib##*/}"
done
exe="$app/Contents/Helpers/GemmaReview"
xcrun clang++ -std=c++17 -O2 -arch arm64 -mmacosx-version-min=13.3 \
  "$root/App/GemmaReview.cpp" -I"$vendor/include" -L"$vendor" -lllama.1 \
  -Wl,-rpath,@executable_path/../Frameworks -o "$exe"
codesign --force --sign - --timestamp=none "$exe"
cp "$vendor/LICENSE" "$app/Contents/Resources/ThirdPartyNotices/llama.cpp-LICENSE.txt"
