#!/bin/bash
# Builds DropStop.app from Sources/main.swift — no Xcode project required.
set -euo pipefail
cd "$(dirname "$0")"

APP="DropStop.app"
MACOS="$APP/Contents/MacOS"
RESOURCES="$APP/Contents/Resources"

echo "Cleaning…"
rm -rf "$APP"
mkdir -p "$MACOS" "$RESOURCES"

echo "Compiling…"
swiftc -O Sources/main.swift -o "$MACOS/DropStop"

echo "Bundling setup script…"
cp dropstop-setup.sh "$RESOURCES/dropstop-setup.sh"
chmod +x "$RESOURCES/dropstop-setup.sh"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>DropStop</string>
    <key>CFBundleDisplayName</key>
    <string>DropStop</string>
    <key>CFBundleExecutable</key>
    <string>DropStop</string>
    <key>CFBundleIdentifier</key>
    <string>com.dropstop.menubar</string>
    <key>CFBundleVersion</key>
    <string>1.0</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>LSMinimumSystemVersion</key>
    <string>12.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
PLIST

# Ad-hoc sign so the app launches cleanly on the build machine.
codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || true

echo "Built $APP"
echo "Run it with:  open $APP"
