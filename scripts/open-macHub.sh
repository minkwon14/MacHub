#!/usr/bin/env bash
# Only supported launch path for MacHub (keeps Accessibility TCC on one signed binary).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="${HOME}/Applications/MacHub.app"

clear_quarantine() {
  local target="$1"
  xattr -cr "${target}" 2>/dev/null || true
  xattr -d com.apple.quarantine "${target}" 2>/dev/null || true
}

clear_quarantine "${ROOT}/scripts"

if [[ ! -d "${APP}" ]] || [[ -L "${APP}" ]]; then
  echo "MacHub not installed as a real app at ${APP}." >&2
  echo "Run: ${ROOT}/scripts/build-app.sh" >&2
  exit 1
fi

echo "Clearing Gatekeeper quarantine on ${APP}…"
clear_quarantine "${APP}"

echo "Quitting other MacHub instances…"
pkill -x MacHub 2>/dev/null || true
sleep 0.2
if pgrep -x MacHub >/dev/null 2>&1; then
  killall -9 MacHub 2>/dev/null || true
  sleep 0.2
fi

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "${APP}/Contents/Info.plist" 2>/dev/null || echo "?")"
BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "${APP}/Contents/Info.plist" 2>/dev/null || echo "?")"
SIGN_INFO="$(codesign -dv --verbose=4 "${APP}" 2>&1 || true)"
CDHASH="$(printf '%s\n' "${SIGN_INFO}" | sed -n 's/^CDHash=//p' | head -1)"
AUTHORITY="$(printf '%s\n' "${SIGN_INFO}" | sed -n 's/^Authority=//p' | head -1)"
SIGNATURE_LINE="$(printf '%s\n' "${SIGN_INFO}" | sed -n 's/^Signature=//p' | head -1)"

if [[ "${SIGNATURE_LINE}" == "adhoc" ]]; then
  echo "WARNING: app is ad-hoc signed. Rebuild with ./scripts/build-app.sh so Apple Development signing sticks." >&2
fi

echo "Scanning for duplicate MacHub.app installs…"
# shellcheck disable=SC2207
DUPES=( $(mdfind "kMDItemCFBundleIdentifier == 'com.local.MacHub'" 2>/dev/null || true) )
EXTRA=0
for path in "${DUPES[@]+"${DUPES[@]}"}"; do
  [[ -z "${path}" ]] && continue
  resolved="$(python3 -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' "${path}" 2>/dev/null || echo "${path}")"
  canon="$(python3 -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' "${APP}")"
  if [[ "${resolved}" != "${canon}" ]]; then
    EXTRA=$((EXTRA + 1))
    echo "  duplicate: ${path}"
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
      -u "${path}" >/dev/null 2>&1 || true
  fi
done

if [[ "${EXTRA}" -gt 0 ]]; then
  echo
  echo "WARNING: ${EXTRA} other MacHub install(s) found."
  echo "Remove stale rows in System Settings → Privacy & Security → Accessibility"
  echo "(and Device Control / Input Monitoring if listed), keep only ${APP}."
  echo
fi

# Absolute path + no quarantine so Gatekeeper does not treat it as downloaded malware.
open "${APP}"
echo "Launched ${APP}"
echo "Expected: Version ${VERSION}  Build ${BUILD}"
echo "Signature: ${AUTHORITY:-adhoc}  CDHash: ${CDHASH:-unknown}"
echo
echo "If macOS still shows a malware warning, run:"
echo "  xattr -cr \"${APP}\""
echo "  open \"${APP}\""
echo "Notarization is not required for this local Apple Development build."
