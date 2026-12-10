#!/bin/bash
# Comprueba que el árbol publicable no lleve datos privados. Uso: scripts/check-public.sh [carpeta]
# Los patrones viven FUERA del repositorio (para no publicarlos), uno por línea, en
# ${SENTRYBOX_PRIVATE_PATTERNS:-~/.config/sentrybox/private-patterns}. Sin distinguir mayúsculas,
# salvo las líneas «cs:texto». Además se buscan los nombres y direcciones de la lista real de servidores.
# Sale con 1 e imprime archivo:línea si encuentra algo; con 2 si falta el archivo de patrones.
set -euo pipefail
ROOT="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
PRIVATE="${SENTRYBOX_PRIVATE_PATTERNS:-$HOME/.config/sentrybox/private-patterns}"
[ -f "$PRIVATE" ] || { echo "check-public: falta el archivo de patrones privados ($PRIVATE)" >&2; exit 2; }
cd "$ROOT"

FILES=()
while IFS= read -r f; do FILES+=("$f"); done < <(
  find Sources Tests Resources scripts docs/capturas Package.swift Package.resolved LICENSE README.md \
       -type f ! -name '*.png' ! -name '*.icns' ! -name '*.ttf' 2>/dev/null | sort)
[ ${#FILES[@]} -gt 0 ] || { echo "check-public: no hay archivos que revisar en $ROOT" >&2; exit 2; }

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
grep -v '^[[:space:]]*\(#\|$\)' "$PRIVATE" | grep -v '^cs:' > "$TMP/i" || true
grep '^cs:' "$PRIVATE" | sed 's/^cs://' > "$TMP/s" || true
LIST="${SENTRYBOX_SERVERS:-$HOME/Library/Application Support/Sentrybox/servers.json}"
if [ -f "$LIST" ]; then
  /usr/bin/python3 -I - "$LIST" >> "$TMP/i" <<'PY'
import json, sys
generic = {"webserver", "server", "linux", "windows"}
for s in json.load(open(sys.argv[1])):
    for v in (s.get("name", ""), s.get("host", "")):
        v = v.strip()
        if len(v) >= 5 and v.lower() not in generic:
            print(v)
PY
fi

FOUND=0
[ -s "$TMP/i" ] && grep -HnIiF -f "$TMP/i" "${FILES[@]}" && FOUND=1
[ -s "$TMP/s" ] && grep -HnIF -f "$TMP/s" "${FILES[@]}" && FOUND=1
if [ "$FOUND" = 1 ]; then
  echo "check-public: hay datos privados en el árbol publicable (arriba)." >&2
  exit 1
fi
echo "check-public: limpio (${#FILES[@]} archivos)."
