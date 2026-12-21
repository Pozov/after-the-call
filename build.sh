#!/bin/zsh
set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
BUILD_DIR="$PROJECT_DIR/.build"
APP_DIR="$BUILD_DIR/After The Call.app"
[[ $# -eq 0 ]] || { echo 'Usage: ./build.sh' >&2; exit 1; }
[[ "$(uname -m)" == arm64 ]] || { echo 'Apple Silicon is required.' >&2; exit 1; }
# Remove bundled inference resources left by older builds.
rm -rf "$APP_DIR/Contents/Resources/Engines" "$APP_DIR/Contents/Resources/Models" "$APP_DIR/Contents/Resources/Licenses"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
cp "$PROJECT_DIR/Resources/Info.plist" "$APP_DIR/Contents/Info.plist"
cp "$PROJECT_DIR/Resources/AppIcon.icns" "$APP_DIR/Contents/Resources/"
xcrun swiftc -parse-as-library -O -target arm64-apple-macosx14.0 -module-cache-path "$BUILD_DIR/swift-cache" "$PROJECT_DIR"/Sources/*.swift -o "$BUILD_DIR/AfterTheCall" -framework AppKit -framework AVFoundation -framework ScreenCaptureKit
cp "$BUILD_DIR/AfterTheCall" "$APP_DIR/Contents/MacOS/AfterTheCall"
codesign --force --sign - "$APP_DIR"
codesign --verify --deep --strict "$APP_DIR"
echo "Built: $APP_DIR"
