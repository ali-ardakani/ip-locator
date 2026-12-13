#!/bin/bash
# Build and run the tests: tests/*.swift with VPN/*.swift (never main.swift, which starts the app).
set -euo pipefail
cd "$(dirname "$0")/.."
DIR="$(mktemp -d)"
BIN="$DIR/iplocator-tests"
# A test build of the Keychain reader: any caller, but only items named ip-locator-test-*.
clang -DIPL_TEST -O2 -arch arm64 -mmacosx-version-min=13.0 -framework Security -framework CoreFoundation \
  keychain/IPLocatorKeychain.c -o "$DIR/IPLocatorKeychain-test"
swiftc -swift-version 5 -target arm64-apple-macos13.0 tests/*.swift VPN/*.swift -o "$BIN"
"$BIN" "$DIR/IPLocatorKeychain-test" "$PWD/keychain/IPLocatorKeychain"
