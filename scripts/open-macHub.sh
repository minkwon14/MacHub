#!/usr/bin/env bash
# Always launch the canonical MacHub (avoids mismatched TCC entries).
set -euo pipefail
APP="${HOME}/Applications/MacHub.app"
if [[ ! -d "${APP}" ]]; then
  echo "MacHub not installed at ${APP}. Run: $(dirname "$0")/build-app.sh" >&2
  exit 1
fi
# Prefer a single instance from the canonical path.
pkill -x MacHub 2>/dev/null || true
sleep 0.2
open "${APP}"
echo "Launched ${APP}"
