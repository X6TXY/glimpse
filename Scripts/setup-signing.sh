#!/bin/bash
# Optional, run once by hand: creates a self-signed code-signing identity in a private keychain
# inside the project (.signing/). With a stable identity macOS keeps Screen Recording / Accessibility /
# Camera permissions across rebuilds; without it every rebuild needs them granted again.
#
# What it changes outside the project: adds .signing/glimpse-signing.keychain-db to your keychain search list
# (codesign can only use identities from listed keychains). Your login keychain itself is not modified.
#
# Undo: delete .signing/ and remove the keychain from the search list:
#   security list-keychains -d user -s $(security list-keychains -d user | grep -v glimpse-signing | tr -d '"')
set -euo pipefail
cd "$(dirname "$0")/.."
DIR="$PWD/.signing"
KC="$DIR/glimpse-signing.keychain-db"
NAME="Glimpse Local Signing"
# The system LibreSSL writes a .p12 that `security import` can read; Homebrew OpenSSL 3 does not by default.
OPENSSL=/usr/bin/openssl
if [ -f "$KC" ]; then
  if security find-identity -p codesigning "$KC" 2>/dev/null | grep -q "$NAME"; then
    echo "signing identity already set up: $KC"; exit 0
  fi
  echo "removing incomplete keychain from an earlier failed run"
  security delete-keychain "$KC" 2>/dev/null || rm -f "$KC"
fi
mkdir -p "$DIR"; chmod 700 "$DIR"
PW="$(uuidgen)"; echo "$PW" > "$DIR/pass"; chmod 600 "$DIR/pass"
TMP="$(mktemp -d)"
cat > "$TMP/cfg" <<CFG
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
basicConstraints = critical, CA:false
CFG
"$OPENSSL" req -x509 -newkey rsa:2048 -nodes -keyout "$TMP/k.pem" -out "$TMP/c.pem" -days 3650 -config "$TMP/cfg" 2>/dev/null
"$OPENSSL" pkcs12 -export -inkey "$TMP/k.pem" -in "$TMP/c.pem" -out "$TMP/id.p12" -passout pass:tmp -name "$NAME"
security create-keychain -p "$PW" "$KC"
security set-keychain-settings "$KC"
security unlock-keychain -p "$PW" "$KC"
security import "$TMP/id.p12" -k "$KC" -P tmp -T /usr/bin/codesign >/dev/null
security set-key-partition-list -S apple-tool:,apple: -s -k "$PW" "$KC" >/dev/null
security list-keychains -d user -s "$KC" $(security list-keychains -d user | tr -d '"')
rm -rf "$TMP"
echo "created $KC — now run ./build.sh and grant the permissions one last time"
