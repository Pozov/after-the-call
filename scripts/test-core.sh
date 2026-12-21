#!/bin/zsh
set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
mkdir -p "$PROJECT_DIR/.build/tests"
xcrun swiftc -D SNAPSHOT -parse-as-library -O -target arm64-apple-macosx14.0 -module-cache-path "$PROJECT_DIR/.build/swift-cache" "$PROJECT_DIR"/Sources/*.swift "$PROJECT_DIR/Tests/CoreTests.swift" -o "$PROJECT_DIR/.build/tests/core" -framework AppKit -framework AVFoundation -framework ScreenCaptureKit
"$PROJECT_DIR/.build/tests/core"
