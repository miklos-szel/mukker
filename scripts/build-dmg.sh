#!/usr/bin/env bash
# Build a Release .app and package it into a .dmg.
# Output: dist/<AppName>-<version>.dmg  (also prints the dmg's sha256).
#
# Signing is chosen by the environment:
#   (nothing set)            ad-hoc signed, as before — works for anyone, no account needed.
#   DEVELOPER_ID_IDENTITY    e.g. "Developer ID Application: Name (TEAMID)" (or its SHA-1) and
#   DEVELOPMENT_TEAM         the 10-character Team ID: sign with it, hardened runtime + timestamp,
#                            using App.DeveloperID.entitlements (no library-validation opt-out).
# and, on top of a Developer ID build, notarization + stapling when one of these is set:
#   NOTARY_PROFILE           a `xcrun notarytool store-credentials` keychain profile (local), or
#   NOTARY_KEY_PATH + NOTARY_KEY_ID + NOTARY_ISSUER   an App Store Connect API key (CI).
# The app name is read from project.yml, so a rename needs no edit here.
set -euo pipefail

cd "$(dirname "$0")/.."

APP_NAME="$(awk '/^name:/{print $2; exit}' project.yml)"
SCHEME="${APP_NAME}"
BUILD_DIR="build"
DIST_DIR="dist"

# Version comes from project.yml (CFBundleShortVersionString) — the source of truth.
VERSION="$(/usr/bin/grep -A1 'CFBundleShortVersionString' project.yml | /usr/bin/grep -oE '[0-9]+\.[0-9]+(\.[0-9]+)?' | head -n1)"
if [[ -z "${VERSION}" ]]; then
  echo "Could not read CFBundleShortVersionString from project.yml" >&2
  exit 1
fi
echo "==> Building ${APP_NAME} ${VERSION}"

# Always regenerate the project from project.yml first (matches the Makefile flow).
xcodegen generate

SIGN_ARGS=()
if [[ -n "${DEVELOPER_ID_IDENTITY:-}" ]]; then
  if [[ -z "${DEVELOPMENT_TEAM:-}" ]]; then
    echo "DEVELOPER_ID_IDENTITY needs DEVELOPMENT_TEAM (the 10-character Team ID)" >&2
    exit 1
  fi
  echo "==> Signing with ${DEVELOPER_ID_IDENTITY}"
  SIGN_ARGS=(
    CODE_SIGN_STYLE=Manual
    "CODE_SIGN_IDENTITY=${DEVELOPER_ID_IDENTITY}"
    "DEVELOPMENT_TEAM=${DEVELOPMENT_TEAM}"
    ENTITLEMENTS_VARIANT=.DeveloperID
    CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO
    ENABLE_HARDENED_RUNTIME=YES
    "OTHER_CODE_SIGN_FLAGS=--timestamp"
  )
else
  echo "==> No DEVELOPER_ID_IDENTITY: ad-hoc signing"
fi

# Clean Release build.
xcodebuild -project "${APP_NAME}.xcodeproj" -scheme "${SCHEME}" \
  -configuration Release -derivedDataPath "${BUILD_DIR}" \
  ${SIGN_ARGS[@]+"${SIGN_ARGS[@]}"} \
  clean build

APP_PATH="${BUILD_DIR}/Build/Products/Release/${APP_NAME}.app"
if [[ ! -d "${APP_PATH}" ]]; then
  echo "Build product not found at ${APP_PATH}" >&2
  exit 1
fi

if [[ -n "${DEVELOPER_ID_IDENTITY:-}" ]]; then
  codesign --verify --deep --strict --verbose=2 "${APP_PATH}"
fi

# Stage a folder with the app + an /Applications symlink (drag-to-install layout).
STAGING="$(mktemp -d)"
trap 'rm -rf "${STAGING}"' EXIT
cp -R "${APP_PATH}" "${STAGING}/"
ln -s /Applications "${STAGING}/Applications"

mkdir -p "${DIST_DIR}"
DMG_PATH="${DIST_DIR}/${APP_NAME}-${VERSION}.dmg"
rm -f "${DMG_PATH}"

echo "==> Creating ${DMG_PATH}"
hdiutil create \
  -volname "${APP_NAME}" \
  -srcfolder "${STAGING}" \
  -ov -format UDZO \
  "${DMG_PATH}"

if [[ -n "${DEVELOPER_ID_IDENTITY:-}" ]]; then
  codesign --force --timestamp --sign "${DEVELOPER_ID_IDENTITY}" "${DMG_PATH}"
  NOTARY_ARGS=()
  if [[ -n "${NOTARY_PROFILE:-}" ]]; then
    NOTARY_ARGS=(--keychain-profile "${NOTARY_PROFILE}")
  elif [[ -n "${NOTARY_KEY_PATH:-}" && -n "${NOTARY_KEY_ID:-}" && -n "${NOTARY_ISSUER:-}" ]]; then
    NOTARY_ARGS=(--key "${NOTARY_KEY_PATH}" --key-id "${NOTARY_KEY_ID}" --issuer "${NOTARY_ISSUER}")
  fi
  if [[ ${#NOTARY_ARGS[@]} -gt 0 ]]; then
    echo "==> Notarizing (this waits for Apple)"
    xcrun notarytool submit "${DMG_PATH}" "${NOTARY_ARGS[@]}" --wait
    xcrun stapler staple "${DMG_PATH}"
    xcrun stapler validate "${DMG_PATH}"
    spctl --assess --type open --context context:primary-signature -v "${DMG_PATH}"
  else
    echo "==> Signed but NOT notarized (no NOTARY_PROFILE / NOTARY_KEY_* set)"
  fi
fi

echo "==> Done: ${DMG_PATH}"
shasum -a 256 "${DMG_PATH}"
