#!/bin/zsh
set -euo pipefail

ROOT_DIR="${0:A:h:h}"
cd "$ROOT_DIR"

APP_PATH="OmniFocus Insights.app"
INFO_PATH="Resources/Info.plist"
PLUGIN_PATH="Plugins/统计面板.omnifocusjs"
APP_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$INFO_PATH")"
PLUGIN_VERSION="$(sed -nE 's/.*"version": "([^"]+)".*/\1/p' "$PLUGIN_PATH" | head -n 1)"

if [[ "$APP_VERSION" != "$PLUGIN_VERSION" ]]; then
  print -u2 "版本不一致：App 为 $APP_VERSION，插件为 $PLUGIN_VERSION。请先同步版本。"
  exit 1
fi

swift test
swift build -c release
mkdir -p "$APP_PATH/Contents/MacOS" "$APP_PATH/Contents/Resources"
cp .build/release/OmniFocusInsights "$APP_PATH/Contents/MacOS/OmniFocusInsights"
cp "$INFO_PATH" "$APP_PATH/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP_PATH/Contents/Resources/AppIcon.icns"
codesign --force --deep --sign - "$APP_PATH"
codesign --verify --deep --strict --verbose=2 "$APP_PATH"
print "已生成：$APP_PATH（$APP_VERSION）"
