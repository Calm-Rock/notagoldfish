#!/bin/zsh
# ./build.sh          test and build "Not A Goldfish.app"
# ./build.sh install  also install to /Applications and launch
set -euo pipefail
cd "${0:A:h}"
# Built outside the project: macOS tags files under Desktop with metadata that codesign rejects.
B="${TMPDIR:-/tmp}/onetask-build"
APP="$B/Not A Goldfish.app"
# The app was first called OneTask. The identifier, executable, settings domain and onetask:// links keep that name,
# so permissions and shortcuts survive the rename. The data folder is ~/Library/Application Support/Not A Goldfish;
# the app moves the old OneTask folder there at launch.
rm -rf "$B"; mkdir -p "$APP"/Contents/{MacOS,Resources} "$B/icon.iconset"
FLAGS=(-O -swift-version 5 -target "$(uname -m)-apple-macosx14.0")

# Some Command Line Tools installs keep a stale module map that breaks every import.
# Hide it for this build only, without touching system files.
INC=/Library/Developer/CommandLineTools/usr/include/swift
if [[ "$(xcode-select -p)" == */CommandLineTools && -f $INC/module.modulemap && -f $INC/bridging.modulemap ]]; then
  : > "$B"/empty.modulemap
  print -r -- "{\"version\":0,\"roots\":[{\"type\":\"file\",\"name\":\"$INC/module.modulemap\",\"external-contents\":\"$B/empty.modulemap\"}]}" > "$B"/overlay.yaml
  FLAGS+=(-vfsoverlay "$B/overlay.yaml")
fi

swiftc $FLAGS Sources/Core/*.swift Tests/main.swift -o "$B/tests" && "$B/tests"
swiftc $FLAGS Sources/Core/*.swift Sources/App/*.swift -o "$APP"/Contents/MacOS/OneTask
# The MCP server ships inside the app, so it always matches the app's data format.
swiftc $FLAGS Sources/Core/*.swift Sources/MCP/main.swift -o "$APP"/Contents/MacOS/goldfish-mcp
for s in 16 32 128 256 512; do
  sips -z $s $s brand/icon.png --out "$B/icon.iconset/icon_${s}x$s.png" >/dev/null
  sips -z $((s*2)) $((s*2)) brand/icon.png --out "$B/icon.iconset/icon_${s}x$s@2x.png" >/dev/null
done
iconutil -c icns "$B/icon.iconset" -o "$APP"/Contents/Resources/AppIcon.icns
cat > "$APP"/Contents/Info.plist <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.onetask.app</string>
<key>CFBundleName</key><string>Not A Goldfish</string>
<key>CFBundleDisplayName</key><string>Not A Goldfish</string>
<key>CFBundleExecutable</key><string>OneTask</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.1</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
<key>NSAppleEventsUsageDescription</key><string>Not A Goldfish reads the open tabs of the front browser window to remember where you left a task, to notice drift, and to keep the tab limit in Focus mode. It never reads page content.</string>
<key>NSMicrophoneUsageDescription</key><string>Not A Goldfish listens only while you hold its shortcut or just after your wake phrase, so you can say a task out loud.</string>
<key>CFBundleURLTypes</key><array><dict>
<key>CFBundleURLName</key><string>local.onetask.app</string>
<key>CFBundleURLSchemes</key><array><string>onetask</string></array>
</dict></array>
</dict></plist>
P
# Without a developer certificate each build looks like a new app to macOS, which then asks for the microphone again.
# Naming the app by identifier alone keeps the permission across updates.
codesign --force --sign - --identifier local.onetask.mcp "$APP"/Contents/MacOS/goldfish-mcp
codesign --force --sign - -r='designated => identifier "local.onetask.app"' "$APP"
echo "Built $APP"

if [[ "${1:-}" == install ]]; then
  pkill -x OneTask && sleep 1 || true
  rm -rf /Applications/OneTask.app "/Applications/Not A Goldfish.app"   # the first is the old name
  ditto "$APP" "/Applications/Not A Goldfish.app"
  open "/Applications/Not A Goldfish.app"
  echo "Installed and launched /Applications/Not A Goldfish.app"
fi
