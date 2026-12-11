#!/bin/bash
# Build "IP Locator.app" into ~/Applications. Pass --login to also start it at login.
set -euo pipefail
cd "$(dirname "$0")"

NAME="IP Locator"
FINAL="$HOME/Applications/$NAME.app"
BUILD="$(mktemp -d)"
# Assemble in a temp folder, then swap: overwriting a signed binary in place makes macOS kill it.
APP="$BUILD/$NAME.app"
trap 'rm -rf "$BUILD"' EXIT

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc -O -swift-version 5 main.swift -o "$APP/Contents/MacOS/IPLocator"

# Icon: render 1024px PNG, then every size macOS wants, then .icns.
swiftc -O icon.swift -o "$BUILD/mkicon" 2>/dev/null
"$BUILD/mkicon" icon.png >/dev/null
SET="$BUILD/AppIcon.iconset"
mkdir -p "$SET"
for s in 16 32 128 256 512; do
  sips -z $s $s icon.png --out "$SET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) icon.png --out "$SET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$SET" -o "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>$NAME</string>
  <key>CFBundleDisplayName</key><string>$NAME</string>
  <key>CFBundleIdentifier</key><string>local.iplocator</string>
  <key>CFBundleExecutable</key><string>IPLocator</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSUIElement</key><true/>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
</dict></plist>
EOF
codesign --force --sign - "$APP" >/dev/null 2>&1 || true
mkdir -p "$(dirname "$FINAL")"
rm -rf "$FINAL"
mv "$APP" "$FINAL"
APP="$FINAL"
touch "$APP"  # make Finder pick up the new icon
echo "Built $APP"

# Restart it (every running copy) so the new build is what runs.
pkill -f "$NAME.app/Contents/MacOS/IPLocator" 2>/dev/null || true
launchctl kickstart "gui/$(id -u)/local.iplocator" 2>/dev/null || open "$APP"

if [[ "${1:-}" == "--login" ]]; then
  PLIST="$HOME/Library/LaunchAgents/local.iplocator.plist"
  cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>local.iplocator</string>
  <key>ProgramArguments</key><array><string>$APP/Contents/MacOS/IPLocator</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
</dict></plist>
EOF
  launchctl bootout "gui/$(id -u)/local.iplocator" 2>/dev/null || true
  launchctl bootstrap "gui/$(id -u)" "$PLIST"
  echo "Starts at login (LaunchAgent installed)"
fi
