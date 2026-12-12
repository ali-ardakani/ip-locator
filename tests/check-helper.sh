#!/bin/bash
# Checks iplocator-vpn-root's argument rules without root and without touching /Library: a copy of the helper
# reads its pinned host from a temp folder.
set -uo pipefail
cd "$(dirname "$0")/.."
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/vpn"; echo "vpn.example.com" > "$T/vpn/allowed-host"
sed "s#/Library/PrivilegedHelperTools/iplocator-vpn#$T/vpn#g" iplocator-vpn-root > "$T/helper"; chmod +x "$T/helper"
fail=0
expect() {  # expect <exit code> <text in output> <description> -- command...
  local code=$1 text=$2 what=$3; shift 4
  out=$("$@" </dev/null 2>&1); rc=$?
  if [[ $rc -ne $code || "$out" != *"$text"* ]]; then echo "FAIL $what: exit $rc, output: $out"; fail=1; else echo "ok   $what"; fi
}
FP='pin-sha256:QUJDREVGR0g='
expect 2 "not the VPN server" "connect refuses another host" -- "$T/helper" connect "$FP" "https://evil.example.org/"
expect 2 "not the VPN server" "connect refuses a look-alike host" -- "$T/helper" connect "$FP" "https://vpn.example.com.evil.org/"
expect 2 "bad server fingerprint" "connect refuses a bad fingerprint" -- "$T/helper" connect "x;rm" "https://vpn.example.com/"
expect 2 "bad resolve" "connect refuses a resolve for another host" -- "$T/helper" connect "$FP" "https://vpn.example.com:443/" "evil.org:1.2.3.4"
expect 2 "only from inside the app" "install refuses outside an app bundle" -- "$T/helper" install "$USER" vpn.example.com
mkdir -p "$T/X.app/Contents/Resources/openconnect"; cp "$T/helper" "$T/X.app/Contents/Resources/openconnect/iplocator-vpn-root"
expect 1 "run as root" "install inside an app still needs root" -- "$T/X.app/Contents/Resources/openconnect/iplocator-vpn-root" install "$USER" vpn.example.com
expect 2 "openconnect is not installed" "valid arguments for the pinned server pass the checks" -- "$T/helper" connect "$FP" "https://vpn.example.com:443/" "vpn.example.com:1.2.3.4"
# openconnect runs as root: it must not inherit the user's HOME (p11-kit reads modules from
# ~/.config/pkcs11, which any of the user's programs can write) or anything else from the caller.
mkdir -p "$T/vpn/bin"; printf '#!/bin/sh\nenv\n' > "$T/vpn/bin/openconnect"; chmod +x "$T/vpn/bin/openconnect"
envout=$(HOME=/Users/someone EVIL=1 "$T/helper" connect "$FP" "https://vpn.example.com/" </dev/null 2>&1)
if [[ "$envout" == *"HOME=/var/root"* && "$envout" != *"EVIL="* && "$envout" != *"/Users/someone"* ]]; then
  echo "ok   root openconnect gets a clean environment"
else echo "FAIL root openconnect environment (HOME line: $(grep '^HOME=' <<< "$envout"), $(grep -c '' <<< "$envout") variables)"; fail=1; fi
rm -rf "$T/vpn/bin"
expect 2 "usage" "unknown command" -- "$T/helper" frobnicate
exit $fail
