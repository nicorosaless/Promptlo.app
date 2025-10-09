#!/usr/bin/env bash
set -euo pipefail

# Script para copiar backend_py dentro del bundle en fase de build.
# Uso: Añadir un "Run Script Phase" antes de "Compile Sources" o justo después, con:
#   bash "${SRCROOT}/Scripts/copy_backend_resources.sh"
# Requiere que la carpeta backend_py exista en la raíz del repo (SRCROOT/backend_py).

if [[ -z "${BUILT_PRODUCTS_DIR:-}" || -z "${FULL_PRODUCT_NAME:-}" ]]; then
  echo "[copy_backend_resources] Variables de entorno Xcode no disponibles. Ejecuta desde fase de build." >&2
  exit 1
fi

SRC_BACKEND="${SRCROOT}/backend_py"
DEST_DIR="${BUILT_PRODUCTS_DIR}/${FULL_PRODUCT_NAME}/Contents/Resources/backend_py"

if [[ ! -d "${SRC_BACKEND}" ]]; then
  echo "[copy_backend_resources] No existe ${SRC_BACKEND}. Nada que copiar." >&2
  exit 0
fi

echo "[copy_backend_resources] Copiando backend_py -> ${DEST_DIR}" 
rsync -a --delete \
  --exclude '.venv' \
  --exclude '__pycache__' \
  --exclude 'tests' \
  --exclude '*LICENSE*' \
  "${SRC_BACKEND}/" "${DEST_DIR}/"

echo "[copy_backend_resources] OK (excl .venv, __pycache__, tests, LICENSE*)"
