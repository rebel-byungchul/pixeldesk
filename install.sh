#!/bin/bash
# 빌드해서 ~/Applications에 설치하고, 로그인할 때 자동으로 켜지게 등록한다. 다시 실행하면 업데이트된다.
# 해제: launchctl bootout gui/$(id -u)/local.pixeldesk; rm ~/Library/LaunchAgents/local.pixeldesk.plist
set -euo pipefail
cd "$(dirname "$0")"
./build.sh
LABEL=local.pixeldesk
APP="$HOME/Applications/PixelDesk.app"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
pkill -f 'PixelDesk.app/Contents/MacOS/PixelDesk' || true
mkdir -p "$HOME/Applications" "$HOME/Library/LaunchAgents"
ditto build/PixelDesk.app "$APP"
mkdir -p "$HOME/Library/Application Support/PixelDesk"
install -m 755 hook.sh "$HOME/Library/Application Support/PixelDesk/hook.sh"
cat > "$PLIST" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>$LABEL</string>
<key>ProgramArguments</key><array><string>$APP/Contents/MacOS/PixelDesk</string></array>
<key>RunAtLoad</key><true/>
<key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
<key>ProcessType</key><string>Interactive</string>
</dict></plist>
P
plutil -lint "$PLIST"
if launchctl print-disabled "gui/$(id -u)" | grep -qE "\"$LABEL\" => (disabled|true)"; then
  open "$APP" # 설정에서 자동 실행을 꺼 둔 경우 그대로 존중한다
  exit 0
fi
for i in 1 2 3 4 5; do launchctl bootstrap "gui/$(id -u)" "$PLIST" 2>/dev/null && break; sleep 1; done
launchctl print "gui/$(id -u)/$LABEL" | grep -E 'state|pid'
