#!/usr/bin/env bash
# Build and install StringHub into /Applications (replaces any previous copy).
# NOTE (Fase A): adapted from Polymeter; the targets it builds arrive in Fase 1.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
"$ROOT/scripts/make-app.sh"
rm -rf /Applications/StringHub.app
cp -R "$ROOT/dist.nosync/StringHub.app" /Applications/StringHub.app
echo "Installed /Applications/StringHub.app"
