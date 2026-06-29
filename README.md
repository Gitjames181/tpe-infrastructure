# TPE Infrastructure

A Thrilling Pursuit Enterprises — Production Infrastructure as Code.
Company No. 15624052 | Incorporated in England and Wales

## Architecture

Three servers on Hetzner Cloud, connected by a self-hosted NetBird WireGuard VPN overlay:

| Server | Role | Hetzner Type | Location |
|--------|------|--------------|----------|
| tpe-px1 | Control Plane — NetBird management, Komodo Core, Technitium DNS | CX22 | Falkenstein |
| tpe-px1-rmt1 | Compute / Runtime — Komodo Periphery, tpe-agent, Control Stack | CAX41 (ARM64) | Falkenstein |
| tpe-dbx1 | Database — Postgres, Redis, WAL-G backups | CX32 (ARM64) | Falkenstein |

All inter-server traffic routes over the VPN (`nb0` interface). SSH stays open to `0.0.0.0` (protected by fail2ban + CrowdSec + key-only auth). Ansible always connects via public IPs; VPN IPs are used only for intra-cluster config values (firewall rules, service URLs).

**Principle:** Git is the source of truth. Ansible owns host config. Komodo owns stacks. Push to Git — everything reconciles.

## Prerequisites (once only)

```bash
# 1. Generate age encryption key
age-keygen -o ~/.age/tpe.key
cat ~/.age/tpe.key | grep "public key"  # copy this into .sops.yaml recipient

# 2. Create and encrypt the vault
cp ansible/vars/vault.yml.example ansible/vars/vault.yml  # or create from scratch
sops ansible/vars/vault.yml  # fill in all vault_ keys, save

# 3. Install Ansible collections
cd ansible && ansible-galaxy collection install -r requirements.yml

# 4. Provision servers on Hetzner
cd ../terraform && cp terraform.tfvars.example terraform.tfvars
# fill in hcloud_token in terraform.tfvars
terraform init && terraform apply

# 5. Update ansible/inventory/hosts.yml with the three public IPs from Terraform output
```

## Deploy

```bash
make deploy
```

That's it. One command runs the full pipeline:
1. Deploy NetBird management server on tpe-px1
2. Enroll all three servers in the VPN overlay
3. Bootstrap — base hardening, packages, swap, kernel tuning, UFW, fail2ban, CrowdSec, Netdata
4. Configure tpe-dbx1 — Postgres, Redis, WAL-G
5. Configure tpe-px1 — Technitium DNS, Komodo Core
6. Configure tpe-px1-rmt1 — tpe-agent (build + Docker image), Komodo Periphery, Control Stack env

SSH is locked down (`AllowTcpForwarding no`) at the end of each server's play, after all file transfers complete.

## Post-Deploy Manual Steps

These require human action in a UI after `make deploy` completes. Do them in order.

### 1. Authentik — Initial setup (`https://auth.thrillingpursuit.org`)

**a) Complete the setup wizard**
- Go to `/if/flow/initial-setup/` and set the `akadmin` password

**b) Create the NetBird OAuth2 provider**
- Admin → Providers → Create → OAuth2/OpenID Provider
  - Name: `netbird`
  - Client ID: `netbird`
  - Client type: **Public**
  - Redirect URIs (one per line):
    ```
    https://px1.thrillingpursuit.org/callback
    https://px1.thrillingpursuit.org/silent-callback
    http://localhost:53000
    ```
  - Scopes: `openid`, `profile`, `email`, `offline_access`
  - Signing key: any RSA key (create one if none exist)
  - Under **Advanced** → Invalidation flow: select `default-provider-invalidation-flow`

**c) Create the NetBird application**
- Admin → Applications → Create
  - Name: `netbird`, Slug: `netbird`
  - Provider: select `netbird` (created above)

### 2. Authentik — NetBird admin group (`https://auth.thrillingpursuit.org`)

This makes operators land as `admin` in the NetBird dashboard on first OIDC login.

**a) Create the group**
- Directory → Groups → Create: Name `netbird-admins`
- Open the group → Members → Add: `akadmin` (add any other operators here too)

**b) Create the groups scope mapping**
- Customization → Property Mappings → Create → Scope Mapping
  - Name: `netbird-groups`
  - Scope name: `groups`
  - Expression:
    ```python
    return [group.name for group in request.user.ak_groups.all()]
    ```

**c) Add the scope to the NetBird provider**
- Admin → Applications → Providers → `netbird` → Edit
- Advanced → Additional scopes: add `netbird-groups`
- Save

### 3. Komodo UI (`http://<tpe-px1-public-ip>:9090`)

**a) Add the compute server**
- Servers → Add Server
  - Address: `<tpe-px1-rmt1-public-ip>:8120`
  - Passkey: value of `vault_komodo_passkey` from the vault

**b) Connect the Git repo**
- Resources → Repos → Add Repo
  - URL: `https://github.com/Gitjames181/tpe-infrastructure`
  - Branch: `main`

**c) Deploy the control stack**
- Stacks → Add Stack → from repo, path `stacks/control/compose.yml`
- Deploy — this starts tpe-agent and APISix on tpe-px1-rmt1

### 4. Komodo API keypair

**a) Generate the keypair**
- Komodo UI → User Settings → API Keys → Create

**b) Update the vault and redeploy**
```bash
sops ansible/vars/vault.yml
# Set vault_komodo_api_key and vault_komodo_api_secret to the new values

SOPS_AGE_KEY_FILE=~/.age/tpe.key ansible-playbook ansible/playbooks/tpe-px1-rmt1.yml
```

**c) Restart tpe-agent**
- Komodo UI → Containers → tpe-agent → Restart

## Repository Structure

```
tpe-infrastructure/
├── ansible/            # Ansible IaC — all server configuration
│   ├── inventory/      # hosts.yml — server IPs and group vars
│   ├── playbooks/      # deploy.yml (entry point) + per-server playbooks
│   ├── roles/          # 15 roles (common, docker, crowdsec, postgres, …)
│   └── vars/           # vault.yml — SOPS-encrypted secrets
├── scripts/            # netbird-bootstrap.sh — NetBird DB seed helper
├── stacks/             # Docker Compose stacks managed by Komodo
│   └── control/        # tpe-agent + APISix gateway (runs on tpe-px1-rmt1)
├── terraform/          # Hetzner server provisioning
├── tpe-agent/          # Spring Boot 3.3.5 API proxy (built on-server by Ansible)
├── tpe-control-panel/  # JavaFX 21 desktop GUI (run on operator laptop)
├── Makefile            # make deploy — single entry point
├── .sops.yaml          # SOPS age encryption config
└── CONTROL_PANEL.md    # Full control panel user guide
```

See each subdirectory's `README.md` for detailed documentation.

## Post-Deploy Verification

### All Servers
- [ ] `netbird status` → `Connected`
- [ ] `ufw status` → default deny with expected rules
- [ ] `systemctl status fail2ban` → active
- [ ] `cscli metrics` → returns data (CrowdSec on port 8081)
- [ ] Netdata accessible at `http://<vpn-ip>:19999`

### tpe-px1 (Control Plane)
- [ ] Komodo Core UI → `http://<public-ip>:9090`
- [ ] `docker ps` → `komodo-mongo` running
- [ ] Technitium DNS → `http://<public-ip>:5380`
- [ ] `dig @100.99.176.239 google.com` → returns results (external forwarding)
- [ ] `dig @100.99.176.239 komodo.tpe` → returns `100.99.176.239`
- [ ] `dig @100.99.176.239 db.tpe` → returns `100.67.52.37`
- [ ] From any server: `dig komodo.tpe` → resolves (via resolv.conf)
- [ ] From operator laptop: `netbird status` → `Nameservers: 1/1 Available`
- [ ] From operator laptop: `dig komodo.tpe` → resolves (via NetBird nameserver policy)

### tpe-dbx1 (Database)
- [ ] `docker exec postgres pg_isready` → accepting connections
- [ ] `docker exec redis redis-cli ping` → `PONG`
- [ ] WAL-G: `docker exec postgres wal-g backup-list`

### tpe-px1-rmt1 (Compute)
- [ ] Komodo Periphery registered in Komodo UI
- [ ] tpe-agent container running, responds on port 8082
- [ ] Netdata parent dashboard shows streams from tpe-px1 and tpe-dbx1
