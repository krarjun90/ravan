#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

scripts/bundle.sh

service="gui/$(id -u)/local.arjun.ravan"
agent="$HOME/Library/LaunchAgents/local.arjun.ravan.plist"

new="/Applications/.Ravan.new.app"
rm -rf "$new"
ditto build/Ravan.app "$new"

launchctl bootout "$service" 2>/dev/null || true
while pkill -x Ravan; do sleep 0.2; done

rm -rf /Applications/Ravan.app
mv "$new" /Applications/Ravan.app

if [ -f "$agent" ]; then
  launchctl bootstrap "gui/$(id -u)" "$agent"
else
  open -g /Applications/Ravan.app
fi
echo "Installed /Applications/Ravan.app"
