#!/usr/bin/env bash
# Always launch the canonical MacHub (avoids mismatched TCC entries / stale Xcode builds).
set -euo pipefail
APP="${HOME}/Applications/MacHub.app"
if [[ ! -d "${APP}" ]] || [[ -L "${APP}" ]]; then
  echo "MacHub not installed as a real app at ${APP}. Run: $(dirname "$0")/build-app.sh" >&2
  exit 1
fi
# Prefer a single instance from the canonical path.
pkill -x MacHub 2>/dev/null || true
sleep 0.2
if pgrep -x MacHub >/dev/null 2>&1; then
  killall -9 MacHub 2>/dev/null || true
  sleep 0.2
fi
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "${APP}/Contents/Info.plist" 2>/dev/null || echo "?")"
BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "${APP}/Contents/Info.plist" 2>/dev/null || echo "?")"
# Open by absolute path so Launch Services does not pick another MacHub.app.
open "${APP}"
echo "Launched ${APP}"
echo "Expected in Settings → About: Version ${VERSION}  Build ${BUILD}"
