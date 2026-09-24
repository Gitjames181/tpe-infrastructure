# Baseline — tpe-dbx1 disk-growth budget

**Host:** tpe-dbx1 (`100.64.0.3`) · **Root disk:** `/dev/sda1`, ~76 GB (~60 GB free after the
2026-09-25 move back off the cloud volume) · **Established:** 2026-09-25, out of
[INC-2026-09-24-20](../INCIDENT_LOG.md#inc-2026-09-24-20) (279 GB of unrecyclable WAL filled a 300 GB
volume and took every enterprise app offline every ~9–10 days).

## Why this exists

The outage was **not** a runaway log file — it was Postgres **WAL** (`pg_wal`) that could not recycle
because WAL-G's `archive_command` was failing. But the incident exposed the general failure mode:
**anything on this host that grows without an explicit ceiling will eventually fill the disk.** This
baseline enumerates every growth vector, gives each a hard budget, and states the single alarm number
to watch. Stay inside the totals below and the ~60 GB of free root disk is never at risk.

## The budget

| Vector | Where | Ceiling mechanism | Budget | Alarm |
|---|---|---|---|---|
| **Postgres WAL** | `/opt/postgres/data/pgdata/pg_wal` | Working archiver (recycles) + `max_wal_size=512MB` | **< 0.5 GB** steady, ~0.08 GB idle | **> 2 GB sustained** ⇒ archiver failing or a slot pinning WAL |
| **Postgres data + MySQL data** | `/opt/postgres/data`, `/opt/mysql/data` | Application data; grows with real use | **< 1 GB** today (both engines) | Growth uncorrelated with real usage |
| **WAL-G cron logs** | `/var/log/walg-*.log` (5 files) | `logrotate` `size 5M` × `rotate 3` × compress (`/etc/logrotate.d/walg`, walg role) | **< ~30 MB total** | any single `walg-*.log` **> 20 MB** ⇒ logrotate not running |
| **Container stdout/stderr** | `/var/lib/docker/containers/*/*-json.log` | docker daemon `json-file` `max-size 50m` × `max-file 5` (docker role `daemon.json`) | **< 250 MB per container** | a `*-json.log` **> 50 MB** ⇒ container predates the daemon config (recreate it) |
| **S3 backups (offsite, not local disk)** | Hetzner bucket `tpe-ent-dbbackup-prod` | `wal-g delete retain FULL 2` (PG) / `FULL 7` (MySQL) crons | PG ~2 weeks / MySQL 7 days — Tier-1 operational | backup count climbs past retention ⇒ cleanup cron not running |

**Overall root-disk rule of thumb:** `/` should sit **well under 40%**. Investigate at **70%**; at
**100%** expect the Postgres crash loop (`No space left on device`) that defines this incident class.

## The one invariant that dominates all others

**`pg_stat_archiver.failed_count` must not climb.** Every other ceiling above is small and bounded; WAL
is the only vector that can grow to hundreds of GB, and it does so *only* when archiving fails. Monitor
this one number directly — it is the earliest and most reliable signal. See
[postgres-wal-and-archiving.md](postgres-wal-and-archiving.md) for the WAL parameters and recovery.

## How to check (one pass)

```sh
df -h /                                                     # root disk — expect well under 40%
du -sh /opt/postgres/data/pgdata/pg_wal                     # WAL — expect < 0.5 GB (alarm > 2 GB)
du -sh /opt/postgres/data /opt/mysql/data                   # data — expect < 1 GB total
ls -lh /var/log/walg-*.log                                  # each < 5 MB between rotations (alarm > 20 MB)
find /var/lib/docker/containers -name '*-json.log' -size +50M   # expect no output
```

```sql
-- the invariant: failed_count must not be climbing
SELECT archived_count, failed_count, last_failed_wal FROM pg_stat_archiver;
```

If logrotate ever needs a manual kick: `logrotate -f /etc/logrotate.d/walg`.
