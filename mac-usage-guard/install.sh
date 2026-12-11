#!/bin/bash
# Installs Mac Usage Guard: checks every minute, starts automatically at login.
#   Install / update:  bash install.sh
#   Remove:            bash install.sh uninstall
set -euo pipefail

LABEL="local.macusageguard"
DIR="$HOME/Library/Application Support/MacUsageGuard"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
SRC="$(cd "$(dirname "$0")" && pwd)/MacUsageGuard.applescript"
DOMAIN="gui/$(id -u)"

if [ "${1:-}" = "uninstall" ]; then
  launchctl bootout "$DOMAIN" "$PLIST" 2>/dev/null || true
  rm -f "$PLIST"
  echo "Mac Usage Guard is turned off and won't start at login anymore."
  echo "(Its files are still in: $DIR)"
  exit 0
fi

if [ ! -f "$SRC" ]; then
  echo "Can't find MacUsageGuard.applescript. Put it in the same folder as this installer and try again."
  exit 1
fi

mkdir -p "$DIR" "$HOME/Library/LaunchAgents"
cp "$SRC" "$DIR/MacUsageGuard.applescript"
# Compiling also checks the script for errors before anything is switched on
osacompile -o "$DIR/MacUsageGuard.scpt" "$DIR/MacUsageGuard.applescript"

cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key>
  <array>
    <string>/usr/bin/osascript</string>
    <string>$DIR/MacUsageGuard.scpt</string>
  </array>
  <key>StartInterval</key><integer>60</integer>
  <key>RunAtLoad</key><true/>
  <key>StandardErrorPath</key><string>$DIR/error.log</string>
</dict>
</plist>
EOF

launchctl bootout "$DOMAIN" "$PLIST" 2>/dev/null || true
launchctl bootstrap "$DOMAIN" "$PLIST"

echo "Mac Usage Guard is on. It checks every minute and starts automatically at login."
echo
echo "To see the warning right now (test run):"
echo "  osascript \"$DIR/MacUsageGuard.scpt\" test"
