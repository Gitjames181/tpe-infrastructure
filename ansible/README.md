# Ansible — TPE Infrastructure as Code

All server configuration is managed here. Entry point is `playbooks/deploy.yml`.

---

## Architecture Overview

Three-server setup across **two providers**, connected by a WireGuard VPN overlay (`100.64.0.0/10`) managed by Headscale (server) + Tailscale (clients). All internal services bind to VPN IPs only. The sole public entrypoint is the custom-compiled nginx on tpe-px1, which fronts four HTTPS aux domains.

| Server | Role | Public IP | VPN IP | Provider / Spec |
|--------|------|-----------|--------|-----------------|
| tpe-px1 | Control Plane | 89.167.82.220 | 100.64.0.1 | Hetzner CX22 — 2 vCPU / 4 GB RAM |
| tpe-px1-rmt1 | Compute / Runtime | 152.53.116.230 | 100.64.0.2 | **netcup** — 16 ARM vCPU / 32 GB RAM |
| tpe-dbx1 | Database | 204.168.152.247 | 100.64.0.3 | Hetzner CX32 — 4 vCPU / 8 GB RAM |

`tpe-px1-rmt1` is a **netcup** VPS, not Hetzner. It blocks outbound UDP/53 to third-party resolvers, which is why fallback DNS is auto-detected per host rather than hardcoded — see [dns_client](#dns_client--resolvconf-and-fallback-dns).

---

## Pre-Deployment Requirements

### 1. DNS Records

All four records must exist and resolve **before** running `deploy.yml`. Let's Encrypt ACME validation fails if DNS is not live.

| Hostname | Type | Value | Purpose |
|----------|------|-------|---------|
| `headscale.thrillingpursuit.org` | A | 89.167.82.220 | Headscale VPN control plane |
| `authentik-aux.thrillingpursuit.org` | A | 89.167.82.220 | Authentik identity provider |
| `komodo-aux.thrillingpursuit.org` | A | 89.167.82.220 | Komodo Core UI (SSO-protected) |
| `technitium-aux.thrillingpursuit.org` | A | 89.167.82.220 | Technitium DNS admin (SSO-protected) |

See `dns/records.md` for full DNS source-of-truth including TTL recommendations.

### 2. Secrets Vault

`ansible/vars/vault.yml` must exist and be SOPS-encrypted before running any playbook.

Generate fresh secrets (first-time setup or after losing the key):

```bash
bash scripts/vault-init.sh
# Edit ansible/vars/vault.yml — fill in the four S3/WAL-G CHANGE_ME values
sops --encrypt --age $(grep ^public ~/.age/tpe.key | awk '{print $NF}') -i ansible/vars/vault.yml
```

The script auto-generates cryptographically random values for every secret and leaves S3 values as `CHANGE_ME` placeholders that must be filled manually.

To edit an existing encrypted vault:

```bash
sops ansible/vars/vault.yml
```

### 3. age Key

SOPS uses an age keypair at `~/.age/tpe.key`. Generate if missing:

```bash
age-keygen -o ~/.age/tpe.key
chmod 600 ~/.age/tpe.key
export SOPS_AGE_KEY_FILE=~/.age/tpe.key
```

The public key must be in `.sops.yaml` at the repo root.

---

## Deployment Sequence

```bash
# From the ansible/ directory:
ansible-playbook playbooks/deploy.yml
```

| # | Playbook | Hosts | Approx. time | What it does |
|---|----------|-------|--------------|--------------|
| 1 | `bootstrap.yml` | all | ~5 min | common, ufw, fail2ban, CrowdSec, Netdata, Docker on all 3 servers |
| 2 | `headscale-server.yml` | tpe-px1 | ~2 min | Headscale VPN control plane in Docker, creates `default` user |
| 3 | `tailscale-enrol.yml` | all (serial: 1) | ~6 min | Tailscale installed + each node registered with static VPN IP |
| 4 | `tpe-px1.yml` | tpe-px1 | ~8 min | Authentik + API provisioning, nginx + Let's Encrypt, Technitium DNS, Komodo Core |
| 5 | `tpe-px1-rmt1.yml` | tpe-px1-rmt1 | ~5 min | tpe-agent build, Komodo Periphery, control stack .env |
| 6 | `tpe-dbx1.yml` | tpe-dbx1 | ~5 min | Postgres, MySQL, Redis, WAL-G, pgBouncer |

**Total cold-start time: ~30 minutes.**

Individual playbooks can be re-run independently after the initial deploy.

---

## VPN — Headscale + Tailscale

### How It Works

Headscale is a self-hosted implementation of the Tailscale control plane. It runs as a Docker container on tpe-px1 and manages all node registrations, key exchange, and IP assignments. Each server runs the standard Tailscale client (`tailscaled`) which connects to Headscale instead of the Tailscale cloud.

- Headscale config: `/opt/headscale/config/config.yaml`
- Headscale data (SQLite DB + state): `/var/lib/headscale/`
- IP prefix: `100.64.0.0/10`
- MagicDNS base domain: `.tpe` (e.g. `komodo.tpe` resolves internally)
- Headscale HTTP API: `http://127.0.0.1:8085` (internal only)
- Public URL via nginx: `https://headscale.thrillingpursuit.org`

### Node Enrollment Flow

The Ansible `tailscale` role handles enrollment automatically. The sequence per node:

1. Install Tailscale from `pkgs.tailscale.com` apt repo
2. Check if node is already registered (`headscale nodes list` on tpe-px1)
3. If not registered: run `tailscale up --login-server https://headscale.thrillingpursuit.org --hostname <node> --accept-routes --timeout 120s` **asynchronously** (poll: 0 — it blocks waiting for approval)
4. Capture the pending node's public key: `tailscale node key` (retried until available)
5. **Delegate to tpe-px1**: `docker exec headscale headscale nodes register --user default --key nodekey:<key> --ip-addresses <vpn_ip>` — this forces the static IP and completes the auth handshake
6. Wait for the async `tailscale up` job to finish
7. Verify: `tailscale ip -4` must match `vpn_ip` from inventory

`serial: 1` in `tailscale-enrol.yml` prevents concurrent enrollments which would cause key conflicts.

### Static IP Assignment

VPN IPs are **forced at registration time** via `headscale nodes register --ip-addresses`. They never change unless you delete and re-register the node.

| Server | VPN IP |
|--------|--------|
| tpe-px1 | 100.64.0.1 |
| tpe-px1-rmt1 | 100.64.0.2 |
| tpe-dbx1 | 100.64.0.3 |

The `vpn_ip` variable in each `inventory/host_vars/<host>.yml` is the ground truth.

### iPhone / macOS / Manual Client Setup

1. Install Tailscale from the App Store (iOS) or Tailscale.com (macOS/Windows/Linux)
2. **iOS**: Settings → Account → Log in with custom server → enter `https://headscale.thrillingpursuit.org`
3. Generate a pre-auth key on tpe-px1:
   ```bash
   docker exec headscale headscale preauthkeys create --user default --reusable --expiration 24h
   ```
4. Use the generated key to authenticate the client
5. The device receives an IP from the `100.64.0.0/10` pool and can reach all internal services

---

## Public Ingress — nginx on tpe-px1

The custom **tpe-nginx-artefact** build (installed from a `.deb` inside a `.tar.gz` GitHub Release) is the **only** process listening on public ports 80 and 443. All other services bind to VPN IPs or `127.0.0.1`.

nginx binary: `/usr/sbin/nginx` (dpkg-installed from the custom package)
Config: `/etc/nginx/nginx.conf` + `/etc/nginx/conf.d/tpe-px1.conf`
Snippets: `/etc/nginx/snippets/authentik-forward-auth.conf`

### TLS Certificates

Let's Encrypt certificates via certbot webroot challenge. One cert per domain, renewed daily at 03:00 UTC via cron.

Cert paths:
- `/etc/letsencrypt/live/headscale.thrillingpursuit.org/`
- `/etc/letsencrypt/live/authentik-aux.thrillingpursuit.org/`
- `/etc/letsencrypt/live/komodo-aux.thrillingpursuit.org/`
- `/etc/letsencrypt/live/technitium-aux.thrillingpursuit.org/`

**Bootstrap sequence**: On first deploy, a minimal HTTP-only config is deployed to allow ACME challenge validation before TLS certs exist. Once certbot issues all four certs, the full HTTPS config replaces it and the bootstrap config is removed.

### Vhost Map

| Domain | Backend | Auth | Notes |
|--------|---------|------|-------|
| `headscale.thrillingpursuit.org` | `127.0.0.1:8085` | None | `proxy_read_timeout 86400s` for DERP long-poll connections |
| `authentik-aux.thrillingpursuit.org` | `127.0.0.1:19000` | None | This IS the auth provider |
| `komodo-aux.thrillingpursuit.org` | `127.0.0.1:9120` | Authentik forward auth | `auth_request /outpost.goauthentik.io/auth/nginx` |
| `technitium-aux.thrillingpursuit.org` | `127.0.0.1:5380` | Authentik forward auth | `auth_request /outpost.goauthentik.io/auth/nginx` |

### Authentik Forward Auth

All protected vhosts include `/etc/nginx/snippets/authentik-forward-auth.conf`. This snippet:

- Adds a `location = /outpost.goauthentik.io/auth/nginx` internal endpoint that proxies to the Authentik embedded outpost
- Sets `auth_request /outpost.goauthentik.io/auth/nginx` in the protected `server {}` block
- Adds `error_page 401 @authentik_redirect` to redirect unauthenticated requests to:
  `https://authentik-aux.thrillingpursuit.org/outpost.goauthentik.io/start?rd=<original_url>`

The user authenticates at the Authentik login page and is redirected back with a session cookie.

---

## Authentik — Identity Provider

Runs on tpe-px1 at `/opt/authentik`.

**Stack**: Postgres 16 + Redis 7 + `authentik-server` + `authentik-worker`

Server bound to `127.0.0.1:19000`. nginx proxies it to `authentik-aux.thrillingpursuit.org`.

### Zero-Wizard Bootstrap

On first container startup, three environment variables pre-seed the Authentik instance without requiring the setup wizard:

| Variable | Value |
|----------|-------|
| `AUTHENTIK_BOOTSTRAP_TOKEN` | API token (from vault) — used by Ansible immediately after boot |
| `AUTHENTIK_BOOTSTRAP_EMAIL` | `admin@thrillingpursuit.org` |
| `AUTHENTIK_BOOTSTRAP_PASSWORD` | Initial admin UI password (from vault) |

The bootstrap token is valid as a `Bearer` token for the Authentik REST API from first boot.

### Automated API Provisioning

After Authentik passes its health check, Ansible runs `uri` tasks that fully configure SSO without any manual steps:

1. `GET /api/v3/flows/instances/?designation=authorization` — fetch the default authorization flow PK
2. `POST /api/v3/providers/proxy/` — create `forward_single` proxy provider for `komodo-aux` → `https://komodo-aux.thrillingpursuit.org`
3. `POST /api/v3/providers/proxy/` — create `forward_single` proxy provider for `technitium-aux` → `https://technitium-aux.thrillingpursuit.org`
4. `GET /api/v3/providers/proxy/?search=komodo-aux` — retrieve the provider PK (idempotent)
5. `POST /api/v3/core/applications/` — create Komodo application linked to the proxy provider
6. `POST /api/v3/core/applications/` — create Technitium application linked to the proxy provider
7. `GET /api/v3/outposts/instances/?type=proxy` — fetch the embedded outpost ID
8. `PATCH /api/v3/outposts/instances/<id>/` — assign both provider PKs to the outpost

All steps use `status_code: [201, 400]` — a 400 on re-run means "already exists" and is treated as success. Re-running the playbook is fully idempotent.

---

## Technitium DNS — Internal `.tpe` Zone

Runs on tpe-px1 in Docker with `network_mode: host`. Owns port 53 on `0.0.0.0`.

All three servers have `/etc/resolv.conf` pointing to `100.64.0.1` (tpe-px1 VPN IP) as the primary nameserver, followed by two auto-detected provider resolvers written by [`dns_client`](#dns_client--resolvconf-and-fallback-dns). Non-`.tpe` queries that reach Technitium are forwarded upstream to `1.1.1.1` and `8.8.8.8` — that is Technitium's own forwarder config on tpe-px1, which is a different thing from the client-side fallbacks and must not be copied into any `resolv.conf`.

This role **no longer writes `/etc/resolv.conf`** — that moved to [`dns_client`](#dns_client--resolvconf-and-fallback-dns). It used to do it here with a `delegate_to` loop over `groups['tpe_all']`, which pushed the same hardcoded fallbacks to every host regardless of provider and aborted the whole play (before `komodo_core`) if any node was unreachable.

### `.tpe` Authoritative A Records

| Hostname | Resolves to | Server |
|----------|------------|--------|
| `komodo.tpe` | 100.64.0.1 | tpe-px1 |
| `dns.tpe` | 100.64.0.1 | tpe-px1 |
| `headscale.tpe` | 100.64.0.1 | tpe-px1 |
| `kafka.tpe` | 100.64.0.2 | tpe-px1-rmt1 |
| `apisix.tpe` | 100.64.0.2 | tpe-px1-rmt1 |
| `airflow.tpe` | 100.64.0.2 | tpe-px1-rmt1 |
| `superset.tpe` | 100.64.0.2 | tpe-px1-rmt1 |
| `authentik.tpe` | 100.64.0.2 | tpe-px1-rmt1 |
| `camel.tpe` | 100.64.0.2 | tpe-px1-rmt1 |
| `tpe-agent.tpe` | 100.64.0.2 | tpe-px1-rmt1 |
| `netdata.tpe` | 100.64.0.2 | tpe-px1-rmt1 |
| `db.tpe` | 100.64.0.3 | tpe-dbx1 |
| `redis.tpe` | 100.64.0.3 | tpe-dbx1 |

All records are provisioned automatically by the `technitium_dns` Ansible role via the Technitium HTTP API.

Admin UI (VPN only): `http://dns.tpe:5380`
Admin UI (public, SSO-protected): `https://technitium-aux.thrillingpursuit.org`

---

## dns_client — resolv.conf and Fallback DNS

Runs on every host. Owns `/etc/resolv.conf` and installs the DNS self-healing watchdog.

The problem it solves: `100.64.0.1` is reachable **only over the VPN**, so the fallback
resolvers are the only DNS a node has when the overlay is down — and `tailscaled` needs
them to resolve `headscale.thrillingpursuit.org` to bring the VPN back. Hardcoded
fallbacks cannot be trusted, because whether they work depends on the provider: netcup
blackholes outbound UDP/53 to third parties, so `1.1.1.1`/`8.8.8.8` were dead on
tpe-px1-rmt1 from provisioning day. That went unnoticed for six weeks (the internal
resolver answered everything while the VPN was up) and locked the node out of its own VPN
on 2026-09-09.

### Pipeline

| Step | What happens |
|---|---|
| Detect | `tpe-dns-detect` walks an ordered source chain: `/etc/tpe/provider-resolvers` snapshot → DHCP leases → netplan → `resolved.conf` → `resolvectl` link → `resolvectl` global → resolved's `resolv.conf` → public last resort. Our own ranges (`100.64.0.0/10`, loopback) are filtered out |
| Validate | `tpe-dns-probe` sends a real UDP/53 query for `headscale.<base_domain>` to each candidate. Being listed in a config file proves nothing |
| Assert | At least one validated non-VPN resolver, else the run **fails** with every candidate it tried and `/etc/resolv.conf` is left untouched |
| Write | Internal resolver + the first 2 validated fallbacks, plus a byte-identical copy at `/etc/tpe/resolv.conf.known-good` |
| Snapshot | `/etc/tpe/provider-resolvers`, written once (`force: false`) so our own config can never be re-ingested later |
| Watchdog | `tpe-dns-watchdog` via cron every `dns_watchdog_minutes` |

Detection uses **python3, not `dig`** — `dnsutils` is not guaranteed installed at the point
this first runs, but python3 is (`ansible_python_interpreter`).

Two sources are excluded from the snapshot: `resolvectl-global` and
`resolved-resolv.conf`. Our own resolv.conf leaks into resolved's Global scope, so tpe-px1
reports `1.1.1.1`/`8.8.8.8` there purely because we put them there. Snapshotting those
would immortalise the original bug. They remain valid live candidates.

### Variables

| Variable | Default | Purpose |
|---|---|---|
| `dns_fallback_resolvers` | `[]` | Manual override, per host. Still probed before use |
| `dns_healthcheck_name` | `komodo.tpe` | Internal name used to prove `.tpe` works |
| `dns_control_name` | `headscale.<base_domain>` | Name that must resolve **without** the VPN |
| `dns_max_fallbacks` | `2` | glibc `MAXNS` is 3, minus the internal resolver |
| `dns_probe_timeout` | `3` | Seconds to wait for a resolver to answer |
| `dns_watchdog_enabled` | `true` | Install the cron watchdog |
| `dns_watchdog_minutes` | `10` | Watchdog interval |

### Ordering

Placed **last** on the three node playbooks (Technitium exists by then, so the internal
health check is meaningful) and **before `tailscale`** in `tailscale-enrol.yml` — that
playbook does not run `common`, and a node whose resolv.conf has been clobbered cannot
resolve the control server, so `tailscale up` would fail. Also in `bootstrap.yml`, so a
fresh box has proven resolvers and the watchdog from its first run.

```bash
ansible-playbook playbooks/tpe-dbx1.yml --tags dns_client   # role is tagged dns_client, dns
```

`scripts/dns-client-apply.sh` applies the same configuration **without Ansible**, for when
you are on a box over its public IP that cannot resolve anything. Keep it in step with the
role's templates — the role is the source of truth.

See the [DNS resilience section](../README.md#dns-resilience--provider-fallback-resolvers)
for the incident write-up, the watchdog's behaviour, and the recovery runbook.

---

## Komodo — GitOps Orchestrator

Komodo manages all Docker stacks across tpe-px1-rmt1 via a Core/Periphery architecture.

### Core (tpe-px1)

- Image: `moghtech/komodo-core:latest`
- Database: MongoDB 7 (co-located in Docker Compose on tpe-px1)
- Port binding: `100.64.0.1:9120:9120` — VPN-only, so Periphery can reach it from tpe-px1-rmt1
- `KOMODO_HOST=https://komodo.tpe` — the internal `.tpe` address used when constructing UI URLs
- External access (SSO-protected): `https://komodo-aux.thrillingpursuit.org`

### Periphery (tpe-px1-rmt1)

- Image: `moghtech/komodo-periphery:latest`
- Port binding: `100.64.0.2:8120:8120` — VPN-only
- Connects to Core at `http://100.64.0.1:9120` over the VPN
- Mounts `/opt/stacks` — all Git-managed Docker Compose stacks are deployed here
- Authenticates to Core using the shared `KOMODO_PASSKEY`

### Post-Deploy API Keys

`vault_komodo_api_key` and `vault_komodo_api_secret` are intentionally empty on first deploy. After Komodo Core is running:

1. Log in at `https://komodo-aux.thrillingpursuit.org`
2. Navigate to Settings → API Keys → Create keypair
3. Add the key and secret to `ansible/vars/vault.yml` (decrypt first with `sops`)
4. Re-run: `ansible-playbook playbooks/tpe-px1-rmt1.yml` to restart tpe-agent with real credentials

---

## Control Stack — tpe-px1-rmt1 — NOT IN THIS REPO

**Ansible does not deploy the control stack.** It lives in `Gitjames181/tpe-control` and is
deployed by Komodo Resource Sync to `/opt/stacks/tpe-control`. Read that repo's `CLAUDE.md` for
the service table, ports, secrets and nginx contract.

The table that used to be here described `stacks/control/` — a **second, divergent copy** that
this repo rewrote to `/opt/stacks/control` on every run and that **never once ran**. No
`control_*` Docker volumes were ever created; the live Compose project is `control-stack`. Every
fault in that copy had already been fixed in `tpe-control`: `bitnami/etcd:3.5` (delisted from
Docker Hub), an invalid Kafka `CLUSTER_ID`, no `superset-init` (so Superset started unmigrated),
a `config/apisix.yml` mount that pointed at a file Ansible never copied, `platform:` asserted in
a comment but not set, plus a *second* Authentik sharing the `authentik` database on `db.tpe:6432`
with the real one on tpe-px1. It was deleted on 2026-09-10 along with the five control-stack
vhosts in `roles/custom_nginx/templates/tpe-internal.conf.j2`. Do not recreate either.

Note the old table also had the bindings wrong in a way that mattered: the live stack publishes on
`100.64.0.2`, not `127.0.0.1`, so nginx must proxy to the VPN IP. A hand-edit on the host had
already corrected this; a deploy would have reverted it and 502'd four vhosts.

### What Ansible still owns on that host

| Concern | Where |
|---|---|
| Docker Engine, `daemon.json`, qemu-user-static/binfmt for camel's amd64 image | `roles/docker` |
| The bespoke `tpe-nginx` host package, and the shim that includes tpe-control's vhosts | `roles/custom_nginx` |
| `/etc/nginx/conf.d/00-tpe-control.conf` + `tpe-control-nginx-reload.{path,service}` | `roles/custom_nginx` |
| Every `.tpe` DNS record, including the control stack's | `roles/technitium_dns` |
| ufw, CrowdSec, fail2ban, Netdata, the VPN | respective roles |
| Komodo Periphery, incl. `PERIPHERY_REPO_DIR: /opt/stacks` — the cross-repo contract | `roles/komodo_periphery` |
| **tpe-agent** — deliberately not part of the control stack | `roles/tpe_agent` |

Periphery runs as a container, so it cannot `systemctl reload` the host nginx after a git pull.
That is why the shim is paired with a systemd **path unit** watching
`/opt/stacks/tpe-control/nginx/conf.d`, which runs `nginx -t && systemctl reload nginx`. The
`nginx -t` guard is load-bearing: the same nginx serves four other stacks' vhosts.

### The control stack is one of five — the same pattern applies to all of them

`/opt/stacks/` holds five Komodo-deployed clones, which is worth knowing before touching nginx or
git on this host:

| Clone | Compose project | `.tpe` vhost(s) |
|---|---|---|
| `tpe-control` | `control-stack` | `apisix`, `airflow`, `superset`, `camel`, `kafka`, `schema-registry` |
| `tpe-support` | `support-stack` | `fusionpbx` |
| `tpe-admin` | `admin-stack` | `admin`, `mail` |
| `tpe-marketing` | `marketing-stack` | `mautic` |
| `tpe-storage` | `storage-stack` | `files` |

Those five vhosts were long described here and elsewhere as "unmanaged". **They are not** — each
stack repo ships its own vhost as `<name>.tpe.nginx.conf`. What is unmanaged is the *delivery*:
nothing installs them, so they have been hand-copied into `/etc/nginx/conf.d/` one at a time over
six weeks. Two consequences:

- **The shim is deliberately scoped to `tpe-control` only.** Widening the glob to
  `/opt/stacks/*/*.tpe.nginx.conf` would pull in repo copies that reference
  `/etc/ssl/certs/<name>.tpe.crt` — a per-vhost certificate nothing issues. `nginx -t` fails, the
  path unit refuses the reload, and those vhosts stop tracking their repos. Fix the cert path in the
  four repos first; see the comment block in `roles/custom_nginx/templates/00-tpe-control.conf.j2`
  and `INCIDENT_LOG.md` INC-2026-09-10-17.
- **A single GitHub PAT is embedded in all five `.git/config` origin URLs.** Rotating it breaks all
  five stacks, not one, so establish the replacement credential before revoking. `CONSTITUTION.md`
  V-7 has the ordered sequence.

### tpe-agent — tpe-px1-rmt1

| Service | Image | Port | Purpose |
|---------|-------|------|---------|
| tpe-agent | `tpe-agent:1.0.0` (built on the host; exists in no registry) | `127.0.0.1:8083` | Spring Boot proxy for Docker/Komodo/Netdata APIs |

Deployed by `roles/tpe_agent` to `/opt/tpe-agent` with its own `compose.yml` and `.env`. It was
previously defined inside the deleted `stacks/control/compose.yml`, which is why it needed a home
of its own.

Two things to know before touching it:

- **The port moved from 8082 to 8083.** `tpe-mautic` took `127.0.0.1:8082`, so `tpe-agent.tpe`
  served the Mautic dashboard — a 302, which every code-only health check counted as a pass. The
  port is now `tpe_agent_host_port` in `roles/tpe_agent/defaults/main.yml` and the vhost reads it
  from there. Never hardcode it again.
- **Its build is sentinel-guarded and the sentinel lied.** `/opt/tpe-agent/.build_hash` existed
  while the `tpe-agent` image did not, so Ansible skipped the build on every run and the container
  could never start. The role now checks `docker image inspect` as well as the hash.

It is a **future project**: intended to manage stacks, currently exposing only
`/actuator/health`. See `../docs/CONTROL_PANEL.md`.

---

## Database Layer — tpe-dbx1

All persistent data services live on tpe-dbx1. Ports bind to `100.64.0.3` (VPN IP) only — never reachable from the public internet.

| Service | Port | Purpose |
|---------|------|---------|
| Postgres 16 | 100.64.0.3:5432 | Primary relational DB — direct access for migrations / WAL-G only |
| pgBouncer | 100.64.0.3:6432 | Connection pool — **all application connections go here** |
| MySQL 8.4 | 100.64.0.3:3306 | Secondary relational DB — MySQL-native workloads |
| Redis 7 | 100.64.0.3:6379 | Cache + session store with AOF persistence |
| WAL-G | cron (no port) | Continuous WAL/binlog archiving to S3-compatible object storage |

### WAL-G Backup Schedule — Postgres

| Time (UTC) | Job |
|------------|-----|
| 02:00 | `wal-g backup-push $PGDATA` — full base backup |
| 03:00 | `wal-g delete retain FULL 7 --confirm` — trim to 7 daily base backups |
| continuous | `archive_command = 'wal-g wal-push %p'` — WAL segment archiving (~60 s RPO) |

Postgres restore: `wal-g backup-fetch $PGDATA LATEST && wal-g wal-fetch %f %p`

### WAL-G Backup Schedule — MySQL

`wal-g-mysql` runs on the host and connects to MySQL via TCP DSN. MySQL data is stored as a bind mount at `/opt/mysql/data`, giving host-side access to binlog files.

| Time (UTC) | Job |
|------------|-----|
| 04:00 | `wal-g-mysql backup-push` — full base backup |
| 05:00 | `wal-g-mysql delete retain FULL 7 --confirm` — trim to 7 daily base backups |
| every 5 min | `wal-g-mysql wal-push` — binlog archiving (~5 min RPO) |

MySQL restore:
```bash
cd /opt/mysql && docker compose down
rm -rf /opt/mysql/data/*
set -a && source /etc/walg/walg-mysql.env && set +a
wal-g-mysql backup-fetch LATEST
docker compose up -d
```

S3 prefixes are isolated: Postgres → `s3://<bucket>/postgres`, MySQL → `s3://<bucket>/mysql`.

---

## Monitoring — Netdata

Netdata runs on all three servers. tpe-px1 and tpe-dbx1 stream metrics to the **parent** instance on tpe-px1-rmt1.

Access (VPN only): `http://netdata.tpe:19999`

CrowdSec metrics are fed into Netdata via a Prometheus collector at `127.0.0.1:6060`.

Streaming authentication: `vault_netdata_stream_key` (UUID) shared between child and parent instances.

---

## Security Baseline

### Firewall — UFW (all servers)

Default policy: `deny` inbound, `allow` outbound.

| Port/Range | Proto | Source | Applied to | Comment |
|-----------|-------|--------|------------|---------|
| 41641 | UDP | Any | All | Tailscale WireGuard transport |
| 80 | TCP | Any | tpe-px1 | ACME challenge + HTTP→HTTPS redirect |
| 443 | TCP | Any | tpe-px1 | nginx public HTTPS ingress |
| 22 | TCP | Any | All | SSH |
| 53 | UDP+TCP | 100.64.0.0/10 | tpe-px1 | Technitium DNS |
| 19999 | TCP | 100.64.0.0/10 | All | Netdata |
| All | Any | 10.0.1.0/24 | All | Hetzner private network |
| All internal services | TCP | 100.64.0.0/10 | All | All app ports (9120, 5380, 8085, etc.) |

### fail2ban

SSH jail: 3 failed attempts → 24-hour ban. Backend: systemd journal.

### CrowdSec

- Collections: `crowdsecurity/ssh`, `crowdsecurity/linux`
- Community blocklist subscription active
- UFW bouncer bans IPs from the blocklist
- LAPI listen port: **8081** (default 8080 conflicts with other services)
- Prometheus metrics: `127.0.0.1:6060`

### SSH Hardening

- `PasswordAuthentication no` — key-only
- `PermitRootLogin no`
- `MaxAuthTries 3`
- `AllowTcpForwarding` deferred to `post_tasks` (see Operational Notes)

### Unattended Upgrades

Security patches applied automatically on all servers. Reboot policy: on kernel updates (kexec when possible).

---

## Role Map

| Role | tpe-px1 | tpe-px1-rmt1 | tpe-dbx1 |
|------|:-------:|:------------:|:--------:|
| common | ✓ | ✓ | ✓ |
| ufw | ✓ | ✓ | ✓ |
| fail2ban | ✓ | ✓ | ✓ |
| crowdsec | ✓ | ✓ | ✓ |
| netdata | ✓ | ✓ | ✓ |
| docker | ✓ | ✓ | ✓ |
| tailscale | ✓ | ✓ | ✓ |
| custom_nginx | ✓ (public + .tpe vhosts) | ✓ (.tpe vhosts) | ✓ (.tpe vhosts) |
| headscale | ✓ | | |
| authentik | ✓ | | |
| technitium_dns | ✓ | | |
| komodo_core | ✓ | | |
| tpe_agent | | ✓ | |
| komodo_periphery | | ✓ | |
| postgres | | | ✓ |
| mysql | | | ✓ |
| redis | | | ✓ |
| walg | | | ✓ |

---

## Vault Variables

`ansible/vars/vault.yml` is SOPS-encrypted with an age key. All variables are required unless marked optional.

| Variable | Used by | Notes |
|----------|---------|-------|
| `vault_agent_api_key` | tpe-agent | API authentication key |
| `vault_komodo_api_key` | tpe-agent | **Empty on first deploy** — set after Komodo is running |
| `vault_komodo_api_secret` | tpe-agent | **Empty on first deploy** — set after Komodo is running |
| `vault_komodo_passkey` | komodo_core, komodo_periphery | Shared passkey between Core and Periphery |
| `vault_komodo_secret_key` | komodo_core | Internal JWT signing secret |
| `vault_authentik_secret_key` | authentik | Django secret key — **must not change** after first deploy |
| `vault_authentik_db_password` | authentik | Authentik's internal Postgres password |
| `vault_authentik_bootstrap_token` | authentik | 40-char hex token — Ansible uses this for API calls post-boot |
| `vault_authentik_bootstrap_password` | authentik | Initial admin UI password |
| `vault_netdata_token` | netdata | Netdata Cloud token (optional — use empty string `""`) |
| `vault_netdata_stream_key` | netdata | UUID — child→parent stream authentication |
| `vault_pg_superuser` | postgres | Postgres superuser username (e.g. `postgres`) |
| `vault_pg_password` | postgres | Postgres superuser password |
| `vault_pg_app_user` | postgres | Application database user |
| `vault_pg_app_password` | postgres | Application database user password |
| `vault_mysql_root_user` | mysql | MySQL root username (always `root`) |
| `vault_mysql_root_password` | mysql | MySQL root password |
| `vault_mysql_app_user` | mysql | MySQL application user |
| `vault_mysql_app_password` | mysql | MySQL application user password |
| `vault_redis_password` | redis | Redis AUTH password |
| `vault_s3_endpoint` | walg | S3-compatible endpoint URL (e.g. Hetzner Object Storage) |
| `vault_s3_bucket` | walg | Backup bucket name |
| `vault_s3_access_key` | walg | S3 access key |
| `vault_s3_secret_key` | walg | S3 secret key |
| `vault_technitium_admin_password` | technitium_dns | Technitium web UI admin password |
| `vault_airflow_db_password` | control stack | Airflow's internal Postgres password |
| `vault_airflow_admin_password` | control stack | Airflow UI admin password |
| `vault_airflow_secret_key` | control stack | Flask secret key |
| `vault_airflow_fernet_key` | control stack | Fernet key for encrypted DB connections (base64) |
| `vault_superset_db_password` | control stack | Superset's internal Postgres password |
| `vault_superset_secret_key` | control stack | Superset Flask secret key |

---

## Operational Notes

### CrowdSec runs on port 8081, not 8080

The default LAPI port (8080) conflicts with Airflow and APISIX. The `crowdsec` role patches both `config.yaml` (`listen_uri: 127.0.0.1:8081`) and `local_api_credentials.yaml` (`url: http://127.0.0.1:8081`). The UFW bouncer config is also updated to match.

### AllowTcpForwarding is deferred to post_tasks

The `common` role applies SSH hardening but does **not** set `AllowTcpForwarding no`. If set early, Ansible's sftp file transfer mechanism fails mid-play. Each server playbook re-applies it in `post_tasks` after all file copies are complete. Exception: tpe-px1 leaves it enabled for VS Code Remote SSH development.

### VPN IPs are static and enforced at registration

Unlike CGNAT-based VPNs, Headscale assigns IPs from a deterministic prefix and the `tailscale` role forces the IP at `headscale nodes register --ip-addresses` time. The `vpn_ip` in `inventory/host_vars/<host>.yml` is the single source of truth — it cannot drift.

### ARM64 WAL-G uses `aarch64` in release filenames

`dpkg --print-architecture` returns `arm64` on ARM servers (tpe-px1-rmt1 is a CAX41). WAL-G GitHub release assets use `aarch64` in the filename. The `walg` role explicitly maps `arm64` → `aarch64` when constructing the download URL.

### Ansible always connects via public IPs

The operator's machine is never on the VPN. `ansible_host` in inventory is always the public IP. `vpn_ip` is used only in config templates, port bindings, and firewall rules — never as the SSH target.

### Authentik bootstrap token is single-use on first boot

`AUTHENTIK_BOOTSTRAP_TOKEN` is accepted as a Bearer token from the moment Authentik first starts. On subsequent starts the token is still valid (it was persisted to the DB). Ansible tasks are idempotent: `POST` requests that would create duplicates return 400, which the tasks treat as success. The token should never be rotated without updating the vault.

### Komodo API keys must be set post-first-deploy

`vault_komodo_api_key` and `vault_komodo_api_secret` are empty strings in a fresh vault. This is intentional — Komodo generates API keypairs via its UI after Core is running. The tpe-agent role tolerates empty keys on first deploy (the agent starts but cannot authenticate to Komodo until the keys are filled in and the playbook is re-run).

### Secrets management workflow

```bash
# Edit secrets
sops ansible/vars/vault.yml

# Rotate age key (requires re-encrypting vault)
age-keygen -o ~/.age/tpe-new.key
sops --decrypt ansible/vars/vault.yml > /tmp/vault-plain.yml
# Update .sops.yaml with new public key
sops --encrypt /tmp/vault-plain.yml > ansible/vars/vault.yml
shred -u /tmp/vault-plain.yml
```


## Persistent AI worker

The AI worker has a scoped Headscale-only production policy and an explicit first-bootstrap
public connection. See [the rollout runbook](../docs/tpe-ai-worker-runbook.md).
Use `tpe-ai-worker.yml` for the Ubuntu KVM guest; it is excluded from `tpe_all`. The Komodo
application stack stays on rmt1. Do not apply the older public-SSH container instructions.
