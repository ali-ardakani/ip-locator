#!/bin/bash
# A failing vpn-sso must stop its parent openconnect, which otherwise waits for the token forever and the
# button stays on "Connecting…". A stand-in parent named openconnect runs the app in --vpn-sso mode with
# empty test credentials and then waits; it must be stopped within seconds.
set -uo pipefail
cd "$(dirname "$0")/.."
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
swiftc -swift-version 5 -target arm64-apple-macos13.0 main.swift VPN/*.swift -o "$T/IPLocator" 2>/dev/null || { echo "FAIL build"; exit 1; }
cat > "$T/parent.swift" <<'SW'
import Foundation
let p = Process()
p.executableURL = URL(fileURLWithPath: CommandLine.arguments[1])
p.arguments = ["--vpn-sso", "https://127.0.0.1:9/sso"]
try! p.run()
sleep(30)   // openconnect would wait for the token on its listener
print("parent was not stopped")
SW
swiftc "$T/parent.swift" -o "$T/openconnect" 2>/dev/null
start=$(date +%s)
IPL_VPN_KEYCHAIN_PREFIX="test-none-$$-" "$T/openconnect" "$T/IPLocator" >"$T/out" 2>"$T/err"; rc=$?
took=$(( $(date +%s) - start ))
if [[ $rc -ne 0 && $took -lt 10 ]] && grep -q '^vpn-sso: ' "$T/err" && ! grep -q 'not stopped' "$T/out"; then
  echo "ok   failing vpn-sso stops openconnect (${took}s): $(grep '^vpn-sso: ' "$T/err" | head -1)"
else
  echo "FAIL parent kept waiting: exit $rc after ${took}s; stderr: $(head -c 200 "$T/err")"; exit 1
fi
