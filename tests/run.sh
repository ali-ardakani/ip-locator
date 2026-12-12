#!/bin/bash
# Build and run the tests: tests/*.swift with VPN/*.swift (never main.swift, which starts the app).
set -euo pipefail
cd "$(dirname "$0")/.."
BIN="$(mktemp -d)/iplocator-tests"
swiftc -swift-version 5 -target arm64-apple-macos13.0 tests/*.swift VPN/*.swift -o "$BIN"
"$BIN"
