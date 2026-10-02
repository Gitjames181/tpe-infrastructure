# certbot_cloudflare

Issue + auto-renew Let's Encrypt certificates through the Cloudflare DNS-01
challenge. Works through Cloudflare proxy (orange cloud), so operators do not
have to toggle DNS-only to issue a cert.

The role is safe to list in a baseline playbook: a host without
`certbot_cloudflare_certs` gets certbot installed and nothing else.

## Variables

See `defaults/main.yml` for the full list. The two that always need a
per-host value:

| Variable | Shape | Purpose |
|---|---|---|
| `certbot_cloudflare_api_token` | string | Cloudflare API token with `Zone:Zone:Read` + `Zone:DNS:Edit` for each target zone. Normally sourced from the vault — see below. |
| `certbot_cloudflare_certs` | list of `{name, domains[]}` | One entry per cert. `name` is the primary FQDN and must also appear in `domains`. |

Scope the API token as narrowly as the certs demand. One token per host is
the usual tradeoff — a leak then only compromises one zone's DNS, not every
zone the operator can edit.

## Vault

Add the token to `ansible/vars/vault.yml` (SOPS-encrypted):

```yaml
vault_certbot_cloudflare_api_token: "..."
```

Reference it from host_vars:

```yaml
# ansible/inventory/host_vars/<host>.yml
certbot_cloudflare_api_token: "{{ vault_certbot_cloudflare_api_token }}"
certbot_cloudflare_certs:
  - name: mugfulmuse.com
    domains:
      - mugfulmuse.com
      - www.mugfulmuse.com
```

## Renewal

The role enables `certbot.timer` (the stock Debian/Ubuntu renewal timer) and
installs a deploy hook at `/etc/letsencrypt/renewal-hooks/deploy/00-reload-nginx`
that runs `certbot_cloudflare_reload_cmd` whenever a cert actually rotates.
No cron entry is added — certbot.timer already fires twice a day with jitter.
