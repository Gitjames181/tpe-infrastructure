# openvpn_server

OpenVPN server for authenticated remote SIP endpoints, applied to
`groups['control']` (`tpe-px1`). Narrowly scoped: clients land on
`10.9.0.0/24` and the role installs an `OPENVPN-SIP-FILTER` iptables chain at
FORWARD position 1 that limits them to the FusionPBX SIP + RTP ports on
`100.64.0.2`.

See [`CONSTITUTION.md` Article 6 amendment 2026-10-29](../../../../CONSTITUTION.md#article-6--nginx-is-the-only-ingress-and-the-public-surface-is-a-closed-set)
for the policy this implements.

## What runs on the host

| Thing | Where |
|---|---|
| `openvpn` server | `openvpn-server@tpe.service` |
| Server config | `/etc/openvpn/server/tpe.conf` |
| PKI | `/etc/openvpn/pki-tpe/` (ca.crt, server.crt, server.key, dh.pem, ta.key) |
| Filter script | `/usr/local/sbin/openvpn-sip-filter` |
| Filter unit | `openvpn-sip-filter.service` |
| Status file | `/var/log/openvpn/tpe-status.log` |
| Log file | `/var/log/openvpn/tpe.log` |
| Management | `127.0.0.1:7505` (loopback only) |

## Bootstrap — generating PKI the first time

The role **refuses to start** without CA material in SOPS. This is deliberate:
if we fell back to generating on the host, a host rebuild would silently rotate
the CA and invalidate every client bundle without warning. Generate once,
store in SOPS, redeploy forever.

Run these on a trusted workstation, **not** on `tpe-px1`:

```bash
# 1. Scratch directory for easy-rsa
mkdir -p ~/tpe-openvpn-ca && cd ~/tpe-openvpn-ca
apt install easy-rsa          # or brew install easy-rsa
cp -r /usr/share/easy-rsa/* .  # or `make-cadir`

# 2. vars file
cat > vars <<'EOF'
set_var EASYRSA_REQ_COUNTRY     "US"
set_var EASYRSA_REQ_PROVINCE    "TPE"
set_var EASYRSA_REQ_CITY        "TPE"
set_var EASYRSA_REQ_ORG         "Thrilling Pursuit Enterprises"
set_var EASYRSA_REQ_OU          "TPE PBX Remote"
set_var EASYRSA_REQ_EMAIL       "ops@thrillingpursuit.org"
set_var EASYRSA_KEY_SIZE        2048
set_var EASYRSA_CA_EXPIRE       3650
set_var EASYRSA_CERT_EXPIRE     1095
EOF

# 3. PKI
./easyrsa init-pki
./easyrsa --batch build-ca nopass
./easyrsa --batch gen-req server nopass
./easyrsa --batch sign-req server server
./easyrsa gen-dh
openvpn --genkey secret ta.key

# 4. Load into SOPS. Values are PEM strings; preserve newlines with `|`.
cat <<EOF | sops ansible/vars/vault.yml
# ... existing vault contents ...
vault_openvpn_ca_cert: |
$(sed 's/^/  /' pki/ca.crt)
vault_openvpn_server_cert: |
$(sed 's/^/  /' pki/issued/server.crt)
vault_openvpn_server_key: |
$(sed 's/^/  /' pki/private/server.key)
vault_openvpn_dh_params: |
$(sed 's/^/  /' pki/dh.pem)
vault_openvpn_tls_auth_key: |
$(sed 's/^/  /' ta.key)
EOF
```

Keep the easy-rsa PKI directory — client bundles are signed from it.
Encrypt it to the same age key as the vault and store beside the vault, not
alongside the role.

## Issuing a client

Use `scripts/openvpn-client.sh <name>` from the repo root. It performs the
easy-rsa client-cert step, assembles the Yealink-ready bundle, and
SOPS-encrypts a copy under `secrets/openvpn/clients/`.

## Upgrading to `tls-crypt`

The server defaults to `tls-auth` (universally supported, HMAC-signs the
control channel). `tls-crypt` additionally **encrypts** the control channel so
unauthenticated probes see noise rather than an OpenVPN handshake. It requires
the client to carry OpenVPN >= 2.4 with OpenSSL >= 1.1.

To upgrade:

1. Confirm the installed firmware on every connected phone. For a Yealink T31P
   the OpenVPN version appears in **Status → OpenVPN → Package Information**
   via the web UI; firmwares 85.84.0.x and later are OpenSSL-1.1-era and
   support tls-crypt. Older firmwares will fail to connect — do not upgrade
   `openvpn_tls_crypt_enabled` until every connected phone is confirmed.
2. Set `openvpn_tls_crypt_enabled: true` in host_vars (or role defaults).
3. Re-generate every client bundle. `tls-crypt` reuses the same `ta.key`, but
   the client config directive changes from `tls-auth ta.key 1` to
   `tls-crypt ta.key`, so the `.ovpn` has to be rewritten.
4. Deploy. Server flips atomically; every client reconnects.

Rolling the two settings in parallel is not supported — OpenVPN rejects a
`tls-crypt` client connecting to a `tls-auth` server and vice versa.

## Idempotence (`--check --diff`)

The role passes `--check --diff` on a fully configured host: no changes
reported. First-run on a fresh host reports changes for every file and the
service start, but completes without error (Article 10).

## What it does NOT do

- **No `terraform` for the Hetzner Cloud Firewall.** Opening 1194/udp at the
  provider layer is a manual SOP step — see
  [`docs/TPE_External_Firewall_SOP.md`](../../../docs/TPE_External_Firewall_SOP.md).
- **No Headscale route approval.** Advertising `10.9.0.0/24` into Headscale
  is a one-shot: `docker exec headscale headscale routes enable --route <id>`.
  Headscale state is not fully codified in this repo.
- **No SNAT.** `--snat-subnet-routes=false` on the tailscale role is
  preserved; the OpenVPN subnet is advertised as a subnet route and the
  destination host (`tpe-px1-rmt1`) sees the real client IP.
