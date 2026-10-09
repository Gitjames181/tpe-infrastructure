# Komodo v1 → v2 upgrade plan

**Status: draft (operator approval pending).** This file lives in the repo so
the plan is reviewable; the actual host changes are not applied yet.

Author's note: this plan was triggered by a UI error on
`https://komodo.tpe/stacks/6a711f747917a30aa6ee5b02` — `TypeError: bt is not a
function` on Stack-detail pages after a WebSocket reconnect in Chrome/Edge.
Upstream issue [moghtech/komodo#1643](https://github.com/moghtech/komodo/issues/1643)
describes the same error on v1.19.5, closed Sep 23 2026. The fix landed in the
v2.x line and `moghtech/komodo-core:latest` is deprecated / stale on Docker
Hub, so there is no in-place v1 patch to pull. v2 is the fix.

## 1. Current state

- **Core** on tpe-px1 (`100.64.0.1`) — image
  `moghtech/komodo-core:latest`, digest
  `sha256:a1cceb4f971443b1e9f2a767788f663d0afb6244ee2135f7fe3fd1036af37ade`,
  built 2025-09-27 (predates v2.0.0 and the #1643 fix).
- **Mongo** on tpe-px1 — `mongo:7`, named volume `mongo_data`, auth with
  `vault_komodo_passkey`.
- **Periphery** on tpe-px1-rmt1 (`100.64.0.2`) — image
  `moghtech/komodo-periphery:latest`, auth with the same
  `vault_komodo_passkey`, bound to `vpn_ip:8120`.
- **Compose on host**: `/opt/komodo/compose.yml`, hand-managed (not a git
  repo) but kept in step with
  `ansible/roles/komodo_core/templates/compose.yml.j2`.
- `/opt/komodo/compose.yml.bak-20261009T224202Z` is a backup taken when the
  healthcheck was switched to `bash /dev/tcp` (INC-2026-10-09 cadence fix).

## 2. v2.0.0 breaking changes we have to reflect

Taken from <https://komo.do/docs/releases/v2.0.0> and the v2.0.0 GitHub
release notes.

| # | Change | Our action |
|---|---|---|
| 1 | Image moved to `ghcr.io/moghtech/komodo-{core,periphery}:2`. The Docker Hub `:latest` tag is deprecated. | Update both compose templates. |
| 2 | `init: true` is now required on both services. | Add to both services. |
| 3 | Core and Periphery auto-generate / rotate key pairs on first start; passkey is deprecated. **Backward compatible initially** — leave `PERIPHERY_PASSKEY` / `KOMODO_PASSKEY` in place through the cutover; remove after both ends are proven green on v2. | Add new `keys` named volume mounted at `/config/keys` on Core and on Periphery. |
| 4 | Base image is Debian Bookworm (OpenSSL 3). | No action — both hosts are modern enough. |
| 5 | Mongo schema migration is automatic on first v2 Core start (no explicit migration step called out). | Mongodump BEFORE upgrading Core (§4). |
| 6 | `komodo.execute_terminal` → `komodo.execute_server_terminal` on Actions. | Not used in this fleet; nothing to change. |

## 3. Change-set in `tpe-infrastructure` (draft, uncommitted)

### 3a. `ansible/roles/komodo_core/templates/compose.yml.j2`

```diff
 services:
   komodo-mongo:
     image: mongo:7
+    init: true
     container_name: komodo-mongo
     restart: unless-stopped
     networks:
       - komodo
     volumes:
       - mongo_data:/data/db
     ...

   komodo-core:
-    image: moghtech/komodo-core:latest
+    image: ghcr.io/moghtech/komodo-core:2
+    init: true
     container_name: komodo-core
     restart: unless-stopped
     networks:
       - komodo
     ports:
       - "127.0.0.1:9120:9120"
+    volumes:
+      - komodo_keys:/config/keys
     environment:
       KOMODO_HOST: https://komodo.tpe
       KOMODO_PASSKEY: {{ vault_komodo_passkey }}   # kept for cutover; remove after §6 confirms v2 is stable
       ...

 volumes:
   mongo_data:
+  komodo_keys:
```

### 3b. `ansible/roles/komodo_periphery/templates/compose.yml.j2`

```diff
 services:
   komodo-periphery:
-    image: moghtech/komodo-periphery:latest
+    image: ghcr.io/moghtech/komodo-periphery:2
+    init: true
     container_name: komodo-periphery
     ...
     volumes:
       - /var/run/docker.sock:/var/run/docker.sock
       - /proc:/proc
       - /opt/stacks:/opt/stacks
+      - komodo_periphery_keys:/config/keys
     environment:
       PERIPHERY_PASSKEY: {{ vault_komodo_passkey }}   # kept for cutover
       ...

+volumes:
+  komodo_periphery_keys:
```

(Periphery doesn't currently declare a `volumes:` block; add one.)

### 3c. INCIDENT_LOG.md

New INC entry linking the symptom (`bt is not a function` on Stack-detail
pages) to #1643 and this upgrade, so a future operator seeing the same error
on a different box finds the thread.

## 4. Execution order on the hosts

Each numbered step is executed sequentially; do not parallelise.

1. **tpe-px1 — snapshot Mongo** (the only step that is one-way-destructive if
   skipped and the schema conversion fails):
   ```bash
   mkdir -p /opt/komodo/backups
   docker exec komodo-mongo sh -c 'mongodump \
       -u "$MONGO_INITDB_ROOT_USERNAME" \
       -p "$MONGO_INITDB_ROOT_PASSWORD" \
       --authenticationDatabase admin \
       --out /dump'
   docker cp komodo-mongo:/dump \
       "/opt/komodo/backups/pre-v2-$(date -u +%Y%m%dT%H%M%SZ)"
   docker exec komodo-mongo rm -rf /dump
   ```
   Verify the dump directory contains `komodo/*.bson` and non-trivial size.

2. **tpe-px1 — save v1 digests for rollback.** The `komodo-core` image is
   already captured as `sha256:a1cceb4f…` (above). Also capture
   `komodo-periphery` from tpe-px1-rmt1:
   ```bash
   ssh tpe-px1-rmt1 \
     'docker image inspect moghtech/komodo-periphery:latest --format "{{.Id}}"' \
     | tee /opt/komodo/backups/pre-v2-periphery-digest
   ```

3. **tpe-px1 — pull Core v2:**
   ```bash
   docker pull ghcr.io/moghtech/komodo-core:2
   ```

4. **tpe-px1 — patch `/opt/komodo/compose.yml`** to match §3a (image, `init`,
   `keys` volume + mount). Keep the passkey env var in place for now.

5. **tpe-px1 — recreate Core only:**
   ```bash
   cd /opt/komodo
   docker compose up -d komodo-core
   ```
   Mongo is NOT recreated — the schema migration runs in-place against the
   existing `mongo_data` volume.

6. **tpe-px1 — verify Core.** First-start Core writes two files under
   `/config/keys` (public + private key for Periphery auth). Confirm:
   ```bash
   docker exec komodo-core ls /config/keys
   curl -skI http://127.0.0.1:9120/ | head -1   # 200
   docker logs komodo-core --tail 100 | grep -iE 'migrat|schema|error' | head
   ```
   Open `https://komodo.tpe` and confirm the UI renders, the Stacks list is
   intact, and the previously-crashing `/stacks/6a711f74…` page no longer
   throws `bt is not a function`.

7. **tpe-px1-rmt1 — pull Periphery v2:**
   ```bash
   ssh tpe-px1-rmt1 'docker pull ghcr.io/moghtech/komodo-periphery:2'
   ```

8. **tpe-px1-rmt1 — patch `/opt/komodo-periphery/compose.yml`** (or wherever
   the live file lives — Ansible-rendered) to match §3b.

9. **tpe-px1-rmt1 — recreate Periphery:**
   ```bash
   ssh tpe-px1-rmt1 'cd /opt/komodo-periphery && docker compose up -d komodo-periphery'
   ```

10. **tpe-px1 — verify Core sees Periphery as online.** In the Komodo UI the
    Server resource for `tpe-px1-rmt1` should flip to green within one poll
    cycle. Also check:
    ```bash
    docker logs komodo-core --tail 200 | grep -iE 'periphery|auth' | tail
    ```
    Expected: no `did not find any Repo` warnings re-appearing; no auth
    failures to periphery.

11. **Dangling-stack cleanup (optional, INC-2026-10-09-23 follow-up).**
    With the UI stable, delete the `ssl-stack` resource that still points at
    the deleted `Repo` id `6ac6ee35ba6e0b0498f5c381`. One click in Komodo UI →
    Resources → Stacks → ssl-stack → Delete. Komodo logs that WARN stops.

12. **Only after a soak period (≥ 24 h stable):** remove the legacy
    `KOMODO_PASSKEY` / `PERIPHERY_PASSKEY` env vars from both compose files
    and recreate. v2 auth is now key-pair-based; the passkey is dead weight.
    Make this a separate commit — rolling back any auth change on its own is
    simpler than rolling it back as part of a bigger diff.

## 5. Rollback plan

**If step 5 (Core v2 won't start / UI broken but Mongo schema still readable
by v1):**

```bash
cd /opt/komodo
# Revert compose to the pre-§3 shape (restore the backup):
cp /opt/komodo/compose.yml.bak-<timestamp-before-v2> /opt/komodo/compose.yml
# Pin to the saved v1 digest explicitly so :latest is irrelevant:
sed -i 's|image: .*komodo-core.*|image: moghtech/komodo-core@sha256:a1cceb4f971443b1e9f2a767788f663d0afb6244ee2135f7fe3fd1036af37ade|' \
    /opt/komodo/compose.yml
docker compose up -d --force-recreate komodo-core
```

**If Mongo schema was converted and v1 won't read it:**

```bash
cd /opt/komodo
docker compose stop komodo-core komodo-mongo
docker volume rm komodo_mongo_data   # destroys the v2-converted state
docker volume create komodo_mongo_data
docker compose up -d komodo-mongo
# Restore from the pre-v2 dump:
docker cp "/opt/komodo/backups/pre-v2-<timestamp>/dump" \
    komodo-mongo:/restore
docker exec komodo-mongo sh -c 'mongorestore \
    -u "$MONGO_INITDB_ROOT_USERNAME" \
    -p "$MONGO_INITDB_ROOT_PASSWORD" \
    --authenticationDatabase admin /restore'
# Then revert Core image per the first rollback case and bring Core up.
```

**If Periphery v2 refuses to talk to Core v2** (unlikely — v2.0.0 notes claim
auto key-pair auth is backward compatible with passkey): keep the passkey env
in place (we did), revert Periphery to the v1 digest captured in step 2, and
re-recreate.

## 6. Validation checklist

- [ ] Mongo dump present at `/opt/komodo/backups/pre-v2-<timestamp>/` with
      non-trivial `komodo/*.bson` files.
- [ ] v1 digests saved for both Core and Periphery.
- [ ] `docker exec komodo-core cat /app/VERSION || curl -sk http://127.0.0.1:9120/version`
      returns something ≥ v2.3.3.
- [ ] `/config/keys` populated on Core and Periphery.
- [ ] Komodo UI Servers tab shows `tpe-px1-rmt1` green.
- [ ] Stacks list renders without white-screen; the previously-crashing
      `/stacks/6a711f74…` page opens cleanly in Chrome/Edge after a WebSocket
      reconnect (open DevTools, trigger a reload, confirm no
      `bt is not a function`).
- [ ] `docker logs komodo-core` shows no repeated error.
- [ ] Host load avg on tpe-px1 is still well under 2.0 (the healthcheck fix
      from the earlier commit stays applied).

## 7. Known gotchas

- The v2 release notes don't document whether Mongo migration is atomic or
  interruptible. If Core crashes mid-migration the state could be a half-way
  schema. The mongodump is the only guaranteed safety net.
- Backward-compatible passkey auth is Komodo's claim; test it by doing the
  Core upgrade first (step 5) and only then the Periphery upgrade (step 9).
  If Core v2 immediately rejects the v1 Periphery, something changed and we
  cut over faster.
- `/opt/komodo/compose.yml` on tpe-px1 is **hand-managed** (not a git repo).
  Re-rendering it from the Ansible template is a separate operation
  (`ansible-playbook playbooks/tpe-px1.yml --tags komodo_core`), and will
  overwrite any hand-edit. Either the Ansible template lands before the
  cutover or Ansible is not re-run on this host between now and then.
- The compose template is for Core only — the live file also carries the
  healthcheck-cadence change from
  `infrastructure/55424d2 — komodo_core: replace mongosh healthcheck with bash /dev/tcp probe`.
  That one is already in the template, so Ansible will not drop it.
