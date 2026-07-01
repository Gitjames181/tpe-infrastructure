# TPE Infrastructure

Thrilling Pursuit Enterprises — Production Infrastructure as Code.
Company No. 15624052 | Incorporated in England and Wales

## Architecture

Three servers on Hetzner Cloud, connected by a WireGuard VPN overlay managed by **Headscale** (self-hosted Tailscale control plane) + Tailscale clients.

| Server | Role | Public IP | VPN IP | Hetzner |
|--------|------|-----------|--------|---------|
| tpe-px1 | Control Plane | 89.167.82.220 | 172.20.1.1 | CX22 — 2 vCPU / 4 GB |
| tpe-px1-rmt1 | Compute / Runtime | 152.53.116.230 | 172.20.2.1 | CAX41 — 16 ARM vCPU / 32 GB |
| tpe-dbx1 | Database | 204.168.152.247 | 172.20.3.1 | CX32 — 4 vCPU / 8 GB |

All inter-server traffic routes over the VPN (`172.20.0.0/16`). The sole public entrypoint is nginx on tpe-px1 serving four `*.thrillingpursuit.org` aux domains over HTTPS. Ansible connects via public IPs; VPN IPs are used only for intra-cluster config values.

**Principle:** Git is the source of truth. Ansible owns host config. Komodo owns stacks. Push to Git — everything reconciles.

## Prerequisites (once only)

### 1. age key + SOPS

```bash
age-keygen -o ~/.age/tpe.key
chmod 600 ~/.age/tpe.key
export SOPS_AGE_KEY_FILE=~/.age/tpe.key
# Copy the public key printed above into .sops.yaml recipient
```

### 2. Vault secrets

```bash
bash scripts/vault-init.sh
# Edit ansible/vars/vault.yml — fill in the four S3/WAL-G CHANGE_ME values
sops --encrypt --age $(grep ^public ~/.age/tpe.key | awk '{print $NF}') -i ansible/vars/vault.yml
```

### 3. External DNS records

All four records must resolve **before** running deploy (Let's Encrypt ACME requires live DNS):

| Record | Type | Value |
|--------|------|-------|
| `headscale.thrillingpursuit.org` | A | 89.167.82.220 |
| `authentik-aux.thrillingpursuit.org` | A | 89.167.82.220 |
| `komodo-aux.thrillingpursuit.org` | A | 89.167.82.220 |
| `technitium-aux.thrillingpursuit.org` | A | 89.167.82.220 |

See `dns/records.md` for full details.

### 4. Ansible collections

```bash
cd ansible && ansible-galaxy collection install -r requirements.yml
```

## Deploy

```bash
cd ansible
ansible-playbook playbooks/deploy.yml
```

Single command. Full cold-start time: ~30 minutes.

| # | Playbook | What it does |
|---|----------|--------------|
| 1 | `bootstrap.yml` | Base hardening, UFW, fail2ban, CrowdSec, Netdata, Docker on all 3 servers |
| 2 | `headscale-server.yml` | Headscale VPN control plane in Docker on tpe-px1 |
| 3 | `tailscale-enrol.yml` | Tailscale installed + each server enrolled with static VPN IP (serial) |
| 4 | `tpe-px1.yml` | Authentik + API provisioning, nginx + Let's Encrypt, Technitium DNS, Komodo Core |
| 5 | `tpe-px1-rmt1.yml` | tpe-agent build, Komodo Periphery, control stack .env |
| 6 | `tpe-dbx1.yml` | Postgres, Redis, WAL-G, pgBouncer |

## Post-Deploy Steps

### 1. Komodo API keypair

After Komodo Core is running at `https://komodo-aux.thrillingpursuit.org`:

1. Log in → User Settings → API Keys → Create keypair
2. Add the key and secret to the vault:
   ```bash
   sops ansible/vars/vault.yml
   # set vault_komodo_api_key and vault_komodo_api_secret
   ```
3. Re-run compute playbook to restart tpe-agent with real credentials:
   ```bash
   ansible-playbook playbooks/tpe-px1-rmt1.yml
   ```

### 2. iPhone / personal device VPN

1. Install Tailscale from the App Store
2. Settings → Account → Log in with custom server: `https://headscale.thrillingpursuit.org`
3. Generate a pre-auth key on tpe-px1:
   ```bash
   docker exec headscale headscale preauthkeys create --user default --reusable --expiration 24h
   ```

## Public Endpoints

| URL | Service | Auth |
|-----|---------|------|
| `https://headscale.thrillingpursuit.org` | Headscale VPN control plane | None (needed for client enrollment) |
| `https://authentik-aux.thrillingpursuit.org` | Authentik SSO | None (IS the auth) |
| `https://komodo-aux.thrillingpursuit.org` | Komodo GitOps UI | Authentik forward auth |
| `https://technitium-aux.thrillingpursuit.org` | Technitium DNS admin | Authentik forward auth |

## Repository Structure

```
tpe-infrastructure/
├── ansible/            # Ansible IaC — all server configuration
│   ├── inventory/      # hosts.yml, host_vars/ — IPs and per-host vars
│   ├── playbooks/      # deploy.yml (entry point) + per-server playbooks
│   ├── roles/          # headscale, tailscale, custom_nginx, authentik, komodo_core, …
│   └── vars/           # vault.yml (SOPS-encrypted secrets), vault.example.yml
├── dns/                # records.md — external + internal DNS source of truth
├── scripts/            # vault-init.sh — generate fresh vault secrets
├── stacks/             # Docker Compose stacks managed by Komodo
│   └── control/        # Kafka, APISIX, Airflow, Superset, Camel, Authentik, tpe-agent
├── terraform/          # Hetzner server provisioning
├── tpe-agent/          # Spring Boot 3.3.5 API proxy (built on-server by Ansible)
├── tpe-control-panel/  # JavaFX 21 desktop GUI
├── .sops.yaml          # SOPS age encryption config
└── CONTROL_PANEL.md    # Control panel user guide
```

See `ansible/README.md` for full technical documentation — VPN enrollment flow, nginx vhost map, Authentik provisioning, Technitium DNS zone, vault variables, firewall rules, and all operational notes.

## Post-Deploy Verification

### All Servers
- [ ] `tailscale ip -4` → correct VPN IP (`172.20.x.1`)
- [ ] `ufw status` → default deny with expected rules
- [ ] `systemctl status fail2ban` → active
- [ ] `cscli metrics` → returns data (CrowdSec on port 8081)

### tpe-px1 (Control Plane)
- [ ] `https://headscale.thrillingpursuit.org/health` → 200
- [ ] `https://authentik-aux.thrillingpursuit.org` → Authentik login page
- [ ] `https://komodo-aux.thrillingpursuit.org` → redirects to Authentik (not 502)
- [ ] `https://technitium-aux.thrillingpursuit.org` → redirects to Authentik (not 502)
- [ ] `docker exec headscale headscale nodes list` → all 3 servers registered
- [ ] `dig @172.20.1.1 komodo.tpe` → `172.20.1.1`
- [ ] `dig @172.20.1.1 db.tpe` → `172.20.3.1`

### tpe-dbx1 (Database)
- [ ] `docker exec postgres pg_isready` → accepting connections
- [ ] `docker exec redis redis-cli ping` → `PONG`
- [ ] `docker exec postgres wal-g backup-list` → lists backups

### tpe-px1-rmt1 (Compute)
- [ ] Komodo Periphery registered in Komodo UI
- [ ] tpe-agent container running, responds on port 8082
- [ ] Netdata parent dashboard shows streams from tpe-px1 and tpe-dbx1
