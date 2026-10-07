# tpe_ssl_stack — consumer role for `tpe-ssl-stack`

Clones [`tpe-ssl-stack`](https://github.com/Gitjames181/tpe-ssl-stack) at a
pinned Git tag, renders the stack's `.env` and `config/domains.yml` from
host_vars + SOPS, and runs the stack's `install.sh`. The stack owns cert
issuance, renewal, the systemd timer, nginx reload hooks, and expiry
monitoring; this role is the thin bridge between Ansible and the stack.

Replaces `ansible/roles/certbot_cloudflare`. That role will be removed in the
same change-set that promotes `v0.1.0` of the stack to production; it is
retained in-tree only until this role is proven on `tpe-px1`.

## Variables

Required in `host_vars/<host>.yml`:

```yaml
# Pinned Git ref — a semver tag. Never `main` or `HEAD`. See the stack's
# README §Integration for why.
tpe_ssl_stack_ref:  "v0.1.0"
tpe_ssl_stack_repo: "git@github.com:Gitjames181/tpe-ssl-stack.git"

# One entry per LE cert this host issues. Shape matches the stack's
# config/domains.example.yml. `name` must appear in `domains`.
tpe_ssl_cert_requests:
  - name: mugfulmuse.com
    domains:
      - mugfulmuse.com
      - www.mugfulmuse.com

# Public email for ACME account + renewal warnings.
letsencrypt_email: "james@thrillingpursuit.org"
```

Optional overrides (defaults in `defaults/main.yml`):

```yaml
tpe_ssl_stack_dir: "/opt/stacks/tpe-ssl-stack"
tpe_ssl_image_tag: "v4.0.0"
tpe_ssl_image_digest: "sha256:...."    # REQUIRED — no default; refuse to run if unset
tpe_ssl_acme_server: "https://acme-v02.api.letsencrypt.org/directory"
tpe_ssl_dns_propagation_seconds: 30
tpe_ssl_expiry_warn_days: 25
tpe_ssl_expiry_crit_days: 7
```

Required from the vault (SOPS-encrypted):

```yaml
# ansible/vars/vault.yml
vault_certbot_cloudflare_api_token: "<cloudflare token with Zone:DNS:Edit on each apex>"
```

## What the role does, in order

1. Asserts the pinned image digest is not a placeholder.
2. Writes the plaintext Cloudflare token to a temp file (`no_log: true`).
3. Clones the stack repo at `tpe_ssl_stack_ref` into `tpe_ssl_stack_dir`.
   On repeat runs, it fetches and checks out the pinned ref.
4. Renders `/opt/stacks/tpe-ssl-stack/.env` from `templates/env.j2`, mode
   `0600 root:root`.
5. Renders `/opt/stacks/tpe-ssl-stack/config/domains.yml` from
   `templates/domains.yml.j2`, mode `0640 root:root`.
6. Executes `install.sh` with `CLOUDFLARE_INI_SRC=<temp file>`; `install.sh`
   moves the file to `/etc/tpe-ssl/cloudflare.ini 0600 root:root` and
   deletes the source.
7. On repeat runs, re-running `install.sh` is idempotent — systemd units,
   deploy hook, and image pull are all `creates:`-guarded or
   content-compared.

## When to use

- Add this role to `playbooks/tpe-px1.yml` **after** `custom_nginx`, so the
  host nginx binary exists when `preflight.sh` checks for it.
- Do **not** list it on compute (`tpe-px1-rmt1`) — Option B puts cert
  issuance only on the control plane host that terminates public TLS.

## Compatibility — what happens to the old role

The old `certbot_cloudflare` role is a direct install of host-level
`certbot` + `python3-certbot-dns-cloudflare` and the stock `certbot.timer`.
Removing it before this role has run on tpe-px1 would leave the host without
any certificate automation. The migration order is therefore:

1. Deploy this role to `tpe-px1` with `SKIP_BOOTSTRAP=0` so the first
   issuance happens through the stack.
2. Confirm the new timer (`tpe-ssl-renew.timer`) is enabled and the LE
   certs are present.
3. In a second change, delete `ansible/roles/certbot_cloudflare/` and
   remove the `certbot_cloudflare` role entry from `playbooks/tpe-px1-rmt1.yml`.
4. On `tpe-px1-rmt1`, mask the stock `certbot.timer` so a leftover install
   from before this migration cannot fire (`systemctl disable --now
   certbot.timer`).

The intermediate state (both roles present but only `tpe_ssl_stack` is wired
on the right host) is safe — the old role is only invoked by the compute
playbook, which can be re-run without touching the control host.
