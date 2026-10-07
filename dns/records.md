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

## Tenant public DNS — Cloudflare-managed zones

Each tenant apex (first: `mugfulmuse.com`) is a Cloudflare-hosted zone, NOT part of
`thrillingpursuit.org`. Nameservers are set at the registrar once per zone; records inside
Cloudflare are the authority. This section is the audit record of what *should* be set — it
does not provision them.

### mugfulmuse.com

Zone nameservers (set at registrar; verify with `dig +short mugfulmuse.com NS`):
- `newt.ns.cloudflare.com.`
- `joselyn.ns.cloudflare.com.`

Records inside the Cloudflare zone:

| Hostname | Type | Value | Proxied | TTL | Purpose |
|----------|------|-------|---------|-----|---------|
| `mugfulmuse.com` | A | **89.167.82.220** | ✅ orange | Auto | Public origin — tpe-px1 terminates public TLS; proxies over tailnet to tpe-px1-rmt1 |
| `www.mugfulmuse.com` | A | **89.167.82.220** | ✅ orange | Auto | Mirror of apex; nginx 301 → apex |
| `cdn.mugfulmuse.com` | CNAME | `tpe-media-external.b-cdn.net` | ❌ DNS-only | Auto | BunnyCDN pull-zone for product media + 3D renders |

Optional hardening (apply after go-live, see `docs/procedures/mugfulmuse-com-go-live.md`):

| Hostname | Type | Value |
|----------|------|-------|
| `mugfulmuse.com` | CAA | `0 issue "letsencrypt.org"` |
| `mugfulmuse.com` | CAA | `0 iodef "mailto:admin@mugfulmuse.com"` |

Zone-level Cloudflare settings:
- SSL/TLS mode: **Full (strict)**. Flexible is forbidden — the origin only serves HTTPS.
- Minimum TLS Version: 1.2. TLS 1.3: On. Always Use HTTPS: On.
- Authenticated Origin Pulls: post-go-live follow-up; see runbook §7.

The origin IP points at **`tpe-px1`** (control plane). This is Option B: public TLS
terminates here using a Let's Encrypt cert issued and renewed by the
[`tpe-ssl-stack`](https://github.com/Gitjames181/tpe-ssl-stack) via the Cloudflare
DNS-01 challenge, then `tpe-px1` reverse-proxies tenant apex traffic over the tailnet
to `tpe-px1-rmt1` (100.64.0.2), where the Next.js storefront runs. This preserves
`CONSTITUTION.md` Article 5–6 and the External Firewall SOP §PRINCIPLE invariant
("public internet reaches 80+443/tcp on tpe-px1 alone"). Trade-off: TLS is terminated
twice (CF→tpe-px1 with the LE cert, tpe-px1→tpe-px1-rmt1 with the shared self-signed
`CN=tpe.internal` cert we do not verify).

---

## Internal DNS — `.tpe` Zone (Technitium, VPN only)

Authoritative zone served by Technitium DNS on tpe-px1 (`100.64.0.1:53`). Accessible only from hosts on the `100.64.0.0/10` VPN. These records are provisioned automatically by the `technitium_dns` Ansible role.

### tpe-px1 (100.64.0.1)

| Hostname | Type | Value |
|----------|------|-------|
| `komodo.tpe` | A | 100.64.0.1 |
| `dns.tpe` | A | 100.64.0.1 |
| `headscale.tpe` | A | 100.64.0.1 |

### tpe-px1-rmt1 (100.64.0.2)

| Hostname | Type | Value |
|----------|------|-------|
| `kafka.tpe` | A | 100.64.0.2 |
| `apisix.tpe` | A | 100.64.0.2 |
| `airflow.tpe` | A | 100.64.0.2 |
| `superset.tpe` | A | 100.64.0.2 |
| `authentik.tpe` | A | 100.64.0.2 |
| `camel.tpe` | A | 100.64.0.2 |
| `tpe-agent.tpe` | A | 100.64.0.2 |
| `netdata.tpe` | A | 100.64.0.2 |
| `handbook.tpe` | A | 100.64.0.2 |

### tpe-dbx1 (100.64.0.3)

| Hostname | Type | Value |
|----------|------|-------|
| `db.tpe` | A | 100.64.0.3 |
| `redis.tpe` | A | 100.64.0.3 |

**Forwarders:** External queries (`!.tpe`) are forwarded to `1.1.1.1` and `8.8.8.8`.

## `/etc/resolv.conf` on each server

Written by the **`dns_client`** role — not `common`, and no longer `technitium_dns`.

```
nameserver 100.64.0.1        # Technitium — VPN-only, serves .tpe
nameserver <provider-dns-1>  # auto-detected, proven to answer UDP/53
nameserver <provider-dns-2>
search tpe
options timeout:2 attempts:1
```

The fallbacks are **not** hardcoded. Each host detects its own provider's resolvers and
every candidate must answer a live UDP/53 query before it is written, because `100.64.0.1`
is unreachable when the VPN is down and `tailscaled` needs working DNS to bring the VPN
back. Currently: `185.12.64.1/.2` on the Hetzner nodes, `46.38.252.230`/`46.38.225.230` on
the netcup node (which blocks UDP/53 to third-party resolvers). Only two fallbacks fit —
glibc reads at most three nameservers.

See the [DNS resilience section](../README.md#dns-resilience--provider-fallback-resolvers)
in the main README.
