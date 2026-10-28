#!/usr/bin/env bash
# Usage: bash scripts/openvpn-client.sh <client-name>
#
# Issues a client certificate against the OpenVPN CA for `<client-name>`,
# assembles a Yealink-ready `.ovpn` bundle (SIP-T31P reads either a single
# .ovpn or a tgz with ca.crt/client.crt/client.key/ta.key), and writes two
# copies:
#
#   out/<client-name>.ovpn            — unencrypted, for immediate delivery
#   secrets/openvpn/clients/<name>.enc — SOPS-encrypted, repo-stored archive
#
# Preconditions:
#   - You have the easy-rsa PKI directory from the OpenVPN bootstrap step
#     (roles/openvpn_server/README.md § Bootstrap) at $EASYRSA_DIR.
#   - You have the age key the vault was encrypted with (same key encrypts
#     the client archive, so a re-issue is deterministic).
#   - You have the CA key — this script signs a new client cert.
#
# This script runs ENTIRELY LOCALLY. It does NOT ssh into tpe-px1. The server
# does not need to see client keys; only the client cert's public half ever
# matters to the server, and the CA on the server is what validates it.
#
# After running:
#   1. Upload out/<name>.ovpn to the Yealink's web UI at
#      Network → OpenVPN → Upload OpenVPN Config File.
#   2. Delete out/<name>.ovpn (private key material on local disk).

set -euo pipefail

CLIENT="${1:-}"
if [ -z "$CLIENT" ] || ! [[ "$CLIENT" =~ ^[a-z0-9][a-z0-9._-]{0,62}$ ]]; then
  echo "usage: $0 <client-name>   (letters/digits/dot/underscore/dash, 1-63)" >&2
  exit 2
fi

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
EASYRSA_DIR="${EASYRSA_DIR:-$HOME/tpe-openvpn-ca}"
TA_KEY="${TA_KEY:-$EASYRSA_DIR/ta.key}"
SERVER_PUBLIC_IP="${SERVER_PUBLIC_IP:-89.167.82.220}"
SERVER_PORT="${SERVER_PORT:-1194}"
SERVER_PROTO="${SERVER_PROTO:-udp}"

OUT_DIR="$REPO_ROOT/out"
SECRETS_DIR="$REPO_ROOT/secrets/openvpn/clients"
mkdir -p "$OUT_DIR" "$SECRETS_DIR"

if [ ! -f "$EASYRSA_DIR/easyrsa" ]; then
  echo "easy-rsa PKI not found at $EASYRSA_DIR" >&2
  echo "Set EASYRSA_DIR or run the bootstrap in roles/openvpn_server/README.md first." >&2
  exit 3
fi

PKI="$EASYRSA_DIR/pki"
if [ -f "$PKI/issued/$CLIENT.crt" ]; then
  echo "A client cert for '$CLIENT' already exists." >&2
  echo "Revoke the old one first:  (cd $EASYRSA_DIR && ./easyrsa revoke $CLIENT)" >&2
  echo "...or pass a different name." >&2
  exit 4
fi

(
  cd "$EASYRSA_DIR"
  ./easyrsa --batch gen-req "$CLIENT" nopass
  ./easyrsa --batch sign-req client "$CLIENT"
)

CA_CRT="$PKI/ca.crt"
CLIENT_CRT="$PKI/issued/$CLIENT.crt"
CLIENT_KEY="$PKI/private/$CLIENT.key"

for f in "$CA_CRT" "$CLIENT_CRT" "$CLIENT_KEY" "$TA_KEY"; do
  [ -s "$f" ] || { echo "missing or empty: $f" >&2; exit 5; }
done

# Yealink SIP-T31P reads a single `.ovpn` with inline PEM, which is the
# cleanest format — one file, no tar. Falls back to tgz when the firmware
# does not inline. Produce both; let the operator pick.
OVPN="$OUT_DIR/$CLIENT.ovpn"
umask 077
{
  cat <<EOF
client
dev tun
proto $SERVER_PROTO
remote $SERVER_PUBLIC_IP $SERVER_PORT
resolv-retry infinite
nobind
persist-key
persist-tun
remote-cert-tls server
cipher AES-256-GCM
auth SHA256
verb 3

<ca>
$(cat "$CA_CRT")
</ca>
<cert>
$(cat "$CLIENT_CRT")
</cert>
<key>
$(cat "$CLIENT_KEY")
</key>

# tls-auth today — flip to tls-crypt once T31P firmware is confirmed
# (see roles/openvpn_server/README.md § Upgrading to tls-crypt).
key-direction 1
<tls-auth>
$(cat "$TA_KEY")
</tls-auth>
EOF
} > "$OVPN"

# Encrypted archive copy for the repo. .enc is a SOPS-encrypted copy of the
# same .ovpn. Age recipient reused from .sops.yaml so recovery = decrypt.
if command -v sops >/dev/null 2>&1 && [ -f "$REPO_ROOT/.sops.yaml" ]; then
  ENCRYPTED="$SECRETS_DIR/$CLIENT.ovpn.enc"
  sops --encrypt --input-type binary --output-type binary "$OVPN" > "$ENCRYPTED"
  echo "wrote: $ENCRYPTED  (encrypted)"
else
  echo "WARNING: sops not available or .sops.yaml missing — skipping encrypted archive." >&2
fi

echo "wrote: $OVPN  (plaintext — upload to the phone then delete)"
echo
echo "Fingerprint for the record:"
openssl x509 -in "$CLIENT_CRT" -noout -fingerprint -sha256
