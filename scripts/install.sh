#!/bin/bash
# Builds Storage Charts, signs it with your own Apple Development identity and
# installs it to /Applications.
#
# Signing with a real identity matters: macOS ties Full Disk Access to the
# signature. An ad-hoc build gets a new identity on every rebuild, so access
# has to be granted again each time. Override the identity with SIGN_ID.
set -euo pipefail
cd "$(dirname "$0")/.."

command -v xcodegen >/dev/null && xcodegen -q
xcodebuild -project StorageCharts.xcodeproj -scheme StorageCharts -configuration Release \
  -derivedDataPath build build | grep -E "error:|BUILD" || true

APP="build/Build/Products/Release/Storage Charts.app"
[ -d "$APP" ] || { echo "Build failed"; exit 1; }

ID="${SIGN_ID:-$(security find-identity -v -p codesigning | grep -E '"(Developer ID Application|Apple Development):' | head -1 | awk '{print $2}')}"
if [ -n "$ID" ]; then
  codesign --force --deep -s "$ID" "$APP"
else
  echo "No signing identity found. Using ad-hoc; Full Disk Access resets on each rebuild."
fi

pkill -f "Storage Charts.app/Contents/MacOS" || true
rm -rf "/Applications/Storage Charts.app"
cp -R "$APP" /Applications/
open "/Applications/Storage Charts.app"
echo "Installed to /Applications/Storage Charts.app"
