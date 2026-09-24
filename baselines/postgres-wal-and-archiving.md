# Baseline — tpe-dbx1 Postgres WAL & archiving footprint

**Host:** tpe-dbx1 (`100.64.0.3`) · **Component:** `postgres:16` (Debian) in `/opt/postgres/compose.yml`
· **Data:** bind mount `/opt/postgres/data` on the **root disk** (`/dev/sda1`, ~60 GB free) — moved
back off the 300 GB Hetzner Cloud Volume on 2026-09-25 once WAL was bounded + archived · **Established:**
2026-09-24 (out of [INC-2026-09-24-20](../INCIDENT_LOG.md#inc-2026-09-24-20)).

## The problem this baseline exists to prevent

WAL retention grew to **279 GB** while the databases themselves totalled **~0.12 GB** — a broken
`archive_command` pinned every WAL segment, filling the volume and taking every enterprise app
offline every ~9–10 days. See INC-2026-09-24-20 for the full root cause.

Two facts to keep straight:

- **WAL *generation* legitimately exceeds database size.** Every change is journaled, and the first
  touch of a page after each checkpoint writes a full-page image. A busy cluster generates many times
  its own size in WAL per day. This is normal and expected.
- **WAL *retention* (what sits on disk) must be tightly bounded.** WAL is meant to recycle. Anything
  beyond a few hundred MB on this workload is drift and should be investigated.

## The one invariant

**`archive_command` must exit `0`.** Postgres never recycles a WAL segment until it has been archived
successfully; if archiving fails, *none* of the size limits below apply and WAL grows without bound.
This is the single condition that matters most — monitor it directly (`pg_stat_archiver.failed_count`).

## Target parameters

No core-Postgres knob is a hard WAL ceiling (`max_wal_size` is a soft checkpoint trigger). These four
parameters together bound retention to a few hundred MB. All are `SIGHUP`-reloadable (no restart).

| Parameter | Baseline value | Bounds | Notes |
|---|---|---|---|
| `min_wal_size` | `80MB` | The **floor** — preallocated reuse pool; WAL will not shrink below this | Default; keep. |
| `max_wal_size` | `512MB` | Soft **ceiling** — forces a checkpoint, after which old segments recycle | Down from 1 GB; tiny low-write DBs don't need more. |
| `archive_timeout` | `0` while archiving is stubbed; a modest value (e.g. `300s`) only once a **real** archiver works | Idle segment churn | At `60s` this cluster burned ~1,440 full 16 MB segments/day (~23 GB/day generated) while idle. `0` disables the forced switch. |
| `max_slot_wal_keep_size` | `2GB` | Caps WAL a stalled **replication slot** can pin | Guardrail; no slots exist today (`pg_replslot` empty). |
| `wal_keep_size` | `0` | Extra WAL for standbys | No replicas. |

WAL segment size is 16 MB (fixed at initdb; not worth changing).

## Expected footprint

| State | `pg_wal` on disk |
|---|---|
| Idle | **~0.08 GB** (≈ `min_wal_size`, a handful of 16 MB segments) |
| Under load | **~0.5 GB peak** (≈ `max_wal_size`), recycling back toward the floor when quiet |
| **Alarm threshold** | **> 2 GB sustained** ⇒ archiver failing or a slot pinning WAL — investigate |

For comparison, total database data across both engines on this host is **< 1 GB**. WAL retention in
the same order of magnitude as the data is healthy; orders of magnitude larger is the failure signature.

## How to verify (Postgres up)

```sql
-- current WAL footprint
SELECT count(*), pg_size_pretty(sum(size)) FROM pg_ls_waldir();
-- archiver health: failed_count must NOT be climbing
SELECT archived_count, failed_count, last_archived_wal, last_failed_wal FROM pg_stat_archiver;
-- effective limits
SHOW max_wal_size; SHOW min_wal_size; SHOW archive_timeout; SHOW max_slot_wal_keep_size;
-- anything pinning WAL via a slot
SELECT slot_name, wal_status, pg_size_pretty(pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn)) FROM pg_replication_slots;
```

On disk / when Postgres is down:

```sh
du -sh /opt/postgres/data/pgdata/pg_wal                          # total WAL (bind on root /dev/sda1)
ls -1 /opt/postgres/data/pgdata/pg_wal/archive_status/*.ready | wc -l   # archive backlog (near 0 = healthy)
```

## Current state (2026-09-25 — archiver live + repo reconciled)

- Recovered from full: volume 100% → 1%; `pg_wal` 279 GB → ~0.08 GB, now steady ~98 MB.
- **Working WAL-G archiver is live** (replaces the `'/bin/true'` stopgap): image `postgres:16` (Debian),
  `archive_command='wal-g wal-push %p'`, `archive_timeout=300`. `pg_stat_archiver.failed_count=0`,
  `.ready` backlog 0, WAL ships to Hetzner S3. Initial base backup `base_0000000100000045000000C6`
  confirmed via `wal-g backup-list`. Full root-cause chain (glibc image, UID 999 chown, socket
  `PGHOST`, **missing CA bundle**) is in INC-2026-09-24-20 → *Resolution*.
- ✅ **Ansible reconciled to the live working config (2026-09-25).** `postgres/templates/compose.yml.j2`
  (Debian `postgres:16`, CA bundle mount, `archive_timeout=300`, `/opt/postgres/data` bind, IPv6 off,
  `walg-container.env` env_file) and the `walg` role (container env_file + socket `PGHOST`, `retain
  FULL 2`, MySQL `retain FULL 7`, binlog cron disabled) now match live. Role order fixed (`walg` before
  `postgres`/`mysql`); dead host-side `walg.env.j2` removed; `ALTER ROLE` password-reconcile task added.
  Syntax-check passes. A deploy is now safe — one intentional exception: the template drops the live
  compose's hardcoded S3-IP `extra_hosts` pin, so the first deploy recreates the Postgres container
  once. Retention is Tier-1 operational; statutory retention is Tier 2 and deferred. See
  `docs/procedures/wal-g-backups.md` §2.4/§6.
- **Data moved back to root disk (2026-09-25).** DB data (both engines) migrated off the 300 GB Hetzner
  Cloud Volume onto `/dev/sda1` (`/opt/postgres/data` bind); post-migration base backups verified. The
  cloud volume (`scsi-0HC_Volume_106859612`) is OS-detached and pending **deletion in the Hetzner
  Console** to stop billing.
