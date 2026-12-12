#!/bin/bash
# Puts openconnect and the libraries it needs into <dest>, so the app runs it on a Mac without Homebrew.
#   ./bundle-openconnect.sh <dest>
#
# The files come from Homebrew's ready-made builds ("bottles") for macOS 15 (arm64_sequoia), not from
# this Mac's Homebrew, which is built for the macOS it runs on. `brew fetch --bottle-tag` cannot get
# them (its metadata covers only this Mac), so the URLs come from Homebrew's public catalog.
# Load paths are rewritten to @loader_path/../lib/..., then every file is signed again (ad hoc).
#
# Result:
#   <dest>/bin/openconnect   <dest>/lib/*.dylib   <dest>/vpnc-script   <dest>/cert.pem
#   <dest>/vpn-sso            the "browser" openconnect calls for ADFS: this app in --vpn-sso mode
#   <dest>/VERSION           checksums of every file above, to tell installed copies apart
#   <dest>/BOTTLES           which Homebrew bottles they came from
set -euo pipefail
DEST=${1:?usage: bundle-openconnect.sh <dest>}
ROOT=$(cd "$(dirname "$0")" && pwd)
TAG=arm64_sequoia
CACHE="$ROOT/.cache/bottles"
FORMULAS=(openconnect gettext gmp gnutls json-c libidn2 libtasn1 libtomcrypt libtommath libunistring nettle p11-kit stoken)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$CACHE" "$DEST/bin" "$DEST/lib"
: > "$WORK/VERSION"

for f in "${FORMULAS[@]}"; do
  json=$(curl -fsSL "https://formulae.brew.sh/api/formula/$f.json") || { echo "bundle-openconnect: cannot read Homebrew's catalog for $f" >&2; exit 1; }
  read -r version url sha < <(echo "$json" | python3 -c "
import json, sys
d = json.load(sys.stdin)
b = d['bottle']['stable']['files'].get('$TAG')
if not b: sys.exit('no $TAG bottle for $f')
print(d['versions']['stable'], b['url'], b['sha256'])")
  tarball="$CACHE/$f-$version-$TAG.tar.gz"
  if [[ ! -f "$tarball" ]] || [[ "$(shasum -a 256 "$tarball" | cut -d' ' -f1)" != "$sha" ]]; then
    curl -fsSL -H 'Authorization: Bearer QQ==' -o "$tarball.part" "$url" || { echo "bundle-openconnect: download failed: $f" >&2; exit 1; }
    [[ "$(shasum -a 256 "$tarball.part" | cut -d' ' -f1)" == "$sha" ]] || { echo "checksum mismatch: $f" >&2; exit 1; }
    mv "$tarball.part" "$tarball"
  fi
  tar -xzf "$tarball" -C "$WORK"
  echo "$f $version $sha" >> "$WORK/VERSION"
done

# @@HOMEBREW_PREFIX@@/opt/<formula>/lib/<x> or @@HOMEBREW_CELLAR@@/<formula>/<version>/lib/<x> → unpacked file
resolve() {
  local p=$1 formula rest
  case "$p" in
    @@HOMEBREW_PREFIX@@/opt/*) rest=${p#@@HOMEBREW_PREFIX@@/opt/}; formula=${rest%%/*}; rest=${rest#*/} ;;
    @@HOMEBREW_CELLAR@@/*) rest=${p#@@HOMEBREW_CELLAR@@/}; formula=${rest%%/*}; rest=${rest#*/}; rest=${rest#*/} ;;
    *) return 1 ;;
  esac
  local found
  found=$(ls -d "$WORK/$formula"/*/"$rest" 2>/dev/null | head -1)
  [[ -n "$found" ]] || { echo "cannot find $p in the bottles" >&2; exit 1; }
  echo "$found"
}

homebrew_deps() { otool -L "$1" | tail -n +2 | awk '{print $1}' | grep '^@@HOMEBREW' || true; }

cp "$(ls -d "$WORK"/openconnect/*/bin/openconnect)" "$DEST/bin/openconnect"
queue=("$DEST/bin/openconnect")
while ((${#queue[@]})); do
  file=${queue[0]}; queue=("${queue[@]:1}")
  chmod u+w "$file"
  for dep in $(homebrew_deps "$file"); do
    name=$(basename "$dep")
    if [[ ! -f "$DEST/lib/$name" ]]; then
      cp -L "$(resolve "$dep")" "$DEST/lib/$name"
      chmod u+w "$DEST/lib/$name"
      queue+=("$DEST/lib/$name")
    fi
    install_name_tool -change "$dep" "@loader_path/../lib/$name" "$file" 2>/dev/null
  done
  [[ "$file" == "$DEST/lib/"* ]] && install_name_tool -id "@loader_path/../lib/$(basename "$file")" "$file" 2>/dev/null
  for rp in $(otool -l "$file" | awk '/LC_RPATH/{r=1} r&&/ path /{print $2; r=0}' | grep '@@HOMEBREW' || true); do
    install_name_tool -delete_rpath "$rp" "$file" 2>/dev/null
  done
done
# The bottles have Homebrew's paths compiled in: p11-kit loads modules and reads its config from there,
# gnutls its settings, gettext its translations. openconnect runs as root to connect, and /opt/homebrew
# belongs to the user, so any program could plant files there and have them run as root. Point all of
# them at /var/empty/xx instead (same length, so nothing in the file moves): root-owned, empty, and
# nobody can create anything under it.
for file in "$DEST/bin/openconnect" "$DEST"/lib/*.dylib; do
  LC_ALL=C perl -pi -e 's#/opt/homebrew#/var/empty/xx#g' "$file"
  codesign --force -s - "$file" 2>/dev/null
done

# Text files: the same on every macOS, so this Mac's copies do.
install -m 755 /opt/homebrew/etc/vpnc/vpnc-script "$DEST/vpnc-script"
install -m 644 /opt/homebrew/etc/ca-certificates/cert.pem "$DEST/cert.pem"
cat > "$DEST/vpn-sso" <<'SH'
#!/bin/sh
# openconnect's "browser" for ADFS sign-in: the app itself, in command-line mode.
exec "$(cd "$(dirname "$0")/../../MacOS" && pwd)/IPLocator" --vpn-sso "$1"
SH
chmod 755 "$DEST/vpn-sso"
# The fingerprint the app compares with the installed root copy: checksums of every file that copy runs,
# as processed here, so any change (bottles, path rewrite, vpnc-script, cert.pem) triggers a reinstall.
(cd "$DEST" && find bin lib vpnc-script cert.pem -type f | LC_ALL=C sort | xargs shasum -a 256) > "$DEST/VERSION"
cp "$WORK/VERSION" "$DEST/BOTTLES"
echo "Bundled openconnect $(awk '$1=="openconnect"{print $2}' "$DEST/BOTTLES") with $(ls "$DEST/lib" | wc -l | tr -d ' ') libraries into $DEST"
