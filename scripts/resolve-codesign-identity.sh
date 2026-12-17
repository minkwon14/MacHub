#!/usr/bin/env bash
# Print a stable codesign identity to stdout (prefer Apple Development / MacHub Local).
# Used by build-app.sh so Accessibility TCC is not reset by a new ad-hoc CDHash every build.
set -euo pipefail

LOCAL_NAME="MacHub Local Code Signing"

pick_existing() {
  # Prefer a dedicated local cert if present.
  if security find-identity -v -p codesigning 2>/dev/null | grep -F "\"${LOCAL_NAME}\"" >/dev/null; then
    printf '%s\n' "${LOCAL_NAME}"
    return 0
  fi
  # Then any Apple Development identity (stable Team ID across rebuilds).
  local dev
  dev="$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\(Apple Development:[^"]*\)".*/\1/p' | head -1 || true)"
  if [[ -n "${dev}" ]]; then
    printf '%s\n' "${dev}"
    return 0
  fi
  # Developer ID Application if present.
  local did
  did="$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\(Developer ID Application:[^"]*\)".*/\1/p' | head -1 || true)"
  if [[ -n "${did}" ]]; then
    printf '%s\n' "${did}"
    return 0
  fi
  return 1
}

ensure_local_cert() {
  if security find-identity -v -p codesigning 2>/dev/null | grep -F "\"${LOCAL_NAME}\"" >/dev/null; then
    return 0
  fi

  local tmp
  tmp="$(mktemp -d /tmp/macHub-codesign.XXXXXX)"
  trap 'rm -rf "${tmp}"' RETURN

  openssl genrsa -out "${tmp}/key.pem" 2048 >/dev/null 2>&1
  openssl req -new -key "${tmp}/key.pem" -out "${tmp}/req.csr" \
    -subj "/CN=${LOCAL_NAME}/O=MacHub Local/C=US" >/dev/null 2>&1
  cat >"${tmp}/ext.cnf" <<'EOF'
basicConstraints=CA:FALSE
keyUsage=digitalSignature
extendedKeyUsage=codeSigning
EOF
  openssl x509 -req -days 3650 -in "${tmp}/req.csr" -signkey "${tmp}/key.pem" \
    -out "${tmp}/cert.pem" -extfile "${tmp}/ext.cnf" >/dev/null 2>&1
  openssl pkcs12 -export -out "${tmp}/ident.p12" -inkey "${tmp}/key.pem" -in "${tmp}/cert.pem" \
    -passout pass:macHub-local >/dev/null 2>&1

  # Import for codesign use; ignore "already exists".
  security import "${tmp}/ident.p12" \
    -k "${HOME}/Library/Keychains/login.keychain-db" \
    -P macHub-local \
    -T /usr/bin/codesign \
    -T /usr/bin/security \
    >/dev/null 2>&1 || true

  # Allow codesign without GUI keychain prompt when possible.
  security set-key-partition-list -S apple-tool:,apple:,codesign: -s \
    -k "" "${HOME}/Library/Keychains/login.keychain-db" >/dev/null 2>&1 || true
}

if pick_existing; then
  exit 0
fi

echo "No Apple Development identity found — creating “${LOCAL_NAME}”…" >&2
ensure_local_cert
if pick_existing; then
  exit 0
fi

echo "error: could not resolve a codesign identity; falling back to ad-hoc (-)" >&2
printf '%s\n' "-"
