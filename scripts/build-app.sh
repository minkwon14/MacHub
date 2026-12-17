#!/usr/bin/env bash
# Build MacHub.app and force-install to the canonical path: ~/Applications/MacHub.app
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
ENTITLEMENTS="${ROOT}/MacHub/MacHub.entitlements"
PIN_FILE="${ROOT}/.codesign-identity"

export DEVELOPER_DIR="${DEV_DIR}"

clear_quarantine() {
  local target="$1"
  # Strip Gatekeeper quarantine / download provenance that triggers “malware” dialogs.
  xattr -cr "${target}" 2>/dev/null || true
  xattr -d com.apple.quarantine "${target}" 2>/dev/null || true
  # Also clear common Finder/download marks on nested contents (xattr -cr should cover this).
  if [[ -d "${target}" ]]; then
    find "${target}" \( -name '._*' -o -name '.DS_Store' \) -delete 2>/dev/null || true
  fi
}

echo "Quitting any running MacHub instances…"
pkill -x MacHub 2>/dev/null || true
sleep 0.4
if pgrep -x MacHub >/dev/null 2>&1; then
  killall -9 MacHub 2>/dev/null || true
  sleep 0.3
fi

# Scripts themselves can carry quarantine if the repo was downloaded.
clear_quarantine "${ROOT}/scripts"

SIGN_IDENTITY="$("${ROOT}/scripts/resolve-codesign-identity.sh")"
echo "Codesign identity: ${SIGN_IDENTITY}"

echo "Building MacHub (${CONFIG})…"
# Build ad-hoc in DerivedData; re-sign the canonical install with a stable identity.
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

PRODUCT_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "${PRODUCT}/Contents/Info.plist")"
PRODUCT_BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "${PRODUCT}/Contents/Info.plist")"
PRODUCT_MD5="$(md5 -q "${PRODUCT}/Contents/MacOS/MacHub")"

echo "Built product: version ${PRODUCT_VERSION} build ${PRODUCT_BUILD}"
echo "  ${PRODUCT}"
echo "  md5 ${PRODUCT_MD5}"

mkdir -p "${USER_APPS}" "${DIST_DIR}"

if [[ -L "${USER_APP}" ]]; then
  echo "Removing stale symlink at ${USER_APP}"
  rm -f "${USER_APP}"
fi
rm -rf "${USER_APP}"
if [[ -L "${DIST_APP}" ]] || [[ -e "${DIST_APP}" ]]; then
  rm -rf "${DIST_APP}"
fi

# Copy without extending attributes that mark the app as downloaded.
ditto --norsrc --noextattr --noqtn "${PRODUCT}" "${USER_APP}" 2>/dev/null \
  || ditto "${PRODUCT}" "${USER_APP}"

clear_quarantine "${USER_APP}"

# Re-sign only the canonical copy with a stable identity.
if [[ "${SIGN_IDENTITY}" == "-" ]]; then
  codesign --force --deep --sign - --identifier com.local.MacHub "${USER_APP}"
  echo "WARNING: ad-hoc signature — Gatekeeper/Accessibility will be noisy." >&2
else
  # Deep sign: nested first is handled by --deep. Keep hardened runtime for consistency with Xcode.
  codesign --force --deep \
    --sign "${SIGN_IDENTITY}" \
    --identifier com.local.MacHub \
    --entitlements "${ENTITLEMENTS}" \
    --options runtime \
    --timestamp=none \
    "${USER_APP}"
fi

clear_quarantine "${USER_APP}"

codesign --verify --deep --strict "${USER_APP}"
SIGN_INFO="$(codesign -dv --verbose=4 "${USER_APP}" 2>&1 || true)"
CDHASH="$(printf '%s\n' "${SIGN_INFO}" | sed -n 's/^CDHash=//p' | head -1)"
AUTHORITY="$(printf '%s\n' "${SIGN_INFO}" | sed -n 's/^Authority=//p' | head -1)"
TEAM="$(printf '%s\n' "${SIGN_INFO}" | sed -n 's/^TeamIdentifier=//p' | head -1)"
SIGNATURE_LINE="$(printf '%s\n' "${SIGN_INFO}" | sed -n 's/^Signature=//p' | head -1)"

if [[ "${SIGN_IDENTITY}" != "-" ]]; then
  if [[ "${SIGNATURE_LINE}" == "adhoc" ]] || [[ -z "${AUTHORITY}" ]]; then
    echo "error: expected Developer signature but got Signature=${SIGNATURE_LINE:-?} Authority=${AUTHORITY:-none}" >&2
    echo "${SIGN_INFO}" >&2
    exit 1
  fi
  # Pin identity so rebuilds keep the same cert (TCC + Gatekeeper stability).
  printf '%s\n' "${SIGN_IDENTITY}" >"${PIN_FILE}"
fi

# Refresh Launch Services for the canonical path only.
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
  -f "${USER_APP}" >/dev/null 2>&1 || true

ln -sfn "${USER_APP}" "${DIST_APP}"
clear_quarantine "${DIST_DIR}"

INSTALLED_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "${USER_APP}/Contents/Info.plist")"
INSTALLED_BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "${USER_APP}/Contents/Info.plist")"
INSTALLED_MD5="$(md5 -q "${USER_APP}/Contents/MacOS/MacHub")"
GIT_SHA="$(git -C "${ROOT}" rev-parse --short HEAD 2>/dev/null || echo unknown)"

if [[ "${INSTALLED_VERSION}" != "${PRODUCT_VERSION}" ]] || [[ "${INSTALLED_BUILD}" != "${PRODUCT_BUILD}" ]]; then
  echo "error: installed version/build mismatch after ditto" >&2
  exit 1
fi

if [[ ! -d "${USER_APP}" ]] || [[ -L "${USER_APP}" ]]; then
  echo "error: ${USER_APP} must be a real app bundle directory, not a symlink" >&2
  exit 1
fi

echo
echo "Installed (canonical — launch ONLY via open-macHub.sh):"
echo "  ${USER_APP}"
echo "  version ${INSTALLED_VERSION}  build ${INSTALLED_BUILD}  git ${GIT_SHA}"
echo "  md5 ${INSTALLED_MD5}"
echo "  identity: ${SIGN_IDENTITY}"
echo "  authority: ${AUTHORITY:-adhoc}"
echo "  team: ${TEAM:-none}"
echo "  CDHash: ${CDHASH:-unknown}"
echo "  quarantine: cleared (xattr -cr)"
echo "Project shortcut (symlink):"
echo "  ${DIST_APP} -> $(readlink "${DIST_APP}")"
echo
echo "Launch:"
echo "  \"${ROOT}/scripts/open-macHub.sh\""
echo
echo "Gatekeeper: local Apple Development builds are NOT notarized (not required)."
echo "If macOS still warns: xattr -cr \"${USER_APP}\" && open \"${USER_APP}\""
echo "Or right-click → Open once. Then enable Accessibility for this app only."
