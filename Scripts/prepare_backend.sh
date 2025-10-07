#!/usr/bin/env bash
set -euo pipefail
# Prepara un venv dentro de Resources/backend_py para distribuir el backend sin depender de Python del sistema.
# Uso: ./Scripts/prepare_backend.sh

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
RES_DIR="$ROOT_DIR/OptiPrompt/OptiPrompt/OptiPrompt/Resources/backend_py"
REQ_FILE="$RES_DIR/requirements.txt"
VENV_DIR="$RES_DIR/venv"

if [[ ! -f "$REQ_FILE" ]]; then
  echo "[prepare_backend] requirements.txt no encontrado en $REQ_FILE" >&2
  exit 1
fi

if [[ -d "$VENV_DIR" ]]; then
  echo "[prepare_backend] Eliminando venv existente" >&2
  rm -rf "$VENV_DIR"
fi

python3 -m venv "$VENV_DIR"
source "$VENV_DIR/bin/activate"
python -m pip install --upgrade pip wheel
pip install -r "$REQ_FILE"

deactivate

echo "[prepare_backend] Venv creado en $VENV_DIR"
