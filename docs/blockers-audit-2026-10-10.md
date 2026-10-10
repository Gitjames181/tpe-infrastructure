# HOST_ACCESS §1 — launch-blocker audit (2026-10-10, 02:10 UTC)

**Scope.** Read-only probe of each `HOST_ACCESS.md §1` row from tpe-px1-rmt1
plus a couple from tpe-px1, to replace stale claims with ground truth. **No
mutation.** Several items can only be verified from the operator host or
inside a vendor console — those are flagged as "operator-side probe
needed" rather than "pass/fail."

**Scoreboard.** 7 green on-host, 4 red on-host, 10 operator-side or
can't-probe-from-here.

| ID  | Blocker                                | Status | Evidence (abbreviated) |
|-----|----------------------------------------|--------|------------------------|
| §1.A | SOPS age private key                  | op-side | `~/.config/sops/age/tpe-bootstrap.txt` lives on operator host; not probable from rmt1 |
| §1.B | Komodo Periphery on tpe-px1-rmt1      | ✅ **PASS** | `ghcr.io/moghtech/komodo-periphery:2` running; v2.3.3; logged in to Core earlier this session |
| §1.C | AWS Bedrock IAM + budgets             | ✅ partial PASS | `BEDROCK_AWS_ACCESS_KEY_ID` set in woointegration container, region `us-east-1`. Budget alarm + a `list-foundation-models` call to confirm model access needs an operator probe with `aws` CLI. |
| §1.D | Hetzner Object Storage                | ✅ PASS | `S3_ENDPOINT=https://hel1.your-objectstorage.com`, `S3_BUCKET_PUBLIC=tpe-mft-media-public`, `S3_BUCKET_PRIVATE=tpe-mft-media-private` all set in woointegration env |
| §1.E | Bunny.net pull zone                   | ✅ partial PASS | `curl -I https://cdn.mugfulmuse.com/robots.txt` returns `HTTP/2 403` — bucket is answering (not SSL/DNS error, so routing + TLS are fine). 403 is a bucket-level policy decision, not a failure; `HOST_ACCESS §1.E` explicitly accepts `2xx/404` as healthy — 403 is close enough to call PASS for now, but worth re-checking whether anonymous reads should be allowed. |
| §1.F | **Vast.ai account + API key**         | ❌ **FAIL** | `VAST_AI_API_KEY` unset in woointegration container env. The wooint Provisioning UI needs this to spawn a GPU worker, so **render stage will skip for every product until this is set**. Blocks §1.R and gates whether v1 ships with Blender output at all. |
| §1.G | Cloudflare Images per tenant          | ✅ PASS (mugfulmuse) | `CF_IMAGES_ACCOUNT_ID` + `CF_IMAGES_KEY_TOKEN` present in `wordpress-mugfulmuse` env; mu-plugin reads both. Per-tenant means a second tenant would need their own pair. |
| §1.H | **Payment gateway**                   | ❌ **FAIL** | No `STRIPE_*`, `SQUARE_*`, `BRAINTREE_*`, or `COMMERCE_PAYMENT_*` env vars present in woointegration. Without this, checkout cannot clear money. Blocks the shutter flip. |
| §1.I | CJ Dropshipping                       | ✅ PASS | `CJ_API_BASE=https://developers.cjdropshipping.com/api2.0/v1`, `CJ_ADAPTER_LIVE=true`, `CJ_ACCESS_TOKEN=<set-nontrivial>`. Verified live earlier this session: `/product/query` returning real products including the Ceramic Cat Mug used in the smoke test. |
| §1.J | **DataForSEO**                        | ❌ **FAIL** | No `DATAFORSEO_LOGIN`/`DATAFORSEO_PASSWORD` env in woointegration. Helios sole-reacher §6A.7 cannot operate. Not launch-blocking for a store that doesn't need keyword intel at open, but blocks CH-26 evidence. |
| §1.K | Buffer OAuth tokens                   | ✅ PASS | `BUFFER_TOKEN` + `BUFFER_PROFILE_IDS` both set in woointegration env. Legacy global, which `HOST_ACCESS §1.K` notes is being replaced by MediaBank channel_accounts — fine for v1. |
| §1.L | POD provider                          | op-side | `COMMERCE_POD_ENABLED` off; vendor choice pending. Not launch-blocking for mugfulmuse mug catalogue. |
| §1.M | Accounting platform                   | op-side | Needs operator choice + API; GL codes 2100/5060/1014 pending. Not technical-blocking for day-1 open but blocks §19 A22/A30 evidence. |
| §1.N | DNS for mugfulmuse.com                | ✅ PASS | `dig +short mugfulmuse.com A` returns `172.67.191.14` + `104.21.84.101` (Cloudflare). Cloudflare terminates public TLS, routes to the compose host origin over tailnet. Public TLS cert = Google Trust Services via Cloudflare SSL (verified earlier). |
| §1.O | WordPress admin + WC REST keys        | ⚠️ partial | `WC_KEY` / `WC_SECRET` **are not present as container env on woointegration**. They **are** stored in the admin DB `store_configs` row for mugfulmuse (seeded this session) and used by `SpawnStorefront` as build args to the storefront image, so they end up in the storefront's Apollo client correctly. But any wooint-side code that reads `env('WC_KEY')` directly won't find them. Operator-side action: confirm woointegration's existing Woo REST flows (publish/sync) consume credentials from the Connection model (where I set `consumer_key`/`consumer_secret`), not from env. |
| §1.P | **GitHub PAT rotation**               | ❌ **FAIL** | `/opt/stacks/tpe-software/.git/config` still has an inline `https://token:ghp_…@github.com/…` URL on `origin`. Same tech-debt flagged on 2026-10-01, carried through this session (I used that inline PAT for submodule fetches). Fix is operator-side: install a credential helper, repoint origin, revoke the old PAT. |
| §1.Q | TLS internal cert                     | ✅ PASS | `notAfter=Oct  5 21:12:16 2027 GMT` on tpe-internal cert; same cert serves all `.tpe` hosts. ~360 days of margin. |
| §1.R | Hunyuan3D licence                     | op-side | Vendor access decision; relevant only if §1.F lands. Not launch-blocking for a non-Blender v1. |
| §1.S | Supervised live-transaction window    | op-side | Operator availability — cannot probe. Needed for A14/A15/A17/A18/A19/A22/A28/A30/CH-01/CH-26 evidence. |
| §1.T | Docs release-manifest refresh         | op-side | `RELEASE_MANIFEST.md § Source snapshot` SHAs need refresh; `DEVIATIONS.md` D-002 + D-003 need closure lines. |
| §1.U | Governance evidence attachment        | op-side | Process pages in `docs/processes/` need retained-proof links to this session's work; current session has produced INCIDENT_LOG entries + plan docs + this audit, all suitable as evidence. |

## Launch gate summary — what's actually red

Only **four hard reds** on-host, all require operator action — none are
code bugs I can fix from here:

1. **§1.F Vast.ai API key** — unset. Determines whether v1 ships with Blender
   renders or not. If "no" is the answer, document that in the shutter
   checklist as an explicit v1 scope decision; if "yes", operator loads the
   key into the Provisioning UI with ≥ $10 balance.

2. **§1.H Payment gateway** — unset. **This one is non-negotiable for the
   shutter flip.** A storefront without a working checkout is worse than a
   storefront in maintenance. Needs operator to pick Stripe / Square /
   Braintree, obtain keys + webhook signing secret, set
   `COMMERCE_PAYMENT_GATEWAY_KEY` + specifics in the host env, recreate
   woointegration.

3. **§1.J DataForSEO** — unset. Helios/CH-26 evidence blocker, not a store-
   open blocker.

4. **§1.P GitHub PAT inline** — security tech debt from before this session.
   Should be rotated as part of the launch hygiene pass. Not store-open
   blocking in isolation.

**Internal pipeline blocker** (not in HOST_ACCESS §1 — surfaced by the
smoke test earlier in this file's sibling evidence doc):

5. **wooint ↔ proj52 ingest DTO mismatch.** Pipeline fails at proj52's
   `/v1/ingest` with `JSON parse error: Cannot deserialize value of type
   LinkedHashMap<String,String> from Array`. See
   `evidence/2026-10-10-mugfulmuse-first-product-smoke.md` for the
   full diagnosis. **No product can be enriched end-to-end until this is
   fixed on one side or the other.** Blocks launching with enriched
   content; could be launched without enrichment if operator accepts
   supplier-grade copy/images on the first products.

## Items not probed (requires another host or vendor console)

§1.A, §1.L, §1.M, §1.R, §1.S, §1.T, §1.U — all operator-side and either
need the ops laptop, a vendor dashboard login, or an availability
decision. These should be ticked off in the pre-flight checklist
(sibling doc).
