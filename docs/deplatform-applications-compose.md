# Deplatform `applications/docker-compose.yml`: carve out storefront + render-worker

**Status: draft (operator approval pending).** This file lives in the repo so
the plan is reviewable; the actual host and submodule changes are not applied
yet.

Trigger: `/settings/store` on mugfulmuse showed shutter revision 1791430899
stuck in `pending` because the storefront container was started 2026-10-06,
the Phase 2 shutter env block was added to `applications/docker-compose.yml`
2026-10-07 in `34662ce`, and the container was never recreated, so
`WOOINT_URL` / `WOOINT_SERVICE_API_KEY` / `TPE_SHUTTER_*` were never in its
environment — the ack endpoint was unreachable. Rather than just recreate the
container, we pulled the thread: both `storefront` and `render-worker` are in
the primary applications compose because the stack grew from a single-tenant
prototype, and both of them belong somewhere else now.

- `storefront` is per-tenant and long-running; the second tenant would need
  a fork of the service block, which doesn't scale. Natural home: its own
  submodule (`tpe-design`), its own compose, its own Komodo stack — same
  pattern as `tpe-ssl-stack`.
- `render-worker` is ephemeral and GPU-dependent; production path is
  wooint's **Provisioning** UI → Ansible → Vast.ai GPU instance → the worker
  posts its URL back to wooint, which stores it in `RenderWorkerSessionStore`
  and exposes it via `GET /api/worker-status` (service-key auth). The
  standing compose service exists only as a dev fallback and lies to proj52
  about what URL to call in production.

With Komodo on v2 and the stack-adoption path from `tpe-ssl-stack` proven,
the carve-out is: give storefront its own stack, remove render-worker from
compose entirely, teach proj52 to resolve the worker URL dynamically.

## 1. Current state

- `applications/docker-compose.yml` is the primary compose on tpe-px1-rmt1,
  project name `software-stack` (per the hot-pin from today's Komodo work).
- Line 455 — `render-worker:` service, GPU-less local build, port 8085.
- Line 569 — proj52 `depends_on: render-worker: service_healthy`.
- Line 624 — proj52 env `RENDER_WORKER_URL: http://render-worker:8085` —
  **this is the hardcode that keeps proj52 bound to compose**.
- Line 876 — `storefront:` service, mugfulmuse-specific build args
  (`TENANT_ID: mugfulmuse`, `NEXT_PUBLIC_SITE_URL`, …).
- Both services share `tpe_internal` and `tpe_render` networks.
- `applications/tpe-design/` is the Next.js storefront submodule
  (`git@github.com:Gitjames181/tpe-design.git`). It **already** has a
  `docker-compose.storefront.yml` + `setup.sh` / `start.sh` / `stop.sh`
  scripts; the submodule was designed to be standalone from day one, but
  the primary compose shadows it.
- `applications/render-worker/` is the GPU worker submodule
  (`git@github.com:Gitjames181/tpe-renderworker.git`). It is a pure
  Dockerfile + Python/Blender executor — no compose, intentional:
  production invocation is `docker run` on a Vast.ai host from an Ansible
  playbook in `tpe-infrastructure/ansible/playbooks/`.
- `woointegration` already exposes **`GET /api/worker-status`** behind the
  `service.key` middleware (routes/api.php:43). Returns
  `{ render_worker: { state, ready, provider, worker_url, arch_mode, created_at, ready_at }, gpu_worker: {…} }`.
  MediaBank already consumes this to grey-out its render buttons when
  `render_worker.state !== 'ready'`.
- `proj52microservice/src/main/resources/application.yml:49` sets the
  worker base URL from env with a static fallback:
  `base-url: ${RENDER_WORKER_URL:http://render-worker:8085}`.
- `proj52microservice/src/main/java/com/tpe/proj052/client/render/BlenderWorkerRenderClient.java`
  is where the actual HTTP calls happen. The URL resolution path there is
  what has to switch from static to dynamic.

## 2. Target end-state

### Storefront
- Its own `/opt/stacks/tpe-design/` on tpe-px1-rmt1, cloned from
  `Gitjames181/tpe-design`.
- Its own compose: `tpe-design/compose.yml` (consolidate the existing
  `docker-compose.storefront.yml` into the canonical `compose.yml` name
  Komodo expects, service block parameterised by `TENANT_ID` env).
- Its own Komodo stack: `tpe-design/komodo/stack.toml` registering a
  Komodo Stack named `tpe-design` on server `tpe-px1-rmt1`.
- Nginx vhost for `mugfulmuse.com` on tpe-px1-rmt1 is unchanged — same
  `127.0.0.1:3000` upstream, just a different container project owning
  that port.
- A second tenant copies the compose, swaps `TENANT_ID` and the brand
  env, lands in `/opt/stacks/tpe-design-<tenant>/` on whichever host.

### Render-worker
- Standing container is **gone** from the primary compose.
- `applications/render-worker/compose.yml` is new — standalone compose
  for local dev only (`profiles: [local]` so it never starts
  automatically). Production path (Vast.ai) is unchanged and uses
  Ansible.
- proj52 reads the current worker URL at request time via wooint's
  `GET /api/worker-status` (behind the shared `SERVICE_API_KEY`). On
  `state !== 'ready'` or `worker_url == null`, the render stage is
  skipped and the enrichment pipeline continues with the rest of the
  stages. Non-render enrichment (OCR, categorisation, Bedrock copy)
  stays functional while render is unprovisioned, which matches the
  §1.F future state where Vast.ai sessions are explicitly started per
  job.
- Nothing in the compose `depends_on` render-worker anymore.

### Primary compose (`applications/docker-compose.yml`)
- `storefront:` block removed.
- `render-worker:` block removed.
- proj52 service: `depends_on.render-worker` removed;
  `RENDER_WORKER_URL` env removed (proj52 will no longer read it);
  `WOOINT_URL` + `WOOINT_SERVICE_API_KEY` added (proj52 needs them to
  call `/api/worker-status`).
- `tpe_render` network: either removed, or kept for proj52→gpu-worker
  if that's still a static dep (`gpu-worker` is a separate story — see
  §7 known gotchas).

## 3. Change-set per repo (uncommitted draft)

### 3a. `tpe-design` submodule (new files)

**`compose.yml`** (promote and clean up from `docker-compose.storefront.yml`):

```yaml
name: tpe-design-${TENANT_ID:-mugfulmuse}

services:
  storefront:
    build:
      context: ./storefront
      dockerfile: Dockerfile
      args:
        TENANT_ID: ${TENANT_ID:?TENANT_ID is required}
        WPGRAPHQL_URL:        ${WPGRAPHQL_URL:?WPGRAPHQL_URL is required}
        NEXT_PUBLIC_WPGRAPHQL_URL: /api/graphql
        WP_INTERNAL_ORIGIN:   ${WP_INTERNAL_ORIGIN:?WP_INTERNAL_ORIGIN is required}
        WC_REST_URL:          ${WC_REST_URL:-}
        WC_KEY:               ${WC_KEY:-}
        WC_SECRET:            ${WC_SECRET:-}
        NEXT_PUBLIC_SITE_URL: ${NEXT_PUBLIC_SITE_URL:?NEXT_PUBLIC_SITE_URL is required}
        NEXT_PUBLIC_SITE_NAME:${NEXT_PUBLIC_SITE_NAME:-${TENANT_ID}}
        NEXT_PUBLIC_GTM_ID:   ${NEXT_PUBLIC_GTM_ID:-}
        NEXT_PUBLIC_DEFAULT_LOCALE: ${NEXT_PUBLIC_DEFAULT_LOCALE:-en}
    init: true
    restart: unless-stopped
    environment:
      TENANT_ID:               ${TENANT_ID}
      REVALIDATE_SECRET:       ${REVALIDATE_SECRET:?REVALIDATE_SECRET is required}
      JWT_AUTH_SECRET:         ${JWT_AUTH_SECRET:?JWT_AUTH_SECRET is required}
      WPGRAPHQL_URL:           ${WPGRAPHQL_URL_INTERNAL:?WPGRAPHQL_URL_INTERNAL is required}
      WP_INTERNAL_ORIGIN:      ${WP_INTERNAL_ORIGIN}
      NEXT_PUBLIC_SITE_URL:    ${NEXT_PUBLIC_SITE_URL}
      MEDIABANK_URL:           ${MEDIABANK_URL:-http://mediabank:8000}
      MEDIABANK_API_KEY:       ${MEDIABANK_API_KEY:-}
      AUTHENTIK_URL:           ${AUTHENTIK_PUBLIC_URL:-https://authentik-aux.thrillingpursuit.org}
      AUTHENTIK_APP_SLUG:      ${TENANT_ID}
      AUTHENTIK_CLIENT_ID:     ${OIDC_CLIENT_ID:?OIDC_CLIENT_ID is required}
      AUTHENTIK_CLIENT_SECRET: ${OIDC_CLIENT_SECRET:?OIDC_CLIENT_SECRET is required}
      AUTHENTIK_REDIRECT_URI:  ${NEXT_PUBLIC_SITE_URL}/api/auth/callback
      WOOINT_URL:              ${WOOINT_URL:?WOOINT_URL is required}
      WOOINT_SERVICE_API_KEY:  ${WOOINT_SERVICE_API_KEY:?WOOINT_SERVICE_API_KEY is required}
      WOOINT_TENANT:           ${WOOINT_TENANT:?WOOINT_TENANT is required}
      TPE_SHUTTER_CACHE_FRESH_MS: ${TPE_SHUTTER_CACHE_FRESH_MS:-10000}
      TPE_SHUTTER_CACHE_STALE_MS: ${TPE_SHUTTER_CACHE_STALE_MS:-60000}
      TPE_SHUTTER_FAILMODE:       ${TPE_SHUTTER_FAILMODE:-closed}
    ports:
      - "127.0.0.1:${STOREFRONT_PORT:-3000}:3000"
    networks:
      - tpe_internal   # external network so storefront can reach wordpress + mediabank + wooint
    healthcheck:
      test: ["CMD", "wget", "-qO-", "http://127.0.0.1:3000/api/health"]
      interval: 30s
      timeout: 5s
      retries: 5
      start_period: 30s

networks:
  tpe_internal:
    external: true
    name: software-stack_tpe_internal   # or software-stack_tpe_internal, matched to the real project
```

**`komodo/stack.toml`**:
```toml
[[stack]]
name = "tpe-design-mugfulmuse"
server = "tpe-px1-rmt1"
git_provider = "github.com"
git_account = "Gitjames181"
repo = "Gitjames181/tpe-design"
branch = "main"
run_directory = "."
file_paths = ["compose.yml"]
env_file_path = ".env"
poll_for_updates = true
auto_update = false
webhook_enabled = false
send_alerts = true
```

**`.env.example`** — document every variable the compose expects.

**README section** — "Deploy via Komodo (production)" vs
"Deploy via start.sh (local dev)".

### 3b. `render-worker` submodule (new files)

**`compose.yml`** (standalone, dev-only; production is Ansible+Vast.ai):

```yaml
name: render-worker-local

services:
  render-worker:
    build:
      context: .
      dockerfile: Dockerfile
    profiles: ["local"]   # never auto-starts; opt-in with --profile local
    container_name: render-worker-local
    restart: "no"
    ports:
      - "127.0.0.1:8085:8085"
    environment:
      RENDER_WORKER_API_KEY: ${RENDER_WORKER_API_KEY:-}
    healthcheck:
      test: ["CMD", "wget", "-qO-", "http://127.0.0.1:8085/health"]
      interval: 60s
      timeout: 5s
      retries: 3
```

**README section** — "This stack never runs in production. For production
GPU workers, use the wooint Provisioning UI → Vast.ai path. For local dev
only, `docker compose --profile local up`."

### 3c. `proj52microservice` submodule — dynamic worker-URL resolution

**`src/main/resources/application.yml`**: remove `RENDER_WORKER_URL`
fallback; add `WOOINT_URL` and `WOOINT_SERVICE_API_KEY` config:

```yaml
tpe:
  wooint:
    base-url: ${WOOINT_URL:?WOOINT_URL is required}
    service-api-key: ${WOOINT_SERVICE_API_KEY:?WOOINT_SERVICE_API_KEY is required}
  render:
    # No static base-url. BlenderWorkerRenderClient resolves it per-request
    # from wooint's GET /api/worker-status (render_worker.worker_url).
    poll-interval-ms: 5000
    poll-max-attempts: 180   # 180 x 5s = 15 min
```

**`src/main/java/com/tpe/proj052/client/render/BlenderWorkerRenderClient.java`**
(skeleton — the real diff is larger):

```java
// Was: this.baseUrl = props.render.baseUrl;
// Now: resolve per-request.
private String resolveBaseUrl() {
    WorkerStatus status = wooIntClient.getWorkerStatus();  // GET /api/worker-status with Bearer SERVICE_API_KEY
    if (!"ready".equals(status.renderWorker.state)) {
        throw new RenderUnavailableException(
            "render_worker.state=" + status.renderWorker.state +
            " — provision via wooint Provisioning UI first");
    }
    if (status.renderWorker.workerUrl == null) {
        throw new RenderUnavailableException("render_worker.worker_url is null");
    }
    return status.renderWorker.workerUrl;
}
```

**New class `com.tpe.proj052.client.wooint.WooIntClient`** — a thin HTTP
client that:
- GETs `${tpe.wooint.base-url}/api/worker-status` with
  `Authorization: Bearer ${tpe.wooint.service-api-key}`.
- Caches the response for 5s (short enough for provision/destroy to
  propagate; long enough that a burst of render calls in one enrichment
  stage doesn't hammer wooint).
- Deserialises into a `WorkerStatus` record.

**`com.tpe.proj052.service.ProductEnrichmentService`** — on
`RenderUnavailableException`, log at WARN with the state reason and
skip only the render stage; downstream stages run as before. Current
behaviour on render fail is already "throw, retry" (see
`ProductEnrichmentServiceTest.java:327` — the test asserts the
pipeline degrades on `render-worker unreachable`), so this change is
mostly swapping the exception type and the log message.

### 3d. `applications/docker-compose.yml` — subtractive only

Remove:
- `render-worker:` service block (lines 455–???).
- `storefront:` service block (lines 876–???).
- From proj52's `depends_on`: `render-worker: service_healthy`.
- From proj52's `environment`: `RENDER_WORKER_URL`.

Add to proj52's `environment`:
- `WOOINT_URL: http://woointegration:8000`
- `WOOINT_SERVICE_API_KEY: ${SERVICE_API_KEY:?...}` (same key wooint
  already shares with the storefront).

The `tpe_render` network stays declared only if some other service still
needs it (gpu-worker uses it per the comment at line 699 — verify
before dropping).

### 3e. `tpe-infrastructure/ansible/roles/` (new, optional)

A thin role `tpe_design_stack` (modelled on `tpe_ssl_stack`) that clones
`tpe-design` to `/opt/stacks/tpe-design-<tenant>/`, renders `.env` from
`host_vars` + SOPS, and runs `docker compose up -d`. Not strictly
needed if Komodo handles clone + deploy, but it keeps the "Ansible
bootstraps a host, Komodo manages what's on it" convention consistent
with how `tpe-ssl-stack` lands.

## 4. Execution order on the hosts

Each numbered step is sequential; do not parallelise.

1. **Pre-flight — snapshot the current state.** Save the project's
   current container ids and image digests so a rollback can target them:
   ```bash
   ssh tpe-px1-rmt1 'docker ps --format "{{.Names}}\t{{.Image}}\t{{.ID}}" \
       | grep -E "software-stack-(storefront|render-worker|proj52)" \
       | tee /opt/stacks/tpe-software/backups/pre-deplatform-$(date -u +%Y%m%dT%H%M%SZ).txt'
   ```

2. **Commit §3a changes in `tpe-design`.** New `compose.yml`,
   `komodo/stack.toml`, `.env.example`, README. Push.

3. **Commit §3b changes in `render-worker`.** New `compose.yml` + README.
   Push.

4. **Commit §3c changes in `proj52microservice`.** New `WooIntClient`,
   `BlenderWorkerRenderClient` refactor, `application.yml` updates,
   tests updated. Push. CI/build must pass — this is the biggest code
   change in the set.

5. **Commit §3d change in `applications/docker-compose.yml`.** Pointer
   bumps for all three submodules in the same commit. Push.

6. **tpe-px1-rmt1 host rollout:**
   ```bash
   cd /opt/stacks/tpe-software
   git pull --rebase --force --no-recurse-submodules origin main
   # Sync submodule working trees:
   bash scripts/sync-submodules.sh    # per .gitmodules comment
   # Build the new proj52 image (storefront + render-worker service
   # blocks are gone, so compose up won't try to build them):
   docker compose -p software-stack build proj52
   # Stop + remove the services that moved out:
   docker compose -p software-stack stop storefront render-worker
   docker compose -p software-stack rm -f storefront render-worker
   # Up the rest:
   docker compose -p software-stack up -d
   # Confirm no storefront / render-worker containers remain:
   docker ps --format "{{.Names}}" | grep -E "storefront|render-worker" || echo clean
   ```

7. **tpe-px1-rmt1 — bring up tpe-design storefront as its own stack:**
   ```bash
   mkdir -p /opt/stacks/tpe-design-mugfulmuse
   git clone -b main https://github.com/Gitjames181/tpe-design \
       /opt/stacks/tpe-design-mugfulmuse
   # Render the .env (SOPS or hand-filled); include SERVICE_API_KEY,
   # WOOINT_URL, WOOINT_TENANT, OIDC_CLIENT_ID/SECRET, etc.
   docker compose -f /opt/stacks/tpe-design-mugfulmuse/compose.yml \
       --project-name tpe-design-mugfulmuse up -d
   ```
   Confirm the container binds `127.0.0.1:3000` and the nginx vhost for
   `mugfulmuse.com` still resolves to it (no nginx config change —
   same port on the same host).

8. **Register the storefront stack in Komodo** (UI step):
   Resources → Stacks → New → point at `Gitjames181/tpe-design` branch
   `main`, resource path `komodo/stack.toml`. Confirm the pending diff
   matches §3a. Enable `poll_for_updates`, keep `auto_update: false`.

9. **Verify shutter Phase 2 is actually acking.** This is the whole
   reason for the exercise:
   ```bash
   # On tpe-px1-rmt1:
   docker exec software-stack-woointegration-1 php artisan tinker --execute='
     tenancy()->initialize(App\Models\Tenant::find("0bc5e071-c2c6-40ea-b4c3-fa547ab4f9f6"));
     $ms = App\Models\ManagedSetting::where("module","shutter")->latest()->first();
     echo "state=".$ms->state." applied_at=".$ms->applied_at.PHP_EOL;
   '
   ```
   Within ~1 min of the storefront picking up the first request, state
   should flip to `applied` with `applied_at` populated. If still
   `pending`, check the storefront container logs for
   `managed-settings/shutter` fetches.

10. **Verify proj52 → wooint worker-status loop.** Trigger a product
    enrichment that touches render. Without a Vast.ai session,
    expected behaviour is: proj52 logs
    `RenderUnavailableException: render_worker.state=absent`, pipeline
    continues through the non-render stages, enrichment completes with
    render stage marked skipped. If proj52 instead crashes or hangs,
    the exception type / log plumbing in §3c needs follow-up.

## 5. Rollback plan

The only one-way-destructive step is Komodo stack registration (step 8)
— reversible by deleting the Stack resource from Komodo UI. Everything
else is a compose edit + container recreate.

**Full rollback:**
```bash
# On tpe-px1-rmt1
docker compose -f /opt/stacks/tpe-design-mugfulmuse/compose.yml \
    --project-name tpe-design-mugfulmuse down
# Revert the applications pointer in tpe-omega / applications and
# re-pull on the host:
ssh tpe-px1-rmt1 'cd /opt/stacks/tpe-software && git reset --hard <pre-deplatform-SHA>'
# Recreate storefront + render-worker under the old compose:
docker compose -p software-stack up -d
```

If the proj52 change in §3c introduced a hard failure that the
`RenderUnavailableException` → skip path doesn't actually handle,
re-pin proj52's submodule to the pre-change SHA (same submodule bump
pattern) and recreate proj52 only.

## 6. Validation checklist

- [ ] Pre-flight snapshot saved.
- [ ] `tpe-design` compose + stack.toml committed; CI (if any) passes.
- [ ] `render-worker` compose committed; `docker compose --profile local
      up` on a dev machine still builds and binds :8085.
- [ ] `proj52microservice` build passes; new `WooIntClient` unit
      coverage; `ProductEnrichmentServiceTest` updated for the
      skipped-stage behaviour.
- [ ] `applications/docker-compose.yml` has no `storefront:` or
      `render-worker:` service blocks; `yamllint` / `docker compose
      config` validates.
- [ ] tpe-px1-rmt1 host has no `software-stack-storefront-*` or
      `software-stack-render-worker-*` containers.
- [ ] `/opt/stacks/tpe-design-mugfulmuse/` exists and the storefront
      container is `Up` + `healthy`.
- [ ] `curl -sk https://mugfulmuse.com/` returns the storefront
      response (whatever its current state is — hosted checkout page,
      or the shutter 503 if `TPE_SHUTTER_FAILMODE=closed` is set and
      the shutter is `maintenance`).
- [ ] `ManagedSetting::where("module","shutter")->latest()->first()->state`
      is `applied` with `applied_at` populated. **Primary success
      signal.**
- [ ] proj52 enrichment runs on a product that would otherwise call
      render; render stage is skipped with a clear log line; the rest
      of the pipeline completes.
- [ ] Komodo UI shows the new `tpe-design-mugfulmuse` stack as
      `running`, no dangling `Repo` warn in `komodo-core` logs.
- [ ] INC entry added if anything surprised us during the cutover.

## 7. Known gotchas

- **`gpu-worker`** — same anti-pattern as render-worker, with its own
  Vast.ai Ansible playbook. Not in scope here. Fix it in the same
  motion only if the audit shows proj52 statically depends on it the
  way it does on render-worker — otherwise defer. (Worth checking;
  the line 699 comment in docker-compose.yml hints at a similar
  shape.)
- **`backends/` + `wordpress-mugfulmuse`** — these are a WordPress host
  tightly coupled to the storefront. They stay in the primary compose
  for now because they're the Woo backend and storefront is the frontend
  — they share a build sequence (`backends → wordpress-mugfulmuse →
  storefront`) in `depends_on` today. The storefront's `depends_on:
  wordpress-mugfulmuse` becomes an external-network reach after the
  carve-out; `wordpress-mugfulmuse` must stay on `software-stack_tpe_internal`
  for the storefront to resolve `http://wordpress-mugfulmuse`.
- **The `tpe_render` network** — only `render-worker` and `proj52` were
  on it. After render-worker leaves, `proj52` is the only member;
  either drop the network declaration from the compose or keep it as a
  no-op (zero cost either way).
- **Ansible render-worker role** — the playbook that provisions a
  render-worker on Vast.ai lives in `tpe-infrastructure/ansible/playbooks/`.
  Not touched here, but it should write to `RenderWorkerSessionStore`
  on success (via wooint's `tpe.render-worker.ready` endpoint
  (api.php:35) — already does, per the controller). Confirm the token
  the playbook presents matches `SERVICE_API_KEY` on wooint.
- **`SERVICE_API_KEY` scope** — this key is already shared between
  wooint, proj52, mediabank, and now the storefront. Rotating it means
  updating every consumer's `.env` in the same deploy. Document that
  somewhere operator-reachable (`HOST_ACCESS.md § shared SERVICE_API_KEY`).
- **nginx vhost** — the vhost for `mugfulmuse.com` on tpe-px1-rmt1
  proxies to `127.0.0.1:3000`. The new storefront container must bind
  that same port or the vhost config in `custom_nginx` role has to
  move. Current compose binds `127.0.0.1:3000:3000`; the new compose
  does the same via `STOREFRONT_PORT` env; keep it `3000` to avoid
  nginx role churn.
- **Second-tenant readiness** — after this plan lands, a second tenant
  is a copy of `/opt/stacks/tpe-design-mugfulmuse/.env` to
  `/opt/stacks/tpe-design-tenant2/.env` with different values, plus a
  nginx vhost for the new domain. No application-code change needed.
  That's the whole point of the carve-out.
