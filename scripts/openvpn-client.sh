#!/usr/bin/env bash
# Usage:
#   bash scripts/openvpn-client.sh issue <client-name> [<output-dir>]
#   bash scripts/openvpn-client.sh revoke <client-name>
#   bash scripts/openvpn-client.sh refresh-crl        # regen + reload to vault
#
# Backwards compat: `bash scripts/openvpn-client.sh <name>` behaves as `issue`.
#
# `issue` signs a client cert against the OpenVPN CA, assembles the archive
# Yealink firmware expects, and writes it to `<output-dir>` (default
# $HOME/tpe-openvpn-clients, OUTSIDE the repo).
#
# `revoke` revokes a previously-issued cert, regenerates the CRL, and
# re-loads it into vars/vault.yml via `sops set`. After revoke, run
# `ansible-playbook ... --tags openvpn` to push the CRL to the server
# (OpenVPN re-reads it on every connection so no restart is needed, but
# the role's `Restart openvpn server` handler will fire anyway on CRL
# change for consistency).
#
# `refresh-crl` regenerates the CRL (expiry is default 180 days) and
# re-loads it to vault — run this operationally every ~5 months before
# the "Next Update" field in the current CRL passes; OpenVPN rejects
# ALL new connections against an expired CRL.
#
# Yealink firmware does not accept a bare `.ovpn`. It accepts a tar archive
# with this exact layout (confirmed by Yealink's own
# "Configuring OpenVPN Feature on Yealink IP Phones" tech note):
#
#   openvpn.tar
#   ├── vpn.cnf              # the config, NOT named client.ovpn
#   └── keys/
#       ├── ca.crt
#       ├── client.crt
#       ├── client.key
#       └── ta.key           # when tls-auth is in use
#
# vpn.cnf must reference `ca /config/openvpn/keys/ca.crt` etc. —
# the firmware extracts the tar into that path and resolves relative paths
# against the firmware's install dir, not the tar root. See
# /config/openvpn/keys/ in Yealink's documentation.
#
# Directives chosen conservatively (no model-version claim):
#   proto udp, cipher AES-256-CBC, auth SHA256, tls-auth key-direction 1,
#   remote-cert-tls server, no comp-lzo (deprecated upstream, server-side
#   mismatch would silently drop packets).
#
# The bundle is NOT written anywhere inside this repo and no copy is
# SOPS-committed. Private-key material lives on the operator workstation
# and is uploaded to the phone over HTTPS, then deleted. The CA private
# key is NOT shipped in the bundle and is never deployed to tpe-px1.
#
# Preconditions:
#   - EASYRSA_DIR (default $HOME/tpe-openvpn-ca) holds the operator-side
#     easy-rsa PKI from the role's bootstrap. CA private key stays here.
#   - TA_KEY (default $EASYRSA_DIR/ta.key) is the OpenVPN static key.
#   - SERVER_PUBLIC_IP + SERVER_PORT + SERVER_PROTO (defaults match the
#     role's defaults).

set -euo pipefail

# Subcommand dispatch. For back-compat the first positional arg can be
# either a subcommand or a client name — `<name>` without a subcommand is
# treated as `issue <name>`.
case "${1:-}" in
  issue|revoke|refresh-crl) MODE="$1"; shift ;;
  '') echo "usage: $0 {issue|revoke|refresh-crl} ..." >&2; exit 2 ;;
  *) MODE="issue" ;;
esac

CLIENT="${1:-}"
OUT_DIR="${2:-${TPE_OPENVPN_CLIENT_OUT:-$HOME/tpe-openvpn-clients}}"

if [ "$MODE" != "refresh-crl" ]; then
  if [ -z "$CLIENT" ] || ! [[ "$CLIENT" =~ ^[a-z0-9][a-z0-9._-]{0,62}$ ]]; then
    echo "usage: $0 {issue|revoke} <client-name> [<output-dir>]" >&2
    echo "       <client-name> is letters/digits/dot/underscore/dash, 1-63" >&2
    exit 2
  fi
fi

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
if [ "$MODE" = "issue" ]; then
  case "$OUT_DIR" in
    "$REPO_ROOT"|"$REPO_ROOT"/*)
      echo "refusing to write bundle under the repo: $OUT_DIR" >&2
      echo "bundles contain client private keys; keep them off Git." >&2
      exit 2
      ;;
  esac
fi

EASYRSA_DIR="${EASYRSA_DIR:-$HOME/tpe-openvpn-ca}"
TA_KEY="${TA_KEY:-$EASYRSA_DIR/ta.key}"
SERVER_PUBLIC_IP="${SERVER_PUBLIC_IP:-89.167.82.220}"
SERVER_PORT="${SERVER_PORT:-1194}"
SERVER_PROTO="${SERVER_PROTO:-udp}"

if [ "$MODE" = "issue" ]; then
  mkdir -p "$OUT_DIR"
fi
umask 077

PKI="$EASYRSA_DIR/pki"
if [ ! -f "$PKI/ca.crt" ] || [ ! -f "$PKI/private/ca.key" ]; then
  echo "easy-rsa CA not found under $EASYRSA_DIR/pki/" >&2
  echo "Expected files: ca.crt and private/ca.key." >&2
  echo "Run the bootstrap in roles/openvpn_server/README.md § Bootstrap first." >&2
  exit 3
fi
if ! command -v easyrsa >/dev/null 2>&1; then
  echo "easyrsa not on \$PATH. Install it (brew install easy-rsa / apt install easy-rsa)." >&2
  exit 3
fi

# -----------------------------------------------------------------------------
# refresh-crl and revoke flows exit before reaching the issue flow below.
# -----------------------------------------------------------------------------

refresh_crl_in_vault() {
  easyrsa --pki-dir="$PKI" --vars="$EASYRSA_DIR/vars" --batch gen-crl >/dev/null
  if ! command -v sops >/dev/null 2>&1; then
    echo "sops not on \$PATH — install sops or set the CRL manually." >&2
    echo "CRL regenerated at $PKI/crl.pem." >&2
    exit 5
  fi
  if [ ! -f "$REPO_ROOT/ansible/vars/vault.yml" ]; then
    echo "ansible/vars/vault.yml not found at $REPO_ROOT" >&2
    exit 5
  fi
  if ! command -v jq >/dev/null 2>&1; then
    echo "jq not on \$PATH — install jq (brew install jq / apt install jq)." >&2
    exit 5
  fi
  CRL_PEM="$(cat "$PKI/crl.pem")"
  sops set "$REPO_ROOT/ansible/vars/vault.yml" \
    '["vault_openvpn_crl_pem"]' "$(printf '%s' "$CRL_PEM" | jq -Rs .)"
  # Human-visible expiry — the operator should see this and plan the next
  # refresh. Rotate before this date OR all new connections stop.
  echo "CRL regenerated. Next Update:"
  openssl crl -in "$PKI/crl.pem" -noout -nextupdate
  echo
  echo "Push: ansible-playbook ... --tags openvpn"
}

if [ "$MODE" = "refresh-crl" ]; then
  refresh_crl_in_vault
  exit 0
fi

if [ "$MODE" = "revoke" ]; then
  if [ ! -f "$PKI/issued/$CLIENT.crt" ]; then
    echo "no issued cert for '$CLIENT' — nothing to revoke." >&2
    exit 4
  fi
  easyrsa --pki-dir="$PKI" --vars="$EASYRSA_DIR/vars" --batch revoke "$CLIENT"
  refresh_crl_in_vault
  echo
  echo "Revoked '$CLIENT'. Push the updated CRL to the server:"
  echo "  ansible-playbook ... --tags openvpn"
  exit 0
fi

# -----------------------------------------------------------------------------
# issue flow continues below.
# -----------------------------------------------------------------------------
if [ -f "$PKI/issued/$CLIENT.crt" ]; then
  echo "A client cert for '$CLIENT' already exists." >&2
  echo "Revoke the old one first:  (cd $EASYRSA_DIR && easyrsa --pki-dir=$EASYRSA_DIR/pki --vars=$EASYRSA_DIR/vars revoke $CLIENT)" >&2
  echo "...or pass a different name." >&2
  exit 4
fi

(
  cd "$EASYRSA_DIR"
  easyrsa --pki-dir="$PKI" --vars="$EASYRSA_DIR/vars" --batch gen-req "$CLIENT" nopass
  easyrsa --pki-dir="$PKI" --vars="$EASYRSA_DIR/vars" --batch sign-req client "$CLIENT"
)

CA_CRT="$PKI/ca.crt"
CLIENT_CRT="$PKI/issued/$CLIENT.crt"
CLIENT_KEY="$PKI/private/$CLIENT.key"

for f in "$CA_CRT" "$CLIENT_CRT" "$CLIENT_KEY" "$TA_KEY"; do
  [ -s "$f" ] || { echo "missing or empty: $f" >&2; exit 5; }
done

STAGE="$(mktemp -d -t tpe-openvpn-client.XXXXXXXX)"
trap 'rm -rf "$STAGE"' EXIT

mkdir -p "$STAGE/keys"
# File names are what Yealink's firmware looks for by convention.
# Yealink's cert extensions are x509-serialized by OpenVPN at parse time,
# so .crt vs .pem is immaterial — we use .crt to match Yealink's docs.
cp "$CA_CRT"     "$STAGE/keys/ca.crt"
cp "$CLIENT_CRT" "$STAGE/keys/client.crt"
cp "$CLIENT_KEY" "$STAGE/keys/client.key"
cp "$TA_KEY"     "$STAGE/keys/ta.key"
chmod 600 "$STAGE/keys/client.key" "$STAGE/keys/ta.key"
chmod 644 "$STAGE/keys/ca.crt" "$STAGE/keys/client.crt"

cat > "$STAGE/vpn.cnf" <<EOF
# vpn.cnf for Yealink SIP-T31P — issued $(date -u +%FT%TZ) for client '$CLIENT'.
# Key paths below are absolute, matching the LauncestonIT/OpenVPN-Yealink-Tar-Builder
# convention. If this firmware extracts the archive to a different location
# the OpenVPN client logs "cannot load certificate file …/ca.crt" — the fix
# is to re-issue with bare basenames in the ca/cert/key lines and retest.
# See support/RUNBOOK.md § Provisioning a remote SIP endpoint, step 4.

client
dev tun
proto $SERVER_PROTO
remote $SERVER_PUBLIC_IP $SERVER_PORT
resolv-retry infinite
nobind
persist-key
persist-tun

ca   /config/openvpn/keys/ca.crt
cert /config/openvpn/keys/client.crt
key  /config/openvpn/keys/client.key

remote-cert-tls server

# Static-key control-channel auth. tls-crypt is NOT enabled — if the
# installed firmware is confirmed by Yealink documentation to accept
# the tls-crypt directive, swap this line and re-generate.
tls-auth /config/openvpn/keys/ta.key 1

# Transport ciphers — conservative choices with the broadest firmware
# coverage. GCM / AEAD may or may not be supported; CBC+SHA256 is.
cipher AES-256-CBC
auth   SHA256

# No comp-lzo — deprecated in OpenVPN 2.5 and the server does not negotiate
# it. Enabling it client-side without the server agreeing silently drops
# packets.

verb 3
EOF
chmod 644 "$STAGE/vpn.cnf"

# Build the tar. GNU tar supports --sort / --owner / --mtime for reproducible
# output; BSD tar (macOS default) does not. Use GNU tar when available —
# `gtar` on macOS via `brew install gnu-tar`, system tar on Linux — and
# otherwise fall back to a plain tar.
BUNDLE="$OUT_DIR/${CLIENT}-openvpn.tar"
if command -v gtar >/dev/null 2>&1; then TAR=gtar; else TAR=tar; fi
if "$TAR" --help 2>&1 | grep -q -- '--sort'; then
  "$TAR" -C "$STAGE" --sort=name --owner=0 --group=0 --numeric-owner \
    --mtime=@0 -cf "$BUNDLE" vpn.cnf keys/
else
  "$TAR" -C "$STAGE" -cf "$BUNDLE" vpn.cnf keys/
fi

chmod 600 "$BUNDLE"

echo
echo "wrote: $BUNDLE"
echo "       size:        $(stat -f %z "$BUNDLE" 2>/dev/null || stat -c %s "$BUNDLE") bytes"
echo "       SHA256:      $(openssl dgst -sha256 "$BUNDLE" | awk '{print $NF}')"
echo "       client cert: $(openssl x509 -in "$CLIENT_CRT" -noout -fingerprint -sha256 | awk -F= '{print $NF}')"
echo
echo "Upload at the phone's web UI. The menu label varies by Yealink firmware"
echo "— Network → Advanced → VPN or Features → VPN are the usual locations"
echo "for the T3-series; check the installed firmware's documentation. Then"
echo "delete this file:"
echo "  rm $BUNDLE"
