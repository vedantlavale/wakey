#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
APP="$ROOT/build/WAKEY.app"

if [ "$(uname -m)" != "arm64" ]; then
    echo "WAKEY requires an Apple Silicon Mac (arm64)." >&2
    exit 1
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
xcrun swiftc -O -target arm64-apple-macosx13.0 \
    "$ROOT/Sources/WakeyPolicy.swift" "$ROOT/Sources/main.swift" \
    -o "$APP/Contents/MacOS/WAKEY"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"
echo "$APP"
