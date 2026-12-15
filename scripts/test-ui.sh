#!/bin/zsh
set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
TEST_DIR="$PROJECT_DIR/.build/ui-tests/$(uuidgen)"
mkdir -p "$TEST_DIR"
for test in NativeUITests LifecycleTests; do
  xcrun swiftc -D SNAPSHOT -parse-as-library -O -target arm64-apple-macosx14.0 -module-cache-path "$PROJECT_DIR/.build/swift-cache" "$PROJECT_DIR"/Sources/*.swift "$PROJECT_DIR/Tests/$test.swift" -o "$TEST_DIR/$test" -framework AppKit -framework AVFoundation -framework ScreenCaptureKit
done
"$TEST_DIR/NativeUITests" "$TEST_DIR/window.png" "$TEST_DIR/library"
"$TEST_DIR/LifecycleTests" "$TEST_DIR/idle-exit"
"$TEST_DIR/LifecycleTests" "$TEST_DIR/recording-exit" --recording
[[ -f "$TEST_DIR/recording-exit/flushed.txt" ]] || { echo 'Recorder was not flushed.' >&2; exit 1; }
echo "UI and lifecycle tests passed. Screenshot: $TEST_DIR/window.png"
