#!/bin/bash
# Builds ClipStack.app from ClipStack.applescript and starts it at every login.
#   Install / update:  bash install.sh
#   Remove:            bash install.sh uninstall
set -euo pipefail

APP="$HOME/Applications/ClipStack.app"
LABEL="local.clipstack"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
SRC="$(cd "$(dirname "$0")" && pwd)/ClipStack.applescript"
DOMAIN="gui/$(id -u)"

stop_app() { pkill -f "ClipStack.app/Contents/MacOS/" 2>/dev/null || true; sleep 1; }

if [ "${1:-}" = "uninstall" ]; then
  launchctl bootout "$DOMAIN" "$PLIST" 2>/dev/null || true
  rm -f "$PLIST"
  stop_app
  echo "ClipStack is stopped and won't start at login anymore."
  echo "To delete it completely, move $APP to the Trash."
  echo "Your saved history is in: $HOME/Library/Application Support/ClipStack"
  exit 0
fi

if [ ! -f "$SRC" ]; then
  echo "Can't find ClipStack.applescript. Put it in the same folder as this installer and try again."
  exit 1
fi

stop_app
mkdir -p "$HOME/Applications" "$HOME/Library/LaunchAgents"
# Build into a temporary copy first, so a script error leaves the old app untouched
TMP_APP="$(mktemp -d)/ClipStack.app"
osacompile -s -o "$TMP_APP" "$SRC"   # -s = stay open
INFO="$TMP_APP/Contents/Info.plist"
plutil -replace LSUIElement -bool true "$INFO"            # menu bar only, no Dock icon
plutil -replace CFBundleIdentifier -string "$LABEL" "$INFO"
plutil -replace NSAppleEventsUsageDescription -string "ClipStack uses System Events to paste the clip you pick." "$INFO"
xattr -cr "$TMP_APP"
codesign --force --deep --sign - "$TMP_APP" >/dev/null 2>&1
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

echo "ClipStack is running: look for the clipboard icon in your menu bar."
echo "It starts automatically at login."
