#!/bin/bash
# Installs (or removes) the hourly Safari schedule for Reddit Watch.
#
#   ./local/safari_install.sh            install / reinstall
#   ./local/safari_install.sh --remove   stop it and remove it
#
# Runs local/safari_run.sh once an hour while the Mac is awake; that script
# itself skips 22:00-7:00. Replaces the old 20-minute plist if it was loaded.

set -euo pipefail
cd "$(dirname "$0")/.."
REPO="$(pwd)"
LABEL="com.teamhowe.redditwatch.safari"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
OLD="$HOME/Library/LaunchAgents/com.teamhowe.redditwatch.plist"

launchctl unload "$PLIST" 2>/dev/null || true
if [ "${1:-}" = "--remove" ]; then
  launchctl unload "$HOME/Library/LaunchAgents/$LABEL.publish.plist" 2>/dev/null || true
  rm -f "$PLIST" "$HOME/Library/LaunchAgents/$LABEL.publish.plist"
  echo "Removed. Reddit Watch will no longer run from this Mac."
  exit 0
fi

# The old network schedule cannot reach reddit any more; turn it off.
if [ -f "$OLD" ]; then
  launchctl unload "$OLD" 2>/dev/null || true
  mv "$OLD" "$OLD.disabled"
  echo "Old 20-minute schedule turned off ($OLD.disabled)."
fi

chmod +x local/safari_run.sh local/run_local.sh
mkdir -p "$HOME/Library/LaunchAgents" logs

cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key>
  <array>
    <string>/bin/bash</string>
    <string>$REPO/local/safari_run.sh</string>
    <string>--daily</string>
  </array>
  <key>WorkingDirectory</key><string>$REPO</string>
  <key>StartCalendarInterval</key>
  <dict><key>Hour</key><integer>6</integer><key>Minute</key><integer>30</integer></dict>
  <key>RunAtLoad</key><false/>
  <key>StandardOutPath</key><string>/tmp/teamhowe-redditwatch-safari.out.log</string>
  <key>StandardErrorPath</key><string>/tmp/teamhowe-redditwatch-safari.err.log</string>
  <key>ProcessType</key><string>Background</string>
</dict>
</plist>
EOF

launchctl load "$PLIST"

# Second job: republish at 8:20 with Claude's 7:53 review, no Safari.
PUB="$HOME/Library/LaunchAgents/$LABEL.publish.plist"
launchctl unload "$PUB" 2>/dev/null || true
sed -e "s#<string>$LABEL</string>#<string>$LABEL.publish</string>#" \
    -e "s#<string>--daily</string>#<string>--publish</string>#" \
    -e "s#<integer>6</integer><key>Minute</key><integer>30</integer>#<integer>8</integer><key>Minute</key><integer>20</integer>#" \
    -e "s#redditwatch-safari\.#redditwatch-publish.#g" "$PLIST" > "$PUB"
launchctl load "$PUB"
echo "Installed: reads Reddit once a day at 6:30 (hidden Safari window), publishes Claude's review at 8:20, from $REPO"
echo "Log:  tail -f $REPO/logs/watch.log"
echo "Stop: ./local/safari_install.sh --remove"
