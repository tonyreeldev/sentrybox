#!/bin/bash
# Compila en modo release y arma dist/SentryBox.app firmada.
set -euo pipefail
cd "$(dirname "$0")/.."
IDENTITY="Sentrybox Dev"

swift build -c release
BIN=$(swift build -c release --show-bin-path)

APP=dist/SentryBox.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/Fonts"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp "$BIN/Sentrybox" "$BIN/sentrybox-askpass" "$APP/Contents/MacOS/"
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
cp Resources/Fonts/*.ttf Resources/Fonts/OFL-*.txt "$APP/Contents/Resources/Fonts/"
# Recursos de SwiftPM (si los hay), donde Bundle.module los busca.
for bundle in "$BIN"/*.bundle; do [ -e "$bundle" ] && cp -R "$bundle" "$APP/Contents/Resources/"; done

if security find-identity -p codesigning | grep -q "\"$IDENTITY\""; then
  SIGN="$IDENTITY"
else
  SIGN="-"
  echo "AVISO: no existe la identidad \"$IDENTITY\" (scripts/create-signing-cert.sh)."
  echo "       Se firma ad-hoc: el Llavero volverá a pedir permiso tras cada compilación."
fi
codesign --force --options runtime --sign "$SIGN" "$APP/Contents/MacOS/sentrybox-askpass"
codesign --force --options runtime --sign "$SIGN" "$APP"
echo "Listo: $APP (firma: $SIGN)"
