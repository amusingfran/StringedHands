#!/usr/bin/env bash
# Run every test in the repo: Rust workspace, then each Swift package.
set -euo pipefail
export PATH=/opt/homebrew/opt/rustup/bin:$HOME/.cargo/bin:$PATH
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

echo "== cargo test --workspace"
cargo test --workspace --quiet 2>&1 | grep -E '^test result|FAILED|panicked' || true
cargo test --workspace --quiet >/dev/null 2>&1

for pkg in AudioCore ReaderCore; do
  echo "== swift test ($pkg)"
  # Wall-clock performance tests run alone: in parallel with the pitch sweeps they miss their budget.
  (cd "app/Packages/$pkg" && swift test --skip Performance 2>&1 | grep -E 'Test run with|✘' | tail -3)
  (cd "app/Packages/$pkg" && swift test --skip Performance >/dev/null 2>&1)
  if [ "$pkg" = AudioCore ]; then
    (cd "app/Packages/$pkg" && swift test --filter Performance 2>&1 | grep -E 'Test run with|✘' | tail -2)
  fi
done
echo "== swift test (app)"
(cd app && swift test 2>&1 | grep -E 'Test run with|✘' | tail -4)
(cd app && swift test >/dev/null 2>&1)
echo "All tests passed."
