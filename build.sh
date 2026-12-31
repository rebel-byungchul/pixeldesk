#!/bin/bash
# PixelDesk.app 빌드 (Xcode 없이 Command Line Tools만 필요)
set -euo pipefail
cd "$(dirname "$0")"
APP=build/PixelDesk.app
command -v swiftc >/dev/null || { echo "Command Line Tools required: xcode-select --install" >&2; exit 1; }
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp hook.sh hooks.sh hooks.example.json docs/AppIcon.icns "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.pixeldesk</string>
<key>CFBundleName</key><string>PixelDesk</string>
<key>CFBundleExecutable</key><string>PixelDesk</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.6</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
P
swiftc -O -wmo -enable-bare-slash-regex Sources/*.swift -o "$APP/Contents/MacOS/PixelDesk"
codesign --force --sign - "$APP"
echo "OK: $PWD/$APP"
