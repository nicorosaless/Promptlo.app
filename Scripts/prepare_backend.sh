#!/usr/bin/env bash
set -euo pipefail
# Prepara un venv para desarrollo local (NO se empaqueta dentro de la app).
# Uso: ./Scripts/prepare_backend.sh

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
RES_DIR="$ROOT_DIR/OptiPrompt/OptiPrompt/Resources/backend_py"
REQ_FILE="$RES_DIR/requirements.txt"
# Venv fuera de Resources para que Xcode no lo copie al bundle
VENV_DIR="$ROOT_DIR/build/backend_venv"

if [[ ! -f "$REQ_FILE" ]]; then
  echo "[prepare_backend] requirements.txt no encontrado en $REQ_FILE" >&2
  exit 1
fi

if [[ -d "$VENV_DIR" ]]; then
  echo "[prepare_backend] Reutilizando venv existente en $VENV_DIR (borrar con rm -rf si desea recrear)" >&2
else
  python3 -m venv "$VENV_DIR"
fi
source "$VENV_DIR/bin/activate"
python -m pip install --upgrade pip wheel
pip install -r "$REQ_FILE"

deactivate

echo "[prepare_backend] Venv listo en $VENV_DIR"
