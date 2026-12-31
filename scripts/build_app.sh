#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

echo "Building release binary..."
swift build -c release

BIN_PATH="$ROOT_DIR/.build/release/AITrafficLight"
APP_DIR="$ROOT_DIR/build/AITrafficLight.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$BIN_PATH" "$MACOS_DIR/AITrafficLight"
chmod +x "$MACOS_DIR/AITrafficLight"

cat > "$CONTENTS_DIR/Info.plist" << 'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleExecutable</key>
    <string>AITrafficLight</string>
    <key>CFBundleIdentifier</key>
    <string>com.aitrafficlight.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>AITrafficLight</string>
    <key>CFBundleDisplayName</key>
    <string>AI 红绿灯</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSAppSleepDisabled</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSDocumentsFolderUsageDescription</key>
    <string>用于在点击 CLI 任务时通过 Finder 打开对应工作目录。</string>
    <key>NSDesktopFolderUsageDescription</key>
    <string>用于在点击 CLI 任务时通过 Finder 打开对应工作目录。</string>
    <key>NSDownloadsFolderUsageDescription</key>
    <string>用于在点击 CLI 任务时通过 Finder 打开对应工作目录。</string>
</dict>
</plist>
PLIST

echo "Signing app bundle (ad-hoc)..."
codesign --force --deep --sign - "$APP_DIR"

echo "Done: $APP_DIR"
