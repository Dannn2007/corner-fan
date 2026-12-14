#!/usr/bin/env bash
# CornerFan — build, install to /Applications, and register a login agent.
#   ./install.sh              build + install + launch + auto-start at login
#   ./install.sh --uninstall  remove the app, the login agent, and stop it
set -euo pipefail

APP_NAME="CornerFan"
BUNDLE_ID="com.example.cornerfan"          # 改成你自己的反域名即可
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET="/Applications/${APP_NAME}.app"
AGENT_DIR="$HOME/Library/LaunchAgents"
AGENT_PLIST="${AGENT_DIR}/${BUNDLE_ID}.plist"

if [[ "${1:-}" == "--uninstall" ]]; then
    launchctl bootout "gui/$(id -u)/${BUNDLE_ID}" 2>/dev/null || true
    rm -f "$AGENT_PLIST"
    pkill -f "${APP_NAME}.app/Contents/MacOS/${APP_NAME}" 2>/dev/null || true
    rm -rf "$TARGET"
    echo "Removed ${TARGET} and ${AGENT_PLIST}"
    exit 0
fi

cd "$ROOT"
./build.sh release

rm -rf "$TARGET"
cp -R "$ROOT/dist/${APP_NAME}.app" "$TARGET"

mkdir -p "$AGENT_DIR"
cat > "$AGENT_PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>Label</key>
	<string>${BUNDLE_ID}</string>
	<key>ProgramArguments</key>
	<array>
		<string>${TARGET}/Contents/MacOS/${APP_NAME}</string>
	</array>
	<key>RunAtLoad</key>
	<true/>
	<key>KeepAlive</key>
	<true/>
</dict>
</plist>
PLIST

launchctl bootout "gui/$(id -u)/${BUNDLE_ID}" 2>/dev/null || true
if launchctl bootstrap "gui/$(id -u)" "$AGENT_PLIST" 2>/dev/null; then
    echo "Login agent registered (${BUNDLE_ID})."
else
    echo "Note: launchctl is unavailable in this shell; the agent will load automatically at next login."
fi

open -a "$TARGET"
echo "Installed to ${TARGET} and launched."
echo "Move the cursor to the bottom-right corner of the screen to show the fan."
