#!/usr/bin/env bash
# Build and install Stringed Hands into /Applications (replaces any previous copy, including
# one from before the rename, when the app was called String Hub).
# NOTE (Fase A): adapted from Polymeter; the targets it builds arrive in Fase 1.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
"$ROOT/scripts/make-app.sh"
rm -rf /Applications/StringHub.app "/Applications/Stringed Hands.app"
cp -R "$ROOT/dist.nosync/Stringed Hands.app" "/Applications/Stringed Hands.app"
echo "Installed /Applications/Stringed Hands.app"
