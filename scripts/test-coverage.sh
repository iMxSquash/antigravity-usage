#!/usr/bin/env bash
# Runs the unit tests and writes build/coverage/lcov.info, the format the ship gate reads (SwiftPM only exports JSON).
set -euo pipefail

cd "$(dirname "$0")/.."
swift test --enable-code-coverage

BIN_DIR="$(swift build --show-bin-path)"
mkdir -p build/coverage
xcrun llvm-cov export -format=lcov \
    -instr-profile "$BIN_DIR/codecov/default.profdata" \
    -ignore-filename-regex '/(Tests|\.build)/' \
    "$(find "$BIN_DIR" -path '*.xctest/Contents/MacOS/*' -type f | head -1)" > build/coverage/lcov.info
