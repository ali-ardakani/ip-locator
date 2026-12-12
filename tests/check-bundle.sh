#!/bin/bash
# Checks a bundled openconnect folder (bundle-openconnect.sh output) works on its own:
# no load path back into Homebrew, built for macOS 15 or older, signed, and every library it
# loads at run time comes from the folder itself.
set -uo pipefail
DEST=${1:?usage: check-bundle.sh <dir>}
fail=0
bad() { echo "FAIL $*"; fail=1; }

[[ -x "$DEST/bin/openconnect" ]] || { echo "FAIL no $DEST/bin/openconnect"; exit 1; }
for f in vpnc-script cert.pem vpn-sso VERSION; do [[ -s "$DEST/$f" ]] || bad "missing $f"; done
[[ -x "$DEST/vpnc-script" && -x "$DEST/vpn-sso" ]] || bad "vpnc-script and vpn-sso must be executable"

n=0
while IFS= read -r f; do
  [[ "$(file -b "$f")" == Mach-O* ]] || continue
  n=$((n+1))
  # No `cmd | grep -q`: with pipefail, grep -q quitting early can fail the pipe (and hide a match).
  paths=$(otool -l "$f" | grep -E '^\s+(name|path) ' || true)
  hb=$(grep -E '/opt/homebrew|@@HOMEBREW|/usr/local' <<< "$paths" || true)
  [[ -z "$hb" ]] || bad "$(basename "$f") still points into Homebrew: ${hb%%$'\n'*}"
  # A path into Homebrew anywhere in the file (config, modules, translations) would be read by
  # openconnect running as root, from a folder the user can write to.
  if LC_ALL=C grep -q -a '/opt/homebrew' "$f"; then bad "$(basename "$f") still contains /opt/homebrew"; fi
  minos=$(otool -l "$f" | awk '/LC_BUILD_VERSION/{b=1} b&&/minos/{print $2; exit}')
  major=${minos%%.*}
  [[ -n "$minos" && "$major" -le 15 ]] || bad "$(basename "$f") needs macOS $minos"
  codesign --verify "$f" 2>/dev/null || bad "$(basename "$f") signature invalid"
done < <(find "$DEST" -type f)
[[ $n -ge 2 ]] || bad "only $n Mach-O files"

# VERSION is the fingerprint the app compares with the installed root copy: it must cover every file that
# copy runs, as processed (an update that only changes the rewrite, or vpnc-script, must still reinstall).
want=$(cd "$DEST" && find bin lib vpnc-script cert.pem -type f | LC_ALL=C sort | xargs shasum -a 256)
[[ "$(cat "$DEST/VERSION")" == "$want" ]] || bad "VERSION is not the checksums of bin, lib, vpnc-script, cert.pem"

log=$(DYLD_PRINT_LIBRARIES=1 "$DEST/bin/openconnect" --version 2>&1) || bad "openconnect --version failed: $(echo "$log" | tail -2)"
real=$(cd "$DEST" && pwd -P)
while IFS= read -r lib; do
  case "$lib" in /usr/lib/*|/System/*) ;; "$real"/*) ;; *) bad "loaded from outside the bundle: $lib" ;; esac
done < <(echo "$log" | sed -nE 's/^dyld\[[0-9]+\]: <[^>]*> (.*)$/\1/p; s/^dyld\[[0-9]+\]: (\/.*)$/\1/p')
grep -q 'OpenConnect version' <<< "$log" || bad "no version line"

[[ $fail -eq 0 ]] && echo "bundle ok: $n Mach-O files, $(grep 'OpenConnect version' <<< "$log")"
exit $fail
