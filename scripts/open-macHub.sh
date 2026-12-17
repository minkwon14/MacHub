#!/usr/bin/env bash
# Only supported launch path for MacHub (keeps Accessibility TCC on one signed binary).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="${HOME}/Applications/MacHub.app"

if [[ ! -d "${APP}" ]] || [[ -L "${APP}" ]]; then
  echo "MacHub not installed as a real app at ${APP}." >&2
  echo "Run: ${ROOT}/scripts/build-app.sh" >&2
  exit 1
fi

echo "Quitting other MacHub instances…"
pkill -x MacHub 2>/dev/null || true
sleep 0.2
if pgrep -x MacHub >/dev/null 2>&1; then
  killall -9 MacHub 2>/dev/null || true
  sleep 0.2
fi

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "${APP}/Contents/Info.plist" 2>/dev/null || echo "?")"
BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "${APP}/Contents/Info.plist" 2>/dev/null || echo "?")"
CDHASH="$(codesign -dv --verbose=4 "${APP}" 2>&1 | sed -n 's/^CDHash=//p' | head -1 || true)"
AUTHORITY="$(codesign -dv --verbose=4 "${APP}" 2>&1 | sed -n 's/^Authority=//p' | head -1 || true)"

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
    # Best-effort: unregister non-canonical copies from Launch Services.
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

# Prefer absolute path so Launch Services does not pick DerivedData / Xcode copies.
open "${APP}"
echo "Launched ${APP}"
echo "Expected: Version ${VERSION}  Build ${BUILD}"
echo "Signature: ${AUTHORITY:-adhoc}  CDHash: ${CDHASH:-unknown}"
echo "Confirm Accessibility for THIS app only, then use this script for every launch."
