# MugfulMuse first-product end-to-end smoke test — 2026-10-10

**Overall outcome: PARTIAL — pipeline reaches proj52 cleanly, fails at
stage 7 (GPU) because Vast.ai is not provisioned.** Stage-6 blocker
flagged in the earlier version of this file is **fixed** and verified
on subsequent reruns; see "Stage-6 fix post-mortem" at the bottom.
Stage 7 remains blocked and must stay flagged in `blockers-audit-2026-10-10.md`
until `HOST_ACCESS §1.F` lands.

**Target product:** CJ Dropshipping — "Ceramic Cat Mug With Lid Spoon
Office Cute Coffee Mug"
- `pid` `1491665502387441664`
- `productSku` `CJHS1411924`
- URL <https://cjdropshipping.com/product/ceramic-cat-mug-with-lid-spoon-office-cute-coffee-mug-p-1491665502387441664.html>

**Tenant:** mugfulmuse (`0bc5e071-c2c6-40ea-b4c3-fa547ab4f9f6`),
`supplier_connection_id=2`.

**Public shutter stayed `maintenance` for the full test.** No
`set-storefront-mode active` dispatch anywhere in this run; even if the
pipeline had reached stage 10 and published, the storefront serves 503
regardless.

---

## Stage 1 — operator dispatches `source-product` — PASS

```
operation_id      = b8b3adcc-4c78-44b1-ac68-e1129ae1eb69
command           = source-product
state_before      = queued
created_at        = 2026-10-10 02:05:59 UTC
request_payload   = {
  "product_ref": "1491665502387441664",
  "actor_user_id": 1,
  "mapping_revision": null,
  "supplier_connection_id": 2
}
```

## Stage 2 — SourceProductHandler → CJ `/product/query` — PASS

CJ returned HTTP 200 with the full product record. `BlenderWorkerRenderClient`'s
pid-first identifier routing (committed earlier this session) resolved the
numeric id without the fallback-to-variantSku path.

## Stage 3 — StagingProduct persisted — PASS

```
staging_product.id              = 1
staging_product.connection_id   = 2
staging_product.wc_product_id   = 1491665502387441664
staging_product.status          = quarantined
staging_product.raw.supplier_product_id  = 1491665502387441664
staging_product.raw.supplier_product_sku = CJHS1411924
staging_product.raw.name                 = "Ceramic Cat Mug With Lid Spoon Office Cute Coffee Mug"
```

Note: StagingProduct id=1 pre-existed from the earlier operation
`86606c09`. `SourceProductHandler` uses
`updateOrCreate([connection_id, wc_product_id])`, so this run updated
the same row in-place rather than creating a duplicate. That's the
correct idempotent behaviour for a smoke rerun.

## Stage 4 — source-product Operation marked `succeeded` — PASS

```
state_after        = succeeded
terminal_at        = 2026-10-10 02:06:20 UTC
error_message      = (none)
object_references  = {
  "connection_id": 2,
  "staging_product_id": 1,
  "supplier_product_id": "1491665502387441664"
}
```

## Stage 5 — `enrich-product` dispatch — PASS (handler side)

```
operation_id       = 7cfce688-67df-49fa-91fa-f43d0afbabec
command            = enrich-product
state              = running   (handler leaves it RUNNING until a reconciler
                                advances the state after the enrichment
                                callback lands; standard Phase-5 shape)
staging.status     = enhancing
object_references  = {"staging_product_id":1,"enrichment_revision":0}
```

Handler enqueued `ProcessProductAssetsJob` onto Redis for Horizon. Horizon
picked it up within ~2 s (worker name
`2994d4d858a4-l8zg:supervisor-1`, single default queue).

## Stage 6 — `ProcessProductAssetsJob` → proj52 `POST /v1/ingest` — **PASS** (after fix)

**First run FAILED three times (300–700 ms each). After the DTO shape
fix in `wooint 87e3e88`, subsequent runs PASS cleanly** — job completes
in ~890 ms, proj52 returns `202 Accepted` with a `jobId`, and the
pipeline enters stage 7.

Original FAIL evidence retained below for the post-mortem, then the
PASS evidence from the post-fix rerun.

### wooint-side log

```
[2026-10-10 02:07:44] production.ERROR: ProcessProductAssetsJob failed
   {"staging_id":1,"error":"proj52microservice ingest failed: 400"}

[2026-10-10 02:07:45] production.ERROR: proj52microservice ingest failed: 400
  RuntimeException thrown from
  app/Services/ContentGenApiService.php:61
```

### proj52-side log (identical for all three attempts)

```
WARN  org.springframework.web.servlet.mvc.support.DefaultHandlerExceptionResolver
      Resolved [org.springframework.http.converter.HttpMessageNotReadableException:
        JSON parse error: Cannot deserialize value of type
        `java.util.LinkedHashMap<java.lang.String,java.lang.String>`
        from Array value (token `JsonToken.START_ARRAY`)]
```

### Interpretation

Some field in the ingest body is **a JSON array in what wooint posts and a
`Map<String,String>` in the proj52 ingest DTO**. The common suspects for
this product are:
- CJ's `attributes` (upstream returns a list of `{propertyName, propertyValue}`
  objects, but a `Map<String,String>` would want `{"color":"red",…}`), or
- `productKey` / `productKeySet` (upstream returns a JSON-encoded string or
  list), or
- `images` (should be a `List<String>`, not a `Map`, so unlikely).

### Why this isn't fixed in this smoke test

The scope the user approved for this session was "capture the end-to-end
state honestly." Fixing the DTO mismatch requires either (a) a proj52
schema update to accept the list shape, or (b) a wooint `ContentGenApiService`
transform of the field into the map shape proj52 expects — and picking
between those is a design decision (which service owns the canonical
shape for CJ-sourced data) that belongs with the operator, not with the
cutover session. **This is a stage-6 blocker; it must be resolved before
the pipeline runs end-to-end**.

### Post-fix PASS evidence (reruns at 02:23 and 02:28 and 02:32 UTC)

Three consecutive runs after `wooint 87e3e88` deployed:

```
Horizon:  App\Jobs\ProcessProductAssetsJob ......... 871.80ms DONE
Horizon:  App\Jobs\ProcessProductAssetsJob ......... 889.05ms DONE
Horizon:  App\Jobs\ProcessProductAssetsJob ......... 871.80ms DONE
```

Each returned a `job_<uuid>` from proj52's ingest controller. The DTO
400 is gone from proj52's logs across all three runs.

## Stage 7 — proj52 enrichment stages run — **FAIL** (GPU worker unavailable)

Three consecutive post-fix runs all fail at
`GpuPreProcessStage.execute(GpuPreProcessStage.java:62)` with:

```
com.tpe.proj052.client.gpuworker.WorkerUnavailableException:
  no ready GPU worker session — operator must provision via woointegration
```

This is `HOST_ACCESS §1.F` — `VAST_AI_API_KEY` is unset, so the wooint
Provisioning UI has not spawned a Vast.ai GPU instance, so
`WorkerSessionRegistry` returns `Optional.empty()`, so
`HttpGpuWorkerClient` throws immediately. The pipeline cannot run a
single enrichment stage without a GPU worker — the FIRST stage
(GpuPreProcessStage) is where image preprocessing happens, before any
LLM / render / 3D step.

### Operator-side resolution

Load `VAST_AI_API_KEY` into the woointegration host env (keep a ≥ $10
balance on the Vast.ai account), then provision a worker from
woointegration's Provisioning UI. The worker ACKs its URL to Redis key
`worker_session:current` and `GpuPreProcessStage.execute` begins
returning real responses.

## Stage 8 — Render stage **SKIPPED** — would skip even if stage 6 passed

Explicitly noting: Vast.ai GPU worker is not provisioned (`HOST_ACCESS §1.F`
outstanding), so `RenderWorkerSessionRegistry` would return
`Optional.empty()` and `BlenderWorkerRenderClient.resolveBaseUrl()` would
throw `RenderUnavailableException` for this product — the render stage
would be legitimately **skipped**, not run.

**A skipped render is not a successful render.** The published product
would carry only the supplier's own imagery for now, with no 3D or
multi-angle Blender output. The pre-flight checklist for the shutter
flip requires either (a) Vast.ai live, or (b) explicit declaration that
v1 ships without render output.

## Stage 9 — proj52 pushes enriched data back → wooint `PUT /enriched` — **TLS fixed; new 403 blocker surfaced**

The post-stage-6-fix reruns surfaced a chain of distinct failures as
each was resolved:

### First signature — PKIX path building failed

proj52's enrichment-callback POST to `https://woo.tpe/api/v1/.../enrichment/callback`
threw `PKIX path building failed: unable to find valid certification
path to requested target`. **Root cause: the shared `tpe.internal` CA
was not in proj52's JVM trust store.** wooint's Dockerfile had baked
the CA for curl via `update-ca-certificates`; proj52 had neither OS
nor Java keystore import.

Fixed in `proj52microservice 3bb53c9`:
```
COPY .docker-ca/tpe-internal.crt /usr/local/share/ca-certificates/
RUN keytool -import -trustcacerts -alias tpe-internal -noprompt \
      -file .../tpe-internal.crt \
      -keystore "${JAVA_HOME}/lib/security/cacerts" \
      -storepass changeit
```

### Second signature — Path does not chain with any of the trust anchors

The initial import fixed `path building failed` → but the error
changed to `PKIX path validation failed: Path does not chain with
any of the trust anchors`. **Root cause: the `.docker-ca/tpe-internal.crt`
in the applications build context was a STALE copy of the CA**
(fingerprint `0A:61:…50:D6`); the live CA on the host (serving `woo.tpe`
and signing the mesh certificates) is `82:E6:0D:…6F:9A`. The CA was
rotated at some point during the SAN-fix work (INC-2026-10-05-21) but
the build-context copy was never refreshed.

Fixed in `applications f1de82a`: pulled the live cert from
`/etc/ssl/tpe-internal/tpe-internal.crt` on `tpe-px1-rmt1` and
replaced the build-context copy. After rebuild, proj52's cacerts
alias `tpe-internal` has the matching fingerprint
`82:E6:0D:54:86:D5:9C:88:B5:AB:4F:8E:C7:24:44:F7:D3:8F:B0:7B:B6:24:90:EF:98:47:CC:4B:D6:3F:6F:9A`.

Post-fix rerun confirms **zero PKIX errors in proj52 logs**.

### Third signature — 403 Forbidden from nginx

With TLS fully resolved, the callback now reaches wooint and gets
HTTP `403 Forbidden` from nginx:

```
Callback to https://woo.tpe/api/v1/tenants/<uuid>/enrichment/callback
  failed (fire-and-forget): 403 Forbidden on POST request
```

**Root cause (not yet fixed):** nginx-level denial on the callback
endpoint. Likely one of:
- ModSecurity rule triggered by the enrichment payload shape
- IP allowlist / network-ACL on the callback endpoint (proj52 reaches
  wooint via a different mesh IP than the vhost expects)
- Missing / wrong Authorization or signature header

Not blocking stage 7 (which fails earlier for a different reason), but
WILL block end-to-end once Vast.ai is wired. Flag in
`blockers-audit-2026-10-10.md` as a new line: "callback 403 — nginx or
middleware on `/api/v1/tenants/{tenant}/enrichment/callback`."

The callback mechanism is marked "fire-and-forget" in proj52's log —
the pipeline doesn't wait for it. If the callback 403 persists, the
backup is wooint's `tpe.enrichment.callback` endpoint being pollable
or alternative via `GET /v1/jobs/{jobId}` from proj52's side. Needs
investigation; outside tonight's scope.

## Stage 10 — Publish to `wordpress-mugfulmuse` via WC REST — **BLOCKED**

Blocked by stage 6. StagingProduct.status remains `quarantined`; no
PublishProductJob was dispatched.

---

## Summary — remaining blockers (updated after stage-6 fix)

| # | Blocker | Where | Fix path | Status at session close |
|---|---|---|---|---|
| 1 | wooint ingest payload field type mismatch — `attributes: []` and `imagePaths: [null]` | wooint `App\Services\ContentGenApiService::renderProductImage` | normaliseAttributes()/normaliseImagePaths() helpers | ✅ **FIXED** (wooint `87e3e88`) |
| 2 | Stale `.docker-ca/tpe-internal.crt` in applications build context | `/opt/stacks/tpe-software/.docker-ca/tpe-internal.crt` | Refresh from live `/etc/ssl/tpe-internal/tpe-internal.crt` on host | ✅ **FIXED** (applications `f1de82a`) |
| 3 | proj52 JVM didn't trust `tpe.internal` CA → PKIX path building failed | proj52's Dockerfile — add `keytool -import` into cacerts | — | ✅ **FIXED** (proj52 `3bb53c9`) |
| 4 | Vast.ai GPU worker not provisioned | wooint Provisioning UI | `HOST_ACCESS §1.F` operator action; v1 scope decision pending | ❌ **PENDING** |
| 5 | `/api/v1/tenants/{tenant}/enrichment/callback` → 403 Forbidden from nginx | wooint-side nginx vhost / ModSec / middleware allowlist | Investigate — fire-and-forget today, becomes blocking once stage 7 passes | ❌ **PENDING (new)** |
| 6 | Horizon FAIL noise on stage-6 fail (cosmetic) | Horizon default tries | — | ⚪ Not blocking |

**Three code fixes landed in this session; two operator-side blockers
remain**. The pipeline is wired correctly from stage 1 through stage 6
end-to-end, verified by three consecutive clean runs. Stages 7-10 need
#4 and #5 before they can be smoke-tested from this host.

---

## Stage-6 fix post-mortem

Original failure signature from stage 6:
```
JSON parse error: Cannot deserialize value of type
`java.util.LinkedHashMap<java.lang.String,java.lang.String>`
from Array value (token `JsonToken.START_ARRAY`)
```

Investigation chain:
1. Compared wooint-side payload (`ContentGenApiService::renderProductImage`)
   against proj52-side DTO (`AIProcessingContainer.ProductData`).
2. proj52's `attributes` is `Map<String, String>`. wooint was sending
   `$raw['attributes'] ?? []` which was always `null → []` because CJ's
   normalised raw_data does not carry an `attributes` field at all; PHP
   serialises `[]` as JSON `[]` (array), not `{}` (object), so Jackson
   can't deserialise.
3. Separately, `imagePaths` was `collect($raw['images'])->pluck('src')->all()`
   — but CJ's `productImage` arrives as a JSON-encoded string, not an
   array of `{src: …}` objects. `collect("…")` + `->pluck('src')` silently
   returns `[null]` on string input, so `imagePaths` carried `[null]` into
   proj52's `List<String> imagePaths` field (which happens to coerce
   `[null]` through without raising, so this wasn't the 400 — but was a
   second real bug the 400 hid).

Both fixes landed in one commit (`wooint 87e3e88`); the stage ran
cleanly in all three subsequent reruns, confirming the diagnosis.
