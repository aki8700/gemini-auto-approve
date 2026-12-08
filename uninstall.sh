#!/bin/sh
set -eu
label=io.github.aki8700.gemini-auto-approve
launchctl bootout "gui/$(id -u)/$label" 2>/dev/null || true
rm -rf "$HOME/Library/LaunchAgents/$label.plist" "$HOME/Applications/GeminiAutoApprove.app"
tccutil reset Accessibility "$label" 2>/dev/null || true
echo "removed"
