#!/usr/bin/env bash
# Build a locally runnable MacHub.app (ad-hoc signed) and install to dist/ + ~/Applications.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DERIVED="${ROOT}/build/DerivedData"
CONFIG="${1:-Release}"
PRODUCT="${DERIVED}/Build/Products/${CONFIG}/MacHub.app"
DIST_APP="${ROOT}/dist/MacHub.app"
USER_APPS="${HOME}/Applications"
USER_APP="${USER_APPS}/MacHub.app"
DEV_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

export DEVELOPER_DIR="${DEV_DIR}"

echo "Building MacHub (${CONFIG})…"
xcodebuild \
  -project "${ROOT}/MacHub.xcodeproj" \
  -scheme MacHub \
  -configuration "${CONFIG}" \
  -derivedDataPath "${DERIVED}" \
  CODE_SIGN_IDENTITY="-" \
  CODE_SIGNING_ALLOWED=YES \
  build

if [[ ! -d "${PRODUCT}" ]]; then
  echo "error: expected app missing: ${PRODUCT}" >&2
  exit 1
fi

mkdir -p "${ROOT}/dist" "${USER_APPS}"
rm -rf "${DIST_APP}" "${USER_APP}"
ditto "${PRODUCT}" "${DIST_APP}"
ditto "${PRODUCT}" "${USER_APP}"

# Ensure Gatekeeper-friendly ad-hoc signature on the installed copies.
codesign --force --deep --sign - "${DIST_APP}" >/dev/null
codesign --force --deep --sign - "${USER_APP}" >/dev/null

echo
echo "Built:"
echo "  ${PRODUCT}"
echo "Installed:"
echo "  ${DIST_APP}"
echo "  ${USER_APP}"
echo
echo "Launch:"
echo "  open ${DIST_APP}"
echo "  open -a MacHub"
echo "  # or double-click in ~/Applications"
