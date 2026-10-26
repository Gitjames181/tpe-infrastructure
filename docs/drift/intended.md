# Intended state — index of authoritative sources

This file does not duplicate configuration; it points at where the
infrastructure configuration actually lives. The repo is the specification.

## Per-host playbooks

| Host           | Public IP        | VPN IP      | Playbook                              |
|----------------|------------------|-------------|---------------------------------------|
| `tpe-px1`      | 89.167.82.220    | 100.64.0.1  | `ansible/playbooks/tpe-px1.yml`       |
| `tpe-px1-rmt1` | 152.53.116.230   | 100.64.0.2  | `ansible/playbooks/tpe-px1-rmt1.yml`  |
| `tpe-dbx1`     | 204.168.152.247  | 100.64.0.3  | `ansible/playbooks/tpe-dbx1.yml`      |

Inventory: `ansible/inventory/hosts.yml` + `ansible/inventory/host_vars/*.yml`.

## Roles

Every role under `ansible/roles/*` is a unit of intended state. The index is
simply the directory listing:

```
ansible/roles/
  authentik/
  certbot_cloudflare/
  common/
  crowdsec/
  dns_client/
  docker/
  fail2ban/
  headscale/
  mysql/
  netdata/
  nvidia_driver/
  postgres/
  redis/
  tailscale/
  technitium_dns/
  tpe_agent/
  tpe_gpu_worker/
  tpe_render_worker/
  tpe_ssl_stack/
  ufw/
  walg/
```

For each role, the files that define intended state are:

- `defaults/main.yml` — tunables with defaults (safe values).
- `tasks/*.yml` — the ordered actions.
- `templates/*` — files to render onto hosts.
- `handlers/main.yml` — triggered re-runs (restart service, reload nginx, etc.).
- `vars/main.yml` — role-internal constants.

## Secrets

Secrets live in `ansible/vars/vault.yml`, encrypted via SOPS with the Age key
at `~/.age/tpe.key`. The vault **MUST NOT** be checked out in plaintext; the
drift scripts in `scripts/drift-*.sh` redact anything they emit, and the
template `docs/drift/actual-template.md` requires reporters to confirm
redaction has run before committing a report.

Reference-only decrypted shape: `ansible/vars/vault.example.yml`.

## Change log of material intent

A short list of material, repo-level decisions that would otherwise be hidden
in commit history. Not a replacement for `git log`; a signpost.

| Date       | Role    | Change                                                                       | Evidence                                      |
|------------|---------|------------------------------------------------------------------------------|-----------------------------------------------|
| 2026-10-26 | mysql   | `max_connections` raised 200 → 512 (and templatised via `mysql_max_connections`). | tpe-dbx1 showed `Connection_errors_max_connections=1325`, `Max_used_connections=152` against a running ceiling of 151 (template's 200 had never been applied — container not restarted since prior template change). Rationale in `ansible/roles/mysql/defaults/main.yml`. |

Future entries append here on repo-side changes to intended state.
