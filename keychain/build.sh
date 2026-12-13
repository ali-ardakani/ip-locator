#!/bin/bash
# Builds keychain/IPLocatorKeychain, the binary kept in the repo and copied into every app build.
# Run it only when IPLocatorKeychain.c changes: a new binary is a new program to macOS, so everyone
# is asked once more ("Always Allow") for each VPN item.
set -euo pipefail
cd "$(dirname "$0")"
clang -O2 -arch arm64 -arch x86_64 -mmacosx-version-min=13.0 -framework Security -framework CoreFoundation \
  IPLocatorKeychain.c -o IPLocatorKeychain
# Hardened runtime: no other code can be loaded into it.
codesign --force --sign - --identifier local.iplocator.keychain --options runtime IPLocatorKeychain
shasum -a 256 IPLocatorKeychain.c | awk '{print $1}' > IPLocatorKeychain.c.sha256
codesign -dvvv IPLocatorKeychain 2>&1 | grep -E '^(CDHash|Identifier)='
