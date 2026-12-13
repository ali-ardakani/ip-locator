#!/bin/bash
# Builds keychain/IPGuardKeychain, the binary kept in the repo and copied into every app build.
# Run it only when IPGuardKeychain.c changes: a new binary is a new program to macOS, so everyone
# is asked once more ("Always Allow") for each VPN item.
set -euo pipefail
cd "$(dirname "$0")"
clang -O2 -arch arm64 -arch x86_64 -mmacosx-version-min=13.0 -framework Security -framework CoreFoundation \
  IPGuardKeychain.c -o IPGuardKeychain
# Hardened runtime: no other code can be loaded into it.
codesign --force --sign - --identifier local.ipguard.keychain --options runtime IPGuardKeychain
shasum -a 256 IPGuardKeychain.c | awk '{print $1}' > IPGuardKeychain.c.sha256
codesign -dvvv IPGuardKeychain 2>&1 | grep -E '^(CDHash|Identifier)='
