#!/bin/sh
# Minimal relocatable loader, not a dictation app or a recognition test.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
app="$work/Probe.app"; fw="$root/Vendor/whisper.xcframework/macos-arm64_x86_64"
mkdir -p "$app/Contents/MacOS"
plutil -create xml1 "$app/Contents/Info.plist"
plutil -insert CFBundleExecutable -string Probe "$app/Contents/Info.plist"
plutil -insert CFBundleIdentifier -string local.flyingparrot.engine-probe "$app/Contents/Info.plist"
plutil -insert CFBundlePackageType -string APPL "$app/Contents/Info.plist"
cat > "$work/probe.c" <<'C'
#include <whisper/whisper.h>
#include <stdio.h>
int main(void) {
    if (whisper_lang_id("pt") < 0 || whisper_lang_id("en") < 0) return 1;
    puts("embedded whisper: PT/EN language table available (no weights loaded)");
    return 0;
}
C
xcrun clang -arch arm64 -mmacosx-version-min=13.3 -F "$fw" -framework whisper -Wl,-headerpad_max_install_names "$work/probe.c" -o "$app/Contents/MacOS/Probe"
sh "$root/Scripts/embed-runtime.sh" "$app"
codesign --force --sign - --timestamp=none "$app"
mv "$app" "$work/Relocated.app"; app="$work/Relocated.app"
codesign --verify --deep --strict "$app"
(cd / && env -i "$app/Contents/MacOS/Probe")
otool -L "$app/Contents/Frameworks/whisper.framework/whisper"
