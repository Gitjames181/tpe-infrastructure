# Stacks

Docker Compose stacks managed by Komodo. Komodo watches the Git repo and reconciles on push.

## control/

The Control Stack runs on `tpe-px1-rmt1`. It hosts:

- **tpe-agent** — authenticated API proxy for the control panel (port 8082)
- **APISix** — API gateway, declarative routing via `config/apisix.yml`

### Files

| File | Purpose |
|------|---------|
| `compose.yml` | Stack definition — services, ports, volume mounts |
| `.env.j2` | Jinja2 template rendered by Ansible at deploy time → `/opt/stacks/control/.env` |
| `config/apisix.yml` | APISix declarative route configuration |

### How `.env` works

Ansible renders `.env.j2` during `tpe-px1-rmt1.yml` and writes the result to `/opt/stacks/control/.env` on the server (mode `0600`, never committed). The file injects secrets from the SOPS vault as environment variables into the containers at runtime.

### Deploying changes

```
1. Edit compose.yml or config/apisix.yml locally
2. git push origin main
3. In Komodo UI: trigger reconcile on the control stack (or wait for auto-sync)
```

No SSH or Ansible needed for stack updates after initial setup.
