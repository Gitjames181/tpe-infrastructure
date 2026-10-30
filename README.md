# Thrilling Pursuit Enterprises — Core Technology Platform

**Operational Manual · v1.0**

Company No. 15624052 | Incorporated in England and Wales

---

## Table of Contents

1. [Executive Overview](#1-executive-overview)
2. [Architecture Overview](#2-architecture-overview)
3. [Deployment Guide](#3-deployment-guide)
4. [Initial Configuration](#4-initial-configuration)
5. [Joining the Infrastructure](#5-joining-the-infrastructure)
6. [Service Directory](#6-service-directory)
7. [Credentials Documentation](#7-credentials-documentation)
8. [Health Check Guide](#8-health-check-guide)
9. [Operational Procedures](#9-operational-procedures)
10. [Adding New Applications](#10-adding-new-applications)
11. [Redeployment Guide](#11-redeployment-guide)
12. [Backup and Disaster Recovery](#12-backup-and-disaster-recovery)
13. [Security](#13-security)
14. [Maintenance Schedule](#14-maintenance-schedule)
15. [Troubleshooting](#15-troubleshooting)
16. [Future Expansion](#16-future-expansion)

**Debugging a live fault?** Start with [`INCIDENT_LOG.md`](INCIDENT_LOG.md), not section 15.
Grep it for the literal error string first — it carries a symptom index, and several faults
recorded there were diagnosed once, forgotten, and then rediscovered during an outage.

---

## 1. Executive Overview

### What This Infrastructure Is

This repository contains the complete Infrastructure as Code (IaC) for the **Thrilling Pursuit Enterprises (TPE) Core Technology Platform** — a production-grade, self-hosted server cluster that underpins the entire technical operations of the business.

The platform is built on three dedicated Hetzner Cloud servers, connected via a private WireGuard VPN, and configured entirely through Ansible automation. A single command — `make deploy` — provisions and configures every service across the cluster from a clean state.

### Why It Exists

TPE operates a multi-brand, multi-store e-commerce and digital products business. The core platform provides the foundational technical services that all brands and applications depend on:

- **Secure private networking** between all infrastructure components
- **Identity and access management** for all internal tools and applications
- **Centralised database services** for application state
- **Container orchestration** across the cluster
- **DNS management** for the internal service mesh
- **Observability** across all three nodes
- **Security enforcement** via automated threat intelligence

This infrastructure replaces reliance on SaaS tooling for core infrastructure concerns, significantly reducing cost, increasing control, and enabling the architecture to scale horizontally.

### Architectural Philosophy

The platform is built on four principles:

1. **VPN-first access.** No internal service is exposed to the public internet. All administrative access and inter-service communication flows through an encrypted WireGuard VPN tunnel managed by Headscale. The only publicly accessible endpoints are the Headscale login server and the Authentik identity provider.

2. **Zero configuration drift.** Every server configuration is defined in this repository. Running `make deploy` on a fresh set of servers produces a fully configured, verified cluster. There is no manual configuration that is not codified here.

3. **Idempotent operations.** Every Ansible task is designed to run safely on an already-configured server. A re-deploy produces no changes on a healthy stack, and corrects any configuration drift it finds.

4. **Explicit over implicit.** Ports, subnets, secrets, and service bindings are all explicitly declared. Nothing is left to default discovery or runtime negotiation.

### How It Enables the Business

The platform provides the internal foundation that application teams build on top of. By running `make deploy`, a qualified engineer can stand up the complete platform on fresh servers and have it fully operational — with all services running, VPN connectivity established, DNS resolving, and databases ready — without any manual steps.

This means the entire business infrastructure can be recreated from scratch in under 30 minutes, providing genuine disaster recovery capability and enabling rapid environment provisioning as the business grows.

---

## 2. Architecture Overview

### Infrastructure Topology

The platform runs on three dedicated servers across two hosting providers, connected via a private Tailscale/Headscale VPN mesh. All servers can communicate with each other over encrypted WireGuard tunnels regardless of physical location.

| Node | Role | Public IP | VPN IP | Provider / Location |
|---|---|---|---|---|
| `tpe-px1` | Control Plane | `89.167.82.220` | `100.64.0.1` | Hetzner EU (primary) |
| `tpe-px1-rmt1` | Compute / Runtime | `152.53.116.230` | `100.64.0.2` | **netcup** EU (ARM64) |
| `tpe-dbx1` | Database Server | `204.168.152.247` | `100.64.0.3` | Hetzner EU (storage) |

> **`tpe-px1-rmt1` is a netcup VPS, not Hetzner.** This matters operationally: netcup
> blocks outbound UDP/53 to third-party resolvers, so `1.1.1.1`/`8.8.8.8` do not work
> from that host. See [DNS resilience](#dns-resilience--provider-fallback-resolvers).

VPN subnet: `100.64.0.0/10` (RFC 6598 CGNAT range — avoids conflicts with private network ranges).

### Architecture Diagram

```mermaid
graph TB
    subgraph Internet["Public Internet"]
        Admin["Administrator\n(local machine)"]
        Public["Public HTTPS\nthrillingpursuit.org"]
        Phone["Remote SIP phones\n(Yealink / softphones)"]
    end

    subgraph VPN["WireGuard VPN — 100.64.0.0/10"]
        subgraph PX1["tpe-px1 — Control Plane (100.64.0.1)"]
            Headscale["Headscale\nVPN Control Plane\n:8085"]
            Authentik["Authentik\nIdentity Provider\n:19000"]
            Komodo["Komodo Core\nContainer Management\n:9120"]
            Technitium["Technitium DNS\nInternal DNS\n:53 / :5380"]
            NginxPX1["nginx\nIngress / Proxy"]
            OpenVPN["OpenVPN\nconcentrator\n:1194/udp\nSIP endpoints → 10.9.0.0/24"]
        end

        subgraph PX1RMT["tpe-px1-rmt1 — Compute (100.64.0.2)"]
            KomodoP["Komodo Periphery\n:8120"]
            TPEAgent["TPE Agent\n:8083 (loopback)"]
            NetdataParent["Netdata\nstreaming parent\n:19999"]
            Stacks["Application Stacks\nAPISIX · Airflow · Superset\nCamel · Kafka · Schema Registry\n(tpe-control repo, not this one)"]
        end

        subgraph DBX1["tpe-dbx1 — Database (100.64.0.3)"]
            Postgres["PostgreSQL 16\n+ pgBouncer\n:5432 / :6432"]
            MySQL["MySQL 8.4\n:3306"]
            Redis["Redis 7\n:6379"]
            WALG["WAL-G\nS3 Archiving"]
        end
    end

    subgraph S3["Object Storage (external)"]
        Backups["WAL Archives\nBase Backups"]
    end

    Admin -->|"tailscale up\n--login-server"| Headscale
    Admin -->|"HTTPS :443"| Public
    Phone -.->|"UDP :1194\nx509 + CRL"| OpenVPN
    OpenVPN -->|"iptables OPENVPN-SIP-FORWARD\n→ 100.64.0.2:5060 + RTP only"| PX1RMT
    Public --> NginxPX1
    NginxPX1 -->|"proxy"| Headscale
    NginxPX1 -->|"proxy"| Authentik
    Headscale -->|"VPN keys"| PX1RMT
    Headscale -->|"VPN keys"| DBX1
    Komodo -->|"VPN :8120"| KomodoP
    KomodoP -->|"docker socket"| Stacks
    Stacks -->|"VPN :6432"| Postgres
    Stacks -->|"VPN :6379"| Redis
    TPEAgent -->|"VPN"| Komodo
    WALG -->|"S3 API"| Backups
    NetdataParent -.->|"stream :19999"| PX1
    NetdataParent -.->|"stream :19999"| DBX1
```

### Service Responsibilities

#### Headscale (tpe-px1)
Self-hosted WireGuard VPN control plane. Manages node registration, key exchange, and IP assignment for all servers and client machines. Exposes the login endpoint at `headscale.thrillingpursuit.org` — the only infrastructure endpoint that must remain publicly accessible. Every administrator joins via this server before gaining access to any internal service.

#### OpenVPN (tpe-px1)
Second tunnel listener on the public interface — `1194/udp`, added 2026-10-29 under Article 6 amendment and opened at the Hetzner Cloud Firewall 2026-10-30. Carries endpoints that cannot run a Tailscale client (desk phones — Yealink, Grandstream, Polycom) onto a dedicated `10.9.0.0/24` subnet. Mutual x509 + `tls-auth`; `crl-verify` is live and enforcement is proven (see `ansible/roles/openvpn_server/README.md` § Validation). An iptables filter chain at FORWARD/INPUT rule 1 restricts peers to `100.64.0.2:5060` + RTP range only — nothing else on the tailnet is reachable from a connected phone. The CA private key never leaves the operator workstation; the server only holds the public CA cert, its own server cert/key, DH, `ta.key`, and the current CRL. Managed by `ansible/roles/openvpn_server`.

#### Tailscale (all nodes)
WireGuard VPN client on each server. Connects to Headscale at startup and maintains an encrypted tunnel to every other node. Enables direct server-to-server communication over VPN IPs (`100.64.x.x`) regardless of physical network topology.

#### nginx (all nodes)
Custom-built nginx with ModSecurity WAF and QUIC/HTTP3 support. Acts as the ingress proxy on every server. On the control node it terminates public HTTPS with Let's Encrypt certificates and proxies Headscale and Authentik. On all nodes it serves internal `.tpe` vhosts over self-signed TLS, routing requests to local Docker containers.

#### Authentik (tpe-px1)
Identity provider offering SSO via OIDC, SAML, and OAuth2. All internal applications that require authentication integrate with Authentik. Accessible publicly at `authentik-aux.thrillingpursuit.org` and internally at `authentik.tpe`. Runs its own dedicated Postgres and Redis instances, independent of the main database server.

#### Technitium DNS (tpe-px1)
Internal DNS server managing the `.tpe` zone. Every internal service has an A record resolving to the VPN IP of its host. All three servers use `100.64.0.1` as their primary nameserver. Forwards all non-`.tpe` queries to `1.1.1.1` and `8.8.8.8`.

Because `100.64.0.1` is reachable **only over the VPN**, each server also carries two
fallback resolvers belonging to its own hosting provider, auto-detected and proven to
answer before being written. Those fallbacks are what allow a node to resolve the
Headscale control server — and therefore rejoin the VPN — when the overlay is down. See
[DNS resilience](#dns-resilience--provider-fallback-resolvers).

#### PostgreSQL + pgBouncer (tpe-dbx1)
Postgres 16 is the primary relational database. pgBouncer provides connection pooling in transaction mode — all application connections use `db.tpe:6432` (pgBouncer), never the direct Postgres port. Both are bound to the VPN IP only. WAL archiving continuously ships transaction logs to S3.

#### MySQL 8.4 (tpe-dbx1)
MySQL 8.4 LTS runs alongside Postgres for workloads that require MySQL-native features. Bound to the VPN IP on port 3306. Binary logging (ROW format, GTID mode) is enabled to support WAL-G continuous binlog archiving and point-in-time recovery.

#### Redis (tpe-dbx1)
Redis 7 with AOF persistence and LRU eviction. Used for caching, session state, and message brokering. Password-protected, VPN-bound, max 2 GB memory.

#### Komodo (tpe-px1 + tpe-px1-rmt1)
Komodo Core runs on tpe-px1 and provides the web UI for managing Docker stacks across the cluster. Komodo Periphery runs on tpe-px1-rmt1 and executes deployment instructions locally via the Docker socket. This pair enables centralised container orchestration without Kubernetes overhead.

#### CrowdSec (all nodes)
Community-powered intrusion detection system. Analyses system logs in real time, consults a global threat intelligence feed, and bans malicious IPs via iptables. LAPI runs on port 8081 on all nodes (changed from default 8080 to avoid conflicts with other services). CrowdSec Prometheus metrics are scraped by Netdata.

#### Netdata (all nodes)
Real-time system and container monitoring. tpe-px1-rmt1 acts as the streaming parent — tpe-px1 and tpe-dbx1 stream their metrics to it. The unified dashboard is at `netdata.tpe:19999`. CrowdSec metrics are collected via the Prometheus go.d plugin.

#### TPE Agent (tpe-px1-rmt1)
A Java application built from source during deploy. Provides the internal API for TPE's proprietary automation workflows. Built with Maven + JDK 21, packaged as a Docker image, and managed at runtime by Komodo via the control stack compose file.

#### WAL-G (tpe-dbx1)
Backup solution for both Postgres and MySQL. For Postgres: every WAL segment is shipped to S3 via `archive_command`, with daily full base backups and 7-day retention (~60 s RPO). For MySQL: binlogs are archived every 5 minutes (`wal-g-mysql wal-push`), with daily full base backups and 7-day retention (~5 min RPO). Both use separate S3 prefixes (`/postgres`, `/mysql`) under the same bucket.

### Communication Flow

```mermaid
sequenceDiagram
    participant Admin as Administrator
    participant HS as Headscale (tpe-px1)
    participant DNS as Technitium DNS
    participant Browser as Browser
    participant SVC as Internal Service

    Admin->>HS: tailscale up --login-server https://headscale.thrillingpursuit.org
    HS-->>Admin: WireGuard keys + VPN IP assigned
    Note over Admin: Now has VPN connectivity to 100.64.0.0/10

    Admin->>DNS: DNS query: komodo.tpe
    DNS-->>Admin: 100.64.0.1

    Browser->>SVC: HTTPS to https://komodo.tpe
    Note over Browser,SVC: Traffic flows over WireGuard tunnel
    SVC-->>Browser: HTTP 200
```

---

## 3. Deployment Guide

### Prerequisites

#### Ansible Controller (your local machine)

| Requirement | Version | Install |
|---|---|---|
| Python | 3.10+ | System or pyenv |
| Ansible | 2.14+ | `pip install ansible` |
| community.docker | >= 3.0.0 | `ansible-galaxy collection install community.docker` |
| community.sops | >= 1.6.0 | `ansible-galaxy collection install community.sops` |
| SOPS | Latest | `brew install sops` |
| age | Latest | `brew install age` |
| make | Any | System |

#### SSH Access

All three servers must be reachable as `root` using the key at `~/.ssh/id_ed25519_tpe`, which
is what `ansible_ssh_private_key_file` in `ansible/inventory/hosts.yml` points to. If your key
lives elsewhere, override it per-run rather than editing the inventory:

```bash
ansible-playbook playbooks/tpe-px1.yml -e ansible_ssh_private_key_file=~/.ssh/your_key
```

```bash
ssh -i ~/.ssh/id_ed25519_tpe root@89.167.82.220  'hostname'   # tpe-px1
ssh -i ~/.ssh/id_ed25519_tpe root@152.53.116.230 'hostname'   # tpe-px1-rmt1
ssh -i ~/.ssh/id_ed25519_tpe root@204.168.152.247 'hostname'  # tpe-dbx1
```

#### Age Encryption Key

The vault is encrypted with SOPS using an age keypair. The private key must be at `~/.age/tpe.key`.

```bash
ls -la ~/.age/tpe.key  # Verify existence
```

> **Critical:** The age key is the master credential. Keep a secure offline backup. Loss of this key means permanent loss of access to all encrypted secrets.

#### Server Requirements

| Spec | tpe-px1 | tpe-px1-rmt1 | tpe-dbx1 |
|---|---|---|---|
| OS | Ubuntu 22.04 LTS | Ubuntu 22.04 LTS | Ubuntu 22.04 LTS |
| Arch | x86_64 | ARM64 (aarch64) | x86_64 |
| RAM | 4 GB min | 4 GB min | 4 GB min |
| Disk | 40 GB | 40 GB | 80 GB |

> tpe-px1-rmt1 is ARM64. The custom nginx package and WAL-G binary are architecture-aware and select the correct builds automatically.

#### Public DNS Records (required before deploy)

| Type | Name | Value |
|---|---|---|
| A | `headscale.thrillingpursuit.org` | `89.167.82.220` |
| A | `authentik-aux.thrillingpursuit.org` | `89.167.82.220` |

> Let's Encrypt requires these A records to resolve before certbot can issue certificates. The deploy will fail at certificate issuance if they are missing or have not propagated.

#### Object Storage

A Backblaze B2 or S3-compatible bucket is required for WAL-G backups. Configure in the vault before deploying:

- `vault_s3_endpoint` — API endpoint URL
- `vault_s3_bucket` — bucket name
- `vault_s3_access_key` — access key ID
- `vault_s3_secret_key` — secret key

### Vault Setup

```bash
cd ansible

# View secrets
SOPS_AGE_KEY_FILE=~/.age/tpe.key sops -d vars/vault.yml

# Edit secrets
SOPS_AGE_KEY_FILE=~/.age/tpe.key sops vars/vault.yml
```

### Repository Setup

```bash
git clone <repository-url> tpe-infrastructure
cd tpe-infrastructure

# Install Ansible collections
ansible-galaxy collection install community.docker community.sops

# Verify connectivity
cd ansible
SOPS_AGE_KEY_FILE=~/.age/tpe.key ansible all -m ping
```

### Deploying

```bash
make deploy
```

**Deploy stages (in order):**

1. **headscale-server.yml** — Docker + nginx on tpe-px1, Let's Encrypt certificates, Headscale up, VPN user and pre-auth key created
2. **tailscale-enrol.yml** — Tailscale installed and enrolled on all three servers sequentially (`serial: 1`), each receiving its designated VPN IP
3. **tpe-px1.yml** — Full control plane: hardening, UFW, fail2ban, CrowdSec, Netdata, Docker, Headscale, Authentik, nginx, Technitium DNS, Komodo Core
4. **tpe-px1-rmt1.yml** — Compute node: same baseline, plus Docker, nginx, TPE Agent (Maven build), Komodo Periphery, control stack
5. **tpe-dbx1.yml** — Database node: same baseline, plus Docker, nginx, Postgres + pgBouncer, MySQL, Redis, WAL-G. SSH TCP forwarding locked down post-deploy.

**Expected duration:** 15–30 minutes on fresh servers.

> `bootstrap.yml` is a separate runbook for provisioning a new server before it is ready for the full deploy. It applies OS hardening and security tooling only, without any services.

---

## 4. Initial Configuration

Most configuration is automated by the deploy. The following steps must be completed manually after the first successful deploy.

### Headscale

Headscale is fully configured. Verify:

```bash
ssh root@89.167.82.220 'docker exec headscale headscale nodes list'
```

Expected: three nodes, all `online`.

### Technitium DNS

All `.tpe` A records are created automatically. Access the admin UI at `https://dns.tpe` after joining the VPN.

To add records for new services (or do it in code — see [Section 10](#10-adding-new-applications)):

1. Open `https://dns.tpe`
2. Log in with `vault_technitium_admin_password`
3. Navigate to **Zones → tpe → Add Record**

### Authentik

1. Open `https://authentik-aux.thrillingpursuit.org/if/flow/initial-setup/`
2. Log in with email `admin@thrillingpursuit.org` and `vault_authentik_bootstrap_password`
3. Change the admin password immediately
4. Configure your identity sources, SSO applications, and policies as needed

### Komodo

**First login — create the admin account:**

1. Open `https://komodo.tpe` in your browser (VPN required)
2. You will see a registration form — the first user to register automatically becomes the admin
3. Enter your chosen username and password and submit
4. Confirm you can log in and access the full UI

**Lock down registration:**

Once your admin account is confirmed, disable open registration so no other users can self-sign-up:

```bash
ssh root@100.64.0.1 "sed -i 's/KOMODO_ENABLE_NEW_USERS: \"true\"/KOMODO_ENABLE_NEW_USERS: \"false\"/' /opt/komodo/compose.yml && docker compose -f /opt/komodo/compose.yml up -d --force-recreate komodo-core"
```

**Wire up the Periphery server:**

5. **Servers → Add Server → `http://100.64.0.2:8120`**, passkey from `vault_komodo_passkey`

**Generate an API keypair for automation:**

6. In the Komodo UI go to **Settings → API Keys → Create**
7. Copy the key and secret, then add them to the vault:

```bash
sops ansible/vars/vault.yml
# Set vault_komodo_api_key and vault_komodo_api_secret
```

8. Re-render the agent's `.env` to inject the keys. The role is tagged, so this does not need a
   full host redeploy:

```bash
cd ansible
ansible-playbook playbooks/tpe-px1-rmt1.yml --tags tpe_agent
```

> The agent is a **future project** — a control surface intended to manage stacks, which is why it
> lives in this repo rather than the control stack. What exists today is the Spring Boot skeleton
> plus Docker/Komodo/Netdata proxy endpoints. See `docs/CONTROL_PANEL.md` for its actual state, and
> note it binds `127.0.0.1:8083` (not 8082 — `tpe-mautic` took that port; see
> [INCIDENT_LOG.md](INCIDENT_LOG.md) INC-2026-09-10-11).

**Register the control stack:**

9. Register the control stack from `/opt/stacks/control/` on tpe-px1-rmt1

### PostgreSQL

Application role and `authentik` database are created automatically. To create additional databases:

```bash
ssh root@204.168.152.247
docker exec postgres psql -U <vault_pg_superuser> -d postgres \
  -c "CREATE DATABASE myapp OWNER <vault_pg_app_user>;"
```

### CrowdSec

Running and monitoring on all nodes from first deploy. Optionally enrol in the CrowdSec console for community threat sharing:

```bash
ssh root@89.167.82.220 'cscli capi register'
```

---

## 5. Joining the Infrastructure

All internal services are exclusively accessible over the WireGuard VPN. Every administrator must join the VPN before accessing any internal service.

### Step 1: Install Tailscale

```bash
# macOS
brew install tailscale

# Linux
curl -fsSL https://tailscale.com/install.sh | sh
```

Windows: download from [tailscale.com/download](https://tailscale.com/download).

### Step 2: Configure DNS

The `.tpe` zone is served by Technitium at `100.64.0.1`. Tailscale's built-in magic DNS does not work with self-hosted Headscale, so you must configure systemd-resolved directly and disable Tailscale's DNS push.

```bash
sudo mkdir -p /etc/systemd/resolved.conf.d
sudo tee /etc/systemd/resolved.conf.d/tpe-dns.conf > /dev/null <<EOF
[Resolve]
DNS=100.64.0.1
Domains=~tpe
EOF
sudo systemctl restart systemd-resolved
```

Also remove `mdns4_minimal [NOTFOUND=return]` from `/etc/nsswitch.conf` if present — it intercepts `.tpe` lookups before they reach the DNS resolver:

```bash
sudo python3 -c "
import re, pathlib
p = pathlib.Path('/etc/nsswitch.conf')
txt = p.read_text()
txt = re.sub(r'(^hosts:\s+.*?)\s+mdns4_minimal\s+\[NOTFOUND=return\]', r'\1', txt, flags=re.M)
p.write_text(txt)
"
```

For persistent reconnects (VPN drops, laptop sleep), add a NetworkManager dispatcher that automatically restores DNS when the VPN reconnects:

```bash
sudo tee /etc/NetworkManager/dispatcher.d/99-tailscale-dns > /dev/null <<'EOF'
#!/bin/bash
[ "$1" = "tailscale0" ] && [ "$2" = "up" ] && systemctl restart systemd-resolved
EOF
sudo chmod +x /etc/NetworkManager/dispatcher.d/99-tailscale-dns
```

### Step 3: Join the VPN

```bash
sudo tailscale up --login-server https://headscale.thrillingpursuit.org --accept-dns=false
```

This opens a browser authentication URL. Approve the device in your browser. Once connected, restart systemd-resolved to flush any stale DNS state tailscaled may have injected before the `--accept-dns=false` flag took effect:

```bash
sudo systemctl restart systemd-resolved
```

Alternatively, an administrator can issue a pre-auth key:

```bash
# On tpe-px1 — generate a key
ssh root@89.167.82.220 'docker exec headscale headscale preauthkeys create --user default --reusable --expiration 24h'

# On the new machine — use the key
sudo tailscale up \
  --login-server https://headscale.thrillingpursuit.org \
  --accept-dns=false \
  --auth-key <preauthkey>
```

### Step 4: Verify Connection

```bash
tailscale status
# Should list tpe-px1, tpe-px1-rmt1, tpe-dbx1 as connected

tailscale ip
# Your machine receives the next sequential IP (e.g. 100.64.0.4)
```

### Step 5: Verify DNS

```bash
ping komodo.tpe    # Should resolve to 100.64.0.1
ping db.tpe        # Should resolve to 100.64.0.3
```

> **Linux:** Run `resolvectl status` and confirm the Global section shows `Current DNS Server: 100.64.0.1` with `~tpe` domain routing.

### Step 6: Access Services

| Service | URL |
|---|---|
| Komodo | `https://komodo.tpe` |
| Authentik | `https://authentik.tpe` |
| Technitium DNS | `https://dns.tpe` |
| Netdata | `https://netdata.tpe` |

> `.tpe` services use a self-signed TLS certificate. Accept the browser security exception on first visit — traffic is encrypted end-to-end over the VPN tunnel.

### Revoking Access

```bash
# On tpe-px1
docker exec headscale headscale nodes list
docker exec headscale headscale nodes delete --identifier <ID>
```

---

## 6. Service Directory

| Service | Internal URL | Public URL | Purpose | Auth | VPN Required |
|---|---|---|---|---|---|
| **Headscale** | `headscale.tpe` | `headscale.thrillingpursuit.org` | VPN control plane | Headscale credentials | No (is the VPN) |
| **OpenVPN** | — | `89.167.82.220:1194/udp` | Authenticated remote SIP endpoints onto `10.9.0.0/24` | mutual x509 (CA on operator workstation) + `tls-auth` + CRL | No (is a tunnel) |
| **Authentik** | `authentik.tpe` | `authentik-aux.thrillingpursuit.org` | Identity provider / SSO | Authentik admin | No (public) / Yes (internal) |
| **Komodo Core** | `komodo.tpe` | — | Container orchestration | Komodo credentials | Yes |
| **Technitium DNS** | `dns.tpe` | — | Internal DNS admin | `vault_technitium_admin_password` | Yes |
| **Netdata** | `netdata.tpe` | — | Infrastructure monitoring | None (VPN-only access) | Yes |
| **TPE Agent** | `tpe-agent.tpe` | — | Internal automation API | `vault_agent_api_key` | Yes |
| **APISIX** | `apisix.tpe` | — | API gateway | APISIX admin | Yes |
| **Airflow** | `airflow.tpe` | — | Workflow scheduler | Airflow credentials | Yes |
| **Superset** | `superset.tpe` | — | Business intelligence | Superset credentials | Yes |
| **Camel** | `camel.tpe` | — | Integration platform | Internal | Yes |
| **Schema Registry** | `schema-registry.tpe` | — | Confluent Schema Registry | None (VPN-only access) | Yes |
| **Kafka** | `kafka.tpe:9092` | — | Message broker | PLAINTEXT — no client certs | Yes — TCP only |
| **PostgreSQL direct** | `db.tpe:5432` | — | Primary database (admin only) | `vault_pg_superuser` | Yes |
| **pgBouncer** | `db.tpe:6432` | — | Connection pooler (apps) | `vault_pg_app_user` | Yes |
| **MySQL** | `db.tpe:3306` | — | MySQL database | `vault_mysql_app_user` | Yes — TCP only |
| **Redis** | `redis.tpe:6379` | — | Cache / session | `vault_redis_password` | Yes — TCP only |

### Who owns which of the above

Ownership was genuinely ambiguous until 2026-09-10 — this repo carried a full second copy of the
control stack that was never deployed, while a different repo ran the real one. Both were being
maintained. The split is now:

| Rows | Owned by | Deployed by |
|---|---|---|
| Headscale, Authentik, Komodo Core, Technitium DNS, Netdata, PostgreSQL, pgBouncer, MySQL, Redis | **this repo** | Ansible |
| TPE Agent | **this repo** (`roles/tpe_agent`) | Ansible → `/opt/tpe-agent` |
| APISIX, Airflow, Superset, Camel, Schema Registry, Kafka | **`Gitjames181/tpe-control`** | Komodo Resource Sync → `/opt/stacks/tpe-control` |

This repo still owns the *host* those last six run on — Docker, the nginx package, ufw, the VPN,
and every `.tpe` DNS record above — but not their compose definitions and not their vhost
content. `stacks/control/` and the five control-stack vhosts in
`roles/custom_nginx/templates/tpe-internal.conf.j2` were deleted; do not recreate them.

> **Correction.** This section previously said APISIX, Airflow, Superset, Camel and Kafka were
> "not deployed by default … no running containers", while `ansible/README.md` simultaneously
> documented them as deployed with an image/port table. Both were wrong. They *are* deployed and
> running on `tpe-px1-rmt1` (`100.64.0.2`), from the `tpe-control` repo via Komodo. As of
> 2026-09-10 Kafka, Schema Registry, etcd and Superset are healthy; Airflow cannot authenticate
> to Postgres and APISIX serves correctly but has no routes provisioned, so `apisix.tpe/` 404s.
> See `INCIDENT_LOG.md` and that repo's `CLAUDE.md`.

> **TPE Agent is a future project, deliberately half-built.** It is intended to manage stacks —
> a control surface for the tech stack itself, which is why it is *not* part of the control
> stack. Today it exposes only Spring Boot's `/actuator/health` on `127.0.0.1:8083`. Its vhost
> pointed at `127.0.0.1:8082` for six weeks after `tpe-mautic` took that port, so
> `tpe-agent.tpe` answered with the Mautic dashboard and every health check passed. See
> `docs/CONTROL_PANEL.md`.

---

## 7. Credentials Documentation

### Secret Storage

All secrets live in **`ansible/vars/vault.yml`** — a SOPS-encrypted YAML file that can only be decrypted with the age private key at `~/.age/tpe.key`. No passwords or keys exist in plaintext anywhere in this repository.

### Accessing Secrets

```bash
cd ansible

# View all secrets (read-only)
SOPS_AGE_KEY_FILE=~/.age/tpe.key sops -d vars/vault.yml

# Edit secrets
SOPS_AGE_KEY_FILE=~/.age/tpe.key sops vars/vault.yml
```

### Age Key Management

The age private key is the master credential for the entire platform.

- Store it in a password manager (1Password, Bitwarden)
- Keep at least two secure offline backups in separate locations
- Never commit it to version control
- Never transmit it in plaintext

**Adding a co-administrator:**

```bash
# Get their age public key
# Add it to .sops.yaml under the age recipients list
# Re-encrypt the vault to include their key
SOPS_AGE_KEY_FILE=~/.age/tpe.key sops updatekeys ansible/vars/vault.yml
```

### Secret Inventory

| Variable | Category | Used By | Rotation |
|---|---|---|---|
| `vault_agent_api_key` | TPE Agent | tpe-agent service | As needed |
| `vault_komodo_api_key` | Komodo | Ansible / integrations | As needed |
| `vault_komodo_api_secret` | Komodo | Ansible / integrations | As needed |
| `vault_komodo_passkey` | Komodo | Core ↔ Periphery auth | As needed |
| `vault_komodo_secret_key` | Komodo | JWT signing | At breach |
| `vault_netdata_stream_key` | Netdata | Inter-node streaming | Annually |
| `vault_authentik_secret_key` | Authentik | Session signing | At breach |
| `vault_authentik_db_password` | Authentik | Authentik → internal Postgres | Annually |
| `vault_authentik_bootstrap_token` | Authentik | Bootstrap API | After initial setup |
| `vault_authentik_bootstrap_password` | Authentik | Admin first login | Immediately after first login |
| `vault_pg_superuser` | PostgreSQL | Superuser username | — |
| `vault_pg_password` | PostgreSQL | Superuser password | Annually |
| `vault_pg_app_user` | PostgreSQL | App role username | — |
| `vault_pg_app_password` | PostgreSQL | App role password | Annually |
| `vault_redis_password` | Redis | Redis AUTH | Annually |
| `vault_s3_endpoint` | Object Storage | WAL-G | On provider change |
| `vault_s3_bucket` | Object Storage | WAL-G | — |
| `vault_s3_access_key` | Object Storage | WAL-G | Annually |
| `vault_s3_secret_key` | Object Storage | WAL-G | Annually |
| `vault_technitium_admin_password` | DNS | Admin UI | Annually |

### Rotating a Secret

1. Edit the vault: `SOPS_AGE_KEY_FILE=~/.age/tpe.key sops ansible/vars/vault.yml`
2. Update the value and save
3. Redeploy the affected role: `make deploy` or target a specific role with `--tags`
4. If the service is live (e.g. Postgres password), rotate at the database level simultaneously

---

## 8. Health Check Guide

Run after every deploy or following any incident.

```bash
PX1=89.167.82.220
PX1RMT=152.53.116.230
DBX1=204.168.152.247
```

---

### Check 1 — VPN: All nodes online

```bash
ssh root@$PX1 'docker exec headscale headscale nodes list'
```

**Expected:** Three rows — tpe-px1 (`100.64.0.1`), tpe-px1-rmt1 (`100.64.0.2`), tpe-dbx1 (`100.64.0.3`) — all showing `online`.

**If it fails:**
- Check tailscaled on the offline node: `systemctl status tailscaled`
- Restart tailscaled: `systemctl restart tailscaled`
- Verify Headscale is running: `ssh root@$PX1 'docker ps | grep headscale'`

---

### Check 2 — DNS: `.tpe` resolution from all nodes

```bash
ssh root@$PX1    'dig +short komodo.tpe @127.0.0.1'
ssh root@$PX1RMT 'dig +short komodo.tpe'
ssh root@$DBX1   'dig +short komodo.tpe'
```

**Expected:** `100.64.0.1` from all three.

**If it fails:**
- Check Technitium: `ssh root@$PX1 'docker ps | grep technitium'`
- Check `/etc/resolv.conf` on the failing node — should show `nameserver 100.64.0.1` first, then two provider resolvers
- Repair it in place: `ssh root@<node> '/usr/local/sbin/tpe-dns-watchdog'` (prints what it does)
- Do **not** run `resolvectl revert` — `/etc/resolv.conf` is a static file that deliberately bypasses systemd-resolved, and reverting will replace the proven fallbacks with resolved's stub

---

### Check 3 — Authentik: Health endpoint

```bash
ssh root@$PX1 'curl -sf http://127.0.0.1:19000/-/health/ready/ && echo OK'
```

**Expected:** `OK`

**If it fails:** Check container logs: `docker logs authentik-server --tail 50`. On first boot, migrations take 2–5 minutes — wait and retry.

---

### Check 4 — Komodo Core: API responding

```bash
ssh root@$PX1 'curl -sf http://127.0.0.1:9120/ -o /dev/null -w "%{http_code}"'
```

**Expected:** `200`

**If it fails:** `docker logs komodo-core --tail 50` and `docker ps | grep komodo-mongo`

---

### Check 5 — Technitium DNS: Admin API

```bash
ssh root@$PX1 'curl -sf http://127.0.0.1:5380/ -o /dev/null && echo OK'
```

**Expected:** `OK`

**If it fails:** `docker logs technitium --tail 30`

---

### Check 6 — PostgreSQL: Accepting connections

```bash
ssh root@$DBX1 'docker exec postgres pg_isready'
```

**Expected:** `/var/run/postgresql:5432 - accepting connections`

**If it fails:** Check disk space (`df -h`) and container logs (`docker logs postgres --tail 50`).

---

### Check 7 — Redis: Auth enforced and responding

```bash
ssh root@$DBX1 'docker exec redis redis-cli ping'
```

**Expected:** `NOAUTH Authentication required.`

> `NOAUTH` confirms both that Redis is running AND that authentication is correctly enforced. A bare `PONG` would mean auth is misconfigured.

**If it fails:** `docker logs redis --tail 30`

---

### Check 8 — CrowdSec: LAPI on all nodes

```bash
for IP in $PX1 $PX1RMT $DBX1; do
  ssh root@$IP 'cscli version 2>&1 | head -1' && echo "$IP OK"
done
```

**Expected:** Version string + `OK` for each node.

**If it fails:** `systemctl status crowdsec` → `systemctl reset-failed crowdsec && systemctl restart crowdsec`

---

### Check 9 — Netdata: Reachable on VPN IP

```bash
ssh root@$PX1 'curl -sf http://100.64.0.1:19999/api/v1/info | python3 -c "import sys,json; print(json.load(sys.stdin)[\"version\"])"'
```

**Expected:** Netdata version string (e.g. `v2.10.4`).

**If it fails:** `systemctl status netdata` → `systemctl restart netdata`

---

### Check 10 — Public HTTPS: Headscale status

```bash
curl -sf https://headscale.thrillingpursuit.org/health && echo OK
```

**Expected:** `{"status":"pass"}OK`

**If it fails:** Check nginx (`systemctl status nginx`), check TLS certificate (`certbot certificates`), check Headscale container (`docker ps | grep headscale`).

---

### Check 11 — nginx `.tpe` ingress: VPN routing

```bash
ssh root@$PX1 'curl -sk https://komodo.tpe/ -o /dev/null -w "%{http_code}"'
```

**Expected:** `200` or `302`

**If it fails (502/503):** Backend container is down. Check `docker ps | grep komodo-core` and test directly: `curl http://127.0.0.1:9120/`

---

### Check 12 — TPE Agent: Container healthy

```bash
ssh root@$PX1RMT 'docker ps --filter name=tpe-agent --format "{{.Status}}"'
```

**Expected:** `Up X minutes (healthy)`

**If it fails:** `docker logs tpe-agent --tail 50`. If image is missing, rebuild: `ansible-playbook playbooks/tpe-px1-rmt1.yml --tags tpe_agent`

---

### Automated Health Check Script

Lives at [`scripts/health-check.sh`](scripts/health-check.sh) — it used to exist only as a
copy-paste block in this README, which meant it was never actually run.

```bash
bash scripts/health-check.sh   # exit 0 = all green
```

Overridable via env: `PX1`, `PX1RMT`, `DBX1`, `SSH_KEY`, `CONTROL_NAME`.

Section 1 is the important addition. The previous version only asserted that `komodo.tpe`
resolved — which always passed, because the internal resolver is `nameserver` #1 and
answered everything while the VPN was up. Both public fallbacks on `tpe-px1-rmt1` had been
dead since provisioning and this script reported green for six weeks, right up to the
outage. So section 1 deliberately tests the resolvers that are **not** currently in use:

- every non-VPN nameserver in `/etc/resolv.conf` answers a live UDP/53 query
- `/etc/resolv.conf` has not been clobbered by Tailscale MagicDNS
- `tailscale debug prefs` shows `CorpDNS: false`
- the DNS watchdog is scheduled

A failure there means *"this host will be unreachable after its next VPN interruption"* —
the class of fault that must never wait for an outage to be discovered. See
[DNS resilience](#dns-resilience--provider-fallback-resolvers).

---

## 9. Operational Procedures

### Restarting Services

**Docker stack:**

```bash
ssh root@<node-ip>
cd /opt/<service>
docker compose restart
# To fully recreate containers:
docker compose down && docker compose up -d
```

**Systemd service:**

```bash
systemctl restart crowdsec
systemctl restart netdata
systemctl restart nginx
systemctl restart tailscaled
```

### Updating Docker Images

For Komodo-managed stacks: use the Komodo web UI to pull and redeploy.

For Ansible-managed services:

```bash
ssh root@<node-ip>
cd /opt/<service>
docker compose pull && docker compose up -d
```

To update a pinned version (e.g. Authentik `2024.12.3`): update the image tag in `ansible/roles/<role>/templates/compose.yml.j2` and run `make deploy`.

### Deploying a Specific Role

```bash
cd ansible

# Redeploy Authentik only
SOPS_AGE_KEY_FILE=~/.age/tpe.key ansible-playbook playbooks/tpe-px1.yml --tags authentik

# Redeploy CrowdSec on all nodes
SOPS_AGE_KEY_FILE=~/.age/tpe.key ansible-playbook playbooks/deploy.yml --tags crowdsec

# Redeploy Postgres and Redis
SOPS_AGE_KEY_FILE=~/.age/tpe.key ansible-playbook playbooks/tpe-dbx1.yml --tags postgres,redis
```

### Log Locations

| Service | How to view |
|---|---|
| nginx | `tail -f /var/log/nginx/access.log` |
| Tailscale | `journalctl -u tailscaled -f` |
| CrowdSec | `journalctl -u crowdsec -f` |
| fail2ban | `tail -f /var/log/fail2ban.log` |
| Authentik | `docker logs -f authentik-server` |
| Komodo Core | `docker logs -f komodo-core` |
| Headscale | `docker logs -f headscale` |
| Technitium | `docker logs -f technitium` |
| Postgres | `docker logs -f postgres` |
| Redis | `docker logs -f redis` |
| TPE Agent | `docker logs -f tpe-agent` |
| WAL-G backup | `tail -f /var/log/walg-backup.log` |

### Certificate Renewal

Certbot renews automatically via cron at 03:00 UTC daily. Manual renewal:

```bash
ssh root@89.167.82.220
certbot renew --nginx
systemctl reload nginx
```

Check expiry:

```bash
ssh root@89.167.82.220 'certbot certificates'
```

---

## 10. Adding New Applications

### Process Summary

1. Create a Docker Compose file for the service
2. Register the stack in Komodo (for lifecycle management)
3. Add a `.tpe` DNS A record
4. Add a nginx vhost entry
5. Optionally wire up Authentik SSO

### Example: Internal Docker Application on tpe-px1-rmt1

**Step 1 — Compose file** at `/opt/stacks/myapp/compose.yml`:

```yaml
services:
  myapp:
    image: myorg/myapp:latest
    container_name: myapp
    restart: unless-stopped
    ports:
      - "127.0.0.1:8300:8000"
    environment:
      DATABASE_URL: "postgresql://<app_user>:<app_password>@db.tpe:6432/myapp"
      REDIS_URL: "redis://:<redis_password>@redis.tpe:6379/0"
```

**Step 2 — Register in Komodo:** Open `https://komodo.tpe` → Stacks → Create Stack → point to compose file on tpe-px1-rmt1 → Deploy.

**Step 3 — DNS record** in `ansible/roles/technitium_dns/vars/main.yml`:

```yaml
tpe_dns_records:
  - { name: "myapp", ip: "100.64.0.2" }
```

Redeploy DNS: `ansible-playbook playbooks/tpe-px1.yml --tags technitium_dns`

**Step 4 — nginx vhost** in `ansible/roles/custom_nginx/templates/tpe-internal.conf.j2`:

```nginx
server {
    listen 443 ssl;
    http2 on;
    server_name myapp.tpe;

    ssl_certificate     /etc/ssl/tpe-internal/tpe-internal.crt;
    ssl_certificate_key /etc/ssl/tpe-internal/tpe-internal.key;

    location / {
        proxy_pass http://127.0.0.1:8300;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
    }
}
```

Redeploy nginx: `ansible-playbook playbooks/tpe-px1-rmt1.yml --tags custom_nginx`

**Step 5 — Authentik SSO (optional):**

1. Create an Authentik application and Proxy provider at `https://authentik.tpe`
2. Add forward auth to the nginx vhost:

```nginx
location / {
    auth_request        /outpost.goauthentik.io/auth/nginx;
    error_page 401 =    @goauthentik_proxy_signin;
    auth_request_set    $auth_cookie $upstream_http_set_cookie;
    add_header          Set-Cookie $auth_cookie;
    proxy_pass          http://127.0.0.1:8300;
    proxy_set_header    Host $host;
}

location /outpost.goauthentik.io {
    proxy_pass https://authentik.tpe/outpost.goauthentik.io;
    proxy_set_header Host $host;
    proxy_set_header X-Original-URL $scheme://$http_host$request_uri;
}

location @goauthentik_proxy_signin {
    return 302 /outpost.goauthentik.io/start?rd=$request_uri;
}
```

### Example: Public Website with SSL

1. Add A record in public DNS: `store.thrillingpursuit.org → 89.167.82.220`
2. Add a certbot entry and nginx server block in `tpe-px1.conf.j2`:

```nginx
server {
    listen 443 ssl;
    http2 on;
    server_name store.thrillingpursuit.org;

    ssl_certificate     /etc/letsencrypt/live/store.thrillingpursuit.org/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/store.thrillingpursuit.org/privkey.pem;

    location / {
        proxy_pass http://127.0.0.1:<port>;
        proxy_set_header Host $host;
        proxy_set_header X-Forwarded-Proto https;
    }
}
```

3. Add the domain to the certbot task in `ansible/roles/custom_nginx/tasks/main.yml`
4. Redeploy: `ansible-playbook playbooks/tpe-px1.yml --tags custom_nginx`

### Example: REST API (Internal)

1. Deploy API container on the appropriate node bound to `127.0.0.1:<port>`
2. Add `api.tpe` DNS record pointing to that node's VPN IP
3. Add nginx vhost for `api.tpe`
4. Use API key auth at the application level — Authentik forward auth is optional for internal APIs

---

## 11. Redeployment Guide

A complete rebuild from scratch. Assumes all servers are freshly provisioned Ubuntu 22.04 LTS.

### Prerequisites Checklist

- [ ] Age private key available at `~/.age/tpe.key`
- [ ] SSH access to all three servers as `root`
- [ ] Ansible and collections installed on the controller machine
- [ ] Public DNS A records created and propagated for `headscale.thrillingpursuit.org` and `authentik-aux.thrillingpursuit.org`
- [ ] Repository cloned locally

### Step 1: Update IPs (if servers changed)

```yaml
# ansible/inventory/hosts.yml
tpe-px1:
  ansible_host: <new-ip>
tpe-px1-rmt1:
  ansible_host: <new-ip>
tpe-dbx1:
  ansible_host: <new-ip>
```

### Step 2: Verify Server Access

```bash
ssh root@<tpe-px1-ip>     'python3 --version && uname -m'
ssh root@<tpe-px1-rmt1-ip> 'python3 --version && uname -m'
ssh root@<tpe-dbx1-ip>    'python3 --version && uname -m'
```

### Step 3: Verify DNS Propagation

```bash
dig +short headscale.thrillingpursuit.org
dig +short authentik-aux.thrillingpursuit.org
```

Both should return the new tpe-px1 IP.

### Step 4: Verify Vault Access

```bash
cd ansible
SOPS_AGE_KEY_FILE=~/.age/tpe.key sops -d vars/vault.yml | head -3
```

### Step 5: Deploy

```bash
make deploy
```

Wait for completion (15–30 minutes). All three nodes should complete with 0 failures.

### Step 6: Restore Data (if recovering from disaster)

If this is a disaster recovery rebuild and data needs to be restored from backups:

**Restore Postgres from WAL-G:**

```bash
ssh root@204.168.152.247

# Stop Postgres
cd /opt/postgres && docker compose down

# Clear data directory
rm -rf /opt/postgres/data/*

# Restore latest base backup
docker run --rm \
  -v /opt/postgres/data:/var/lib/postgresql/data \
  --env-file /etc/walg/walg.env \
  -v /usr/local/bin/wal-g:/usr/local/bin/wal-g \
  postgres:16 \
  wal-g backup-fetch /var/lib/postgresql/data LATEST

# Signal WAL replay
touch /opt/postgres/data/recovery.signal

# Start Postgres (replays WAL from S3 to achieve consistency)
docker compose up -d

# Monitor recovery
docker logs -f postgres
```

**Restore Authentik from dump:**

```bash
ssh root@89.167.82.220
cd /opt/authentik && docker compose up -d authentik-db
# Transfer and restore the pg_dump file
gunzip < /path/to/authentik-backup.sql.gz | docker exec -i authentik-db psql -U authentik authentik
docker compose up -d
```

### Step 7: Rejoin Administrator Machines

VPN node records are reset on a full rebuild. Each administrator must rejoin:

```bash
sudo tailscale up --login-server https://headscale.thrillingpursuit.org
```

### Step 8: Verify

Run the automated health check script from [Section 8](#check-automated-health-check-script). All 16 checks must pass.

---

## 12. Backup and Disaster Recovery

### Automated Backups

| Data | Method | Schedule | Retention | Storage |
|---|---|---|---|---|
| Postgres WAL (continuous) | WAL-G `archive_command` | Every WAL segment (~60 s) | 7 base backups | S3 |
| Postgres base backup | WAL-G cron | Daily 02:00 UTC | 7 days | S3 |
| Infrastructure config | Git | Every commit | Full history | Git repository |
| Secrets | SOPS vault in Git | Every commit | Full history | Git repository |

### What Requires Manual Backup

| Data | Recommended method | Frequency |
|---|---|---|
| Authentik Postgres | `pg_dump` from authentik-db container | Weekly |
| Redis AOF snapshot | `BGREWRITEAOF` + copy | Weekly |
| Age private key | Password manager + offline backup | Monthly verification |

> The Docker volumes for Komodo (MongoDB), Headscale (SQLite), and Technitium (zone data) are all **reconstructable from the Ansible deploy**. A full redeploy recreates them. They do not require manual backup.

### PostgreSQL Backup Operations

```bash
# Verify archiving is current
ssh root@204.168.152.247 \
  'docker exec postgres psql -U <vault_pg_superuser> \
   -c "SELECT last_archived_time, last_failed_time FROM pg_stat_archiver;"'

# List available base backups
ssh root@204.168.152.247 'docker exec postgres wal-g backup-list'

# Trigger an on-demand base backup
ssh root@204.168.152.247 \
  'docker exec postgres wal-g backup-push /var/lib/postgresql/data'
```

**Point-in-time recovery (PITR):**

Before starting Postgres after a base backup restore, add to `postgresql.conf`:

```ini
recovery_target_time = '2026-01-15 14:30:00'
recovery_target_action = 'promote'
```

Postgres will replay WAL from S3 up to that timestamp then stop.

### Authentik Backup

```bash
# Backup
ssh root@89.167.82.220 \
  'docker exec authentik-db pg_dump -U authentik authentik' | \
  gzip > backups/authentik-$(date +%Y%m%d).sql.gz

# Restore
gunzip < backups/authentik-<date>.sql.gz | \
  ssh root@89.167.82.220 'docker exec -i authentik-db psql -U authentik authentik'
```

### Redis Backup

```bash
# Force AOF rewrite (compact the file)
ssh root@204.168.152.247 'docker exec redis redis-cli -a <password> BGREWRITEAOF'

# Copy the AOF file off-server
ssh root@204.168.152.247 \
  'docker run --rm -v redis_data:/data alpine cat /data/appendonly.aof' | \
  gzip > backups/redis-$(date +%Y%m%d).aof.gz
```

### Recovery Priority Order

In a full disaster scenario, restore in this sequence:

1. **Headscale** — VPN control plane; all nodes need it to reconnect
2. **Tailscale on all nodes** — establishes encrypted inter-node connectivity
3. **Technitium DNS** — `.tpe` resolution for all subsequent service access
4. **PostgreSQL** — application data foundation; restore from WAL-G
5. **Redis** — session and cache layer; restore from AOF if needed
6. **Authentik** — identity provider; restore from pg_dump
7. **Komodo** — orchestration platform
8. **All other services** — via Komodo stacks

### Recovery Time Objectives

| Scenario | Expected RTO |
|---|---|
| Single service failure | 2–10 minutes (restart container) |
| Single server failure | 30–60 minutes (rebuild from Ansible) |
| Full platform rebuild (no data loss) | 20–30 minutes |
| Full platform rebuild + Postgres PITR | 45–90 minutes (depending on WAL replay volume) |

---

## 13. Security

### VPN-First Access Model

UFW on every server defaults to `deny-all` ingress. Only these ports are publicly accessible:

| Port | Protocol | Purpose |
|---|---|---|
| 22 | TCP | SSH (key-only, protected by fail2ban + CrowdSec) |
| 80 | TCP | HTTP (ACME challenge + HTTPS redirect; tpe-px1 only) |
| 443 | TCP | HTTPS ingress (tpe-px1 only) |
| 41641 | UDP | Tailscale WireGuard VPN formation (all nodes) |

Every other service port — Postgres, Redis, Komodo, Authentik, Netdata, CrowdSec LAPI, and all application ports — is bound exclusively to VPN IPs (`100.64.x.x`). An attacker with access to the public internet sees only SSH, HTTP, and encrypted WireGuard traffic.

### Zero Trust Principles

Access to any internal resource requires two independent authentication factors:

1. **Network membership** — Active WireGuard VPN session managed by Headscale. All inter-node and client-to-service traffic flows through encrypted tunnels.
2. **Application authentication** — Service-level credentials (Authentik SSO, API keys, database passwords). VPN membership alone grants network access but not service access.

### Network Segmentation

| Layer | Range | Accessible to |
|---|---|---|
| Public internet | `0.0.0.0/0` | SSH, HTTP, HTTPS, WireGuard (41641/udp), **OpenVPN (1194/udp — tpe-px1 only; see §13 → OpenVPN concentrator)** |
| OpenVPN peer subnet | `10.9.0.0/24` | Only `100.64.0.2:5060` + RTP range on `tpe-px1-rmt1` — enforced by `OPENVPN-SIP-{INPUT,FORWARD}` iptables chains at FORWARD/INPUT rule 1 on `tpe-px1` |
| Hetzner private network | `10.0.1.0/24` | All traffic (inter-datacenter) |
| VPN mesh | `100.64.0.0/10` | All service ports |
| Docker bridge networks | `192.168.x.x/24` | Container-to-container only |

Docker is configured with `default-address-pools: [{base: 192.168.0.0/16, size: 24}]` to prevent Docker allocating IPs that conflict with private network ranges.

### OpenVPN concentrator

The `openvpn_server` role on `tpe-px1` carries remote endpoints that cannot be Tailscale peers
(desk phones, mainly) onto the tailnet. See `ansible/roles/openvpn_server/README.md` for
the full contract. Three facts to know in a security review:

- **Public port.** `1194/udp` on `tpe-px1` (`89.167.82.220`) only. Added to the Article 6
  closed-port set via a 2026-10-29 amendment; opened at the Hetzner Cloud Firewall on
  2026-10-30. See [`docs/TPE_External_Firewall_SOP.md`](docs/TPE_External_Firewall_SOP.md).
- **Authentication.** Mutual x509 (both ends `remote-cert-tls`); the CA private key lives on the
  operator workstation only, never on `tpe-px1`. `tls-auth` on the control channel. `crl-verify`
  with `crl.pem` deployed from SOPS; `scripts/openvpn-client.sh revoke <name>` + `refresh-crl`
  + an ansible rerun pushes new revocations within one deploy. The CRL expires every ~180 days —
  renew with `refresh-crl` before Next Update or ALL new connections stop.
- **Peer isolation.** Clients land on `10.9.0.0/24`. The gateway inserts
  `OPENVPN-SIP-{INPUT,FORWARD}` iptables chains (plus v6 blackhole chains) at parent-chain
  rule 1 of INPUT and FORWARD, ahead of Tailscale's `ts-input` / `ts-forward` ACCEPT jumps —
  Article 7 of `CONSTITUTION.md` is the reason position 1 is load-bearing. The chains allow
  only `100.64.0.2:{5060/udp, 5060/tcp, 16384-32768/udp}` from `-i tun+ -s 10.9.0.0/24` and
  drop everything else, including client-to-client. Server pushes a `/32` route to the SIP
  destination — no `redirect-gateway`.

### Secrets Management

- All secrets are SOPS-encrypted in version control
- The age private key never exists on any server — only on administrator machines
- Ansible passes secrets as template-rendered files with mode `0600` — they are never logged or printed
- No plaintext secrets anywhere in the repository, Docker Compose files, or shell profiles

### CrowdSec Threat Intelligence

- Parses SSH, nginx, and system logs in real time on all three nodes
- Consults shared community blocklists (aggregated from millions of nodes globally)
- Bans malicious IPs automatically via iptables bouncer — no human intervention required
- Each node runs its own independent LAPI; compromise of one node does not affect others

```bash
# Monitor current threat decisions
ssh root@89.167.82.220 'cscli decisions list'
ssh root@89.167.82.220 'cscli alerts list --limit 20'
```

### Certificate Management

| Certificate | Type | Auto-renewal |
|---|---|---|
| `headscale.thrillingpursuit.org` | Let's Encrypt | Yes — certbot cron, daily 03:00 UTC |
| `authentik-aux.thrillingpursuit.org` | Let's Encrypt | Yes — certbot cron, daily 03:00 UTC |
| `*.tpe` (internal) | Self-signed (10 yr) | Recreated on deploy |

The self-signed internal certificate is acceptable because:
- `.tpe` is not resolvable outside the VPN
- All traffic is already encrypted at the WireGuard layer before reaching nginx
- No public CA validation is meaningful for a VPN-only hostname

### SSH Hardening

Applied by the `common` role on all nodes:

- `PasswordAuthentication no`
- `PermitRootLogin prohibit-password` (key-only root access)
- `MaxAuthTries 3`
- `AllowTcpForwarding yes` (required for VS Code Remote SSH)

The database node (`tpe-dbx1`) additionally has TCP forwarding disabled after the full deploy completes (post-task in `tpe-dbx1.yml`), as it requires no such forwarding in normal operation.

### Administrative Best Practices

- Rotate all secrets annually; rotate immediately after any suspected breach
- Review Headscale node list monthly — remove stale entries
- Review CrowdSec alerts and fail2ban bans weekly
- Keep Docker images updated; review via Komodo
- Monitor TLS certificate expiry
- Audit Authentik user accounts and application grants quarterly

---

## 14. Maintenance Schedule

### Daily (automated)

| Task | Time (UTC) | Tool |
|---|---|---|
| Let's Encrypt renewal check | 03:00 | certbot cron |
| Postgres WAL archiving | Continuous | WAL-G `archive_command` |
| Postgres base backup | 02:00 | WAL-G cron |
| WAL-G retention cleanup | 03:00 | WAL-G cron (retain 7 base backups) |
| CrowdSec hub update | Automatic | CrowdSec agent |

### Weekly (manual)

| Task | Command / Action |
|---|---|
| Review CrowdSec alerts | `cscli alerts list --limit 50` on each node |
| Review fail2ban bans | `fail2ban-client status sshd` on each node |
| Check Netdata for anomalies | Open `https://netdata.tpe` |
| Check disk usage | `df -h` on each node |
| Backup Authentik DB | `pg_dump` + transfer off-server |
| Verify WAL-G archiving | Check `last_archived_time` in `pg_stat_archiver` |

### Monthly (manual)

| Task | Action |
|---|---|
| Verify age key backup | Confirm offline backup is accessible and current |
| Review Headscale node list | Remove stale client entries |
| Docker image updates | Review via Komodo; apply and verify |
| OS package updates | `apt update && apt upgrade` on each node |
| Review UFW rules | Confirm no unexpected rules are present |

### Quarterly (manual)

| Task | Action |
|---|---|
| Rotate database passwords | Update vault, redeploy postgres/redis roles |
| Rotate S3 access keys | Update vault, redeploy walg role |
| Test disaster recovery | Restore a Postgres backup to a test environment |
| Security review | Audit running services, remove unused containers/images |

### Annual (manual)

| Task | Action |
|---|---|
| Rotate all secrets | Full vault audit; rotate every credential |
| Audit all access | VPN nodes, Authentik users, Komodo accounts |
| Review Ubuntu LTS upgrade path | Plan OS major version upgrades |
| Review Ansible collection versions | `ansible-galaxy collection install --upgrade` |

---

## 15. Troubleshooting

### Deploy Failures

#### certbot fails with DNS propagation error

```
Error: Failed to issue certificate
```

**Resolution:** Verify DNS has propagated (`dig +short headscale.thrillingpursuit.org`). Wait and retry. If hitting Let's Encrypt rate limits (5 certs/domain/week), use the staging CA temporarily.

#### `UNREACHABLE` on a node

**Resolution:**
1. Verify server is reachable: `ping <ip>`
2. Verify SSH: `ssh root@<ip> 'hostname'`
3. Check for apt lock: `ssh root@<ip> 'fuser /var/lib/dpkg/lock-frontend'`
4. Kill the lock holder and clean: `systemctl stop unattended-upgrades; apt-get clean`

#### `Wait for apt lock` hangs

**Resolution:**

```bash
ssh root@<node-ip>
systemctl stop unattended-upgrades
kill $(fuser /var/lib/dpkg/lock-frontend 2>/dev/null)
rm -f /var/lib/dpkg/lock-frontend /var/lib/dpkg/lock /var/cache/apt/archives/lock
dpkg --configure -a
```

### VPN Issues

#### Node shows `offline` in headscale nodes list

```bash
ssh root@<node-ip> 'systemctl restart tailscaled'
ssh root@<node-ip> 'tailscale status'
```

If the node can't reach Headscale: `curl -sf https://headscale.thrillingpursuit.org/health`

#### Node enrolled with wrong VPN IP

**Resolution:**
1. Delete the node: `docker exec headscale headscale nodes delete --identifier <ID>`
2. On the affected node: `tailscale logout && systemctl restart tailscaled`
3. Clear the IP sentinel on tpe-px1: `rm /var/lib/headscale/.ip_prefix`
4. Redeploy: `make deploy`

#### Client machine can't resolve `.tpe` names

```bash
# Verify VPN is connected
tailscale status

# Test DNS directly
dig komodo.tpe @100.64.0.1

# macOS: flush DNS and check nameservers
sudo dscacheutil -flushcache
networksetup -getdnsservers Wi-Fi
```

### DNS Issues

#### A server can't resolve `.tpe` names

```bash
ssh root@<node-ip>
cat /etc/resolv.conf                    # nameserver 100.64.0.1 + 2 provider resolvers
/usr/local/sbin/tpe-dns-watchdog        # diagnose and self-repair, verbosely
```

If `/etc/resolv.conf` is wrong, the watchdog restores it from
`/etc/tpe/resolv.conf.known-good`. To make the fix permanent, redeploy the `dns_client`
role (**not** `technitium_dns` — it no longer writes `resolv.conf`):

```bash
cd ansible && ansible-playbook playbooks/<host>.yml --tags dns_client
```

#### `.tpe` returns NXDOMAIN but the VPN is up

Almost always Tailscale MagicDNS having taken over `/etc/resolv.conf`. MagicDNS
(`100.100.100.100`) does not serve the `.tpe` zone under self-hosted Headscale.

```bash
dig komodo.tpe | grep SERVER          # 100.100.100.100 confirms it
tailscale debug prefs | grep CorpDNS  # must be false
tailscale set --accept-dns=false      # fix the pref
/usr/local/sbin/tpe-dns-watchdog      # restore resolv.conf
```

`--accept-dns=false` on `tailscale up` only applies at **enrolment**. The pref persists,
so one bare `tailscale up` re-enables it and the damage appears only on the next
`tailscaled` restart — possibly weeks later. The `tailscale` role now re-asserts it on
every run and the watchdog checks it every 10 minutes.

### DNS Resilience — Provider Fallback Resolvers

#### The failure this prevents

`/etc/resolv.conf` lists the internal Technitium server (`100.64.0.1`) first, and that
address is reachable **only over the VPN**. So the fallback resolvers are not a
convenience — they are the only thing a node can use when the overlay is down, and
`tailscaled` needs them to resolve `headscale.thrillingpursuit.org` in order to bring the
VPN back up.

If those fallbacks do not work, a node that loses its VPN can never rejoin it. It becomes
reachable only over its public IP. This is not hypothetical: on **2026-09-09**
`tpe-px1-rmt1` was unreachable for ~35 minutes after its VPS was suspended and
reactivated. The host was healthy the whole time.

The cause was that provisioning hardcoded `1.1.1.1` and `8.8.8.8` on every host, and
**netcup blocks outbound UDP/53 to third-party resolvers**. Both fallbacks on that node
had been dead since day one. Nothing noticed for six weeks, because `100.64.0.1` answered
every query while the VPN was up — the dead resolvers were never reached.

#### How it works now

The `dns_client` role runs on each node and:

1. **Detects** that host's own provider resolvers via an ordered chain (`tpe-dns-detect`):
   DHCP leases → netplan → `resolved.conf` → `resolvectl`. No single source works across
   providers — Hetzner supplies resolvers via DHCP lease, netcup only via `resolved.conf`.
2. **Proves** each candidate answers a real UDP/53 query (`tpe-dns-probe`). Being listed
   in a config file means nothing; netcup lists working resolvers while blackholing
   everything else. This is the check that would have caught the outage on day one.
3. **Writes** `/etc/resolv.conf` with the internal resolver plus the first two *validated*
   fallbacks. If nothing validates, the run **aborts** and leaves the existing file alone
   — it will never install an unproven resolver.
4. **Installs a watchdog** (cron, every 10 min) that self-heals without human involvement.

Because detection is per-host, the playbook works on any provider — nothing about Hetzner
or netcup is hardcoded.

| Node | Provider | Detected fallbacks | Source |
|---|---|---|---|
| `tpe-px1` | Hetzner | `185.12.64.1`, `185.12.64.2` | DHCP lease |
| `tpe-px1-rmt1` | netcup | `46.38.252.230`, `46.38.225.230` | `resolved.conf` |
| `tpe-dbx1` | Hetzner | `185.12.64.2`, `185.12.64.1` | DHCP lease |

> Only **two** fallbacks are installed by design: glibc's `MAXNS` is 3, and the internal
> resolver takes the first slot. A third fallback would be written but never read.

#### What the watchdog does

`/usr/local/sbin/tpe-dns-watchdog`, every 10 minutes. Safe to run by hand at any time —
it prints what it does and logs to the journal (`journalctl -t tpe-dns-watchdog`).

1. Restores `/etc/resolv.conf` from `/etc/tpe/resolv.conf.known-good` if it has drifted
   (usually Tailscale MagicDNS having clobbered it). Checked **unconditionally**, because
   a broken `resolv.conf` is invisible to any test that queries a resolver by IP.
2. Re-detects and re-validates if the recorded fallbacks stop answering — e.g. the
   provider renumbers its resolvers, which would otherwise silently restore the original
   lockout risk.
3. Re-asserts `tailscale set --accept-dns=false`.
4. Restarts `tailscaled` if the VPN is down *and* the control server is resolvable —
   rate-limited to once per 15 minutes so a persistent fault cannot cause a restart loop.

It never installs a resolver that has not answered a live query, and all writes are
atomic, so it cannot itself break DNS.

#### Files on each host

| Path | Purpose |
|---|---|
| `/etc/resolv.conf` | Live config: internal resolver + 2 validated fallbacks |
| `/etc/tpe/resolv.conf.known-good` | Byte-identical copy the watchdog restores from |
| `/etc/tpe/provider-resolvers` | What this box was born with. Written **once**; never updated, so our own config can never be re-ingested. Delete to force re-detection |
| `/etc/tpe/dns-client.conf` | Watchdog config — IP literals only, so it works with DNS fully broken |
| `/usr/local/sbin/tpe-dns-{probe,detect,watchdog}` | The helpers, all dependency-free Python 3 / bash |

#### Recovering a locked-out node

If a node is unreachable on its VPN IP, go in over its **public** IP and check DNS first:

```bash
ssh -i ~/.ssh/id_ed25519_tpe root@<public-ip>
/usr/local/sbin/tpe-dns-watchdog          # usually fixes it outright
/usr/local/sbin/tpe-dns-detect --verbose  # what resolvers this host has, and from where
/usr/local/sbin/tpe-dns-probe <ip> headscale.thrillingpursuit.org   # does one actually answer
```

On a host that has never run the playbook, or where the helpers are missing:

```bash
scp -i ~/.ssh/id_ed25519_tpe ansible/roles/dns_client/files/tpe-dns-* root@<public-ip>:/usr/local/sbin/
scp -i ~/.ssh/id_ed25519_tpe scripts/dns-client-apply.sh root@<public-ip>:/root/
ssh -i ~/.ssh/id_ed25519_tpe root@<public-ip> 'bash /root/dns-client-apply.sh'
```

`scripts/dns-client-apply.sh` applies the same configuration without needing Ansible, for
exactly the situation where you are on a box that cannot resolve anything.

#### If your provider blocks UDP/53 entirely

Detection plus validation handles this automatically as long as the provider's *own*
resolvers work. If nothing validates, the playbook fails loudly with the list of
candidates it tried rather than writing a config that looks fine and fails later. Find a
resolver the provider permits and pin it:

```yaml
# ansible/inventory/host_vars/<host>.yml
dns_fallback_resolvers:
  - 203.0.113.53
```

Overrides are still probed before being written, so a wrong value fails the run instead of
bricking the host.

#### Port 53 already in use (Technitium won't start)

```bash
ss -tlunp | grep ':53'
# If systemd-resolved is holding it:
echo "DNSStubListener=no" >> /etc/systemd/resolved.conf
systemctl restart systemd-resolved
cd /opt/technitium && docker compose up -d
```

### Docker Issues

#### Container stuck in `Restarting` loop

```bash
docker logs <container> --tail 50
```

| Common error | Resolution |
|---|---|
| Port already in use | `ss -tlnp \| grep <port>` — find and stop the conflict |
| Volume permission denied | `docker inspect <container>` — check volume mounts |
| Missing env variable | Check `/opt/<service>/.env` |
| Dependency not running | Start the dependency first |

#### Docker daemon won't start

```bash
journalctl -u docker -n 30
```

Common cause: subnet conflict with host network. Review `/etc/docker/daemon.json` address pool configuration.

### Database Issues

#### Postgres won't start

```bash
df -h /opt/postgres/data    # Check disk space
docker logs postgres --tail 50
```

If disk is full: free space and restart. If data directory is corrupt: restore from WAL-G.

#### WAL archiving stopped

```bash
ssh root@204.168.152.247
docker exec postgres psql -U <vault_pg_superuser> \
  -c "SELECT last_failed_wal, last_failed_time FROM pg_stat_archiver;"
```

If `last_failed_time` is recent:

```bash
# Test S3 connectivity
docker exec postgres wal-g backup-list
# Check config
cat /etc/walg/walg.env
```

### CrowdSec Issues

#### LAPI won't start on port 8081

```bash
ss -tlnp | grep 8081   # Check if port is in use
systemctl reset-failed crowdsec
systemctl restart crowdsec
journalctl -u crowdsec -n 30
```

#### False positive IP ban

```bash
cscli decisions delete --ip <ip-address>
# Whitelist permanently
cscli whitelists add <ip-address> "Trusted admin"
```

### nginx Issues

#### 502 Bad Gateway

Backend container is down or not listening.

```bash
# Find the expected backend port
nginx -T | grep proxy_pass | grep <service>

# Test it directly
curl http://127.0.0.1:<port>/

# Check container
docker ps | grep <service>
docker logs <service> --tail 20
```

#### nginx config fails

```bash
nginx -t
# Fix the error in the reported config file, then:
systemctl reload nginx
```

### Authentik Issues

#### Slow first boot (migrations)

Normal. Authentik runs database migrations on first start. Wait 3–5 minutes and recheck. Monitor with `docker logs authentik-server --tail 20`.

#### Bootstrap token rejected

Re-run the Authentik role: `ansible-playbook playbooks/tpe-px1.yml --tags authentik`

---

## 16. Future Expansion

### Adding Servers

1. Add the new server to `ansible/inventory/hosts.yml` with the next VPN IP (`100.64.0.4`, etc.)
2. Create `inventory/host_vars/<hostname>.yml` with `vpn_ip`
3. Create `playbooks/<hostname>.yml` with the desired roles
4. Add it to `deploy.yml`
5. Run `make deploy` — tailscale-enrol handles enrolment automatically

### Multiple Geographic Regions

The WireGuard VPN mesh works across any internet path. Adding servers in Helsinki, Ashburn, Singapore:

1. Deploy additional servers via the standard process
2. Update Technitium to return different IPs based on client location (split-horizon DNS)
3. Add Postgres streaming replication to a read replica in the secondary region
4. Use a separate WAL-G bucket in the secondary region for geographic backup redundancy

### High Availability

| Component | HA approach |
|---|---|
| Headscale | LITESTREAM for SQLite replication, or migrate to Postgres backend |
| PostgreSQL | Streaming replica + Patroni or pg_auto_failover |
| Redis | Redis Sentinel (3 nodes) or Redis Cluster |
| nginx | Floating IP via Hetzner Load Balancer or keepalived |

### Kubernetes Migration

When single-node compute capacity is exceeded:

1. Replace the compute role on tpe-px1-rmt1 with k3s or standard Kubernetes
2. Keep tpe-dbx1 as a dedicated database server outside Kubernetes
3. Use Headscale for pod-to-node connectivity
4. Komodo natively supports Kubernetes stacks — migration is incremental

### CI/CD Integration

1. Add `ansible-lint` to GitHub Actions on every PR
2. Configure Komodo webhooks to trigger stack deploys on `main` branch push
3. Add a `make deploy --check` dry-run stage in CI before merge
4. Use `ansible-playbook --diff` in PRs to show infrastructure changes

### Observability Improvements

1. **Structured logging** — Loki + Promtail for centralised log aggregation across all containers
2. **Long-term metrics** — Prometheus + Grafana for historical trending beyond Netdata's retention window
3. **Distributed tracing** — OpenTelemetry collector sidecars for request tracing across services
4. **Alerting** — Netdata health alarm notifications to PagerDuty or Opsgenie
5. **External synthetic monitoring** — Uptime checks on `headscale.thrillingpursuit.org` from a third-party provider

### Infrastructure as Code Improvements

1. **Terraform** — Automate Hetzner server provisioning (currently manual) using the `hcloud` provider
2. **Packer** — Build base Ubuntu AMIs with Python and SSH pre-configured
3. **GitOps** — Store all Komodo stack compose files in Git with automatic sync via Komodo's Git provider feature
4. **Secret rotation automation** — Scheduled GitHub Actions to rotate credentials and update the vault

---

*This document is the canonical operational reference for the Thrilling Pursuit Enterprises Core Technology Platform. All infrastructure changes should be reflected here before being deployed to production.*

*Platform verified: full stack deployment completed, all 16 health checks passed.*
