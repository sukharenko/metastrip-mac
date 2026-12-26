#!/usr/bin/env bash
set -euo pipefail

# MetaStrip Universal Release Pipeline
# Builds Universal Binary (arm64 + x86_64), signs with Developer ID (Hardened Runtime),
# packages a drag-and-drop DMG with Applications symlink, and optionally notarizes + staples.
#
# Never commit credentials! Put local overrides in `.env` (gitignored) or pass CLI flags.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
DERIVED_DATA="$ROOT_DIR/.derivedData-release"
INFO_PLIST="$ROOT_DIR/Sources/MetaStrip/Info.plist"

if [ -f "$ROOT_DIR/.env" ]; then
  set -a
  # shellcheck disable=SC1091
  source "$ROOT_DIR/.env"
  set +a
fi

SKIP_TESTS=0
SKIP_NOTARIZE=0
SIGN_IDENTITY="${METASTRIP_SIGN_IDENTITY:-}"
NOTARY_PROFILE="${METASTRIP_NOTARY_PROFILE:-}"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --skip-tests) SKIP_TESTS=1; shift ;;
    --skip-notarize) SKIP_NOTARIZE=1; shift ;;
    --sign-identity) SIGN_IDENTITY="$2"; shift 2 ;;
    --notary-profile) NOTARY_PROFILE="$2"; shift 2 ;;
    -h|--help)
      cat <<EOF
Usage: ./scripts/release.sh [options]
  --skip-tests                 Skip running MetaStripTests before building
  --skip-notarize              Skip xcrun notarytool submission
  --sign-identity "<NAME>"     Explicit codesign identity (default: auto-detect Developer ID -> Apple Development -> ad-hoc)
  --notary-profile "<PROFILE>" Keychain profile stored via 'xcrun notarytool store-credentials'

Environment variables (can also be placed in gitignored .env):
  METASTRIP_SIGN_IDENTITY      Signing certificate name
  METASTRIP_NOTARY_PROFILE     Keychain notary profile name
EOF
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 1
      ;;
  esac
done

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$INFO_PLIST" 2>/dev/null || true)"
if [[ -z "$VERSION" || "$VERSION" == *'$('* ]]; then
  VERSION="$(grep -E '^MARKETING_VERSION\s*=' "$ROOT_DIR/Config/Base.xcconfig" | head -n 1 | cut -d= -f2 | tr -d ' ')"
fi
BUILD_NUM="$(grep -E '^CURRENT_PROJECT_VERSION\s*=' "$ROOT_DIR/Config/Base.xcconfig" | head -n 1 | cut -d= -f2 | tr -d ' ')"

DMG_NAME="MetaStrip-${VERSION}.dmg"
DMG_PATH="$DIST_DIR/$DMG_NAME"
APP_STAGE_DIR="$DIST_DIR/stage"
APP_PATH="$DIST_DIR/MetaStrip.app"

rm -rf "$DIST_DIR"
mkdir -p "$DIST_DIR"

echo "============================================================"
echo "  MetaStrip Release Pipeline — v${VERSION} (build ${BUILD_NUM})"
echo "============================================================"

# 1. Run automated tests
if [ "$SKIP_TESTS" -eq 0 ]; then
  echo ""
  echo "[1/5] Running MetaStripTests..."
  xcodebuild -project "$ROOT_DIR/MetaStrip.xcodeproj" \
    -scheme MetaStrip \
    -configuration Debug \
    -derivedDataPath "$ROOT_DIR/.derivedData" \
    test CODE_SIGNING_ALLOWED=NO >/tmp/metastrip-release-tests.log 2>&1 || {
      tail -n 60 /tmp/metastrip-release-tests.log >&2
      echo "ERROR: Automated tests failed. Aborting release." >&2
      exit 1
    }
  echo "  ✓ All MetaStripTests passed"
else
  echo "[1/5] Skipping tests (--skip-tests)"
fi

# 2. Build Universal Binary (arm64 + x86_64) Release
echo ""
echo "[2/5] Building Universal Binary (arm64 + x86_64) Release..."
xcodebuild -project "$ROOT_DIR/MetaStrip.xcodeproj" \
  -scheme MetaStrip \
  -configuration Release \
  -derivedDataPath "$DERIVED_DATA" \
  ARCHS="arm64 x86_64" \
  ONLY_ACTIVE_ARCH=NO \
  CODE_SIGNING_ALLOWED=NO \
  build >/tmp/metastrip-release-build.log 2>&1 || {
    tail -n 60 /tmp/metastrip-release-build.log >&2
    echo "ERROR: Universal Release build failed." >&2
    exit 1
  }

BUILT_APP="$DERIVED_DATA/Build/Products/Release/MetaStrip.app"
rm -rf "$APP_PATH"
ditto "$BUILT_APP" "$APP_PATH"

ARCH_INFO="$(lipo -info "$APP_PATH/Contents/MacOS/MetaStrip")"
echo "  ✓ Built Universal Binary: $ARCH_INFO"

# 3. Auto-detect signing identity and deep-sign app with Hardened Runtime
echo ""
echo "[3/5] Code Signing MetaStrip.app..."
IS_DEVELOPER_ID=0
if [ -z "$SIGN_IDENTITY" ]; then
  SIGN_IDENTITY="$(security find-identity -v -p codesigning | grep 'Developer ID Application' | head -n 1 | sed -E 's/.*"([^"]+)".*/\1/' || true)"
  if [ -n "$SIGN_IDENTITY" ]; then
    IS_DEVELOPER_ID=1
  else
    SIGN_IDENTITY="$(security find-identity -v -p codesigning | grep 'Apple Development' | head -n 1 | sed -E 's/.*"([^"]+)".*/\1/' || true)"
    if [ -z "$SIGN_IDENTITY" ]; then
      SIGN_IDENTITY="-"
    fi
  fi
else
  if [[ "$SIGN_IDENTITY" == *"Developer ID Application"* ]]; then
    IS_DEVELOPER_ID=1
  fi
fi

echo "  Using identity: $SIGN_IDENTITY"
SIGN_FLAGS=(--force --sign "$SIGN_IDENTITY")
if [ "$IS_DEVELOPER_ID" -eq 1 ]; then
  SIGN_FLAGS+=(--options runtime --timestamp)
elif [ "$SIGN_IDENTITY" != "-" ]; then
  SIGN_FLAGS+=(--timestamp)
fi

ENTITLEMENTS_PLIST="$ROOT_DIR/Sources/MetaStrip/MetaStrip.entitlements"
if [ -f "$ENTITLEMENTS_PLIST" ]; then
  codesign "${SIGN_FLAGS[@]}" --entitlements "$ENTITLEMENTS_PLIST" "$APP_PATH"
else
  codesign "${SIGN_FLAGS[@]}" "$APP_PATH"
fi
codesign --verify --deep --strict --verbose=2 "$APP_PATH"
echo "  ✓ Code signature verified cleanly"

# 4. Create Drag-and-Drop DMG
echo ""
echo "[4/5] Packaging DMG ($DMG_NAME)..."
rm -rf "$APP_STAGE_DIR" "$DMG_PATH"
mkdir -p "$APP_STAGE_DIR"
ditto "$APP_PATH" "$APP_STAGE_DIR/MetaStrip.app"
ln -s /Applications "$APP_STAGE_DIR/Applications"

hdiutil create \
  -volname "MetaStrip" \
  -srcfolder "$APP_STAGE_DIR" \
  -ov \
  -format UDZO \
  -imagekey zlib-level=9 \
  "$DMG_PATH" >/dev/null

rm -rf "$APP_STAGE_DIR"

if [ "$SIGN_IDENTITY" != "-" ]; then
  if [ "$IS_DEVELOPER_ID" -eq 1 ]; then
    codesign --force --sign "$SIGN_IDENTITY" --timestamp "$DMG_PATH"
  else
    codesign --force --sign "$SIGN_IDENTITY" "$DMG_PATH"
  fi
fi

shasum -a 256 "$DMG_PATH" > "${DMG_PATH}.sha256"
echo "  ✓ Created $DMG_PATH"

# 5. Apple Notarization & Stapling
echo ""
if [ "$SKIP_NOTARIZE" -eq 0 ] && [ "$IS_DEVELOPER_ID" -eq 1 ] && [ -n "$NOTARY_PROFILE" ]; then
  echo "[5/5] Submitting DMG to Apple Notary Service (profile: $NOTARY_PROFILE)..."
  xcrun notarytool submit "$DMG_PATH" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$DMG_PATH"
  xcrun stapler validate "$DMG_PATH"
  echo "  ✓ Notarized and stapled successfully"
else
  echo "[5/5] Skipping Apple Notarization (requires Developer ID Application cert + --notary-profile / METASTRIP_NOTARY_PROFILE)"
fi

echo ""
echo "============================================================"
ls -lh "$DMG_PATH" "${DMG_PATH}.sha256"
echo "============================================================"
