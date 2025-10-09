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
xcodebuild \
  -project "$PROJ" \
  -scheme "$SCHEME" \
  -configuration "$CONFIG" \
  -sdk "$MAC_SDK" \
  -destination 'platform=macOS' \
  -derivedDataPath "$BUILD_DIR/Derived" \
  CODE_SIGN_IDENTITY="" CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO \
  build | tee "$LOG" || BUILD_STATUS=$?

if [[ ${BUILD_STATUS:-0} -ne 0 ]]; then
  echo "[build][error] xcodebuild exited with status $BUILD_STATUS"
  echo "[build][hint] If this is due to unsupported host macOS, install the latest Xcode (or beta) supporting $(sw_vers -productVersion)."
  exit $BUILD_STATUS
fi

# Locate product (.app)
APP_PATH=$(find "$BUILD_DIR/Derived/Build/Products" -maxdepth 3 -type d -name "OptiPrompt.app" | head -n1 || true)
if [[ -z "$APP_PATH" ]]; then
  echo "[build] ERROR: .app not found" >&2
  exit 1
fi

STAGE_APP="$BUILD_DIR/OptiPrompt.app"
rm -rf "$STAGE_APP"
cp -R "$APP_PATH" "$STAGE_APP"

echo "[build] App staged at: $STAGE_APP"

# Create a distributable zip preserving resource forks and parent directory
ZIP_OUT="$BUILD_DIR/$(basename "$STAGE_APP").zip"
rm -f "$ZIP_OUT"
ditto -c -k --sequesterRsrc --keepParent "$STAGE_APP" "$ZIP_OUT"
echo "[build] Zipped: $ZIP_OUT"

echo "[build] Optionally preparing backend virtual environment (local run only)"
REQ_FIX_PATH="$ROOT_DIR/OptiPrompt/OptiPrompt/OptiPrompt/Resources/backend_py/requirements.txt"
if [[ ! -f "$REQ_FIX_PATH" ]]; then
  # Fallback: original path used by script (already correct), otherwise warn.
  ALT_REQ="$ROOT_DIR/OptiPrompt/OptiPrompt/Resources/backend_py/requirements.txt"
  if [[ -f "$ALT_REQ" ]]; then
    ln -sf "$ALT_REQ" "$REQ_FIX_PATH"
    echo "[build] Linked requirements.txt from alternate path"
  fi
fi

if [[ -f "$ROOT_DIR/Scripts/prepare_backend.sh" ]]; then
  bash "$ROOT_DIR/Scripts/prepare_backend.sh" || echo "[build] prepare_backend.sh failed (non-fatal)"
fi

echo "[build] Done"
