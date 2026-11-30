#!/usr/bin/env bash
# Builds Burble (Release) and installs it in /Applications so it runs without Xcode.
# Run it again after every `git pull` to update.
set -euo pipefail
cd "$(dirname "$0")/.."

command -v xcodegen >/dev/null || { echo "XcodeGen is missing. Install it with: brew install xcodegen"; exit 1; }

echo "Generating the Xcode project…"
xcodegen generate --quiet

echo "Building Burble (Release)… this takes a minute or two the first time."
xcodebuild -project Burble.xcodeproj -scheme Burble -configuration Release \
  -derivedDataPath build -allowProvisioningUpdates -quiet build

APP="build/Build/Products/Release/Burble.app"
[ -d "$APP" ] || { echo "Build failed: $APP was not created."; exit 1; }

echo "Installing to /Applications…"
osascript -e 'if application "Burble" is running then tell application "Burble" to quit' >/dev/null 2>&1 || true
sleep 1
rm -rf /Applications/Burble.app
ditto "$APP" /Applications/Burble.app

open /Applications/Burble.app
echo "Done. Burble is running from /Applications/Burble.app"
