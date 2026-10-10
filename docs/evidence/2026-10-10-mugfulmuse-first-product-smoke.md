# MugfulMuse first-product end-to-end smoke test — 2026-10-10

**Overall outcome: PARTIAL. Pipeline is blocked at stage 6 by a payload
schema mismatch between woointegration and proj52.** Stages 1–5 pass;
stages 6–10 cannot run until the mismatch is fixed. The render stage
(stage 8) is also expected to **skip** — Vast.ai is not provisioned —
and that skip is NOT reportable as a successful render under any
circumstance.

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

## Stage 6 — `ProcessProductAssetsJob` → proj52 `POST /v1/ingest` — **FAIL**

**Three successive job attempts, all FAIL after ~300–700 ms each.** Root
cause is a **DTO shape mismatch between the two services**, not a network
or auth error. proj52 rejects the payload at the HTTP layer with 400
before any enrichment stage runs.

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

## Stage 7 — proj52 enrichment stages run — **BLOCKED**

Blocked by stage 6. No enrichment stage logs emitted for this product
beyond the DTO-reject at the HTTP boundary.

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

## Stage 9 — proj52 pushes enriched data back → wooint `PUT /enriched` — **BLOCKED**

Blocked by stage 6. No callback would arrive at wooint's
`EnrichmentResultWriter` endpoint because proj52 never accepted the ingest.

## Stage 10 — Publish to `wordpress-mugfulmuse` via WC REST — **BLOCKED**

Blocked by stage 6. StagingProduct.status remains `quarantined`; no
PublishProductJob was dispatched.

---

## Summary — remaining blockers

| # | Blocker | Where | Fix path |
|---|---|---|---|
| 1 | wooint ingest payload field is an Array; proj52 ingest DTO expects a `Map<String,String>` | wooint `App\Services\ContentGenApiService::renderProductImage` + proj52 `IngestRequest` DTO (field TBD) | Pick the canonical shape (proj52's DTO or wooint's current output); whichever side changes gets a one-field patch + a round-trip test with this same product id |
| 2 | Vast.ai GPU worker not provisioned | wooint Provisioning UI | `HOST_ACCESS §1.F` operator action; non-trivial because v1 may ship without renders — explicit decision pending |
| 3 | Horizon retries bubble the stage-6 failure three times before stopping | Horizon default — likely wooint's `queue.php` or job's `$tries` | Separate concern — not blocking, cosmetic noise in the error log |

**Nothing in stages 1–5 is a blocker. The pipeline is wired correctly up
to the proj52 ingest boundary.** The DTO mismatch (blocker #1) is a
discrete, one-field fix; the smoke test is useful specifically because
it isolated that boundary as the one thing to look at before any launch
decision.
