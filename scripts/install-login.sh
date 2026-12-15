#!/usr/bin/env bash
# Starts TskViewer at login, without the old Herdr TUI: builds the app, puts it in
# ~/Applications (scripts/herdr-start.sh) and adds a LaunchAgent that opens it.
# Undo: launchctl bootout gui/$(id -u)/dev.tsk-viewer.login; rm ~/Library/LaunchAgents/dev.tsk-viewer.login.plist
set -euo pipefail

repo_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
label="dev.tsk-viewer.login"
plist="$HOME/Library/LaunchAgents/$label.plist"
app="$HOME/Applications/TskViewer.app"

bash "$repo_root/scripts/build-app.sh"
bash "$repo_root/scripts/herdr-start.sh"

tsk_path="$(command -v tsk || echo /opt/homebrew/bin/tsk)"
mkdir -p -- "$(dirname -- "$plist")"
cat > "$plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$label</string>
  <key>ProgramArguments</key>
  <array>
    <string>/usr/bin/open</string><string>-g</string>
    <string>--env</string><string>TSK_PATH=$tsk_path</string>
    <string>$app</string>
  </array>
  <key>RunAtLoad</key><true/>
</dict>
</plist>
PLIST
launchctl bootout "gui/$(id -u)/$label" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$plist"
echo "TskViewer starts at login: $plist"
