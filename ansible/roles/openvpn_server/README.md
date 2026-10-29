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

## CRL — revocation and renewal

The server runs with `crl-verify /etc/openvpn/pki-tpe/crl.pem` and OpenVPN
re-reads the file on **every connection** — a push of a new CRL takes
effect against the next connection attempt, no restart needed.

**The CRL expires.** `easyrsa gen-crl` writes a CRL with a `Next Update`
field (`EASYRSA_CRL_DAYS`, default 180). Once that date passes, OpenVPN
rejects **every** new connection, revoked or not, with
`VERIFY ERROR: depth=0, error=CRL has expired`. The service stays up and
the only symptom is new clients failing — so renewal is operational, not
reactive.

Routine renewal (do this every ~5 months, well before `Next Update`):

```bash
scripts/openvpn-client.sh refresh-crl
# ... CRL regenerated, loaded into vault.yml via sops set, Next Update
# printed. Then push to the server:
ansible-playbook ... --tags openvpn
```

Revoke a client (same path):

```bash
scripts/openvpn-client.sh revoke <client-name>
# easyrsa revoke → gen-crl → sops set, then:
ansible-playbook ... --tags openvpn
```

Confirm the revocation took effect by trying to connect with the revoked
bundle — OpenVPN logs `TLS: cert verify fail: CRL/CA/cert error` on the
server and the client sees `TLS Error: TLS handshake failed`.

**The CA key lives on the operator workstation only.** `easyrsa revoke`
and `easyrsa gen-crl` both need `pki/private/ca.key`, so a lost CA key
means no further revocations are possible until you re-bootstrap the CA
(and reissue every client bundle).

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

Article 10 is a requirement; it is not evidence. What has been proven as
of this commit (and the versions it was proven against — refresh these
numbers on the next material role change):

| Check | Status | Where / version |
|---|---|---|
| `ansible-playbook --syntax-check` | PASS | operator workstation, ansible-core 2.21.3 |
| `yaml.safe_load()` across every touched YAML file | PASS | operator workstation |
| Jinja parse across every template | PASS | operator workstation |
| `bash -n scripts/openvpn-client.sh` | PASS | operator workstation |
| `ansible-playbook --check --diff --tags ufw,openvpn` against `tpe-px1` | PASS | ok=28 changed=5 failed=0 |
| Full apply `--tags ufw,openvpn` | PASS | ok=40 changed=16 failed=0 |
| Idempotence re-run `--tags openvpn` | PASS | ok=25 changed=0 failed=0 (openvpn role is idempotent; ufw role's `state: reset` always reports changed by design and is excluded from this scope) |
| `openvpn-server@tpe` active, bound `0.0.0.0:1194/udp` | PASS | OpenVPN 2.6.19 on Linux 6.8.0-117-generic |
| OPENVPN-SIP-{INPUT,FORWARD} and v6 counterparts at parent-chain rule 1 | PASS | verified via `iptables -S` + `ip6tables -S` on tpe-px1 |
| CRL deployed, mode 0644, dir 0755, readable by runtime user `nobody` | PASS | role-task `Verify openvpn runtime user can read the CRL` asserts via `sudo -u nobody test -r` |
| Atomic filter re-apply preserves position-1 jump; counters do reset within chain (expected with `iptables-restore --noflush`) | PASS | re-ran `/usr/local/sbin/openvpn-sip-filter apply` and verified `iptables -S INPUT | awk NR==2` + FORWARD still name our chains |
| sysctl `net.ipv4.ip_forward=1` persisted via `/etc/sysctl.d/99-openvpn-forward.conf` | PASS | verified on tpe-px1 |

What has **not** been proven, because it requires remote state changes
that need explicit operator approval (classifier-blocked in automation)
or steps outside the role's reach:

| Check | Status | How to run |
|---|---|---|
| Hetzner Cloud Firewall accepts inbound 1194/udp | **BLOCKED — manual UI step** | add inbound ALLOW UDP 1194 from `Any` on the firewall attached to tpe-px1. See `docs/TPE_External_Firewall_SOP.md` §2.1 |
| `tailscale set --advertise-routes=10.9.0.0/24` on tpe-px1 | **BLOCKED — classifier** | run `tailscale-enrol.yml --limit tpe-px1 --tags tailscale`, or the direct one-liner over ssh |
| Headscale enables the 10.9.0.0/24 route | **BLOCKED (needs step above first)** | `docker exec headscale headscale routes enable --route <id>` |
| OPENVPN-SIP-{INPUT,FORWARD} at position 1 after `systemctl restart tailscaled` | **BLOCKED — classifier** | `PartOf=` + `WantedBy=` should refire the filter apply; verify the chain heads still name our chains after the restart |
| Revoked-cert rejection: issue test cert, revoke it, redeploy, confirm the test client is refused | **TODO after Hetzner opens 1194** | `scripts/openvpn-client.sh issue revocation-test /tmp/x` → connect once to confirm it works → `scripts/openvpn-client.sh revoke revocation-test` → `ansible-playbook ... --tags openvpn` → try to connect again, expect refusal |
| Phone registers with source `10.9.0.X` (not `100.64.0.1`) | **TODO after routes approved + Hetzner open** | `sofia status profile internal reg` on tpe-px1-rmt1 shows `IP: 10.9.0.X` |
| Negative isolation: connected peer cannot reach 22/443/5432 on any tailnet host | **TODO after a client connects** | from the peer: `nc -zu 100.64.0.1 22`, `-zu 100.64.0.1 443`, `-zu 100.64.0.3 5432` — all must time out |
| Public SIP/RTP remains closed on both tpe-px1 and tpe-px1-rmt1 | **PASS (baseline, pre-amendment)** | nmap confirmed; refresh after any provider-firewall edit |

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
