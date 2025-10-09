#!/usr/bin/env bash
set -euo pipefail

APP_PATH="$1"
if [[ -z "${APP_PATH}" ]]; then
  echo "Uso: $0 /ruta/a/OptiPrompt.app" >&2
  exit 1
fi

TARGET="${APP_PATH}/Contents/Resources/backend_py/app.py"
if [[ -f "${TARGET}" ]]; then
  echo "[verify] OK: encontrado app.py en bundle"
  exit 0
else
  echo "[verify] FALTA: no se encontró backend_py/app.py en el bundle" >&2
  exit 2
fi
