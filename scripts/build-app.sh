#!/usr/bin/env bash
# Build MacHub.app and install to the canonical path: ~/Applications/MacHub.app
# (dist/MacHub.app is a symlink to that copy so TCC identity stays consistent.)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DERIVED="${ROOT}/build/DerivedData"
CONFIG="${1:-Release}"
PRODUCT="${DERIVED}/Build/Products/${CONFIG}/MacHub.app"
DIST_DIR="${ROOT}/dist"
DIST_APP="${DIST_DIR}/MacHub.app"
USER_APPS="${HOME}/Applications"
USER_APP="${USER_APPS}/MacHub.app"
DEV_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

export DEVELOPER_DIR="${DEV_DIR}"

echo "Quitting any running MacHub instances…"
pkill -x MacHub 2>/dev/null || true
sleep 0.3

echo "Building MacHub (${CONFIG})…"
xcodebuild \
  -project "${ROOT}/MacHub.xcodeproj" \
  -scheme MacHub \
  -configuration "${CONFIG}" \
  -derivedDataPath "${DERIVED}" \
  CODE_SIGN_IDENTITY="-" \
  CODE_SIGNING_ALLOWED=YES \
  PRODUCT_BUNDLE_IDENTIFIER=com.local.MacHub \
  build

if [[ ! -d "${PRODUCT}" ]]; then
  echo "error: expected app missing: ${PRODUCT}" >&2
  exit 1
fi

mkdir -p "${USER_APPS}" "${DIST_DIR}"
rm -rf "${USER_APP}"
# Remove previous dist app or symlink
rm -rf "${DIST_APP}"

ditto "${PRODUCT}" "${USER_APP}"
# One ad-hoc sign on the canonical copy only (avoid dual mismatched signatures).
codesign --force --deep --sign - --identifier com.local.MacHub "${USER_APP}" >/dev/null

# dist/ points at the same binary identity users should launch.
ln -s "${USER_APP}" "${DIST_APP}"

echo
echo "Canonical app (launch this one):"
echo "  ${USER_APP}"
echo "Project shortcut (symlink):"
echo "  ${DIST_APP} -> ${USER_APP}"
echo
echo "Launch:"
echo "  open -a MacHub"
echo "  open \"${USER_APP}\""
echo
echo "Note: ad-hoc rebuilds change the code signature. After rebuilding, if"
echo "Accessibility breaks: quit MacHub, toggle MacHub off/on in"
echo "System Settings → Privacy & Security → Accessibility, then reopen"
echo "ONLY ${USER_APP}."
