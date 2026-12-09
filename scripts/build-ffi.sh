#!/usr/bin/env bash
# Build the Rust static library and regenerate the Swift bindings.
# NOTE (Fase A): adapted from Polymeter; the targets it builds arrive in Fase 1.
set -euo pipefail
export PATH=/opt/homebrew/opt/rustup/bin:$HOME/.cargo/bin:$PATH
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

# C code built by crates (SQLite) must target the app's minimum macOS, not the SDK's.
export MACOSX_DEPLOYMENT_TARGET=26.0

PROFILE="${PROFILE:-release}"
cargo build --profile "$PROFILE" -p stringhub-ffi
LIB="target/$PROFILE/libstringhub_ffi.dylib"

GEN="$ROOT/app/Sources/StringHubFFI"
SWIFT_OUT="$ROOT/app/Sources/StringHubKit/Generated"
# Overwrite in place: deleting and recreating the folders makes iCloud Drive (Desktop & Documents)
# restore the old files as "name 2.swift" copies, which then break the Swift build.
mkdir -p "$GEN/include" "$SWIFT_OUT"

TMP="$(mktemp -d)"
cargo run --quiet --profile "$PROFILE" -p stringhub-ffi --bin uniffi-bindgen -- \
  generate --library "$LIB" --language swift --out-dir "$TMP"

cp "$TMP"/stringhub_ffi.swift "$SWIFT_OUT/"
cp "$TMP"/stringhub_ffiFFI.h "$GEN/include/"
cat > "$GEN/include/module.modulemap" <<'MAP'
module stringhub_ffiFFI {
    header "stringhub_ffiFFI.h"
    export *
}
MAP
# SwiftPM C targets need at least one translation unit.
echo '// intentionally empty: header-only shim for the Rust static library' > "$GEN/shim.c"
rm -rf "$TMP"
echo "Swift bindings regenerated."
