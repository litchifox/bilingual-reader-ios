#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROJECT_PATH="${ROOT_DIR}/BilingualReader.xcodeproj"
SCHEME="${SCHEME:-BilingualReader}"
CONFIGURATION="${CONFIGURATION:-Release}"
DERIVED_DATA="${DERIVED_DATA:-${ROOT_DIR}/build/DerivedData-Release}"
OUTPUT_DIR="${OUTPUT_DIR:-${ROOT_DIR}/build/ipa}"

# Auto-select /Applications/Xcode.app if xcode-select points to CommandLineTools
if [[ -z "${DEVELOPER_DIR:-}" ]]; then
  CURRENT_DEV_DIR="$(xcode-select -p 2>/dev/null || true)"
  if [[ "${CURRENT_DEV_DIR}" != *".app/Contents/Developer" ]] && [[ -d "/Applications/Xcode.app/Contents/Developer" ]]; then
    export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
  fi
fi

APP_VERSION="${APP_VERSION:-$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "${ROOT_DIR}/BilingualReader/Info.plist" 2>/dev/null || echo '1.0.0')}"
IPA_NAME="${IPA_NAME:-BilingualReader-${APP_VERSION}-unsigned.ipa}"

echo "==> Building ${SCHEME} (${CONFIGURATION}, iphoneos arm64, unsigned)"
echo "    DEVELOPER_DIR=${DEVELOPER_DIR:-$(xcode-select -p)}"
xcodebuild -version

rm -rf "${DERIVED_DATA}" "${OUTPUT_DIR}"
mkdir -p "${OUTPUT_DIR}"

xcodebuild \
  -project "${PROJECT_PATH}" \
  -scheme "${SCHEME}" \
  -configuration "${CONFIGURATION}" \
  -destination "generic/platform=iOS" \
  -sdk iphoneos \
  -arch arm64 \
  -derivedDataPath "${DERIVED_DATA}" \
  CODE_SIGN_IDENTITY="" \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGNING_ALLOWED=NO \
  ENABLE_BITCODE=NO \
  clean build

APP_PATH="${DERIVED_DATA}/Build/Products/${CONFIGURATION}-iphoneos/${SCHEME}.app"
if [[ ! -d "${APP_PATH}" ]]; then
  echo "ERROR: Built app not found at ${APP_PATH}" >&2
  exit 1
fi

STAGE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/bilingual-ipa-XXXXXX")"
trap 'rm -rf "${STAGE_DIR}"' EXIT

mkdir -p "${STAGE_DIR}/Payload"
cp -R "${APP_PATH}" "${STAGE_DIR}/Payload/${SCHEME}.app"

# Remove any stray code signature directory so sideloading tools can re-sign cleanly
rm -rf "${STAGE_DIR}/Payload/${SCHEME}.app/_CodeSignature"

IPA_PATH="${OUTPUT_DIR}/${IPA_NAME}"
(
  cd "${STAGE_DIR}"
  zip -qry "${IPA_PATH}" Payload
)

(
  cd "${OUTPUT_DIR}"
  shasum -a 256 "${IPA_NAME}" > "${IPA_NAME}.sha256"
)

echo ""
echo "==> Unsigned IPA packaged successfully!"
echo "    IPA:    ${IPA_PATH}"
echo "    SHA256: $(cat "${IPA_PATH}.sha256")"
echo "    Size:   $(du -h "${IPA_PATH}" | awk '{print $1}')"
echo "    Arch:   $(lipo -archs "${STAGE_DIR}/Payload/${SCHEME}.app/${SCHEME}" 2>/dev/null || echo 'arm64')"
