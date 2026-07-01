# TPE DNS Records

Source of truth for all DNS records required by this infrastructure.

---

## External DNS — thrillingpursuit.org

Records that must exist at the registrar/DNS provider **before** running `ansible-playbook playbooks/deploy.yml`. Let's Encrypt ACME validation requires all four records to resolve to tpe-px1.

| Hostname | Type | Value | TTL | Purpose |
|----------|------|-------|-----|---------|
| `headscale` | A | 89.167.82.220 | 300 | Headscale VPN control plane — reachable by all Tailscale clients |
| `authentik-aux` | A | 89.167.82.220 | 300 | Authentik SSO identity provider |
| `komodo-aux` | A | 89.167.82.220 | 300 | Komodo Core GitOps UI (Authentik-protected) |
| `technitium-aux` | A | 89.167.82.220 | 300 | Technitium DNS admin UI (Authentik-protected) |

Full FQDNs:
- `headscale.thrillingpursuit.org` → 89.167.82.220
- `authentik-aux.thrillingpursuit.org` → 89.167.82.220
- `komodo-aux.thrillingpursuit.org` → 89.167.82.220
- `technitium-aux.thrillingpursuit.org` → 89.167.82.220

**Notes:**
- TTL 300 (5 minutes) is recommended for initial setup. Raise to 3600 once the stack is stable.
- tpe-px1 public IP is **89.167.82.220** — update this file if the server is reprovisioned.
- All four records point to the same IP. nginx on tpe-px1 routes by `Host:` header.

---

## Internal DNS — `.tpe` Zone (Technitium, VPN only)

Authoritative zone served by Technitium DNS on tpe-px1 (`172.20.1.1:53`). Accessible only from hosts on the `172.20.0.0/16` VPN. These records are provisioned automatically by the `technitium_dns` Ansible role.

### tpe-px1 (172.20.1.1)

| Hostname | Type | Value |
|----------|------|-------|
| `komodo.tpe` | A | 172.20.1.1 |
| `dns.tpe` | A | 172.20.1.1 |
| `headscale.tpe` | A | 172.20.1.1 |

### tpe-px1-rmt1 (172.20.2.1)

| Hostname | Type | Value |
|----------|------|-------|
| `kafka.tpe` | A | 172.20.2.1 |
| `apisix.tpe` | A | 172.20.2.1 |
| `airflow.tpe` | A | 172.20.2.1 |
| `superset.tpe` | A | 172.20.2.1 |
| `authentik.tpe` | A | 172.20.2.1 |
| `camel.tpe` | A | 172.20.2.1 |
| `tpe-agent.tpe` | A | 172.20.2.1 |
| `netdata.tpe` | A | 172.20.2.1 |

### tpe-dbx1 (172.20.3.1)

| Hostname | Type | Value |
|----------|------|-------|
| `db.tpe` | A | 172.20.3.1 |
| `redis.tpe` | A | 172.20.3.1 |

**Forwarders:** External queries (`!.tpe`) are forwarded to `1.1.1.1` and `8.8.8.8`.

All servers' `/etc/resolv.conf` is set to `nameserver 172.20.1.1` by the `common` role.
