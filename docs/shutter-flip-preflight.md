# Shutter-flip pre-flight checklist — mugfulmuse.com v1 open

**Status:** awaiting operator sign-off, launch date TBD.

**What this document is.** The exact sequence of checks + commands required
to flip `mugfulmuse.com` from `503 maintenance` to `active` (customers can
browse + buy), plus the rollback steps if anything goes wrong after the
flip. **This is a business decision as much as a technical operation** —
the technical steps below are safe to execute, but the decision to execute
them opens real revenue + legal exposure. Treat the sign-off section as
the actual go/no-go gate.

**Who owns the flip:** the business owner. The operator can prepare, back
up, and roll back; no engineer should flip without an explicit "GO" from
the owner recorded in the sign-off section.

**Related docs:**
- Audit of HOST_ACCESS §1 blockers: `blockers-audit-2026-10-10.md`
- End-to-end smoke test: `evidence/2026-10-10-mugfulmuse-first-product-smoke.md`
- Phase 2 architecture: previous shutter commits in `applications/` and
  `tpe-infrastructure/` (search commit log for "shutter §6A.4")

---

## 1. Preconditions — everything in this list must be green before the flip

Use the `blockers-audit-2026-10-10.md` evidence file as the primary source
of truth. The following preconditions must be ticked:

### Technical (verifiable from the host)

- [ ] `curl -I https://mugfulmuse.com/` currently returns `HTTP/2 503` (we're
      definitely flipping *from* maintenance, not already open).
- [ ] `store-mugfulmuse-storefront-1` is `Up` and `healthy` (the i18n fix
      from this session must be in place; probe `/api/_env/report` returns
      200).
- [ ] `woointegration` container healthy; `ManagedSetting(module=shutter)`
      row exists with current `state=applied`.
- [ ] WordPress backend `wordpress-mugfulmuse` is `Up` and `healthy`;
      Woo + WPGraphQL + JWT Auth plugins active.
- [ ] At least one product in `wp_posts` with `post_status=publish` and a
      Woo product record; test by hitting
      `curl -skH 'Accept: application/json'
      https://mugfulmuse.com/wp-json/wc/v3/products?per_page=1 -u
      ck_…:cs_…` from the host — must return 200 with a non-empty array.
- [ ] nginx `/etc/nginx/conf.d/storefront.conf` on tpe-px1-rmt1 points at
      `127.0.0.1:3102` (the admin-spawned storefront port after this
      session's cutover); `nginx -t` + `systemctl reload nginx` are both
      green.
- [ ] `tpe-ssl-renew.timer` + `tpe-ssl-monitor.timer` on tpe-px1 are
      `active (waiting)`; both LE certs valid for ≥ 60 days.
- [ ] All five host repos (tpe-omega, applications, infrastructure,
      woointegration, tpe-design) at `main`/`master` origin HEAD with no
      drift.

### External credentials (HOST_ACCESS §1 — operator-visible)

- [ ] `§1.H Payment gateway` — chosen (Stripe / Square / Braintree /
      other), keys loaded into `.env`, webhook signing secret set, **one
      test charge against a real card confirmed in the gateway dashboard
      and tested through the checkout flow**. This is the hardest no.
- [ ] `§1.F Vast.ai` — either (a) key loaded, worker provisioned, Blender
      renders working on at least one product; OR (b) **explicit v1
      scope decision that renders ship later** — recorded here with
      operator initials.
- [ ] `§1.N DNS` — `dig +short mugfulmuse.com A` returns Cloudflare
      edge IPs. Low TTL (≤ 60 s) at least 24 h before the flip so a
      rollback can route back to a hold page if required.
- [ ] `§1.P GitHub PAT rotation` — not store-blocking, but worth closing
      before the launch posture is production.
- [ ] `§1.O WordPress admin + WC REST` — WC REST keys are set and the
      previous curl probe returned 200.
- [ ] Legal: returns policy, privacy policy, cookie policy, terms of
      service all published on WordPress and linked from storefront
      footer. VAT / sales-tax setup in Woo for the relevant jurisdictions.

### End-to-end evidence (per the smoke test)

- [ ] At least ONE product has gone through the full pipeline (source →
      stage → enrich → publish → visible in Woo admin → fetchable via
      WPGraphQL from the storefront). The current smoke test is **not
      yet green** — see the sibling evidence doc; stage 6 fails at the
      wooint↔proj52 DTO boundary. **That must be resolved before this
      checklist is signed off.**
- [ ] A manual purchase through the checkout from the operator's own
      browser (while shutter is still off manually on just the operator's
      session via a cookie override, OR before the flip during a scheduled
      maintenance window with a feature-flag on the shutter) returns a
      Woo order id and the payment gateway shows the charge.
- [ ] Google Merchant Center feed URL (`/feeds/google.xml`) submits
      cleanly in GMC; zero disapprovals.
- [ ] GA4 `view_item` and `purchase` events fire correctly from a
      test session (via GTM Preview mode).

---

## 2. The flip itself — exact command sequence

**Precondition before Step 2.1:** everything in §1 above is green AND
owner has written "GO [date]" + their initials in §4 below.

### 2.1 Backup current state

```bash
ssh tpe-px1-rmt1
cd /opt/stacks/tpe-software
TS=$(date -u +%Y%m%dT%H%M%SZ)
mkdir -p /opt/stacks/tpe-software/backups

# Snapshot the current ManagedSetting row — if the flip surfaces a bug and
# we need to revert the row directly, this is the authoritative restore
# target.
docker exec software-stack-woointegration-1 php artisan tinker --execute='
tenancy()->initialize(App\Models\Tenant::find("0bc5e071-c2c6-40ea-b4c3-fa547ab4f9f6"));
$row = App\Models\ManagedSetting::where("module","shutter")->latest()->first();
print(json_encode($row->toArray(), JSON_PRETTY_PRINT));
' > "/opt/stacks/tpe-software/backups/shutter-row-pre-flip-$TS.json"
test -s "/opt/stacks/tpe-software/backups/shutter-row-pre-flip-$TS.json" || { echo "backup empty — abort"; exit 1; }
echo "backup saved: /opt/stacks/tpe-software/backups/shutter-row-pre-flip-$TS.json"

# Snapshot the live nginx vhost (in case cutover rolls back through nginx).
sudo cp /etc/nginx/conf.d/storefront.conf \
    "/etc/nginx/conf.d/storefront.conf.bak-$TS-pre-flip"

# Snapshot the compose state file (list of containers + their images at
# the moment of flip; used later to assert "nothing else moved").
docker ps --format "{{.Names}}\t{{.Image}}\t{{.Status}}" \
    > "/opt/stacks/tpe-software/backups/compose-state-pre-flip-$TS.txt"
```

### 2.2 Issue the `set-storefront-mode` operation

In the shutter UI (`https://woo.tpe/shutter` → tenant mugfulmuse), submit:

- `mode: active`
- `manual_override: true`
- `messaging_bound: false`
- `scheduled_from: null`
- `scheduled_to: null`

OR, via tinker on tpe-px1-rmt1 (bypassing the UI):

```bash
docker exec software-stack-woointegration-1 php artisan tinker --execute='
tenancy()->initialize(App\Models\Tenant::find("0bc5e071-c2c6-40ea-b4c3-fa547ab4f9f6"));
$op = new App\Models\Operation([
  "operation_id" => (string) Illuminate\Support\Str::uuid(),
  "command"      => "set-storefront-mode",
  "state"        => "queued",
  "request_payload" => [
    "mode" => "active",
    "manual_override" => true,
    "messaging_bound" => false,
    "schedule_from" => null,
    "schedule_to" => null,
    "actor_user_id" => 1,
  ],
  "request_fingerprint" => hash("sha256", "flip-".now()->timestamp),
  "actor_user_id" => 1,
]);
$op->save();
app(App\Support\Operations\CommandHandlerResolver::resolve($op->command))->handle($op->fresh());
$row = App\Models\ManagedSetting::where("module","shutter")->latest()->first();
print "op=".$op->fresh()->state." row.state=".$row->state." row.revision=".$row->revision.PHP_EOL;
'
```

Expected: operation `state=succeeded`, ManagedSetting row's new revision
is incremented, row `state=pending` (it will flip to `applied` once the
storefront reads the new revision and POSTs the ACK).

### 2.3 Watch the storefront pick it up

Within 10 seconds (per-process cache in `lib/shutter.ts`), the storefront
sees the new revision, flips its runtime mode, and POSTs the ACK:

```bash
# Should see the fetch + ack within ~10 s
docker logs store-mugfulmuse-storefront-1 --follow 2>&1 | \
  grep --line-buffered -iE "shutter|managed-setting"
# Ctrl-C out once ACK observed
```

Expected log lines (shape, not literal):
```
[shutter] fetched revision <N> mode=active
[shutter] POST /managed-settings/shutter/<N>/applied → 200
```

### 2.4 Verify

```bash
# Row flipped to applied
docker exec software-stack-woointegration-1 php artisan tinker --execute='
tenancy()->initialize(App\Models\Tenant::find("0bc5e071-c2c6-40ea-b4c3-fa547ab4f9f6"));
$row = App\Models\ManagedSetting::where("module","shutter")->latest()->first();
print "state=".$row->state." applied_at=".$row->applied_at->toIso8601String().PHP_EOL;
'

# Public probe — expect 200/301/302, NOT 503
curl -skI --max-time 10 https://mugfulmuse.com/ | head -1

# Direct container probe — same answer
curl -sk --max-time 5 http://127.0.0.1:3102/ -o /dev/null -w "status=%{http_code}\n"
```

If the public probe still returns 503 while the direct probe is 200, the
problem is upstream (Cloudflare origin cache, nginx, or the §6A.4 Phase 1
host_vars shutter flag — see rollback §3B).

---

## 3. Rollback — pick the smallest tool that works

Rollback decisions in order of least to most destructive:

### 3A — Phase 2 revert (the normal path)

Something broke and the shutter needs to go back on. Issue a NEW
`set-storefront-mode` with `mode: maintenance`:

```bash
docker exec software-stack-woointegration-1 php artisan tinker --execute='
tenancy()->initialize(App\Models\Tenant::find("0bc5e071-c2c6-40ea-b4c3-fa547ab4f9f6"));
$op = new App\Models\Operation([
  "operation_id" => (string) Illuminate\Support\Str::uuid(),
  "command"      => "set-storefront-mode",
  "state"        => "queued",
  "request_payload" => [
    "mode" => "maintenance",
    "manual_override" => true,
    "messaging_bound" => false,
    "actor_user_id" => 1,
  ],
  "request_fingerprint" => hash("sha256", "revert-".now()->timestamp),
  "actor_user_id" => 1,
]);
$op->save();
app(App\Support\Operations\CommandHandlerResolver::resolve($op->command))->handle($op->fresh());
'

# Within 10 s the storefront's per-process cache expires and middleware
# sees the new revision → serves 503 again.
sleep 15
curl -skI --max-time 5 https://mugfulmuse.com/ | head -1   # expect 503
```

### 3B — Phase 1 (nginx-level) break-glass

Used only if 3A can't take hold (e.g. storefront is in a bad state and
can't fetch managed-settings, or the ack endpoint is broken). This is the
Phase-1 shutter from the 2026-10-07 commits:

```bash
# On the operator laptop, in tpe-infrastructure checkout:
yq -i '.tpe_public_tenants[0].shutter = true' \
    ansible/inventory/host_vars/tpe-px1.yml

cd ansible
ansible-playbook playbooks/tpe-px1.yml --tags custom_nginx
# Confirm nginx reload on tpe-px1 enabled the 503 passthrough for the vhost.

curl -skI --max-time 5 https://mugfulmuse.com/ | head -1   # expect 503
```

### 3C — Direct DB revert from the pre-flip snapshot

If managed-settings is corrupted (shouldn't happen, but documented so a
future operator doesn't improvise under pressure):

```bash
# Restore the exact pre-flip row contents from the backup JSON.
cat "/opt/stacks/tpe-software/backups/shutter-row-pre-flip-$TS.json"
# → read the state, revision, desired_state; MANUALLY tinker to restore
# or run a scripted restore. There is no artisan one-liner for this;
# it's a last resort.
```

---

## 4. Sign-off — owner's go/no-go record

| Field                       | Value                               |
|-----------------------------|-------------------------------------|
| Date (UTC)                  | ______                              |
| Owner initials              | ______                              |
| Operator initials           | ______                              |
| Pre-flight preconditions    | all green per §1 above (date-stamp blockers-audit) |
| Payment gateway chosen      | ______                              |
| Vast.ai / renders decision  | ______                              |
| Revision pre-flip           | ______                              |
| Revision post-flip          | ______                              |
| First real order id         | ______                              |
| First real payment id       | ______                              |
| Rollback invoked? (y/n)     | ______                              |
| Rollback reason (if any)    | ______                              |

Keep this signed record alongside `evidence/` for the audit trail.
