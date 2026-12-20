#!/usr/bin/env bash
# Assemble "Stringed Hands.app" from the SwiftPM build (no Xcode required) and
# ad-hoc sign it. For distribution, replace the `-s -` identity with a
# Developer ID and notarize (needs full Xcode / notarytool).
set -euo pipefail
export PATH=/opt/homebrew/opt/rustup/bin:$HOME/.cargo/bin:$PATH
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

export MACOSX_DEPLOYMENT_TARGET=26.0
./scripts/fetch-assets.sh
./scripts/build-ffi.sh
# CLT 27 lacks SwiftUIMacros. Use the macOS 26 SDK shipped alongside it.
SDK="$(xcode-select -p)/SDKs/MacOSX26.sdk"
flags=(-c release)
if [ -d "$SDK" ]; then
  flags+=(--build-system native --sdk "$SDK")
fi
(cd app && swift build "${flags[@]}" --product StringHub)

# `.nosync`: iCloud Drive (Desktop & Documents) leaves the folder alone instead of copying builds.
APP="$ROOT/dist.nosync/Stringed Hands.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
BIN="$(cd app && swift build "${flags[@]}" --show-bin-path)"
cp "$BIN/StringHub" "$APP/Contents/MacOS/StringHub"
# The MCP server (Settings › Assistant): a separate small program next to the app.
cargo build -q --release -p stringhub-mcp
cp target/release/stringhub-mcp "$APP/Contents/MacOS/stringhub-mcp"
cp app/Resources/Info.plist "$APP/Contents/Info.plist"
# Icon (built from icon/*.png), the two icon variants shown in the Dock
# according to the finish, and the PDF guide.
for f in AppIcon.icns icon-graphite.png icon-bone.png "Guia de Stringed Hands.pdf"; do
  if [ -f "app/Resources/$f" ]; then
    cp "app/Resources/$f" "$APP/Contents/Resources/$f"
  fi
done
RES="$APP/Contents/Resources"
mkdir -p "$RES/SoundFonts" "$RES/Licenses"
cp assets/soundfonts/{GeneralUser-GS,TimGM6mb}.sf2 "$RES/SoundFonts/"
cp LICENSE "$RES/Licenses/Stringed-Hands.txt"
cp -R "$BIN/ReaderCore_ReaderKit.bundle" "$RES/"
mkdir -p "$APP/Contents/Resources/Licenses" "$APP/Contents/Resources/Fonts"
for f in assets/soundfonts/*LICENSE*; do
  [ -f "$f" ] && cp "$f" "$APP/Contents/Resources/Licenses/"
done
for f in assets/fonts/*.otf assets/fonts/*.ttf assets/fonts/*OFL*; do
  [ -f "$f" ] && cp "$f" "$APP/Contents/Resources/Fonts/"
done
# Phosphor icons (MIT): SVG templates tinted by the UI.
mkdir -p "$APP/Contents/Resources/Icons"
cp assets/icons/*.svg assets/icons/*LICENSE* "$APP/Contents/Resources/Icons/"
# Theme art (Dial-up 2003), one folder per theme.
mkdir -p "$APP/Contents/Resources/Themes"
cp -R assets/themes/. "$APP/Contents/Resources/Themes/"
# Copied files can carry Finder/iCloud extended attributes, which codesign refuses. Inside
# ~/Documents the file provider can put FinderInfo back on the bundle right after it is cleared,
# so clear and sign again a few times before giving up.
signed=0
for attempt in 1 2 3 4 5; do
  xattr -cr "$APP"
  if codesign --force --deep -s - --entitlements app/Resources/StringHub.entitlements "$APP" 2>/dev/null; then
    signed=1; break
  fi
  sleep 1
done
if [ "$signed" != 1 ]; then
  xattr -cr "$APP"
  codesign --force --deep -s - --entitlements app/Resources/StringHub.entitlements "$APP"
fi
echo "Built $APP"
