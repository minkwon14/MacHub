#!/usr/bin/env bash
# Print a stable codesign identity to stdout.
# Prefer: MACHUB_CODESIGN_IDENTITY env → project pin file → Apple Development → local cert.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PIN_FILE="${ROOT}/.codesign-identity"
LOCAL_NAME="MacHub Local Code Signing"

list_identities() {
  security find-identity -v -p codesigning 2>/dev/null || true
}

identity_exists() {
  local want="$1"
  list_identities | grep -F "\"${want}\"" >/dev/null
}

pick_apple_development() {
  list_identities | sed -n 's/.*"\(Apple Development:[^"]*\)".*/\1/p' | head -1 || true
}

pick_developer_id() {
  list_identities | sed -n 's/.*"\(Developer ID Application:[^"]*\)".*/\1/p' | head -1 || true
}

ensure_local_cert() {
  if identity_exists "${LOCAL_NAME}"; then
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

  security import "${tmp}/ident.p12" \
    -k "${HOME}/Library/Keychains/login.keychain-db" \
    -P macHub-local \
    -T /usr/bin/codesign \
    -T /usr/bin/security \
    >/dev/null 2>&1 || true

  security set-key-partition-list -S apple-tool:,apple:,codesign: -s \
    -k "" "${HOME}/Library/Keychains/login.keychain-db" >/dev/null 2>&1 || true
}

# 1) Explicit env override
if [[ -n "${MACHUB_CODESIGN_IDENTITY:-}" ]]; then
  if identity_exists "${MACHUB_CODESIGN_IDENTITY}" || [[ "${MACHUB_CODESIGN_IDENTITY}" == "-" ]]; then
    printf '%s\n' "${MACHUB_CODESIGN_IDENTITY}"
    exit 0
  fi
  echo "warning: MACHUB_CODESIGN_IDENTITY not found in keychain: ${MACHUB_CODESIGN_IDENTITY}" >&2
fi

# 2) Pinned identity from a previous successful build (keeps TCC/Gatekeeper stable)
if [[ -f "${PIN_FILE}" ]]; then
  pinned="$(tr -d '\r\n' <"${PIN_FILE}")"
  if [[ -n "${pinned}" ]] && identity_exists "${pinned}"; then
    printf '%s\n' "${pinned}"
    exit 0
  fi
fi

# 3) Dedicated local cert
if identity_exists "${LOCAL_NAME}"; then
  printf '%s\n' "${LOCAL_NAME}"
  exit 0
fi

# 4) Apple Development / Developer ID
dev="$(pick_apple_development)"
if [[ -n "${dev}" ]]; then
  printf '%s\n' "${dev}"
  exit 0
fi
did="$(pick_developer_id)"
if [[ -n "${did}" ]]; then
  printf '%s\n' "${did}"
  exit 0
fi

# 5) Create local cert
echo "No Apple Development identity found — creating “${LOCAL_NAME}”…" >&2
ensure_local_cert
if identity_exists "${LOCAL_NAME}"; then
  printf '%s\n' "${LOCAL_NAME}"
  exit 0
fi

echo "error: could not resolve a codesign identity; falling back to ad-hoc (-)" >&2
printf '%s\n' "-"
