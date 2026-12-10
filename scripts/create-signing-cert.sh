#!/bin/bash
# Crea (una sola vez) la identidad de firma de código "Sentrybox Dev" en el llavero de inicio de sesión.
# Firmar siempre con la misma identidad evita que macOS vuelva a pedir acceso al Llavero tras cada compilación.
set -euo pipefail
NAME="Sentrybox Dev"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-identity -p codesigning "$KEYCHAIN" | grep -q "\"$NAME\""; then
  echo "La identidad \"$NAME\" ya existe."
  exit 0
fi

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
cat > "$TMP/cert.cnf" <<CNF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CNF
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
  -keyout "$TMP/key.pem" -out "$TMP/cert.pem" -config "$TMP/cert.cnf" 2>/dev/null
PASS="sentrybox-$RANDOM$RANDOM"
/usr/bin/openssl pkcs12 -export -legacy -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
  -name "$NAME" -out "$TMP/id.p12" -passout "pass:$PASS" 2>/dev/null \
  || /usr/bin/openssl pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
       -name "$NAME" -out "$TMP/id.p12" -passout "pass:$PASS"
security import "$TMP/id.p12" -k "$KEYCHAIN" -P "$PASS" -T /usr/bin/codesign
# No hace falta marcarlo como de confianza: codesign firma igual y el Llavero
# identifica la app por el certificado, no por la confianza del sistema.
security find-identity -p codesigning "$KEYCHAIN" | grep "$NAME"
