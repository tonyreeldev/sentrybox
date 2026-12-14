#!/bin/bash
# Capturas del README con datos de ejemplo (modo demostración: sin la lista real, sin Llavero, sin red).
# Uso: scripts/capturas.sh  (necesita dist/SentryBox.app y permiso de Grabación de pantalla para la terminal)
set -euo pipefail
cd "$(dirname "$0")/.."
OUT=docs/capturas
mkdir -p "$OUT"
shot() { # nombre servidor
  SENTRYBOX_DEMO=1 SENTRYBOX_DEMO_SELECT="$2" dist/SentryBox.app/Contents/MacOS/Sentrybox >/dev/null 2>&1 &
  local pid=$!
  sleep 13  # la ventana tarda en aparecer
  local id
  id=$(swift scripts/window-id.swift "$pid")
  screencapture -o -x -l "$id" "$OUT/$1.png"
  kill "$pid"; wait "$pid" 2>/dev/null || true
  echo "capturado $OUT/$1.png"
}
shot principal web-01
shot base-de-datos db-01
shot windows erp-win
shot inicio __ninguno__  # sin servidor elegido: Inicio
