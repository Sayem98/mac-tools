#!/bin/bash
# Builds BudsBar.app from BudsBar.swift and starts it at every login.
#   Install / update:  bash build.sh
#   Remove:            bash build.sh uninstall
set -euo pipefail

APP="$HOME/Applications/BudsBar.app"
LABEL="local.budsbar"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
SRC="$(cd "$(dirname "$0")" && pwd)/BudsBar.swift"
DOMAIN="gui/$(id -u)"

stop_app() { pkill -x BudsBar 2>/dev/null || true; sleep 1; }

if [ "${1:-}" = "uninstall" ]; then
  launchctl bootout "$DOMAIN" "$PLIST" 2>/dev/null || true
  rm -f "$PLIST"
  stop_app
  echo "BudsBar is stopped and won't start at login anymore."
  echo "To delete it completely, move $APP to the Trash."
  exit 0
fi

if [ ! -f "$SRC" ]; then
  echo "Can't find BudsBar.swift. Put it in the same folder as this script and try again."
  exit 1
fi

TMP="$(mktemp -d)"
TMP_APP="$TMP/BudsBar.app"
mkdir -p "$TMP_APP/Contents/MacOS"

echo "Compiling (takes about a minute the first time)..."
swiftc -O -o "$TMP_APP/Contents/MacOS/BudsBar" "$SRC" -framework AppKit -framework IOBluetooth -framework CoreBluetooth -framework CoreAudio

cat > "$TMP_APP/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>BudsBar</string>
  <key>CFBundleDisplayName</key><string>BudsBar</string>
  <key>CFBundleIdentifier</key><string>local.budsbar</string>
  <key>CFBundleExecutable</key><string>BudsBar</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSBluetoothAlwaysUsageDescription</key>
  <string>BudsBar talks to your Galaxy Buds to show their battery and change noise control.</string>
</dict>
</plist>
EOF

codesign --force --sign - "$TMP_APP" >/dev/null 2>&1
stop_app
mkdir -p "$HOME/Applications" "$HOME/Library/LaunchAgents"
rm -rf "$APP"
mv "$TMP_APP" "$APP"

cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key>
  <array>
    <string>/usr/bin/open</string>
    <string>-a</string>
    <string>$APP</string>
  </array>
  <key>RunAtLoad</key><true/>
</dict>
</plist>
EOF
launchctl bootout "$DOMAIN" "$PLIST" 2>/dev/null || true
launchctl bootstrap "$DOMAIN" "$PLIST"

echo "BudsBar is running: look for the earbuds icon in your menu bar."
echo "macOS will ask once for Bluetooth permission. Click Allow."
