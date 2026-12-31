#!/bin/bash
# PixelDesk.app 빌드 (Xcode 없이 Command Line Tools만 필요). ./build.sh universal: Apple 칩과 인텔 모두에서 열리는 앱
set -euo pipefail
cd "$(dirname "$0")"
APP=build/PixelDesk.app
command -v swiftc >/dev/null || { echo "Command Line Tools required: xcode-select --install" >&2; exit 1; }
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp hook.sh hooks.sh hooks.claude.json hooks.codex.json hooks.agy.json docs/AppIcon.icns "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.pixeldesk</string>
<key>CFBundleName</key><string>PixelDesk</string>
<key>CFBundleExecutable</key><string>PixelDesk</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.10</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
P
archs=$(uname -m); [ "${1:-}" = universal ] && archs="arm64 x86_64"
bins=() pids=()
for a in $archs; do
  swiftc -O -wmo -enable-bare-slash-regex -target "$a-apple-macos13.0" Sources/*.swift -o "build/PixelDesk-$a" & pids+=($!); bins+=("build/PixelDesk-$a")
done
for p in "${pids[@]}"; do wait "$p"; done
lipo -create "${bins[@]}" -output "$APP/Contents/MacOS/PixelDesk"
rm -f "${bins[@]}"
codesign --force --sign - "$APP"
echo "OK: $PWD/$APP"
