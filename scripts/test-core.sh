#!/bin/zsh
set -euo pipefail
SOURCE_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_DIR="${1:-$SOURCE_DIR/.build/After The Call.app}"
AUDIO_FILE="${2:?Usage: test.sh /path/to/After\ The\ Call.app /path/to/jfk.wav}"
TEST_ROOT="$SOURCE_DIR/.tests/$(uuidgen)"
TEST_APP="$TEST_ROOT/Test.app"
mkdir -p "$TEST_APP/Contents/MacOS"
cp "$APP_DIR/Contents/Info.plist" "$TEST_APP/Contents/Info.plist"
ln -s "$(cd "$APP_DIR/Contents/Resources" && pwd)" "$TEST_APP/Contents/Resources"
xcrun swiftc -parse-as-library -O -target arm64-apple-macosx14.0 \
 -module-cache-path "$TEST_ROOT/swift-cache" \
 "$SOURCE_DIR/Sources/Library.swift" "$SOURCE_DIR/Sources/Audio.swift" "$SOURCE_DIR/Sources/Inference.swift" \
 "$SOURCE_DIR/Tests/CoreTests.swift" -o "$TEST_APP/Contents/MacOS/AfterTheCall" \
 -framework AVFoundation -framework ScreenCaptureKit
"$TEST_APP/Contents/MacOS/AfterTheCall" "$TEST_ROOT/data" "$AUDIO_FILE"
