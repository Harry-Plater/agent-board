#!/bin/sh
# Builds "Agent Board.app" and installs it in /Applications.
set -e
cd "$(dirname "$0")/.."
swift build -c release --product AgentBoard
swift build -c release --product agentboard-hook
APP="Agent Board.app"
rm -rf "$APP" && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Resources/scenes.js "$APP/Contents/Resources/"
cp .build/release/AgentBoard "$APP/Contents/MacOS/AgentBoard"
cp .build/release/agentboard-hook "$APP/Contents/MacOS/agentboard-hook"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Agent Board</string>
  <key>CFBundleIdentifier</key><string>app.agentboard.panel</string>
  <key>CFBundleExecutable</key><string>AgentBoard</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$APP" >/dev/null
# Lives in Applications, so open at login and the steps hook keep pointing at the same place.
rm -rf "/Applications/$APP"
mv "$APP" "/Applications/$APP"
echo "Installed /Applications/$APP"
