#!/bin/zsh
# Builds ScrollFix.app into ./build. Pass --install to copy it to /Applications and launch it.
set -euo pipefail
cd "$(dirname "$0")"

APP=build/ScrollFix.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc -O \
  -target "$(uname -m)-apple-macos13.0" \
  -framework Cocoa -framework ApplicationServices -framework ServiceManagement \
  Sources/main.swift -o "$APP/Contents/MacOS/ScrollFix"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>ScrollFix</string>
  <key>CFBundleDisplayName</key><string>ScrollFix</string>
  <key>CFBundleIdentifier</key><string>local.scrollfix.app</string>
  <key>CFBundleExecutable</key><string>ScrollFix</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

codesign --force --deep --sign - "$APP"
echo "Built $APP"

if [[ "${1:-}" == "--install" ]]; then
  pkill -x ScrollFix 2>/dev/null || true
  rm -rf /Applications/ScrollFix.app
  cp -R "$APP" /Applications/
  open /Applications/ScrollFix.app
  echo "Installed to /Applications and launched."
fi
