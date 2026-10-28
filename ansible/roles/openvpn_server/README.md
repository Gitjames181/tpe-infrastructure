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

Use `scripts/openvpn-client.sh <name>` from the repo root. It:

- Signs a new client cert with the operator-side CA (easy-rsa).
- Assembles the Yealink-expected archive layout:

  ```
  <name>-openvpn.tar
  ├── vpn.cnf          # the config, NOT client.ovpn
  └── keys/
      ├── ca.crt
      ├── client.crt
      ├── client.key
      └── ta.key       # tls-auth control-channel key
  ```

- Writes it to `$HOME/tpe-openvpn-clients/` (overridable). The script
  REFUSES to write a bundle anywhere under the repo tree; `.gitignore` and
  `.sops.yaml` carry no entry for client bundles because none should exist
  inside the repo in the first place.

The archive contains the client's private key. **Delete it after upload to
the phone.** A lost bundle is re-issued (new client cert) rather than
retrieved — the CA stays on the operator workstation.

## Where the CA private key lives

**On the operator workstation only.** Never on `tpe-px1`.

- `vault_openvpn_ca_cert` (the CA public cert) IS deployed to the server
  so OpenVPN can verify incoming client certs.
- `vault_openvpn_ca_key` is **not referenced** by the role, is **not
  stored** in `ansible/vars/vault.yml`, and is **not deployed** anywhere.
  It lives at `$EASYRSA_DIR/pki/private/ca.key` on the workstation and
  signs client certs locally when `scripts/openvpn-client.sh` runs.

If the operator workstation is rebuilt, the easy-rsa PKI directory (less
`pki/private/`) is still recoverable from backups the operator keeps; the
`ca.key` must be backed up separately with its own policy. If the CA key
is lost the recovery is a full re-bootstrap — a new CA, new server cert,
new vault, re-deploy, and re-issue every client bundle.

## Upgrading to `tls-crypt`

The server defaults to `tls-auth` (HMAC-signs the control channel; verified
behaviour against every reference client this role targets today).
`tls-crypt` additionally *encrypts* the control channel so unauthenticated
probes see noise rather than an OpenVPN handshake.

**Do not enable `tls-crypt` on a version guess.** This role does not ship a
"firmware ≥ x.y" threshold because the mapping of Yealink firmware versions
to OpenVPN control-channel features is not something this repo can verify
without the vendor documentation in hand. Instead, the upgrade procedure is:

1. For every connected phone model + firmware, obtain the vendor's current
   OpenVPN documentation (Yealink's "Configuring OpenVPN Feature on Yealink
   IP Phones" tech note, or the equivalent). Confirm *in that document* that
   the `tls-crypt` directive is accepted — a documented example or an
   explicit statement, not inference from an OpenVPN package version string.
2. If, and only if, every connected phone meets that bar: flip
   `openvpn_tls_crypt_enabled: true` and re-issue every client bundle. The
   client config line changes from `tls-auth .../ta.key 1` to
   `tls-crypt .../ta.key`.
3. Deploy. Server flips atomically; every client reconnects on the new
   directive.

Rolling the two settings in parallel is not supported — OpenVPN rejects a
`tls-crypt` client connecting to a `tls-auth` server and vice versa.

## Validation — what was actually run

Article 10 is a requirement; it is not evidence. What has been proven, as
of the role's initial commit:

| Check | Status | Where |
|---|---|---|
| `ansible-playbook --syntax-check playbooks/tpe-px1.yml` | PASS | operator workstation |
| `yaml.safe_load()` across every touched YAML file | PASS | operator workstation |
| Jinja parse across every template | PASS | operator workstation |
| `bash -n scripts/openvpn-client.sh` | PASS | operator workstation |

What has **not** been proven, because it requires live access to `tpe-px1`
and the vault PKI material to exist (both are followups owed by this
amendment, not blockers that would hold the role out of Git):

| Check | Status | How to run |
|---|---|---|
| `ansible-playbook --check --diff` against `tpe-px1` | **TODO** | after loading vault_openvpn_* and opening 1194/udp at the Hetzner Cloud Firewall; `--diff` output is safe to share because every secret-handling task sets `no_log: true` |
| Second `--check --diff` run reports zero changes (idempotence) | **TODO** | run once, confirm, then run again |
| `OPENVPN-SIP-INPUT` and `OPENVPN-SIP-FORWARD` sit at position 1 after a `systemctl restart tailscaled` | **TODO** | PartOf= should refire `openvpn-sip-filter.service`; verify `iptables -S INPUT \| awk 'NR==2'` + the FORWARD equivalent still name our chains |
| An unauthenticated 1194/udp probe is logged, not accepted | **TODO** | `nmap -sU -p 1194 89.167.82.220`; nothing should be ACCEPTed by the OpenVPN daemon without a valid cert |
| A connected OpenVPN peer at `10.9.0.X` reaches `100.64.0.2:5060` and NOTHING ELSE | **TODO** | from the peer: `nc -zu 100.64.0.2 5060` succeeds; `nc -zu 100.64.0.1 22`, `nc -zu 100.64.0.1 443`, `nc -zu 100.64.0.3 5432` all time out |

The deployment procedure (`tpe-px1.yml` → vault bootstrap → playbook run →
provider firewall rule → Headscale route approval → first client bundle)
walks through these in order.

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
