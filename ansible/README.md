# Ansible — TPE Infrastructure as Code

All server configuration is managed here. Entry point is `playbooks/deploy.yml`.

## Playbook Execution Order

`deploy.yml` runs these plays in sequence:

| # | Playbook | What it does |
|---|----------|--------------|
| 1 | `netbird-init.yml` | Deploys NetBird management server on tpe-px1, seeds the DB, enrolls all three servers in the VPN overlay. Discovers and sets `vpn_ip` fact dynamically (CGNAT IPs vary per fresh install). |
| 2 | `bootstrap.yml` | Runs `common`, `netbird`, `ufw`, `fail2ban`, `crowdsec`, `netdata` on all three servers in parallel. Verifies VPN is still up after UFW reset. |
| 3 | `tpe-dbx1.yml` | Postgres, Redis, WAL-G on the database server. |
| 4 | `tpe-px1.yml` | Technitium DNS, Komodo Core on the control plane. |
| 5 | `tpe-px1-rmt1.yml` | tpe-agent (build + Docker image), Komodo Periphery, Control Stack env on compute. |

## Role Map

| Role | All servers | tpe-px1 | tpe-px1-rmt1 | tpe-dbx1 |
|------|:-----------:|:-------:|:------------:|:--------:|
| common | ✓ | | | |
| netbird | ✓ | | | |
| ufw | ✓ | | | |
| fail2ban | ✓ | | | |
| crowdsec | ✓ | | | |
| netdata | ✓ | | | |
| docker | ✓ | | | |
| netbird_server | | ✓ | | |
| technitium_dns | | ✓ | | |
| komodo_core | | ✓ | | |
| tpe_agent | | | ✓ | |
| komodo_periphery | | | ✓ | |
| postgres | | | | ✓ |
| redis | | | | ✓ |
| walg | | | | ✓ |

## Vault Variables

`vars/vault.yml` is SOPS-encrypted with an age key. Required keys:

| Variable | Used by |
|----------|---------|
| `vault_agent_api_key` | tpe-agent — API key for control panel authentication |
| `vault_komodo_api_key` | tpe-agent — Komodo API access (set after first deploy) |
| `vault_komodo_api_secret` | tpe-agent — Komodo API access (set after first deploy) |
| `vault_komodo_passkey` | komodo_periphery — Periphery authentication token |
| `vault_komodo_secret_key` | komodo_core — Core internal secret |
| `vault_netbird_turn_secret` | netbird_server — TURN relay authentication |
| `vault_netdata_stream_key` | netdata — child→parent streaming authentication |
| `vault_netdata_token` | netdata — Netdata Cloud token (can be empty) |
| `vault_pg_superuser` | postgres — superuser username |
| `vault_pg_password` | postgres — superuser password |
| `vault_pg_app_user` | postgres — application user |
| `vault_pg_app_password` | postgres — application password |
| `vault_redis_password` | redis — AUTH password |
| `vault_s3_endpoint` | walg — S3-compatible endpoint for backups |
| `vault_s3_bucket` | walg — backup bucket name |
| `vault_s3_access_key` | walg — S3 access key |
| `vault_s3_secret_key` | walg — S3 secret key |
| `vault_technitium_admin_password` | technitium_dns — admin password |
| `vault_authentik_secret_key` | (future) authentik SSO |

Edit vault: `sops ansible/vars/vault.yml`

## Key Operational Notes

**CrowdSec runs on port 8081, not 8080.**
NetBird's Caddy reverse proxy binds `0.0.0.0:8080` on tpe-px1. CrowdSec defaults to `127.0.0.1:8080` — conflict. Both `config.yaml` (listen_uri) and `local_api_credentials.yaml` (url) are patched to 8081. The firewall bouncer config is also updated to match.

**AllowTcpForwarding is deferred to post_tasks.**
The `common` role applies SSH hardening but omits `AllowTcpForwarding no` — that directive causes Ansible's sftp/scp file transfer to fail mid-play after sshd restarts. Each server playbook re-adds it in `post_tasks` after all file copies (including tpe-agent source) are complete.

**VPN IPs are discovered at runtime.**
NetBird assigns IPs from a CGNAT pool dynamically on each fresh install. `vpn_ip: 0.0.0.0` in `inventory/hosts.yml` is a placeholder; the real value is set as an Ansible fact by `netbird-init.yml` via `regex_search('NetBird IP:')`.

**ARM64 WAL-G uses `aarch64` in filenames.**
`dpkg --print-architecture` returns `arm64` on ARM servers, but WAL-G release tarballs use `aarch64`. The `walg` role maps this explicitly.

**Ansible always connects via public IPs.**
The controller (operator's laptop) is not on the VPN. `ansible_host` in inventory is the public IP. `vpn_ip` is used only in config templates and firewall rules — never as the SSH target.
