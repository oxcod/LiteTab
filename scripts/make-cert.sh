#!/usr/bin/env bash
set -euo pipefail

CERT_NAME="LiteTab Local Signing"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-identity -v -p codesigning "$KEYCHAIN" 2>/dev/null | grep -q "$CERT_NAME"; then
    echo "Signing identity '$CERT_NAME' already exists."
    exit 0
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

echo "Creating self-signed code signing certificate '$CERT_NAME'..."
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
    -subj "/CN=$CERT_NAME" \
    -addext "keyUsage=critical,digitalSignature" \
    -addext "extendedKeyUsage=critical,codeSigning" \
    -keyout "$TMP_DIR/key.pem" \
    -out "$TMP_DIR/cert.pem" 2>/dev/null

/usr/bin/openssl pkcs12 -export \
    -inkey "$TMP_DIR/key.pem" \
    -in "$TMP_DIR/cert.pem" \
    -out "$TMP_DIR/cert.p12" \
    -passout pass:litetab

security import "$TMP_DIR/cert.p12" \
    -k "$KEYCHAIN" \
    -P litetab \
    -T /usr/bin/codesign

echo "Certificate '$CERT_NAME' imported into login keychain."
