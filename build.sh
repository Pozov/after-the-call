#!/bin/zsh
set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
BUILD_DIR="$PROJECT_DIR/.build"
APP_DIR="$BUILD_DIR/After The Call.app"
RESOURCE_DIR="$PROJECT_DIR/.cache-resources"
if [[ $# -gt 0 ]]; then
  [[ $# -eq 2 && "$1" == '--resources-from' ]] || { echo 'Usage: ./build.sh [--resources-from /path/to/After The Call.app]' >&2; exit 1; }
  RESOURCE_DIR="$2/Contents/Resources"
fi
[[ "$(uname -m)" == arm64 ]] || { echo 'Apple Silicon is required.' >&2; exit 1; }
for file in Engines/whisper-cli Engines/llama-cli Models/ggml-small-q5_1.bin Models/Qwen3-4B-Q4_K_M.gguf; do
  [[ -f "$RESOURCE_DIR/$file" ]] || { echo "Missing $file. Run ./scripts/prepare-resources.sh first, or use --resources-from." >&2; exit 1; }
done
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
for directory in Engines Models; do
  [[ -e "$APP_DIR/Contents/Resources/$directory" ]] || cp -cR "$RESOURCE_DIR/$directory" "$APP_DIR/Contents/Resources/$directory"
done
cp "$PROJECT_DIR/Resources/Info.plist" "$APP_DIR/Contents/Info.plist"
cp "$PROJECT_DIR/Resources/AppIcon.icns" "$APP_DIR/Contents/Resources/"
[[ -d "$APP_DIR/Contents/Resources/Licenses" ]] || cp -R "$PROJECT_DIR/Resources/Licenses" "$APP_DIR/Contents/Resources/"
xcrun swiftc -parse-as-library -O -target arm64-apple-macosx14.0 -module-cache-path "$BUILD_DIR/swift-cache" "$PROJECT_DIR"/Sources/*.swift -o "$BUILD_DIR/AfterTheCall" -framework AppKit -framework AVFoundation -framework ScreenCaptureKit
cp "$BUILD_DIR/AfterTheCall" "$APP_DIR/Contents/MacOS/AfterTheCall"
for executable in whisper-cli llama-cli; do codesign --force --sign - "$APP_DIR/Contents/Resources/Engines/$executable"; done
codesign --force --sign - "$APP_DIR"
codesign --verify --deep --strict "$APP_DIR"
echo "Built: $APP_DIR"
