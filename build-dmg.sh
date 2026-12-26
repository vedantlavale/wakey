#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
APP="$ROOT/build/wakey.app"
DMG="$ROOT/build/wakey.dmg"

"$ROOT/build.sh"

STAGING="$(mktemp -d)"
trap 'rm -rf "$STAGING"' EXIT

ditto "$APP" "$STAGING/wakey.app"
ln -s /Applications "$STAGING/Applications"

rm -f "$DMG"
if diskutil image create from --help >/dev/null 2>&1; then
    diskutil image create from --volumeName wakey --format UDZO "$STAGING" "$DMG"
else
    hdiutil create -volname wakey -srcfolder "$STAGING" -ov -format UDZO "$DMG"
fi
echo "$DMG"
