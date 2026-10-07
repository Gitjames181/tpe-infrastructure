# Procedure — `mugfulmuse.com` production go-live

**Status:** Draft runbook. Production execution requires a separate operator approval.
**Decision:** Option B selected 2026-10-08 — public TLS terminates on `tpe-px1`, with
`tpe-px1` reverse-proxying tenant apex traffic over the tailnet to `tpe-px1-rmt1`. See
§0 for context and §4B for the execution. §4A is retained for reference only.
**Scope:** First-tenant public bring-up — DNS, Let's Encrypt certificate via the new
[`tpe-ssl-stack`](https://github.com/Gitjames181/tpe-ssl-stack), host nginx on
`tpe-px1`, SOPS prerequisites, smoke tests, rollback.
**Target host:** `tpe-px1` (`89.167.82.220`, Hetzner Cloud, amd64).
**Owning repos:**
- `infrastructure/` (DNS, Ansible roles, UFW, nginx install, public tenant vhosts).
- `tpe-ssl-stack` (containerised certbot + Cloudflare DNS-01, systemd timer, nginx
  reload hooks, expiry monitoring). Pinned by tag; see
  `ansible/roles/tpe_ssl_stack/README.md`.
**Related:**
- `CONSTITUTION.md` Articles 5–7 (public ingress, nginx is the only ingress, UFW scope)
- `docs/TPE_External_Firewall_SOP.md` (provider-layer firewall)
- `ansible/roles/tpe_ssl_stack/` (consumer role for tpe-ssl-stack)
- `ansible/roles/custom_nginx/templates/tpe-tenant-public.conf.j2` (public vhost
  template, owned by infrastructure)
- `ansible/roles/ufw/` (OS firewall)
- `../../applications/nginx/conf.d/storefront.conf` (compute-side mesh vhost — reverse
  proxy target over 100.64.0.2)
- `../../applications/docker-compose.yml` (storefront + wordpress-mugfulmuse services
  on tpe-px1-rmt1)
- `ansible/roles/certbot_cloudflare/` (DEPRECATED — superseded by `tpe_ssl_stack`;
  slated for removal once the stack is proven in prod)

---

## 0. The architectural decision to make first — read before you touch anything

The repo currently carries two inconsistent statements about which host is the public
ingress for `mugfulmuse.com`:

| Source | What it says |
|---|---|
| `CONSTITUTION.md` Article 5–6 + `docs/TPE_External_Firewall_SOP.md` §PRINCIPLE | Public internet reaches `80+443/tcp on **tpe-px1** alone`. Compute and database hosts are tailnet-only. |
| `ansible/inventory/host_vars/tpe-px1-rmt1.yml` + `applications/nginx/conf.d/mugfulmuse-public.conf` + storefront compose on `tpe-px1-rmt1` | `tpe-px1-rmt1` *is* the public ingress for `mugfulmuse.com` — LE cert is issued here (DNS-01 via `certbot_cloudflare_certs`), the storefront publishes `127.0.0.1:3100`, and `mugfulmuse-public.conf` listens on `0.0.0.0:443`. |

**You cannot go live without resolving this.** Pick **Option A** or **Option B** below, apply
the amendment, then execute the matching section (§4A or §4B).

### Option A — tpe-px1-rmt1 is the public ingress for tenants (recommended)

TLS terminates where the storefront runs. One proxy hop instead of two. Fits the
Cloudflare-fronted model: UFW on `tpe-px1-rmt1` opens 80/443 **only to Cloudflare IPv4/IPv6
ranges**, so the "public internet reaches tpe-px1-rmt1" surface area is still
cryptographically small (CF-only).

**Amendments required in this same change-set:**
- `CONSTITUTION.md` Article 5 (Three binding tiers): add tenant-ingress tier, note that
  compute may hold a Cloudflare-only public surface for tenant apex names, with the matching
  `ufw` rules keyed to CF's published IP ranges. Pair with Article 0 — record what we are
  accepting (second host carrying a public surface) in exchange for keeping TLS terminus and
  app runtime on the same box.
- `docs/TPE_External_Firewall_SOP.md` §PRINCIPLE: amend to `80+443/tcp on tpe-px1 (any
  source) AND on tpe-px1-rmt1 (Cloudflare source IPs only)`. Add the netcup SCP rules in the
  provider-layer tables.
- `ansible/roles/ufw/tasks/main.yml`: add CF-sourced 80/443 rules on compute. See §3.3 below.

### Option B — tpe-px1 proxies mugfulmuse over the mesh

Keeps the "one public ingress" invariant. Public TLS terminates at `tpe-px1`; `tpe-px1`
reverse-proxies to `100.64.0.2:443` (self-signed internal CA) with `proxy_ssl_verify off`.
LE cert issuance moves to `tpe-px1`.

**Amendments required:**
- Move `certbot_cloudflare_certs` block from `host_vars/tpe-px1-rmt1.yml` to
  `host_vars/tpe-px1.yml`.
- Move / recreate `mugfulmuse-public.conf` on `tpe-px1` with `proxy_pass https://100.64.0.2`
  and `proxy_ssl_verify off` (self-signed CN=tpe.internal).
- Add a public vhost include to `custom_nginx` templates for `tpe-px1`.

Trade-off: TLS twice (CF→tpe-px1 edge, then tpe-px1→tpe-px1-rmt1 mesh with cert nginx must
not verify). Keeps CONSTITUTION as-is.

**This runbook executes Option A below.** If you pick Option B, flip to §4B and the matching
amendments.

---

## 1. Prerequisites — verify before scheduling the change window

Run each check and record the result (verified / missing / unverified). None of these are
destructive. If you cannot run a given check, hand it to someone with the access that can.

### 1.1 DNS state at Cloudflare

```sh
dig +short mugfulmuse.com A        # expect two Cloudflare anycast IPs
dig +short mugfulmuse.com NS       # expect newt.ns.cloudflare.com / joselyn.ns.cloudflare.com
dig +short www.mugfulmuse.com A    # may be absent — see §3.1
dig +short cdn.mugfulmuse.com CNAME # expect tpe-media-external.b-cdn.net (BunnyCDN)
dig +short mugfulmuse.com CAA      # may be empty — optional hardening, see §3.1
```

Within the Cloudflare dashboard (zone `mugfulmuse.com`):
- Confirm apex A record points to **`152.53.116.230`** (tpe-px1-rmt1 public IP), **orange
  cloud (proxied)**.
- Confirm `www` has an A or CNAME record (same origin, orange cloud) — operator inspection,
  not scriptable from outside.
- Confirm no stale "Upgrading our systems" Worker/Pages/Page Rule is intercepting apex
  requests (currently it does — `curl -sS https://mugfulmuse.com/` returns an "Upgrading
  our systems" page served by CF edge; this must be removed as the final go-live step).
- SSL/TLS mode: **Full (strict)**. Flexible is forbidden — it would let CF connect to the
  origin on plain HTTP, which `mugfulmuse-public.conf` does not serve.
- Edge certificate: present and valid (CF-managed, free).

### 1.2 SOPS vault entries — presence, not value

Do not print values. Confirm each key exists in encrypted form:

```sh
cd infrastructure/ansible
SOPS_AGE_KEY_FILE=~/.age/tpe.key sops -d vars/vault.yml \
  | grep -E '^vault_(certbot_cloudflare_api_token|mugfulmuse_oidc_client_id|mugfulmuse_oidc_client_secret|mugfulmuse_customer_bootstrap_password):' \
  | awk -F: '{print $1 ": PRESENT"}'
```

Expected: four `PRESENT` lines. Any missing key must be minted and added via `sops
vars/vault.yml` before Ansible runs.

Minting new OIDC secrets (only if the vault lacks them):
```sh
openssl rand -hex 16   # for vault_mugfulmuse_oidc_client_id
openssl rand -hex 32   # for vault_mugfulmuse_oidc_client_secret
```

Minting the Cloudflare DNS-01 token:
1. Cloudflare → **My Profile → API Tokens → Create Token → "Edit zone DNS"**.
2. Scope: `Zone:Zone:Read` + `Zone:DNS:Edit` for **`mugfulmuse.com`** only. A per-host, per-zone
   token is the usual trade-off; a leak then only exposes one zone.
3. Store in `vault.yml` as `vault_certbot_cloudflare_api_token`. Encrypt with `sops` in-place.

### 1.3 host_vars block already in place

`ansible/inventory/host_vars/tpe-px1-rmt1.yml` already carries:

```yaml
certbot_cloudflare_api_token: "{{ vault_certbot_cloudflare_api_token }}"
certbot_cloudflare_certs:
  - name: mugfulmuse.com
    domains:
      - mugfulmuse.com
      - www.mugfulmuse.com
```

No edit needed here if Option A. If Option B, move this stanza to `host_vars/tpe-px1.yml`.

### 1.4 Origin reachability from Cloudflare

Not directly checkable from this workspace until §3.3 (UFW) is applied. Post-UFW, Cloudflare
will connect to the origin — probe with:
```sh
# From the Cloudflare dashboard: use the "Diagnostics Center" to run a reachability
# check from a CF POP to the configured origin IP.
# Or trace from any upstream to the origin:
curl -sS -I --max-time 5 --resolve mugfulmuse.com:443:152.53.116.230 https://mugfulmuse.com/
```

### 1.5 WordPress + storefront env on `tpe-px1-rmt1`

Operator checks on the host (do not print secrets, just show which keys resolve):

```sh
# shell on tpe-px1-rmt1
cd /opt/stacks/tpe-software
grep -E '^(MM_PUBLIC_HOST|MM_WP_SITE_URL|NEXT_PUBLIC_SITE_URL|ACME_EMAIL|MUGFULMUSE_OIDC_CLIENT_ID)=' .env \
  | sed 's/=.*/=***/'
```

Expected:
- `MM_PUBLIC_HOST=mugfulmuse.com`
- `MM_WP_SITE_URL=https://mugfulmuse.com`
- `NEXT_PUBLIC_SITE_URL=https://mugfulmuse.com`
- `ACME_EMAIL=admin@mugfulmuse.com`
- `MUGFULMUSE_OIDC_CLIENT_ID` present (value irrelevant for this check)

The compose defaults in `applications/docker-compose.yml` already use these as the fallback,
so missing values will not break boot — but the operator-visible `wp-config` constants and
Next.js build-time env must still be the public origin.

### 1.6 Authentik OIDC application state

The Authentik `authentik_oidc_apps` list already declares a `mugfulmuse` application with
`launch_url: https://mugfulmuse.com/` and redirect URI
`https://mugfulmuse.com/api/auth/callback`. Confirmed in
`ansible/roles/authentik/defaults/main.yml`. Nothing to change unless the Authentik role has
not yet been reapplied since those defaults landed — rerun with:
```sh
ansible-playbook playbooks/tpe-px1.yml --tags authentik
```

---

## 2. Change window

- **Expected duration:** 30 minutes end-to-end if §1 is all green. Add 60 minutes if DNS
  needs editing (TTL settle) or if the CF holding page is served by a Worker (which must be
  disabled by hand in the CF dashboard).
- **Blast radius:** `mugfulmuse.com` apex only. No other tenant, no `*.thrillingpursuit.org`
  surface, no `.tpe` mesh service is touched by this change.
- **Pre-change snapshot:** take a Komodo snapshot of the `tpe-software` stack on
  `tpe-px1-rmt1` so the storefront + wordpress-mugfulmuse containers can be rolled back as
  one.
- **Observers:** at least one operator watching `/var/log/nginx/mugfulmuse.com.error.log` on
  `tpe-px1-rmt1` during the first HTTPS probe (§5).

---

## 3. Repo changes (land before the change window)

Each sub-section is a separate commit in the repo it names. Land them in a single PR train
so the superproject pointer bump captures all three together.

### 3.1 DNS records table (`infrastructure/dns/records.md`)

Add a `mugfulmuse.com` section listing the public-facing records as they must exist in
Cloudflare. This is documentation, not automation — Cloudflare is the authority — but the
table is what we audit against.

| Hostname | Type | Value | Proxied | Purpose |
|----------|------|-------|---------|---------|
| `mugfulmuse.com` | A | `152.53.116.230` | ✅ | Public origin — Next.js storefront on tpe-px1-rmt1 |
| `www.mugfulmuse.com` | A | `152.53.116.230` | ✅ | Mirror of apex; nginx 301 → apex |
| `cdn.mugfulmuse.com` | CNAME | `tpe-media-external.b-cdn.net` | ❌ (DNS only) | BunnyCDN pull-zone for media + 3D assets |

Optionally also add a `CAA` lock-down (hardening, not required for go-live):

| Hostname | Type | Value |
|----------|------|-------|
| `mugfulmuse.com` | CAA | `0 issue "letsencrypt.org"` |
| `mugfulmuse.com` | CAA | `0 iodef "mailto:admin@mugfulmuse.com"` |

### 3.2 Cloudflare side (operator action, not Ansible)

- Delete / disable the current "Upgrading our systems" holding page (CF Worker, Page Rule,
  or Pages project — operator inspection shows one is active today).
- Add/confirm the records in §3.1.
- Set SSL/TLS mode to **Full (strict)**.
- Set **Minimum TLS Version = 1.2**, **TLS 1.3 = On**, **Always Use HTTPS = On**.
- Enable **Authenticated Origin Pulls** at the zone level only after §5 smoke tests pass —
  mugfulmuse-public.conf explicitly notes this as out of scope for first bring-up.

### 3.3 UFW — allow 80/443 from Cloudflare only on `tpe-px1-rmt1` (Option A)

Edit `ansible/roles/ufw/tasks/main.yml`. Below the VPN-only HTTP/HTTPS rules for
non-control nodes, add Cloudflare-sourced rules gated to `compute` only. Use the published
CF ranges — refresh these from https://www.cloudflare.com/ips-v4 and
https://www.cloudflare.com/ips-v6 at the time of landing the change, and record the fetched
date in the task comment.

```yaml
# Public HTTPS from Cloudflare only — tenant ingress on compute.
# CONSTITUTION amendment: Article 5 now permits a compute-hosted public surface
# scoped to Cloudflare source IPs. See docs/procedures/mugfulmuse-com-go-live.md.
- name: Allow HTTP from Cloudflare (tenant ingress) — compute only
  ufw:
    rule: allow
    src: "{{ item }}"
    port: "80"
    proto: tcp
    comment: "Cloudflare → mugfulmuse.com (tenant apex) :80"
  loop: "{{ cloudflare_ipv4_ranges + cloudflare_ipv6_ranges }}"
  when: inventory_hostname in groups['compute']

- name: Allow HTTPS from Cloudflare (tenant ingress) — compute only
  ufw:
    rule: allow
    src: "{{ item }}"
    port: "443"
    proto: tcp
    comment: "Cloudflare → mugfulmuse.com (tenant apex) :443"
  loop: "{{ cloudflare_ipv4_ranges + cloudflare_ipv6_ranges }}"
  when: inventory_hostname in groups['compute']
```

Add the ranges as role defaults under `ansible/roles/ufw/defaults/main.yml` (new file):
```yaml
# Cloudflare published IP ranges, refreshed <YYYY-MM-DD>.
# Sources: https://www.cloudflare.com/ips-v4 , https://www.cloudflare.com/ips-v6
# Review quarterly; CF updates these infrequently but materially.
cloudflare_ipv4_ranges:
  # populate at landing time from the ips-v4 URL above
  - 173.245.48.0/20
  - 103.21.244.0/22
  - 103.22.200.0/22
  - 103.31.4.0/22
  - 141.101.64.0/18
  - 108.162.192.0/18
  - 190.93.240.0/20
  - 188.114.96.0/20
  - 197.234.240.0/22
  - 198.41.128.0/17
  - 162.158.0.0/15
  - 104.16.0.0/13
  - 104.24.0.0/14
  - 172.64.0.0/13
  - 131.0.72.0/22
cloudflare_ipv6_ranges:
  - 2400:cb00::/32
  - 2606:4700::/32
  - 2803:f800::/32
  - 2405:b500::/32
  - 2405:8100::/32
  - 2a06:98c0::/29
  - 2c0f:f248::/32
```

### 3.4 netcup SCP policy update (`docs/TPE_External_Firewall_SOP.md`)

The provider layer blocks traffic before UFW. Update the SOP's §Production Phase rules for
`tpe-px1-rmt1` to allow 80/443 inbound from Cloudflare ranges only. netcup SCP has no API
we use — this is a hand-edit in the netcup customer control panel, documented in the SOP
so the next operator does not undo it.

### 3.5 CONSTITUTION amendment

Edit `infrastructure/CONSTITUTION.md` Article 5 (and the "Register of current violations"
section if any entry is affected) to record Option A. State the exchange plainly:
> **Accepted:** a second host carrying a public surface. **In exchange:** TLS terminus and
> the storefront runtime stay on the same box, avoiding mesh-TLS double-termination, and the
> public surface is cryptographically scoped (Cloudflare IPs only) at both the provider and
> UFW layers.

### 3.6 Applications submodule — nothing changes

`applications/nginx/conf.d/mugfulmuse-public.conf` is already correct. The `.env.example`
already lists the right keys. No commit required in `applications/` for this bring-up.

### 3.7 Superproject pointer bump

After the three repo commits land and the submodules are advanced, make a final commit in
`tpe-omega` that bumps the submodule pointers, per project `CLAUDE.md`.

---

## 4A. Execution — Option A on `tpe-px1-rmt1`

Run from the operator workstation that has `~/.age/tpe.key` and the Ansible SSH key.

### Step 1 — netcup SCP allowlist for Cloudflare (one-time, hand-done)

Apply the §3.4 provider-layer rule in the netcup SCP for `tpe-px1-rmt1`. Verify with:

```sh
# from the operator's workstation (NOT via CF — CF would short-circuit the test)
curl -sS -I --max-time 5 --resolve mugfulmuse.com:443:152.53.116.230 https://mugfulmuse.com/ \
  --connect-to '' --interface <any non-CF address>
```

Expected: connection refused or timeout (CF is not the source → netcup drops). ✅ expected.

### Step 2 — Deploy UFW + certbot_cloudflare

```sh
cd infrastructure
make deploy   # whole deploy; or targeted:
# cd ansible && ansible-playbook playbooks/tpe-px1-rmt1.yml \
#   --tags ufw,certbot_cloudflare,custom_nginx
```

Expected changes:
- UFW reset reapplied, Cloudflare 80/443 rules added, VPN-only rules intact.
- certbot_cloudflare installs certbot + `python3-certbot-dns-cloudflare`.
- Credentials file `/etc/letsencrypt/cloudflare.ini` written mode 0600.
- `certbot certonly --dns-cloudflare` runs; DNS-01 placed as TXT under `_acme-challenge.mugfulmuse.com`, propagated through CF, verified by LE.
- `/etc/letsencrypt/live/mugfulmuse.com/{fullchain.pem,privkey.pem,chain.pem}` created.
- Renewal deploy hook `/etc/letsencrypt/renewal-hooks/deploy/00-reload-nginx` deployed.
- `certbot.timer` enabled and started.

Verify (operator shell on `tpe-px1-rmt1`):
```sh
sudo test -s /etc/letsencrypt/live/mugfulmuse.com/fullchain.pem && echo "cert: OK"
sudo openssl x509 -in /etc/letsencrypt/live/mugfulmuse.com/cert.pem -noout -dates -subject -ext subjectAltName
sudo systemctl is-active certbot.timer
sudo ufw status verbose | grep -E '443|Cloudflare' | head -20
```

### Step 3 — Install the public vhost

The applications stack places `mugfulmuse-public.conf` at
`/opt/stacks/tpe-software/nginx/conf.d/mugfulmuse-public.conf` via Komodo on every stack
deploy. It is **not** auto-copied into `/etc/nginx/conf.d/` to avoid an `nginx -t` failure
when the cert does not exist yet.

```sh
# shell on tpe-px1-rmt1
sudo install -m 0644 \
  /opt/stacks/tpe-software/nginx/conf.d/mugfulmuse-public.conf \
  /etc/nginx/conf.d/mugfulmuse-public.conf
sudo /usr/share/nginx/sbin/nginx -t
sudo /usr/share/nginx/sbin/nginx -s reload
```

If `nginx -t` fails, do **not** reload. Fix the cause (missing cert, snippet path, duplicate
server_name) and retest.

### Step 4 — Flip Cloudflare apex to the origin and remove the holding page

In the Cloudflare dashboard for `mugfulmuse.com`:
1. Confirm the apex A record is `152.53.116.230` (orange cloud).
2. Add `www` A record `152.53.116.230` (orange cloud) if absent.
3. **Delete the holding page intercept.** Depending on how it was deployed:
   - If a **Worker Route** on `mugfulmuse.com/*` → `Workers Routes → delete the route`.
   - If a **Pages project** mapped to the apex → `Pages → <project> → Custom domains → remove`.
   - If a **Page Rule** redirecting to a static page → `Rules → Page Rules → delete`.
   - If a **Transform/Response rule** → `Rules → Transform Rules → disable`.
   This is the only step that visibly flips the public experience; schedule it with the
   change window.
4. Set SSL/TLS mode = **Full (strict)**, TLS 1.3 = On, Always Use HTTPS = On.

### Step 5 — Smoke tests (§5)

If any smoke test fails, run the rollback in §6 before diagnosing further on the live
origin.

---

## 4B. Execution — Option B on `tpe-px1` (SELECTED)

This is the active execution path. Repo changes required under this option are
narrower than §3's Option A set — the UFW amendment is NOT needed (compute stays
VPN-only) and the CONSTITUTION invariant is preserved (public ingress remains
`tpe-px1` only).

### Step 0 — Repo state the operator must land before execution

Already landed in this PR train (verify in `git log`):
- `infrastructure/dns/records.md` — apex + www → `89.167.82.220`.
- `infrastructure/ansible/inventory/host_vars/tpe-px1.yml` — adds
  `tpe_ssl_stack_ref`, `tpe_ssl_image_tag`/`_digest`, `tpe_ssl_cert_requests`,
  `tpe_public_tenants`.
- `infrastructure/ansible/inventory/host_vars/tpe-px1-rmt1.yml` — removes the
  old `certbot_cloudflare_*` stanza.
- `infrastructure/ansible/playbooks/tpe-px1.yml` — adds `tpe_ssl_stack` role
  after `custom_nginx`.
- `infrastructure/ansible/playbooks/tpe-px1-rmt1.yml` — removes the
  `certbot_cloudflare` role.
- `infrastructure/ansible/roles/tpe_ssl_stack/` — new consumer role (clones
  the stack repo at pinned tag; renders `.env` + `domains.yml`; runs
  `install.sh`).
- `infrastructure/ansible/roles/custom_nginx/templates/tpe-tenant-public.conf.j2`
  — new public vhost template (one rendered file per entry in
  `tpe_public_tenants`).
- `infrastructure/ansible/roles/custom_nginx/templates/tpe-px1.conf.j2` —
  adds the three `limit_req_zone` declarations the tenant vhosts reference.
- `tpe-ssl-stack` v0.1.0 — new repo at `git@github.com:Gitjames181/tpe-ssl-stack.git`.
  Published tag required before the Ansible git clone can resolve it.

Must do by hand before invoking Ansible:
1. In `tpe-ssl-stack` locally, run
   `docker pull certbot/dns-cloudflare:v4.0.0`
   `docker image inspect certbot/dns-cloudflare:v4.0.0 --format '{{index .RepoDigests 0}}'`.
   Paste the resulting `sha256:...` into `tpe_ssl_image_digest` in
   `host_vars/tpe-px1.yml`, commit.
2. Push the first `tpe-ssl-stack` tag:
   ```sh
   cd /path/to/tpe-ssl-stack
   git tag v0.1.0
   git push origin main v0.1.0
   ```
   The `deploy.yml` workflow validates `VERSION` matches the tag and `CHANGELOG`
   has a `## [0.1.0]` section — both already true.
3. Confirm `vault_certbot_cloudflare_api_token` is populated in
   `infrastructure/ansible/vars/vault.yml`:
   ```sh
   cd infrastructure/ansible
   SOPS_AGE_KEY_FILE=~/.age/tpe.key sops -d vars/vault.yml \
     | grep '^vault_certbot_cloudflare_api_token:' \
     | awk '{print "token value length:", length($2) - 2}'
   ```
   Expected: a length ≥ 40 (CF tokens are typically 40 chars).

### Step 1 — Verify Cloudflare side

In the Cloudflare dashboard for `mugfulmuse.com`:
- Confirm apex A record is `89.167.82.220` (tpe-px1), **orange cloud (proxied)**.
- Add `www` A record `89.167.82.220` (orange cloud) if absent.
- Leave the "Upgrading our systems" holding page in place for now — do not
  remove until Step 4 (immediately before go-live).
- SSL/TLS mode: **Full (strict)**. Flexible is forbidden.
- Minimum TLS Version: 1.2. TLS 1.3: On. Always Use HTTPS: On.

### Step 2 — Deploy the stack and vhost via Ansible

From the operator workstation that holds `~/.age/tpe.key` and the Ansible SSH
key. Run the FULL command — do not abbreviate.

```sh
cd /Users/falcon9/Documents/repos-inprogress/tpe-omega/infrastructure/ansible
ansible-playbook playbooks/tpe-px1.yml --tags custom_nginx,tpe_ssl_stack --diff
```

What this does, in order (per the role tasks):
1. `custom_nginx` tasks:
   a. Writes http-level config, SNI fallback guard, aux-domain vhosts.
   b. Clones OWASP Core Rule Set at the pinned tag
      (`custom_nginx_modsec_crs_version`, currently v4.19.0) to
      `/etc/nginx/modsec/coreruleset/`.
   c. Renders `/etc/nginx/modsec/{main,crs-setup,exclusions}.conf`.
   d. Renders the public tenant vhost at
      `/etc/nginx/conf.d/mugfulmuse.com-public.conf` with
      `modsecurity on; modsecurity_rules_file /etc/nginx/modsec/main.conf;`
      and `SecRuleEngine DetectionOnly`.
   e. nginx is NOT reloaded yet because the LE cert does not exist and
      `nginx -t` would fail — the `Reload custom nginx` handler is
      deferred until the end of the play.
2. `tpe_ssl_stack`:
   a. Asserts the image digest is not the all-zeros placeholder and the
      vault token is populated.
   b. Writes the plaintext CF token to `/root/.tpe-ssl-cloudflare.ini.tmp`
      0600 (`no_log: true`, `diff: false`).
   c. `git clone --branch v0.1.1 git@github.com:Gitjames181/tpe-ssl-stack.git /opt/stacks/tpe-ssl-stack`.
   d. Renders `/opt/stacks/tpe-ssl-stack/.env` (0600) and
      `/opt/stacks/tpe-ssl-stack/config/domains.yml` (0640).
   e. Runs `install.sh` (`no_log: true`):
      - Moves the temp .ini to `/etc/tpe-ssl/cloudflare.ini` 0600 root:root
        and shreds the source.
      - Creates `/var/log/tpe-ssl-alerts.log` 0640 root:adm.
      - Installs `tpe-ssl-renew.{service,timer}`, `tpe-ssl-monitor.{service,timer}`, `tpe-ssl-alert@.service`;
        enables the renew + monitor timers.
      - Deletes any legacy `/etc/letsencrypt/renewal-hooks/deploy/00-reload-nginx`
        from an earlier v0.1.0 install (v0.1.1 detects rotation host-side
        in `scripts/renew.sh`, not via a deploy hook).
      - Pulls the pinned certbot image for linux/amd64.
      - Runs preflight.
      - Runs bootstrap — DNS-01 issuance for every entry in `domains.yml`
        that has no live cert. For MugfulMuse this issues
        `/etc/letsencrypt/live/mugfulmuse.com/{fullchain,privkey,chain,cert}.pem`.
3. The deferred `Reload custom nginx` handler fires. `nginx -t` now
   validates the LE cert path, the ModSecurity config, and the vhost.
   nginx is reloaded; the public vhost is live on `0.0.0.0:443`.

### Step 3 — Verify on `tpe-px1`

SSH to `tpe-px1` (`ssh -i ~/.ssh/id_ed25519_tpe root@89.167.82.220`) and
run each block. Each `# expected: ...` comment names the pass condition.

Cert on disk:

```sh
sudo test -s /etc/letsencrypt/live/mugfulmuse.com/fullchain.pem && echo "cert: OK"
# expected: cert: OK

sudo openssl x509 -in /etc/letsencrypt/live/mugfulmuse.com/cert.pem \
    -noout -subject -issuer -dates -ext subjectAltName
# expected: subject=CN=mugfulmuse.com; issuer=C=US, O=Let's Encrypt, ...;
# notBefore today, notAfter 90 days out; SAN lists mugfulmuse.com,
# www.mugfulmuse.com.
```

Timers:

```sh
sudo systemctl is-active tpe-ssl-renew.timer
# expected: active

sudo systemctl is-active tpe-ssl-monitor.timer
# expected: active

sudo systemctl list-timers tpe-ssl-renew.timer tpe-ssl-monitor.timer --no-pager
# expected: both NEXT in the future; LAST is `n/a` on first install.
```

nginx config:

```sh
sudo /usr/share/nginx/sbin/nginx -t
# expected: nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
# and nginx: configuration file /etc/nginx/nginx.conf test is successful

sudo /usr/share/nginx/sbin/nginx -T 2>/dev/null \
    | grep -c "server_name mugfulmuse.com"
# expected: 2  (one on :80, one on :443)

sudo /usr/share/nginx/sbin/nginx -T 2>/dev/null \
    | grep -E "modsecurity (on|off)|modsecurity_rules_file"
# expected: `modsecurity on;` and
# `modsecurity_rules_file /etc/nginx/modsec/main.conf;` once each
```

ModSecurity + CRS loaded:

```sh
sudo test -d /etc/nginx/modsec/coreruleset && echo "crs: present"
# expected: crs: present

sudo /usr/share/nginx/sbin/nginx -T 2>&1 \
    | grep -E "^Include .*coreruleset/rules|SecRuleEngine" \
    | head -5
# expected: SecRuleEngine DetectionOnly;
# Include /etc/nginx/modsec/coreruleset/rules/*.conf
```

Stack health:

```sh
sudo /opt/stacks/tpe-ssl-stack/scripts/preflight.sh
# expected: all checks ✓, exit 0

sudo /opt/stacks/tpe-ssl-stack/scripts/monitor-expiry.sh
# expected: one line `mugfulmuse.com    ~89    OK    <notAfter>`, exit 0
```

Renewal dry run (does not consume an issuance):

```sh
sudo docker compose \
    --project-directory /opt/stacks/tpe-ssl-stack \
    --env-file /opt/stacks/tpe-ssl-stack/.env \
    -f /opt/stacks/tpe-ssl-stack/docker-compose.yml \
    run --rm certbot renew --dry-run
# expected: "Simulating renewal of an existing certificate for mugfulmuse.com"
# followed by "Congratulations, all simulated renewals succeeded".
```

Host-side reload path dry-run (proves `nginx -t && systemctl reload` works
from the same shell `renew.sh` uses — the only cross-boundary we rely on):

```sh
sudo /opt/stacks/tpe-ssl-stack/scripts/reload-nginx.sh
# expected: `[tpe-ssl] reload-nginx — invoked after certbot rotation`
# followed by `[tpe-ssl] reload-nginx — nginx reloaded`, exit 0.
# If nginx -t fails, the script exits 1 and does NOT reload — fix the
# config, re-run.
```

### Step 3b — Verify origin reachability from an authorised location

The TPE provider firewall (Hetzner Cloud Firewall for `tpe-px1`) and the
host UFW together scope origin access — a workstation `curl --resolve`
from an unauthorised IP will be dropped by the provider firewall, so the
test MUST come from a location Cloudflare or the operator mesh already
reaches. Two options; use whichever is available.

**Option A — Loopback from `tpe-px1` itself.** This is the simplest and
is always available. It proves the vhost + cert + proxy chain works
end-to-end on the origin host.

```sh
# SSH to tpe-px1 first; then:
curl -sS -o /dev/null -w "status=%{http_code} tls=%{ssl_verify_result} server=%header{server}\n" \
    --resolve mugfulmuse.com:443:127.0.0.1 \
    https://mugfulmuse.com/
# expected: status=200 (or 301 → the storefront's locale redirect),
# tls=0 (OK), server=nginx
```

If the loopback resolves but returns 525 or 502, the problem is the
mesh hop (tpe-px1 → tpe-px1-rmt1 at 100.64.0.2). Verify from `tpe-px1`:

```sh
curl -sS -o /dev/null -w "mesh=%{http_code}\n" -k \
    -H "Host: mugfulmuse.com" \
    https://100.64.0.2/
# expected: mesh=200 (or 301 locale redirect). If this fails, the issue
# is on tpe-px1-rmt1, not tpe-px1.
```

**Option B — Cloudflare's own reachability test.** In the Cloudflare
dashboard for `mugfulmuse.com`, go to **SSL/TLS → Overview** and look at
the Edge Certificate status; CF itself probes the origin on this hostname.
Status "Active Certificate" means CF has already validated origin TLS.
For an active probe:

- **Workers Playground** (if available on the plan): run a `fetch("https://mugfulmuse.com/")` from the CF edge.
- **Health Check** (Pro+): create a one-off health check against the apex, read the first response code.

Do NOT run `curl --resolve 89.167.82.220` from an operator workstation —
it will time out at the Hetzner firewall. If the firewall is open to
operator ranges, say so in writing and reference the specific inbound
allowlist entry before trusting the test.

### Step 4 — Watch ModSecurity audit log for 60 minutes

ModSecurity starts in `DetectionOnly`. Before flipping Cloudflare to
remove the holding page, generate some traffic against the loopback (or
let the Cloudflare edge do it) and inspect the audit log for rules that
would have blocked legitimate requests had the engine been `On`.

```sh
# On tpe-px1. Live-tail JSON audit entries.
sudo tail -F /var/log/nginx/modsec_audit.log
```

Legitimate traffic produces zero entries in `RelevantOnly` mode. Any
entries that appear are candidates for an entry in
`/etc/nginx/modsec/exclusions.conf`:

```sh
# Count entries by rule ID in the last hour.
sudo awk -F'"id":"' '/"id":"/{print $2}' /var/log/nginx/modsec_audit.log \
    | awk -F'"' '{print $1}' \
    | sort | uniq -c | sort -rn
# expected after loopback testing: either empty (ideal) or a short list of
# IDs matching known Woo / WP paths. Any ID with a high count on a 60-min
# window is a false positive — add an entry to exclusions.conf before
# flipping to `On` later.
```

### Step 5 — DNS-flip gate — safe to point DNS when all of the following are true

Only remove the Cloudflare holding-page intercept once every item below
is a YES.

- [ ] `/etc/letsencrypt/live/mugfulmuse.com/fullchain.pem` exists and is not expired (Step 3).
- [ ] `tpe-ssl-renew.timer` and `tpe-ssl-monitor.timer` are both `active` (Step 3).
- [ ] `nginx -T` lists `server_name mugfulmuse.com` twice (:80 + :443) and `modsecurity on;` once (Step 3).
- [ ] `nginx -t` passes.
- [ ] `monitor-expiry.sh` exit 0.
- [ ] `certbot renew --dry-run` reports "Congratulations" (Step 3).
- [ ] `scripts/reload-nginx.sh` exits 0 on a manual invocation (Step 3).
- [ ] Loopback `curl --resolve mugfulmuse.com:443:127.0.0.1` returns 200 (or expected 301 locale redirect) with `server=nginx` (Step 3b).
- [ ] Mesh probe from tpe-px1 to 100.64.0.2 returns the same code (Step 3b).
- [ ] 60 minutes of `modsec_audit.log` observation show either no entries or only expected IDs you can enumerate (Step 4).

### Step 6 — Flip Cloudflare and remove the holding page

Change window step. One operator at the CF dashboard, one tailing
`/var/log/nginx/mugfulmuse.com.error.log` AND
`/var/log/nginx/modsec_audit.log` on `tpe-px1`.

```sh
# On tpe-px1 — one terminal:
sudo tail -F /var/log/nginx/mugfulmuse.com.error.log

# Another terminal:
sudo tail -F /var/log/nginx/modsec_audit.log
```

In the Cloudflare dashboard for `mugfulmuse.com`:

1. **Delete the holding page intercept.** Depending on how it was deployed:
   - If a **Worker Route** on `mugfulmuse.com/*` → `Workers Routes → delete the route`.
   - If a **Pages project** mapped to the apex → `Pages → <project> → Custom domains → remove`.
   - If a **Page Rule** redirecting to a static page → `Rules → Page Rules → delete`.
   - If a **Transform/Response rule** → `Rules → Transform Rules → disable`.
2. Confirm the apex A record is still `89.167.82.220`, **orange cloud (proxied)**.
3. Confirm `SSL/TLS → Overview → Mode = Full (strict)`.
4. (Optional) `Caching → Configuration → Purge Everything` so a cached copy of the holding page does not linger.
5. Run smoke tests §5 immediately. If any fails, execute rollback §6.1.

---

## 5. Smoke tests — pass/fail checklist

Record each as ✅ / ❌ in the change ticket. Do not declare go-live done until all are ✅.

### 5.1 TLS

```sh
echo | openssl s_client -connect mugfulmuse.com:443 -servername mugfulmuse.com -brief 2>&1 \
  | grep -E 'Verification|Protocol|Cipher'
# Expected: Verification: OK, Protocol: TLSv1.3 (or 1.2), modern cipher.

curl -sS -I https://mugfulmuse.com/ | head -5
# Expected: HTTP/2 200 with CF edge headers. 'server: cloudflare' is OK — CF is the edge.

curl -sS -I --resolve mugfulmuse.com:443:152.53.116.230 https://mugfulmuse.com/ | head -8
# Expected (from a CF-allowlisted vantage point OR from the host): HTTP/2 200 served by
# origin nginx. From any other address: 403 at CF or TCP timeout at netcup — both pass.
```

### 5.2 HTTP → HTTPS and www → apex redirects

```sh
curl -sS -I http://mugfulmuse.com/        # expect 301 → https://mugfulmuse.com/
curl -sS -I https://www.mugfulmuse.com/   # expect 301 → https://mugfulmuse.com/
```

### 5.3 Storefront routes

```sh
curl -sS https://mugfulmuse.com/ | grep -oE '__NEXT_DATA__|_next' | head -2
# Expected: both markers present — Next.js is serving, not the holding page.

curl -sS -I https://mugfulmuse.com/en
curl -sS -I https://mugfulmuse.com/robots.txt
curl -sS https://mugfulmuse.com/api/sitemap | head -3
```

### 5.4 WordPress proxy allowlist (Phase 1 checkout path)

```sh
curl -sS -I https://mugfulmuse.com/wp-content/   # expect 200/301 — allowlisted
curl -sS -I https://mugfulmuse.com/wp-admin/     # expect 404 — not allowlisted
curl -sS -I https://mugfulmuse.com/wp-login.php  # expect 404 — explicitly blocked in nginx
curl -sS -I https://mugfulmuse.com/xmlrpc.php    # expect 404
```

### 5.5 Cert renewal timer and hook

```sh
# on tpe-px1-rmt1
sudo systemctl list-timers certbot.timer --no-pager
sudo certbot renew --dry-run
# Expected: a dry-run against mugfulmuse.com shows success without touching live cert.
sudo ls -l /etc/letsencrypt/renewal-hooks/deploy/00-reload-nginx
# Expected: present, 0755, owned by root.
```

### 5.6 Authentik callback round-trip

Browser test with an Authentik-registered user in the `mugfulmuse-customers` group:
1. `https://mugfulmuse.com/auth/login`
2. Expect redirect to `https://authentik-aux.thrillingpursuit.org/application/o/mugfulmuse/...`
3. After consent, expect callback at `https://mugfulmuse.com/api/auth/callback` and a
   logged-in storefront.

### 5.7 Observability

```sh
# on tpe-px1-rmt1
sudo tail -n 30 /var/log/nginx/mugfulmuse.com.access.log
sudo tail -n 30 /var/log/nginx/mugfulmuse.com.error.log
```

No 5xx bursts, no `SSL_do_handshake` errors from Cloudflare.

---

## 6. Rollback

**Invariants — do not touch under any rollback.** These stay in place
through every step; disabling them is NOT an acceptable rollback option:

- Cloudflare proxy posture: **orange cloud (proxied)**. Never flip to
  DNS-only (grey cloud) — the apex loses CF DDoS protection, CF WAF, and
  the LE cert on the origin becomes directly visible to anyone, which is
  not a scanned-and-hardened posture.
- SSL/TLS mode: **Full (strict)**. Never switch to Flexible, Full (not
  strict), or Off — all three permit plaintext or MITM-able origin hops.

Rollback steps below are ordered from fastest / least invasive to most
invasive. Each is reversible without customer-visible data loss **as
long as the invariants above are preserved**.

### 6.1 Immediate — reinstate the Cloudflare holding page

Fastest customer-facing rollback. In the Cloudflare dashboard:

- Re-enable whichever holding-page intercept was in place before go-live
  (Worker Route, Pages mapping, Page Rule, or Transform/Response rule).
  See §4B Step 6 for the four variants.
- Keep the apex A record at `89.167.82.220`, orange cloud.
- Keep SSL/TLS mode at Full (strict).

Within seconds, every apex request is served by the holding page again,
independent of the origin. The origin keeps serving — this just stops
visitors from reaching it. Diagnose on the host without customer impact.

### 6.2 Remove the public vhost on `tpe-px1`

If the problem is specifically the vhost (bad modsec rule, broken proxy
chain). Keeps the cert, timer, and stack units; only the server block
goes away.

```sh
# SSH to tpe-px1 first, then:
sudo rm /etc/nginx/conf.d/mugfulmuse.com-public.conf
sudo /usr/share/nginx/sbin/nginx -t
sudo /usr/share/nginx/sbin/nginx -s reload
```

With the vhost removed, origin requests on `mugfulmuse.com` hit the
default `return 444` fallback in `00-tpe-ssl-stack-base.conf` and
Cloudflare returns a `522` to the client. 6.1 (holding page) MUST be
done first or clients see a 522.

### 6.3 Flip ModSecurity engine back to DetectionOnly

If the problem is a ModSecurity false positive blocking legitimate
traffic (only possible if someone already flipped
`custom_nginx_modsec_engine: "On"` in host_vars). Keeps everything else.

```sh
# Edit host_vars/tpe-px1.yml and set:
#   custom_nginx_modsec_engine: "DetectionOnly"
# Then from the operator workstation:
cd /Users/falcon9/Documents/repos-inprogress/tpe-omega/infrastructure/ansible
ansible-playbook playbooks/tpe-px1.yml --tags custom_nginx --diff
```

ModSecurity switches from blocking to logging-only within one nginx
reload. The audit log keeps capturing hits so you can add a specific
exclusion to `exclusions.conf` once you have the rule ID.

### 6.4 Full stack rollback — explicit host restoration

A `git revert` in `tpe-infrastructure` reverts the **source** of truth
only; the **host** still carries every file, systemd unit, and cron
entry Ansible deployed. These must be removed on the host, in order,
or the next `make deploy` re-renders them against a now-reverted
pointer and the state drifts further.

Fully undo the go-live wire-up on `tpe-px1`:

```sh
# SSH to tpe-px1. All of the following run as root.

# 1. Stop and disable the stack's timers.
sudo systemctl disable --now tpe-ssl-renew.timer
sudo systemctl disable --now tpe-ssl-monitor.timer

# 2. Remove the stack's systemd units.
sudo rm -f /etc/systemd/system/tpe-ssl-renew.service
sudo rm -f /etc/systemd/system/tpe-ssl-renew.timer
sudo rm -f /etc/systemd/system/tpe-ssl-monitor.service
sudo rm -f /etc/systemd/system/tpe-ssl-monitor.timer
sudo rm -f /etc/systemd/system/tpe-ssl-alert@.service
sudo systemctl daemon-reload

# 3. Remove the public tenant vhost and reload nginx.
sudo rm -f /etc/nginx/conf.d/mugfulmuse.com-public.conf
sudo /usr/share/nginx/sbin/nginx -t
sudo /usr/share/nginx/sbin/nginx -s reload

# 4. Remove the ModSecurity ruleset + engine config.
sudo rm -rf /etc/nginx/modsec

# 5. Remove the stack clone (keeps LE certs and credential — see note).
sudo rm -rf /opt/stacks/tpe-ssl-stack

# 6. KEEP /etc/letsencrypt/live/mugfulmuse.com/* and
#    /etc/tpe-ssl/cloudflare.ini in place by default. Removing them
#    costs a fresh issuance against the LE weekly rate limit (5
#    duplicate certs per registered domain). Only delete if the
#    credential is suspected compromised.
# sudo rm -rf /etc/letsencrypt/live/mugfulmuse.com
# sudo rm -rf /etc/letsencrypt/archive/mugfulmuse.com
# sudo rm -f  /etc/letsencrypt/renewal/mugfulmuse.com.conf
# sudo shred -u /etc/tpe-ssl/cloudflare.ini && sudo rmdir /etc/tpe-ssl

# 7. Remove the alert log (optional — operator may want to keep for
#    post-mortem).
# sudo rm -f /var/log/tpe-ssl-alerts.log /var/log/nginx/modsec_audit.log
```

Then, from the operator workstation:

```sh
# 8. Revert the infrastructure commits and the superproject pointer.
cd /Users/falcon9/Documents/repos-inprogress/tpe-omega/infrastructure
git revert --no-edit 3b15381..HEAD
git push origin main

cd /Users/falcon9/Documents/repos-inprogress/tpe-omega
git add infrastructure
git -c user.name="$(git log -1 --format=%an)" -c user.email="$(git log -1 --format=%ae)" \
    commit -m "opstate: revert infrastructure — rollback tpe_ssl_stack bring-up"
git push origin main
```

**The git revert alone does not reverse the host state.** Steps 1–7
must have run first; step 8 is what prevents the next scheduled or
manual `make deploy` from re-rendering the reverted state onto the host.

### 6.5 Container-level rollback (storefront or WordPress regression)

If the storefront or `wordpress-mugfulmuse` on `tpe-px1-rmt1` is the
problem, not the ingress on `tpe-px1`:

```sh
# In the Komodo UI, on the tpe-production stack:
# Stacks → tpe-production → History → <pre-go-live snapshot> → Rollback
```

Keeps CF proxy + Full (strict) intact; the ingress keeps serving the
LE cert; only the mesh backend changes.

---

## 7. Post-go-live follow-ups (not blockers for apex live)

- Enable Cloudflare **Authenticated Origin Pulls** at the zone level; update
  `mugfulmuse-public.conf` to require it (currently out of scope per the file's own comment).
- HSTS preload: submit to https://hstspreload.org only after at least two weeks of green
  smoke tests. Add `preload` to the HSTS header in `applications/nginx/snippets/hsts.conf`
  in the same commit as the submission.
- CAA records (§3.1) if not added at go-live.
- Second-tenant pattern: codify this runbook as a template under
  `docs/procedures/<tenant>-go-live.md` with the tenant apex substituted.

---

## 8. Who did what — change ticket template

```
# mugfulmuse.com — go-live
Date (UTC):
Operator:
Option taken: A / B
Pre-change state:
  - DNS verified:        [ ]
  - SOPS vault verified: [ ]
  - host_vars block in:  [ ]
  - CF origin IP:        152.53.116.230 / 89.167.82.220
Execution:
  - UFW redeploy:        [ ]
  - certbot_cloudflare:  [ ]
  - mugfulmuse-public.conf installed: [ ]
  - CF holding page removed: [ ]
  - SSL mode = Full (strict): [ ]
Smoke tests (§5): .1 [ ] .2 [ ] .3 [ ] .4 [ ] .5 [ ] .6 [ ] .7 [ ]
Follow-ups filed (§7):
Rollback used? y/n — details:
```
