#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
APP="$ROOT/build/wakey.app"

if [ "$(uname -m)" != "arm64" ]; then
    echo "wakey requires an Apple Silicon Mac (arm64)." >&2
    exit 1
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
xcrun swiftc -O -target arm64-apple-macosx13.0 \
    "$ROOT/Sources/WakeyPolicy.swift" "$ROOT/Sources/main.swift" \
    -o "$APP/Contents/MacOS/wakey"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$APP"
echo "$APP"
