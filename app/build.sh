#!/bin/sh
# Builds "VHS Recorder.app" and installs it in /Applications (--no-install: build only).
set -e
cd "$(dirname "$0")"
app="build/VHS Recorder.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
swiftc -O -parse-as-library -swift-version 5 -target "$(uname -m)-apple-macos12.0" VHSRecorder.swift -o "$app/Contents/MacOS/VHSRecorder"
cp ../split.py ../move.py ../gain.py ../ocr.swift "$app/Contents/Resources/"
swiftc -O -target "$(uname -m)-apple-macos12.0" ../ocr.swift -o "$app/Contents/Resources/ocr"
# Icon
iconset="build/AppIcon.iconset"
mkdir -p "$iconset"
swift icon.swift build/icon.png
for s in 16 32 128 256 512; do
    sips -z $s $s build/icon.png --out "$iconset/icon_${s}x${s}.png" >/dev/null
    sips -z $((s * 2)) $((s * 2)) build/icon.png --out "$iconset/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$iconset" -o "$app/Contents/Resources/AppIcon.icns"
cat > "$app/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>VHS Recorder</string>
<key>CFBundleIdentifier</key><string>local.vhsrecorder</string>
<key>CFBundleExecutable</key><string>VHSRecorder</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.3</string>
<key>LSMinimumSystemVersion</key><string>12.0</string>
<key>NSCameraUsageDescription</key><string>To show and record the picture from your capture card.</string>
<key>NSMicrophoneUsageDescription</key><string>To record the sound from your capture card.</string>
</dict></plist>
P
codesign --force --sign - "$app"
"$app/Contents/MacOS/VHSRecorder" --self-test
[ "$1" = "--no-install" ] && exit 0
if pgrep -x VHSRecorder >/dev/null; then
    echo "Built, but not installed: quit VHS Recorder first, so nothing is interrupted."
    exit 0
fi
rm -f "/Applications/VHS Recorder.app/Contents/MacOS/VHSRecorder"
ditto "$app" "/Applications/VHS Recorder.app"
echo "Installed /Applications/VHS Recorder.app"
