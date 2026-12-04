#!/bin/bash
# Build Mine.app — a proper macOS app bundle from the SwiftPM release build.
set -euo pipefail
cd "$(dirname "$0")/.."

export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
swift build -c release

APP_NAME="Mine"
BUILD_DIR=".build/macos-app"
APP="$BUILD_DIR/$APP_NAME.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp ".build/release/EvSearchApp" "$APP/Contents/MacOS/$APP_NAME"
chmod +x "$APP/Contents/MacOS/$APP_NAME"

# 앱 아이콘 (resources/Mine.icns — scripts/make-icon.sh로 생성)
if [ -f resources/Mine.icns ]; then
    cp resources/Mine.icns "$APP/Contents/Resources/Mine.icns"
fi

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>Mine</string>
    <key>CFBundleDisplayName</key>
    <string>Mine</string>
    <key>CFBundleIdentifier</key>
    <string>local.mine.Mine</string>
    <key>CFBundleExecutable</key>
    <string>Mine</string>
    <key>CFBundleIconFile</key>
    <string>Mine</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.utilities</string>
    <key>NSHumanReadableCopyright</key>
    <string>Everything-style instant file search for macOS. Concept by voidtools; this implementation is independent.</string>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSSupportsAutomaticTermination</key>
    <false/>
    <key>NSSupportsSuddenTermination</key>
    <false/>
</dict>
</plist>
PLIST

echo "APPL????" > "$APP/Contents/PkgInfo"

# Ad-hoc sign so TCC (Full Disk Access etc.) grants stick to a stable identity
codesign --force --sign - --timestamp=none "$APP" 2>/dev/null || true

echo "Built: $APP"
echo "Run:   open '$APP'"