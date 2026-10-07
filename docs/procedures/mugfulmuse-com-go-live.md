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
key:

```sh
cd infrastructure
# Targeted run — brings up tpe_ssl_stack and reloads nginx with the new
# tenant vhost. Full `make deploy` works too; this is faster.
cd ansible && ansible-playbook playbooks/tpe-px1.yml \
    --tags custom_nginx,tpe_ssl_stack \
    --diff
```

What this does, in order (per the role tasks):
1. `custom_nginx` renders `/etc/nginx/conf.d/mugfulmuse.com-public.conf` on
   `tpe-px1` from `tpe-tenant-public.conf.j2`. nginx is NOT reloaded yet
   because the LE cert does not exist and `nginx -t` would fail — the
   handler is deferred until the end of the play.
2. `tpe_ssl_stack`:
   a. Asserts the image digest is not a placeholder and the vault token is
      populated.
   b. Writes the plaintext CF token to `/root/.tpe-ssl-cloudflare.ini.tmp`
      0600 (`no_log: true`).
   c. `git clone --branch v0.1.0 git@github.com:Gitjames181/tpe-ssl-stack.git
      /opt/stacks/tpe-ssl-stack`.
   d. Renders `/opt/stacks/tpe-ssl-stack/.env` (0600) and
      `/opt/stacks/tpe-ssl-stack/config/domains.yml` (0640).
   e. Runs `install.sh`:
      - Moves the temp .ini to `/etc/tpe-ssl/cloudflare.ini` 0600 root:root
        and shreds the source.
      - Installs `tpe-ssl-renew.{service,timer}`, enables the timer.
      - Installs the certbot deploy hook at
        `/etc/letsencrypt/renewal-hooks/deploy/00-reload-nginx` which does
        `systemd-run --wait --pipe /opt/stacks/tpe-ssl-stack/scripts/reload-nginx.sh`
        on cert rotation.
      - Pulls the pinned certbot image.
      - Runs preflight.
      - Runs bootstrap — DNS-01 issuance for every entry in `domains.yml`
        that has no live cert. For MugfulMuse this issues
        `/etc/letsencrypt/live/mugfulmuse.com/{fullchain,privkey,chain,cert}.pem`.
3. The deferred `Reload custom nginx` handler fires. `nginx -t` now passes
   because the LE cert exists. nginx is reloaded; the new public vhost is
   live on `0.0.0.0:443`.

Verify on `tpe-px1`:
```sh
sudo test -s /etc/letsencrypt/live/mugfulmuse.com/fullchain.pem && echo "cert: OK"
sudo openssl x509 -in /etc/letsencrypt/live/mugfulmuse.com/cert.pem \
    -noout -dates -subject -ext subjectAltName
sudo systemctl is-active tpe-ssl-renew.timer
sudo systemctl list-timers tpe-ssl-renew.timer --no-pager
sudo /usr/share/nginx/sbin/nginx -T 2>/dev/null | grep -c "server_name mugfulmuse.com"
# expected: 2  (one on :80, one on :443)
```

Verify stack health:
```sh
sudo /opt/stacks/tpe-ssl-stack/scripts/preflight.sh
# all ✓, exit 0
sudo /opt/stacks/tpe-ssl-stack/scripts/monitor-expiry.sh
# mugfulmuse.com    ~89    OK    <notAfter>
# exit 0
```

Confirm the first-mile reload hook will work (dry run):
```sh
sudo docker compose \
    --project-directory /opt/stacks/tpe-ssl-stack \
    --env-file /opt/stacks/tpe-ssl-stack/.env \
    -f /opt/stacks/tpe-ssl-stack/docker-compose.yml \
    run --rm certbot renew --dry-run
```
This exercises the issuance code path end-to-end against the LE staging
flow for an existing cert, without consuming an issuance. On success, no
cert rotates and the reload hook does not fire — that is correct.

### Step 3 — Verify Cloudflare origin reachability

With UFW on `tpe-px1` already allowing 80/443 from the public internet (the
control plane always has them open — see `ufw/tasks/main.yml`), Cloudflare
can now reach the origin. Test the end-to-end chain while the holding page
is still intercepting apex traffic:

```sh
# From any workstation. The --resolve bypass points DNS directly at the
# origin IP, so we see what CF would see post-flip.
curl -sS -I --resolve mugfulmuse.com:443:89.167.82.220 https://mugfulmuse.com/
# Expected: HTTP/2 200 served by the origin (storefront via the mesh).
# Pay attention to the Server: header — it should be nginx, not cloudflare.
```

If this fails:
- `HTTP/2 525` from CF → origin cert chain is invalid (unlikely with LE).
- `Timeout` → UFW on tpe-px1 does not have 443 open (reload the ufw role).
- `522` from CF → origin is up but refused the TCP accept — probably the
  deferred nginx reload did not fire. Check `nginx -t` and `nginx -s reload`
  by hand.

### Step 4 — Flip Cloudflare and remove the holding page

Change window step. One operator at the CF dashboard, one tailing
`/var/log/nginx/mugfulmuse.com.error.log` on `tpe-px1`.

1. **Delete the holding page intercept** on CF for `mugfulmuse.com`:
   - If a **Worker Route** on `mugfulmuse.com/*` → delete.
   - If a **Pages project** mapped to the apex → remove the custom domain.
   - If a **Page Rule** or **Transform Rule** → disable.
2. Confirm the apex A record is still `89.167.82.220` orange cloud.
3. Flush CF cache for the zone (optional — belt-and-braces so a cached copy
   of the holding page does not linger).
4. Run smoke tests §5. If anything fails, run rollback §6.

### Step 5 — Smoke tests

See §5. Record pass/fail per item in the change ticket.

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

Reverse order of §4A. Each step is reversible without data loss.

### 6.1 Immediate (restore holding page)

In Cloudflare dashboard:
- Re-enable the holding page Worker / Page Rule / Pages binding.
- OR: temporarily switch SSL/TLS mode to **Off** to prove whether the problem is TLS or
  routing; do **not** leave it off (customers would see plaintext). Flip back to Full
  (strict) once diagnosed.

### 6.2 Remove the public vhost

```sh
# on tpe-px1-rmt1
sudo rm /etc/nginx/conf.d/mugfulmuse-public.conf
sudo /usr/share/nginx/sbin/nginx -t
sudo /usr/share/nginx/sbin/nginx -s reload
```

The cert and renewal hook are harmless — leave them in place. nginx now serves nothing on
`0.0.0.0:443` for the `mugfulmuse.com` server_name, so Cloudflare origin requests fail at
TCP accept. CF's error page or the holding page takes over.

### 6.3 Revert UFW Cloudflare allowlist (optional)

Only if the Cloudflare allowlist itself is suspected (e.g., CF range drift). Re-run deploy
after reverting the UFW task change:

```sh
cd infrastructure/ansible
ansible-playbook playbooks/tpe-px1-rmt1.yml --tags ufw
```

### 6.4 Container-level rollback

If the storefront or wordpress-mugfulmuse itself regressed:
```sh
# in Komodo UI
# Stacks → tpe-software → rollback to <pre-go-live snapshot>
```

### 6.5 DNS rollback

Last resort — set the apex A record **DNS only** (grey cloud) temporarily to short-circuit
CF; or set CF SSL mode to Off (plaintext). Both are visible-to-customer degradations.
Prefer §6.1.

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
