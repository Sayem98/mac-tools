#!/bin/bash
# Builds SysStats.app from SysStats.applescript and starts it at every login.
#   Install / update:  bash install.sh
#   Remove:            bash install.sh uninstall
set -euo pipefail

APP="$HOME/Applications/SysStats.app"
LABEL="local.sysstats"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
SRC="$(cd "$(dirname "$0")" && pwd)/SysStats.applescript"
DOMAIN="gui/$(id -u)"

stop_app() { pkill -f "SysStats.app/Contents/MacOS/" 2>/dev/null || true; sleep 1; }

if [ "${1:-}" = "uninstall" ]; then
  launchctl bootout "$DOMAIN" "$PLIST" 2>/dev/null || true
  rm -f "$PLIST"
  stop_app
  echo "SysStats is stopped and won't start at login anymore."
  echo "To delete it completely, move $APP to the Trash."
  exit 0
fi

if [ ! -f "$SRC" ]; then
  echo "Can't find SysStats.applescript. Put it in the same folder as this installer and try again."
  exit 1
fi

stop_app
mkdir -p "$HOME/Applications" "$HOME/Library/LaunchAgents"
TMP_APP="$(mktemp -d)/SysStats.app"
osacompile -s -o "$TMP_APP" "$SRC"   # -s = stay open
INFO="$TMP_APP/Contents/Info.plist"
plutil -replace LSUIElement -bool true "$INFO"            # menu bar only, no Dock icon
plutil -replace CFBundleIdentifier -string "$LABEL" "$INFO"

# Helper 1: the quick numbers (memory, swap, GPU, network, disk, battery)
cat > "$TMP_APP/Contents/Resources/stats.sh" <<'EOF'
#!/bin/sh
export LC_ALL=C
vm_stat | awk -v total="$(sysctl -n hw.memsize)" '/page size of/ {ps=$8} /Anonymous pages/ {an=$3} /Pages purgeable/ {pu=$3} /Pages wired down/ {wi=$4} /occupied by compressor/ {co=$5} END {u=(an-pu+wi+co)*ps; printf "mem=%d|%.1f|%.0f\n", u*100/total, u/1073741824, total/1073741824}'
sysctl -n vm.swapusage | awk '{v=$6; sub(/M/, "", v); printf "swap=%.1f|%d\n", v/1024, v}'
ioreg -r -d 1 -w 0 -c IOAccelerator | grep -o '"Device Utilization %"=[0-9]*' | awk -F= 'BEGIN {m=0} {if ($2+0 > m) m=$2+0} END {print "gpu=" m}'
netstat -ib | awk '/Link#/ && $1 ~ /^en/ {i+=$7; o+=$10} END {printf "net=%.0f|%.0f\n", i, o}'
df -k / | awk 'NR==2 {printf "disk=%.0f|%.0f|%d\n", $4/1048576, $2/1048576, $4*100/$2}'
pmset -g batt | grep -Eo '[0-9]+%; [a-zA-Z ]+' | head -n 1 | sed 's/^/batt=/'
true
EOF

# Helper 2: total CPU and the busiest apps (top measures for one second)
cat > "$TMP_APP/Contents/Resources/top.sh" <<'EOF'
#!/bin/sh
export LC_ALL=C
top -l 2 -n 5 -o cpu -s 1 -stats pid,command,cpu | awk '
/^CPU usage/ {n++; if (n == 2) {v=$(NF-1); sub(/%/, "", v); print int(100 - v + 0.5)}}
n == 2 && /^PID/ {p=1; next}
p && NF >= 3 {name=""; for (i=2; i<NF; i++) name = name (i>2 ? " " : "") $i; printf "%s|%d|%s\n", $1, $NF + 0.5, name}'
EOF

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

echo "SysStats is running: CPU and memory are in your menu bar, and the widget is on your desktop."
echo "Drag the widget wherever you like. It starts automatically at login."
