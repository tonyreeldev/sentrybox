#!/bin/bash
# Exporta lo publicable (solo lo que está en commit, desde HEAD) a un clon aparte del repositorio público,
# comprueba que no lleve datos privados y hace commit allí con el autor personal. No sube nada.
# El clon debe estar marcado: git init <clon> && touch <clon>/.sentrybox-public
# Uso: scripts/publish-tree.sh <clon-publico> ["mensaje del commit"]
set -euo pipefail
SRC="$(cd "$(dirname "$0")/.." && pwd)"
DEST="$(cd "${1:?Uso: scripts/publish-tree.sh <clon-publico> [mensaje]}" && pwd)"
MSG="${2:-Actualizar SentryBox}"
fail() { echo "publish-tree: $1" >&2; exit 1; }
[ -d "$DEST/.git" ] || fail "$DEST no es un repositorio git"
[ -f "$DEST/.sentrybox-public" ] || fail "$DEST no está marcado como clon público (falta .sentrybox-public)"
case "$SRC/" in "$DEST"/*) fail "el destino contiene este repositorio";; esac
case "$DEST/" in "$SRC"/*) fail "el destino está dentro de este repositorio";; esac

STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
git -C "$SRC" archive HEAD -- Sources Tests Resources scripts docs/capturas Package.swift Package.resolved LICENSE README.md \
  | tar -x -C "$STAGE"
printf '%s\n' '.build/' 'dist/' '.swiftpm/' '.DS_Store' '*.zip' '.sentrybox-public' > "$STAGE/.gitignore"
"$SRC/scripts/check-public.sh" "$STAGE"

# Limpio: ahora sí se reemplaza el contenido del clon (menos .git y la marca).
find "$DEST" -mindepth 1 -maxdepth 1 ! -name .git ! -name .sentrybox-public -exec rm -rf {} +
cp -R "$STAGE"/. "$DEST"/

git -C "$DEST" add -A
if git -C "$DEST" diff --cached --quiet; then echo "publish-tree: sin cambios."; exit 0; fi
git -C "$DEST" -c user.name="Tony Reel" -c user.email="225264666+tonyreeldev@users.noreply.github.com" commit -qm "$MSG"
git -C "$DEST" log --oneline -1
