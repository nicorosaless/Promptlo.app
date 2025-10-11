#!/usr/bin/env bash
set -euo pipefail
# Build the OptiPrompt macOS app and stage backend resources.
# Usage: ./Scripts/build_app.sh [Release|Debug]
# Output: ./build/OptiPrompt.app

CONFIG="${1:-Release}"
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
PROJ="$ROOT_DIR/OptiPrompt/OptiPrompt.xcodeproj"
SCHEME="OptiPrompt"
BUILD_DIR="$ROOT_DIR/build"
LOG="$BUILD_DIR/build.log"

mkdir -p "$BUILD_DIR"

# Guard: no ejecutar como root/sudo
if [[ ${EUID:-$(id -u)} -eq 0 ]]; then
  echo "[build][error] No ejecutes este script con sudo/root. Rompe rutas de usuario y permisos de Xcode." >&2
  exit 65
fi

echo "[build] Host macOS: $(sw_vers -productVersion)"
XCODE_VER=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' /Applications/Xcode.app/Contents/Info.plist 2>/dev/null || echo "unknown")
echo "[build] Xcode version: $XCODE_VER"
echo "[build] Building scheme $SCHEME ($CONFIG)"
set -o pipefail
## Detect latest available macOS SDK (fallback to generic 'macosx')
MAC_SDK=$(xcodebuild -showsdks 2>/dev/null | awk '/macOS SDKs/{f=1;next} /iOS SDKs/{f=0} f && /macosx/ {print $NF}' | tail -n1 || true)
if [[ -z "$MAC_SDK" ]]; then MAC_SDK="macosx"; fi

HOST_MAJOR_MINOR=$(sw_vers -productVersion | awk -F. '{print $1"."$2}')
SDK_VERSION_NUM=$(echo "$MAC_SDK" | sed -E 's/[^0-9]*([0-9]+\.[0-9]+).*/\1/' || true)
if [[ -n "$SDK_VERSION_NUM" ]]; then
  # If host macOS is newer than the available SDK, warn (Xcode may not yet support this macOS fully)
  if [[ $(printf '%s\n%s\n' "$SDK_VERSION_NUM" "$HOST_MAJOR_MINOR" | sort -V | tail -n1) == "$HOST_MAJOR_MINOR" && "$HOST_MAJOR_MINOR" != "$SDK_VERSION_NUM" ]]; then
    echo "[build][warn] Host macOS ($HOST_MAJOR_MINOR) is newer than latest SDK ($SDK_VERSION_NUM). Xcode may show unsupported warning."
  fi
fi

# Try to auto-detect scheme if renamed to Promptlo
if xcodebuild -list -project "$PROJ" >/dev/null 2>&1; then
  LIST=$(xcodebuild -list -project "$PROJ" 2>/dev/null | sed -n '/Schemes:/,/^$/p' | sed '1d;$d' | sed 's/^\s\+//')
  if echo "$LIST" | grep -q "Promptlo"; then
    SCHEME="Promptlo"
  elif echo "$LIST" | grep -q "OptiPrompt"; then
    SCHEME="OptiPrompt"
  elif [ -n "$LIST" ]; then
    SCHEME=$(echo "$LIST" | head -n1)
  fi
fi

echo "[build] Using SDK: $MAC_SDK"
echo "[build] Using scheme: $SCHEME"
# Evita que un venv haya quedado dentro de Resources/backend_py y ensucie el bundle
RES_BACKEND="$ROOT_DIR/OptiPrompt/OptiPrompt/Resources/backend_py"
if [[ -d "$RES_BACKEND/venv" || -d "$RES_BACKEND/.venv" ]]; then
  echo "[build][fix] Eliminando venv accidental dentro de Resources/backend_py para evitar que se copie al bundle"
  rm -rf "$RES_BACKEND/venv" "$RES_BACKEND/.venv"
fi
xcodebuild \
  -project "$PROJ" \
  -scheme "$SCHEME" \
  -configuration "$CONFIG" \
  -sdk "$MAC_SDK" \
  -destination 'generic/platform=macOS' \
  -derivedDataPath "$BUILD_DIR/Derived" \
  CODE_SIGN_IDENTITY="" CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO \
  build | tee "$LOG" || BUILD_STATUS=$?

if [[ ${BUILD_STATUS:-0} -ne 0 ]]; then
  echo "[build][error] xcodebuild exited with status $BUILD_STATUS"
  echo "[build][hint] If this is due to unsupported host macOS, install the latest Xcode (or beta) supporting $(sw_vers -productVersion)."
  echo "[build][hint] Revisa si un venv se coló en Resources/backend_py. Este script ahora lo limpia automáticamente."
  exit $BUILD_STATUS
fi

# Locate product (.app) regardless of Product Name (OptiPrompt vs Promptlo)
# Prefer configuration-specific folder, then fallback to any products dir
APP_PATH=$(find "$BUILD_DIR/Derived/Build/Products/$CONFIG" -maxdepth 2 -type d -name "Promptlo.app" | head -n1 || true)
if [[ -z "$APP_PATH" ]]; then
  APP_PATH=$(find "$BUILD_DIR/Derived/Build/Products/$CONFIG" -maxdepth 2 -type d -name "OptiPrompt.app" | head -n1 || true)
fi
if [[ -z "$APP_PATH" ]]; then
  APP_PATH=$(find "$BUILD_DIR/Derived/Build/Products/$CONFIG" -maxdepth 2 -type d -name "*.app" | head -n1 || true)
fi
if [[ -z "$APP_PATH" ]]; then
  APP_PATH=$(find "$BUILD_DIR/Derived/Build/Products" -maxdepth 3 -type d -name "*.app" | head -n1 || true)
fi
if [[ -z "$APP_PATH" ]]; then
  echo "[build] ERROR: Built .app not found under Derived/Build/Products" >&2
  echo "[build] Tip: Check $LOG for build errors or verify the scheme's product name."
  exit 1
fi

APP_NAME="$(basename "$APP_PATH")"
STAGE_APP="$BUILD_DIR/$APP_NAME"
rm -rf "$STAGE_APP"
cp -R "$APP_PATH" "$STAGE_APP"

echo "[build] App staged at: $STAGE_APP"

# Create a distributable zip preserving resource forks and parent directory
ZIP_OUT="$BUILD_DIR/$APP_NAME.zip"
rm -f "$ZIP_OUT"
ditto -c -k --sequesterRsrc --keepParent "$STAGE_APP" "$ZIP_OUT"
echo "[build] Zipped: $ZIP_OUT"

echo "[build] Optionally preparing backend virtual environment (local run only)"
# Use the canonical path for backend resources; don't create odd symlinks
RES_DIR="$ROOT_DIR/OptiPrompt/OptiPrompt/Resources/backend_py"
REQ_FILE="$RES_DIR/requirements.txt"

if [[ -f "$ROOT_DIR/Scripts/prepare_backend.sh" ]]; then
  if [[ -f "$REQ_FILE" ]]; then
    bash "$ROOT_DIR/Scripts/prepare_backend.sh" || echo "[build] prepare_backend.sh failed (non-fatal)"
  else
    echo "[build][warn] Skipping backend venv prep: requirements.txt not found at $REQ_FILE"
  fi
fi

# Verify backend presence
if [[ -f "$ROOT_DIR/OptiPrompt/VERIFY_BACKEND.sh" ]]; then
  bash "$ROOT_DIR/OptiPrompt/VERIFY_BACKEND.sh" "$STAGE_APP" || echo "[build][warn] Backend verification failed"
fi

echo "[build] Done"
