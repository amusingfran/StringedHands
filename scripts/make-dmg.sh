#!/usr/bin/env bash
# Package "dist.nosync/Stringed Hands.app" (from make-app.sh) as a disk image: the app, a shortcut to
# /Applications to drag it onto, and a note on opening an app that is not notarized.
#   scripts/make-dmg.sh            builds the app first
#   scripts/make-dmg.sh --no-build packages the app already built
# The app is ad-hoc signed, not notarized: the first launch needs System Settings ›
# Privacy & Security › Open Anyway. With a Developer ID, sign in make-app.sh, then notarize and
# staple this image (xcrun notarytool submit … --wait; xcrun stapler staple …).
# Apple Silicon only: the Rust core is built for this Mac's architecture.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

[ "${1:-}" = "--no-build" ] || ./scripts/make-app.sh
APP="$ROOT/dist.nosync/Stringed Hands.app"
[ -d "$APP" ] || { echo "No app at $APP: run scripts/make-app.sh first." >&2; exit 1; }

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
DMG="$ROOT/dist.nosync/StringedHands-$VERSION.dmg"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

cp -RX "$APP" "$STAGE/Stringed Hands.app"
codesign --verify --deep --strict "$STAGE/Stringed Hands.app"
ln -s /Applications "$STAGE/Applications"
cat > "$STAGE/Read me first.txt" <<'TXT'
Stringed Hands

1. Drag "Stringed Hands" onto the Applications folder.
2. Open it from Applications. macOS says it cannot check the app for malicious software,
   because it is not notarized by Apple.
3. Open System Settings › Privacy & Security, scroll down and click "Open Anyway" next to
   Stringed Hands, then confirm. You only do this once.

Both instrument sound banks are included. No additional installation is required.
Your practice data stays in plain files on your Mac. No account, no subscription.
TXT

rm -f "$DMG"
hdiutil create -quiet -volname "Stringed Hands $VERSION" -srcfolder "$STAGE" -ov -format UDZO "$DMG"
echo "Built $DMG ($(du -h "$DMG" | cut -f1))"
