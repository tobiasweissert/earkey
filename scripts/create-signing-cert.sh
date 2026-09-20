#!/bin/zsh
set -euo pipefail

CERT_NAME="EarKey Self-Signed"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-certificate -c "$CERT_NAME" "$KEYCHAIN" >/dev/null 2>&1; then
    echo "Signing certificate '$CERT_NAME' already exists; nothing to do."
    exit 0
fi

OPENSSL=/opt/homebrew/bin/openssl
if [[ ! -x "$OPENSSL" ]]; then
    OPENSSL="$(command -v openssl)"
fi
P12_PASSWORD="earkey-local"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

cat > "$TMP_DIR/cert.conf" <<'EOF'
[ req ]
distinguished_name = dn
x509_extensions = ext
prompt = no
[ dn ]
CN = EarKey Self-Signed
[ ext ]
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
basicConstraints = critical, CA:false
EOF

"$OPENSSL" req -x509 -newkey rsa:2048 -nodes \
    -keyout "$TMP_DIR/key.pem" \
    -out "$TMP_DIR/cert.pem" \
    -days 3650 \
    -config "$TMP_DIR/cert.conf" >/dev/null 2>&1
"$OPENSSL" pkcs12 -export -legacy \
    -out "$TMP_DIR/cert.p12" \
    -inkey "$TMP_DIR/key.pem" \
    -in "$TMP_DIR/cert.pem" \
    -passout pass:"$P12_PASSWORD" >/dev/null 2>&1
security import "$TMP_DIR/cert.p12" \
    -k "$KEYCHAIN" \
    -P "$P12_PASSWORD" \
    -T /usr/bin/codesign

echo "Created '$CERT_NAME'. The untrusted self-signed certificate is sufficient for a stable local code identity."
