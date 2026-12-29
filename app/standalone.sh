#!/bin/sh
# Builds a self-contained "VHS Recorder.app" for Apple Silicon and Intel, macOS 14 or later,
# and zips it for sharing. Needs ../vendor/<arch>/{python/,ffmpeg}.
set -e
cd "$(dirname "$0")"
sh build.sh --no-install >/dev/null
src="build/VHS Recorder.app"
app="build/standalone/VHS Recorder.app"
mkdir -p build/standalone
[ -e "$app" ] && mv "$app" "build/standalone/previous-$(date +%s)"
ditto "$src" "$app"
res="$app/Contents/Resources"
for arch in arm64 x86_64; do
    swiftc -O -parse-as-library -swift-version 5 -target $arch-apple-macos14.0 VHSRecorder.swift -o build/app-$arch
    swiftc -O -target $arch-apple-macos14.0 ../ocr.swift -o build/ocr-$arch
    mkdir -p "$res/tools/$arch"
    ditto "../vendor/$arch/python" "$res/tools/$arch/python"
    cp "../vendor/$arch/ffmpeg" "$res/tools/$arch/ffmpeg"
done
lipo -create build/app-arm64 build/app-x86_64 -output "$app/Contents/MacOS/VHSRecorder"
lipo -create build/ocr-arm64 build/ocr-x86_64 -output "$res/ocr"
touch "$res/ocr"
mkdir -p "$res/licences"
cp ../vendor/COPYING.GPLv3 ../THIRD-PARTY.md "$res/licences/"
# Ad-hoc signatures: the bundled programs first, then the app around them.
find "$res/tools" -type f \( -name '*.so' -o -name '*.dylib' -o -perm -u+x \) -exec sh -c \
    'for f; do if file -b "$f" | grep -q Mach-O; then codesign --force --sign - "$f" 2>/dev/null; fi; done' sh {} +
codesign --force --sign - "$res/ocr"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
"$app/Contents/MacOS/VHSRecorder" --self-test
ditto -c -k --keepParent "$app" "build/VHS Recorder.zip"
echo "Built build/VHS Recorder.zip"
