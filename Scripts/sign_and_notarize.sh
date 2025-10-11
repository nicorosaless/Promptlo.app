#!/usr/bin/env bash
set -euo pipefail

# sign_and_notarize.sh
# Codesign Promptlo.app with Hardened Runtime, notarize with notarytool, and staple.
# Requirements:
#  - Xcode 13+ (has notarytool)
#  - A Developer ID Application certificate installed locally
#  - A notarytool keychain profile configured, e.g.:
#    xcrun notarytool store-credentials PROMPTLO_NOTARY \
#       --apple-id "you@example.com" --team-id "TEAMID1234" --password "app-specific-password"
#
# Usage (zsh/bash):
#   export SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID1234)"
#   export TEAM_ID="TEAMID1234"
#   export NOTARY_PROFILE="PROMPTLO_NOTARY"
#   ./Scripts/sign_and_notarize.sh [path/to/Promptlo.app]

ROOT_DIR=$(cd "$(dirname "$0")/.." && pwd)
APP_PATH=${1:-"$ROOT_DIR/build/Promptlo.app"}

if [[ ${EUID:-$(id -u)} -eq 0 ]]; then
  echo "[sign] No ejecutes este script con sudo. Aborto." >&2
  exit 1
fi

if [[ -z "${SIGN_IDENTITY:-}" || -z "${TEAM_ID:-}" || -z "${NOTARY_PROFILE:-}" ]]; then
  echo "[sign] Faltan variables de entorno: SIGN_IDENTITY, TEAM_ID, NOTARY_PROFILE" >&2
  echo "      Ejemplo:"
  echo "        export SIGN_IDENTITY=\"Developer ID Application: Your Name (TEAMID)\""
  echo "        export TEAM_ID=\"TEAMID\""
  echo "        export NOTARY_PROFILE=\"PROMPTLO_NOTARY\""
  exit 2
fi

if [[ ! -d "$APP_PATH" ]]; then
  echo "[sign] No se encontró la app en: $APP_PATH" >&2
  echo "      Genera la app primero: ./Scripts/build_app.sh Release" >&2
  exit 3
fi

echo "[sign] Firmando app con Hardened Runtime"
codesign --force --deep --options runtime --timestamp \
  --sign "$SIGN_IDENTITY" "$APP_PATH"

echo "[sign] Verificando firma"
codesign --verify --deep --strict --verbose=2 "$APP_PATH"
codesign -dv --verbose=4 "$APP_PATH" >/dev/null 2>&1 || true

ZIP_PATH="$ROOT_DIR/build/Promptlo.signed.zip"
echo "[sign] Empaquetando zip para notarización: $ZIP_PATH"
rm -f "$ZIP_PATH"
ditto -c -k --keepParent "$APP_PATH" "$ZIP_PATH"

echo "[notary] Enviando a notarizar (perfil: $NOTARY_PROFILE, team: $TEAM_ID)"
xcrun notarytool submit "$ZIP_PATH" --keychain-profile "$NOTARY_PROFILE" --team-id "$TEAM_ID" --wait

echo "[staple] Grapando ticket de notarización a la app"
xcrun stapler staple "$APP_PATH"

echo "[done] App firmada, notarizada y grapada: $APP_PATH"
echo "       Zip firmado: $ZIP_PATH"
