**A THRILLING PURSUIT ENTERPRISES**

**Infrastructure Deployment Plan**

v2.0 | Production | Three-Server Architecture | Set-and-Forget

> **HISTORICAL DOCUMENT — VPN addressing and provider details below are superseded.**
> This plan was written against NetBird with a `172.20.0.0/16` overlay. The build shipped
> on **Headscale/Tailscale** with `100.64.0.0/10`: tpe-px1 = `100.64.0.1`,
> tpe-px1-rmt1 = `100.64.0.2`, tpe-dbx1 = `100.64.0.3`. Also, **tpe-px1-rmt1 is a netcup
> VPS, not Hetzner.** Read every `172.20.x.y` below as the corresponding `100.64.0.z`.
>
> For current addressing, treat `ansible/inventory/` as the single source of truth — the
> stale IPs in this document went unnoticed for months precisely because they were copied
> into prose. See the main [README](../README.md) for live topology and
> [DNS resilience](../README.md#dns-resilience--provider-fallback-resolvers).

| **Server** | **Role** | **Spec (Hetzner)** | **VPN IP** | **Key Services** |
| --- | --- | --- | --- | --- |
| tpe-px1 | Control Plane | CX22 — 2 vCPU / 4 GB | 172.20.1.1 | Komodo Core, MongoDB, Technitium DNS |
| tpe-px1-rmt1 | Compute / Runtime | CAX41 — 16 ARM vCPU / 32 GB | 172.20.2.1 | Komodo Periphery, Control Stack |
| tpe-dbx1 | Database | CX32 — 4 vCPU / 8 GB | 172.20.3.1 | Postgres, MySQL, Redis, WAL-G, pgBouncer |

Version 2.0 | Director: James | Company No. 15624052

# **1. Architecture Overview**

TPE production infrastructure runs across three dedicated Hetzner Cloud servers connected via a NetBird VPN overlay (172.20.0.0/16). No service is exposed to the public internet. All management, monitoring, and inter-service communication travels exclusively over the encrypted VPN tunnel.

|  |  |
| --- | --- |
| **PRINCIPLE** | Git is the source of truth. Ansible owns host configuration. Komodo owns stack deployment. You touch neither after initial setup — push to Git, everything reconciles automatically. |

## **1.1 Komodo Architecture — Core / Periphery**

Komodo runs in a two-node configuration. Core is the brain; Periphery is the hands.

| **Node** | **Server** | **What It Does** |
| --- | --- | --- |
| Komodo Core | tpe-px1 | Web UI, GitOps engine, state management via MongoDB. You access this at komodo.tpe over VPN. Komodo Core tells Periphery what to deploy. |
| Komodo Periphery | tpe-px1-rmt1 | Lightweight agent. Receives instructions from Core. Executes Docker Compose stack deployments. Hosts the Control Stack. No web interface — never accessed directly. |

## **1.2 Control Stack**

All enterprise control services run as a single Docker Compose stack on tpe-px1-rmt1, deployed and managed by Komodo. This is the entire TPE Control Tower. Edit the compose file in Git, push, Komodo reconciles.

| **Service** | **Purpose** | **VPN Port** | **Status** |
| --- | --- | --- | --- |
| Kafka (KRaft) | Event streaming backbone — no Zookeeper | 9092 | Active |
| Schema Registry | Kafka schema management | 8081 | Active |
| Apache APISIX | API gateway — internal routing and auth | 9080, 9443 | Active |
| Apache Airflow | Pipeline orchestration | 8080 | Active |
| Apache Superset | Analytics dashboards — connects to db.tpe | 8088 | Active |
| Apache Camel | Integration routes (Cells → NATS → Kafka) | 8090 | Active |
| etcd | APISIX configuration store | internal | Active |

|  |  |
| --- | --- |
| **NOTE** | All Control Stack ports bind to 172.20.2.1 only. Nothing in this stack is reachable from the public internet. Access requires VPN connection. |

# **2. Network & VPN Overlay**

## **2.1 IP Allocation — 172.20.0.0/16**

The entire TPE overlay occupies 172.20.0.0/16. Each server zone is a /24, providing 254 usable addresses per zone and 256 zones before any block expansion is needed. Subnets will never collide with Hetzner internal (10.0.1.0/24) or Docker bridge networks (10.10.0.0/24 used by control stack).

| **Zone** | **CIDR** | **Server** | **Static VPN IP** | **Purpose** |
| --- | --- | --- | --- | --- |
| Control | 172.20.1.0/24 | tpe-px1 | 172.20.1.1 | Komodo Core, DNS, Netdata, CrowdSec |
| Compute | 172.20.2.0/24 | tpe-px1-rmt1 | 172.20.2.1 | Komodo Periphery, Control Stack |
| Database | 172.20.3.0/24 | tpe-dbx1 | 172.20.3.1 | Postgres, MySQL, Redis, pgBouncer, WAL-G |
| Reserved — Edge | 172.20.10.0/24 | (future) | — | CDN/edge nodes, regional scale-out |
| Reserved — Regional | 172.20.20.0/24 | (future) | — | Read replicas, secondary regions |
| Reserved — CI | 172.20.100.0/24 | (future) | — | Ephemeral CI runners, autoscale pool |

## **2.2 VPN — NetBird**

NetBird provides the overlay. One agent per server, enrolled via Ansible using a setup key stored in SOPS vault. DERP relay infrastructure handles NAT traversal — if a direct peer path drops, traffic routes via relay and reconnects within seconds. No manual intervention required.

|  |  |
| --- | --- |
| **RESILIENCE** | NetBird auto-reconnects on reboot, network change, or connection drop. The VPN is self-healing. You will never need to SSH into a server to restart it. |

## **2.3 Internal DNS — .tpe Zone**

Technitium DNS runs on tpe-px1 (172.20.1.1 → now `100.64.0.1`) and serves authoritative .tpe resolution to all servers via the VPN. All /etc/resolv.conf entries point to it first.

> **SUPERSEDED:** the plan's "1.1.1.1 and 8.8.8.8 as fallback" is what caused the
> 2026-09-09 lockout of tpe-px1-rmt1. Because the internal resolver is reachable only over
> the VPN, the fallbacks are the only DNS a node has when the overlay is down — and netcup
> blocks outbound UDP/53 to third-party resolvers, so both were dead on that host from day
> one. Fallbacks are now **auto-detected per provider and validated with a live UDP/53
> query** by the `dns_client` role, never hardcoded. See
> [DNS resilience](../README.md#dns-resilience--provider-fallback-resolvers).

| **Hostname** | **Resolves To** | **Service** |
| --- | --- | --- |
| komodo.tpe | 172.20.1.1:9090 | Komodo Core web UI |
| dns.tpe | 172.20.1.1:5380 | Technitium DNS admin |
| kafka.tpe | 172.20.2.1:9092 | Kafka broker |
| apisix.tpe | 172.20.2.1:9080 | APISIX API gateway |
| airflow.tpe | 172.20.2.1:8080 | Airflow web UI |
| superset.tpe | 172.20.2.1:8088 | Superset dashboards |
| camel.tpe | 172.20.2.1:8090 | Camel integration |
| db.tpe | 172.20.3.1:6432 | Postgres via pgBouncer (use this) |
| redis.tpe | 172.20.3.1:6379 | Redis cache |
| netdata.tpe | 172.20.2.1:19999 | Netdata parent (all nodes streamed here) |

# **3. Server Configuration**

## **3.1 Security Baseline — All Servers**

Every server runs the same security baseline applied by the common, ufw, fail2ban, and crowdsec Ansible roles. This is non-negotiable and runs first on every playbook.

| **Layer** | **Tool** | **Configuration** |
| --- | --- | --- |
| SSH | sshd\_config | Key-only auth, no root password login, MaxAuthTries 3, no X11 or TCP forwarding |
| Firewall | UFW | Default deny inbound. NetBird UDP 51820 open publicly. All services VPN-only (172.20.0.0/16). |
| Brute Force | Fail2ban | SSH jail: 3 retries, 24h ban, systemd backend |
| IDS | CrowdSec | SSH + Linux collections, community blocklist, UFW bouncer, Prometheus metrics for Netdata |
| Monitoring | Netdata | VPN-bind only. tpe-px1 and tpe-dbx1 stream to parent on tpe-px1-rmt1 |
| Updates | unattended-upgrades | Security patches applied automatically. No manual intervention. |

## **3.2 Ansible Role Assignment**

| **Role** | **tpe-px1** | **tpe-px1-rmt1** | **tpe-dbx1** |
| --- | --- | --- | --- |
| common | Yes | Yes | Yes |
| netbird | Yes | Yes | Yes |
| ufw | Yes | Yes | Yes |
| fail2ban | Yes | Yes | Yes |
| crowdsec | Yes | Yes | Yes |
| netdata | Yes (child) | Yes (parent) | Yes (child) |
| docker | Yes | Yes | Yes |
| technitium\_dns | Yes | — | — |
| komodo\_core | Yes | — | — |
| komodo\_periphery | — | Yes | — |
| postgres | — | — | Yes |
| mysql | — | — | Yes |
| redis | — | — | Yes |
| walg | — | — | Yes |

# **4. Database Layer — tpe-dbx1**

All stateful data lives on tpe-dbx1 and nowhere else. Absolute separation: no application code, no build tools, no Komodo stacks run on this server. It exists solely to store and protect data.

| **Service** | **Port (VPN)** | **Purpose** | **Notes** |
| --- | --- | --- | --- |
| Postgres 16 | 172.20.3.1:5432 | Primary relational DB | Direct access for admin and WAL-G only |
| pgBouncer | 172.20.3.1:6432 | Connection pooler | All application connections use this port |
| MySQL 8.4 | 172.20.3.1:3306 | Secondary relational DB | MySQL-native workloads; GTID + ROW binlog enabled |
| Redis 7 | 172.20.3.1:6379 | Cache / session store | AOF persistence, password protected |
| WAL-G | — | Continuous archiving (both DBs) | Postgres WAL + MySQL binlogs → Hetzner Object Storage |

### **Backup & Recovery**

**Postgres**

| **What** | **When** | **Where** | **RPO / RTO** |
| --- | --- | --- | --- |
| Base backup (full snapshot) | Daily at 02:00 UTC | `s3://<bucket>/postgres` | RTO < 30 min |
| WAL archiving (continuous) | Every ~60 seconds | `s3://<bucket>/postgres` | RPO ~60 s |
| Retention | 7 daily base backups | Auto-cleaned by WAL-G cron | — |

**MySQL**

| **What** | **When** | **Where** | **RPO / RTO** |
| --- | --- | --- | --- |
| Base backup (full snapshot) | Daily at 04:00 UTC | `s3://<bucket>/mysql` | RTO < 30 min |
| Binlog archiving | Every 5 minutes | `s3://<bucket>/mysql` | RPO ~5 min |
| Retention | 7 daily base backups | Auto-cleaned by WAL-G cron | — |

# **5. Infrastructure as Code — Repository Structure**

The entire TPE infrastructure exists as code in a single Git repository. This is the business asset. A new team member with the age decryption key and Hetzner credentials can rebuild the entire infrastructure from scratch in under 30 minutes using only this repository.

tpe-infrastructure/

├── .gitignore # Excludes all secrets and state files

├── .sops.yaml # SOPS encryption rules (age key reference)

├── terraform/

│ ├── main.tf # All three servers + network + firewall

│ ├── terraform.tfvars.example # Template — copy and fill, never commit

│ └── terraform.tfvars # GITIGNORED — your actual values

├── ansible/

│ ├── ansible.cfg # SSH settings, inventory path, parallelism

│ ├── inventory/

│ │ └── hosts.yml # All three servers + VPN IPs

│ ├── vars/

│ │ └── vault.yml # SOPS encrypted — all secrets live here

│ ├── playbooks/

│ │ ├── bootstrap.yml # First run — over public IPs

│ │ ├── tpe-px1.yml # Control plane

│ │ ├── tpe-px1-rmt1.yml # Compute / runtime

│ │ └── tpe-dbx1.yml # Database

│ └── roles/

│ ├── common/ # Base hardening — runs on all servers

│ ├── netbird/ # VPN overlay agent

│ ├── ufw/ # Firewall rules

│ ├── fail2ban/ # SSH brute-force protection

│ ├── crowdsec/ # Community IDS + bouncer

│ ├── netdata/ # Monitoring (VPN-only)

│ ├── docker/ # Docker Engine

│ ├── technitium\_dns/ # Internal DNS — tpe-px1 only

│ ├── komodo\_core/ # Komodo web UI — tpe-px1 only

│ ├── komodo\_periphery/ # Komodo agent — tpe-px1-rmt1 only

│ ├── postgres/ # Postgres + pgBouncer — tpe-dbx1 only

│ ├── redis/ # Redis — tpe-dbx1 only

│ └── walg/ # WAL-G archiving — tpe-dbx1 only

└── stacks/

└── control/

├── compose.yml # Full Control Stack (Kafka, APISIX, Airflow,

│ # Superset, Camel, Schema Registry, etcd)

└── config/

└── apisix.yml # APISIX static config

# **6. Deployment Sequence**

Run this sequence once from your local machine. After completion, all future changes go through Git. You should not need to repeat this sequence unless provisioning new servers.

| **#** | **Action** | **Command / Tool** | **Time** |
| --- | --- | --- | --- |
| 1 | Create Hetzner API token | Hetzner Cloud Console → Security → API Tokens | 2 min |
| 2 | Generate age key for SOPS | age-keygen -o ~/.age/tpe.key | 30 sec |
| 3 | Add public key to .sops.yaml | Copy age public key into .sops.yaml creation\_rules | 1 min |
| 4 | Fill and encrypt vault.yml | sops ansible/vars/vault.yml — fill all CHANGE\_ME values | 5 min |
| 5 | Copy tfvars example | cp terraform/terraform.tfvars.example terraform/terraform.tfvars — fill values | 2 min |
| 6 | Provision servers | cd terraform && terraform init && terraform apply | 3 min |
| 7 | Note public IPs from output | terraform output — copy all three IPs | 30 sec |
| 8 | Set public IPs in inventory | Edit ansible/inventory/hosts.yml — set ansible\_host to public IPs | 1 min |
| 9 | Run bootstrap playbook | cd ansible && ansible-playbook playbooks/bootstrap.yml | 8 min |
| 10 | Verify NetBird VPN is up | netbird status on each server — confirm 172.20.x.1 assigned | 2 min |
| 11 | Switch inventory to VPN IPs | Edit hosts.yml — set ansible\_host back to 172.20.x.1 | 1 min |
| 12 | Configure tpe-px1 | ansible-playbook playbooks/tpe-px1.yml | 5 min |
| 13 | Configure tpe-px1-rmt1 | ansible-playbook playbooks/tpe-px1-rmt1.yml | 5 min |
| 14 | Configure tpe-dbx1 | ansible-playbook playbooks/tpe-dbx1.yml | 5 min |
| 15 | Register Periphery in Komodo | Open komodo.tpe → Add Server → enter 172.20.2.1:8120 + passkey | 2 min |
| 16 | Deploy Control Stack | Komodo UI → Stacks → Add → point to stacks/control/compose.yml in Git | 3 min |
| 17 | Verify all services | Check Komodo stack health, Netdata dashboards at netdata.tpe | 3 min |

|  |  |
| --- | --- |
| **TARGET** | Cold start: blank Hetzner account to fully operational infrastructure in approximately 45 minutes. Disaster recovery re-deploy (existing repo): under 15 minutes. |

# **7. Secrets Management — SOPS + age**

No plaintext credentials exist anywhere in the repository. All secrets live in ansible/vars/vault.yml, encrypted with SOPS using an age keypair. The private key never touches a server or gets committed to Git.

| **Action** | **Command** |
| --- | --- |
| Generate age key (once) | age-keygen -o ~/.age/tpe.key |
| View public key | cat ~/.age/tpe.key | grep public |
| Edit / create vault | sops ansible/vars/vault.yml |
| Run playbook with vault | ansible-playbook playbooks/tpe-px1.yml (auto-decrypts via SOPS) |
| Rotate a secret | sops ansible/vars/vault.yml — change the value, save, commit |

|  |  |
| --- | --- |
| **BACKUP** | Store the age private key in two places: your password manager and a secure offline backup. Without it the vault is unreadable. The key itself is not recoverable. |

# **8. Scaling Path**

The current architecture handles Year 1 without modification. The IP plan and role structure are designed so that adding capacity is additive — no existing config is touched.

| **Trigger** | **Action** | **IaC Change** |
| --- | --- | --- |
| Compute RAM > 80% sustained | Vertical scale tpe-px1-rmt1 on Hetzner | Hetzner console resize — 10 min downtime |
| Need second compute node | Provision tpe-px1-rmt2 (172.20.2.2) | New Terraform resource + new Ansible playbook + Komodo server registration |
| DB CPU > 70% sustained | Vertical scale tpe-dbx1 | Hetzner console resize |
| Need Postgres read replica | Add tpe-dbx1-ro (172.20.3.2) | Extend postgres role with streaming replica config |
| Need CI runners | Provision nodes in 172.20.100.x | NetBird auto-enrol via setup key + Ansible runner role |
| Global latency | Add edge node per region (172.20.10.x) | New Terraform + Ansible + APISIX route update |

# **9. Monitoring — Netdata**

Netdata runs on all three servers. tpe-px1-rmt1 is the parent node — tpe-px1 and tpe-dbx1 stream all metrics into it. Access everything at netdata.tpe (172.20.2.1:19999) over VPN. CrowdSec security metrics feed in via the Prometheus collector on each node.

| **What Netdata Shows** | **Why It Matters** |
| --- | --- |
| CPU, RAM, disk, network per server | Catch resource exhaustion before it becomes an outage |
| Docker container health | See if any Control Stack service has crashed |
| CrowdSec ban counts and bouncer health | Security posture at a glance |
| Postgres connections (via Netdata plugin) | Connection pool saturation early warning |
| WAL-G archive status (via custom check) | Confirm backups are shipping successfully |
| SSH auth events (fail2ban integration) | Active attack visibility |

A Thrilling Pursuit Enterprises | Infrastructure Deployment Plan v2.0 | Confidential
