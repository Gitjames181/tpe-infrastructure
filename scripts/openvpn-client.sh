#!/usr/bin/env bash
# Usage: bash scripts/openvpn-client.sh <client-name> [<output-dir>]
#
# Issues a client certificate against the OpenVPN CA for `<client-name>`,
# assembles the archive format Yealink firmware expects, and writes it to
# `<output-dir>` (default: $HOME/tpe-openvpn-clients, OUTSIDE the repo).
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
# vpn.cnf must reference `ca /yealink/config/openvpn/keys/ca.crt` etc. —
# the firmware extracts the tar into that path and resolves relative paths
# against the firmware's install dir, not the tar root. See
# /yealink/config/openvpn/keys/ in Yealink's documentation.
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

CLIENT="${1:-}"
OUT_DIR="${2:-${TPE_OPENVPN_CLIENT_OUT:-$HOME/tpe-openvpn-clients}}"

if [ -z "$CLIENT" ] || ! [[ "$CLIENT" =~ ^[a-z0-9][a-z0-9._-]{0,62}$ ]]; then
  echo "usage: $0 <client-name> [<output-dir>]" >&2
  echo "       <client-name> is letters/digits/dot/underscore/dash, 1-63" >&2
  exit 2
fi

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
case "$OUT_DIR" in
  "$REPO_ROOT"|"$REPO_ROOT"/*)
    echo "refusing to write bundle under the repo: $OUT_DIR" >&2
    echo "bundles contain client private keys; keep them off Git." >&2
    exit 2
    ;;
esac

EASYRSA_DIR="${EASYRSA_DIR:-$HOME/tpe-openvpn-ca}"
TA_KEY="${TA_KEY:-$EASYRSA_DIR/ta.key}"
SERVER_PUBLIC_IP="${SERVER_PUBLIC_IP:-89.167.82.220}"
SERVER_PORT="${SERVER_PORT:-1194}"
SERVER_PROTO="${SERVER_PROTO:-udp}"

mkdir -p "$OUT_DIR"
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
# Extracted by firmware into /yealink/config/openvpn/, so key paths
# resolve against the install dir, not the archive root.

client
dev tun
proto $SERVER_PROTO
remote $SERVER_PUBLIC_IP $SERVER_PORT
resolv-retry infinite
nobind
persist-key
persist-tun

ca   /yealink/config/openvpn/keys/ca.crt
cert /yealink/config/openvpn/keys/client.crt
key  /yealink/config/openvpn/keys/client.key

remote-cert-tls server

# Static-key control-channel auth. tls-crypt is NOT enabled — if the
# installed firmware is confirmed by Yealink documentation to accept
# the tls-crypt directive, swap this line and re-generate.
tls-auth /yealink/config/openvpn/keys/ta.key 1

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
echo "Upload at the phone's web UI → Network → OpenVPN → Upload OpenVPN"
echo "Config Archive. Then delete this file:"
echo "  rm $BUNDLE"
