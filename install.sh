#!/bin/sh
# Builds GeminiAutoApprove.app into ~/Applications and runs it as a LaunchAgent.
# The app bundle gives macOS a stable identity for the Accessibility grant.
set -eu
cd "$(dirname "$0")"
label=io.github.aki8700.gemini-auto-approve
app="$HOME/Applications/GeminiAutoApprove.app"
bin="$app/Contents/MacOS/gemini-auto-approve"
plist="$HOME/Library/LaunchAgents/$label.plist"

launchctl bootout "gui/$(id -u)/$label" 2>/dev/null || true
mkdir -p "$app/Contents/MacOS" "$HOME/Library/Logs"
swiftc -O main.swift -o "$bin"
cat > "$app/Contents/Info.plist" <<INFO
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>$label</string>
  <key>CFBundleName</key><string>GeminiAutoApprove</string>
  <key>CFBundleExecutable</key><string>gemini-auto-approve</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>LSUIElement</key><true/>
</dict>
</plist>
INFO
# A real certificate (e.g. SIGN_IDENTITY="Apple Development") keeps the grant across rebuilds.
codesign --force --sign "${SIGN_IDENTITY:--}" "$app"

cat > "$plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$label</string>
  <key>ProgramArguments</key><array><string>$bin</string><string>run</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>StandardOutPath</key><string>$HOME/Library/Logs/gemini-auto-approve.log</string>
  <key>StandardErrorPath</key><string>$HOME/Library/Logs/gemini-auto-approve.log</string>
</dict>
</plist>
PLIST

launchctl bootstrap "gui/$(id -u)" "$plist"
echo "installed: $app"
echo "turn on GeminiAutoApprove in System Settings > Privacy & Security > Accessibility"
