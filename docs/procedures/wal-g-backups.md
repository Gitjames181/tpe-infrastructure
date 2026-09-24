# Procedure — WAL-G backups for tpe-dbx1 (Postgres + MySQL)

**Status:** Initial / starting procedure. **Retention (Tier 1, operational): Postgres `retain FULL 2`
(~2 wk), MySQL `retain FULL 7` (7 d); statutory Tier 2 deferred** (see §6).
**Scope:** back up *everything* on tpe-dbx1 — the whole Postgres cluster (all databases) and all
MySQL schemas — to Hetzner Object Storage (S3-compatible).
**Related:** [INC-2026-09-24-20](../../INCIDENT_LOG.md#inc-2026-09-24-20) (the outage this replaces),
[`baselines/postgres-wal-and-archiving.md`](../../baselines/postgres-wal-and-archiving.md) (WAL
footprint targets), role `ansible/roles/walg/`.

---

## 0. The one thing that broke last time — read first

WAL-G is a **glibc** binary. The previous setup installed `wal-g-pg-<ubuntu>` (glibc) and then ran
`archive_command = 'wal-g wal-push %p'` **inside the `postgres:16-alpine` (musl) container**, where the
glibc loader `/lib64/ld-linux-x86-64.so.2` does not exist. Every archive call exited 127
(`wal-g: command not found`), Postgres never recycled WAL, and the volume filled to 100% every ~9–10
days. The MySQL side never hit this because `wal-g-mysql` runs **on the host**, not in a container.

**This procedure therefore requires a glibc runtime for the Postgres archiver.** Pick one at setup
(§2.0); the rest of the procedure assumes it is done. Until it is, Postgres archiving is on the
emergency `archive_command='/bin/true'` stopgap (recycles WAL, uploads nothing).

---

## 1. Prerequisites (one-time)

- **S3 credentials in the vault.** `ansible/vars/vault.yml` (sops-encrypted) must hold real values for
  `vault_s3_endpoint`, `vault_s3_bucket`, `vault_s3_access_key`, `vault_s3_secret_key`, plus
  `vault_pg_superuser` / `vault_pg_password` and `vault_mysql_root_user` / `vault_mysql_root_password`.
  **Never put these in this doc or any committed plaintext file** — only in the encrypted vault. The
  bucket should have **object-lock / versioning** enabled so a bad delete or ransomware can't wipe the
  archive.
- **Postgres archiver runtime** — one of the options in §2.0.
- **MySQL:** `wal-g-mysql` on the host (already installed by the role) **and Percona XtraBackup on the
  host** — `wal-g-mysql backup-push` streams from XtraBackup and will fail without it (see §3).
- **Network:** dbx1 reaches the S3 endpoint outbound; DB ports stay VPN-only.

---

## 2. Postgres

### 2.0 Give the archiver a glibc runtime (choose one)

| Option | What | Trade-off |
|---|---|---|
| **A — Debian Postgres image (chosen, live on tpe-dbx1 since 2026-09-24)** | Change `image: postgres:16-alpine` → `image: postgres:16` (Debian/glibc) in `/opt/postgres/compose.yml` and the role's `compose.yml.j2`. The mounted glibc `wal-g` then runs in-container. | One-time image swap + container recreate; data volume unchanged. **Three non-obvious gotchas — see below.** |

> **Option A gotchas (all hit on tpe-dbx1; fold these into the Ansible template):**
> 1. **UID 70 → 999.** Alpine's `postgres` is UID 70, Debian's is 999. `chown 999:999` the data-volume
>    **root** and `chown -R 999:999 …/pgdata` once, or the Debian entrypoint fails on `mkdir` and the
>    container is unhealthy.
> 2. **CA bundle is absent.** `postgres:16` ships **no** `/etc/ssl/certs/ca-certificates.crt`, so wal-g
>    can't verify the S3 TLS cert — uploads **hang silently** (TLS alert → retry backoff), not error.
>    Mount it: `- /etc/ssl/certs/ca-certificates.crt:/etc/ssl/certs/ca-certificates.crt:ro`.
> 3. **Container env, not host env.** Give the container `/etc/walg/walg-container.env` with
>    `PGHOST=/var/run/postgresql` (local socket — **not** the Tailscale IP, which hangs the healthcheck)
>    and `PGDATABASE=tpe_primary` (else `backup-push` fails `3D000: database "<user>" does not exist`).
| B — musl-static wal-g | Build/download a static wal-g and bake it into a custom Alpine image. | Keeps Alpine; adds a build step to maintain. |
| C — glibc sidecar | Run wal-g from a glibc sidecar container sharing `pg_wal`, driven over a spool. | Most moving parts; avoid for a starting setup. |

### 2.1 Configuration — `/etc/walg/walg.env` (from `walg.env.j2`)

```
WALG_S3_PREFIX=s3://<bucket>/postgres
AWS_ACCESS_KEY_ID / AWS_SECRET_ACCESS_KEY / AWS_ENDPOINT   # from vault
AWS_S3_FORCE_PATH_STYLE=true
AWS_REGION=eu-central-1
WALG_COMPRESSION_METHOD=brotli
WALG_DELTA_MAX_STEPS=6        # weekly full + up to 6 daily deltas (see §2.3)
WALG_UPLOAD_CONCURRENCY=4
PGHOST / PGPORT / PGUSER / PGPASSWORD   # from vault
```

Make this env available **inside** the container so both `archive_command` and `backup-push` can read
it: add `env_file: /etc/walg/walg.env` (or the `WALG_*`/`AWS_*` keys) to the `postgres` service in
`compose.yml`.

### 2.2 Continuous WAL shipping

In the `postgres` command / config:

```
-c archive_mode=on
-c archive_command='wal-g wal-push %p'
-c archive_timeout=300          # 5 min — quiet periods still ship; avoids per-minute empty segments
```

Local WAL still recycles as soon as a segment is uploaded, so the local `pg_wal` stays within the
baseline (~0.08–0.5 GB) **regardless of how much is retained in S3** — indefinite S3 retention does
**not** refill the disk. That coupling (local recycle ⇐ successful upload) is the whole point: if
uploads fail, WAL pins again — so §5 monitoring is mandatory, not optional.

### 2.3 Base + delta backups (cron on host)

```
# daily 02:00 UTC — backup-push; with WALG_DELTA_MAX_STEPS=6 this is a full once a week
#                    and a delta the other 6 days (small daily uploads)
0 2 * * *  set -a && . /etc/walg/walg.env && set +a && \
           docker exec postgres wal-g backup-push /var/lib/postgresql/data/pgdata \
           >> /var/log/walg-backup.log 2>&1
```

`backup-push` on the cluster captures **all databases** at once. (If you later prefer simplicity over
delta storage savings, drop `WALG_DELTA_MAX_STEPS` for daily fulls — fine while the cluster is small.)

### 2.4 Retention — `retain FULL 2` (rolling operational window)

```
# daily 03:00 UTC — keep the 2 most recent full chains, prune older
0 3 * * *  set -a && . /etc/walg/walg.env && set +a && \
           docker exec postgres wal-g delete retain FULL 2 --confirm \
           >> /var/log/walg-cleanup.log 2>&1
```

`retain FULL 2` keeps the **2 most recent full backups and all deltas of them**, deleting everything
older. With `WALG_DELTA_MAX_STEPS=6` a new full starts roughly **weekly**, so this is a **~2-week**
window. **Why 2 and not 1:** every delta is anchored to *one* full — if that full or any delta in the
live chain is unreadable, the whole current window is unrecoverable, so `FULL 2` retains **one prior
full+chain as a fallback**. `FULL 1` would leave no fallback. This is an **operational** window; it is
**not** the statutory/compliance archive (that is Tier 2, deferred — see §6).

---

## 3. MySQL

`wal-g-mysql` runs **on the host** (glibc host binary, no container) — no musl problem.

### 3.1 Configuration — `/etc/walg/walg-mysql.env` (from `walg-mysql.env.j2`)

**Chosen method: logical `mysqldump` streamed through wal-g** (not XtraBackup). XtraBackup isn't
installed and would have to version-match `mysql:8.4` and read the bind-mounted datadir; for a
sub-GB dataset a logical dump is simpler and has no such coupling. `mysqldump` lives only *inside* the
container, so the stream command shells in via `docker exec`. Same S3 block as Postgres, plus:

```
WALG_S3_PREFIX=s3://<bucket>/mysql
WALG_MYSQL_DATASOURCE_NAME="root:<pw>@tcp(<vpn_ip>:3306)/"     # MUST be quoted — the "(" breaks `source`
WALG_STREAM_CREATE_COMMAND="docker exec -e MYSQL_PWD=<pw> mysql mysqldump --all-databases --single-transaction --routines --triggers --events --hex-blob --source-data=2 -uroot"
WALG_STREAM_RESTORE_COMMAND="docker exec -i -e MYSQL_PWD=<pw> mysql mysql -uroot"
WALG_MYSQL_BINLOG_DST=/opt/mysql/binlog-restore
```

> **Quote every value with spaces or `(`** — the crons `source` this file, and an unquoted
> `tcp(...)` DSN throws `syntax error near unexpected token '('` **and echoes the password**. Use
> `MYSQL_PWD` in the exec (not `-p<pw>`) to keep the password out of `ps`/argv.
>
> **Live status (2026-09-24):** logical base backups **working** — `wal-g-mysql backup-list` shows
> `stream_20260924T222103Z` (all schemas, ~86 MB → 38 MB brotli). `--single-transaction` gives a
> consistent InnoDB snapshot without a long global lock; `--source-data=2` records the binlog
> coordinates inside the dump for PITR.
>
> **Follow-ups (not yet done):**
> - **Binlog PITR** — `wal-g-mysql binlog-push` reads binlog files by the server-reported path
>   (`/var/lib/mysql/binlog.*`), but on the host they're at `/opt/mysql/data/binlog.*`. Resolve the
>   host↔container path mismatch (symlink `/var/lib/mysql` → `/opt/mysql/data`, or a glibc sidecar)
>   before binlog archiving works. Until then RPO is the daily base backup.
> - **`my.cnf` is not being loaded** — runtime shows `gtid_mode=OFF` and the 8.4 default
>   `binlog_expire_logs_seconds=2592000`, not the file's `gtid_mode=ON`/`expire_logs_days=7`
>   (`expire_logs_days` is removed in 8.4). Fix the mount/permissions and drop the removed key.
>   GTID-on makes binlog PITR more robust but isn't required (file+position works).

### 3.2 Binlog archiving (continuous)

```
*/5 * * * *  set -a && . /etc/walg/walg-mysql.env && set +a && \
             wal-g-mysql binlog-push >> /var/log/walg-mysql-binlog.log 2>&1
```

### 3.3 Base backups (daily full — MySQL is tiny)

```
0 4 * * *  set -a && . /etc/walg/walg-mysql.env && set +a && \
           wal-g-mysql backup-push >> /var/log/walg-mysql-backup.log 2>&1
```

### 3.4 Retention — `retain FULL 7` (true 7-day window)

```
0 5 * * *  set -a && . /etc/walg/walg-mysql.env && set +a && \
           wal-g-mysql delete retain FULL 7 --confirm >> /var/log/walg-mysql-cleanup.log 2>&1
```

MySQL base backups are **logical `mysqldump` streams** — standalone fulls with **no delta chain**, so
`retain FULL 7` is exactly **7 independent daily dumps = 7 days** (no chain-jump amplification, and
nothing to "fall back" to, unlike Postgres). MySQL binlogs also expire locally on
`binlog_expire_logs_seconds`, bounding on-disk binlog independently. Operational window, **not** the
statutory archive (§6).

---

## 4. Verification (do this after every setup change — a backup you haven't restored isn't a backup)

**Postgres**
```sql
SELECT archived_count, failed_count, last_archived_wal FROM pg_stat_archiver;  -- failed_count must not climb
```
```sh
docker exec postgres bash -lc 'wal-g backup-list'        # shows base backups, newest first
du -sh /opt/postgres/data/pgdata/pg_wal                  # stays within baseline (bind on root /dev/sda1)
```

**MySQL**
```sh
wal-g-mysql backup-list          # base backups present
tail /var/log/walg-mysql-binlog.log   # 5-min pushes succeeding
```

**Confirm the binary actually runs (presence proved nothing last time):**
```sh
docker exec postgres wal-g --version   # must print a version, not exit 127
wal-g-mysql --version
```

---

## 5. Restore / point-in-time recovery

**Postgres (PITR):** stop postgres → restore the base backup into an empty PGDATA
(`wal-g backup-fetch <PGDATA> LATEST`) → set `restore_command = 'wal-g wal-fetch %f %p'` and a
`recovery_target_time` in `postgresql.conf` → start; Postgres replays WAL from S3 to the target.

**MySQL (PITR):** `wal-g-mysql backup-fetch <dst> LATEST` → prepare with XtraBackup → restore datadir →
`wal-g-mysql binlog-replay` to the target time.

Rehearse a restore into a scratch location on a schedule; record the drill in the incident/change log.

---

## 6. Retention policy

**Current decision (Tier 1 — operational): rolling windows sized to each engine's backup shape.**

| Engine | Cron | Effective window | Rationale |
|---|---|---|---|
| Postgres | `wal-g delete retain FULL 2 --confirm` | ~2 weeks | Deltas anchor to one full; `FULL 2` keeps one prior chain as a fallback (§2.4). |
| MySQL | `wal-g-mysql delete retain FULL 7 --confirm` | 7 days | Logical dumps are standalone; 7 fulls = 7 days exactly (§3.4). |

The dbx1 local disk stays bounded regardless (local WAL/binlog recycle on successful upload / local
expiry, per §2.2 and the baseline); these windows bound **what is retained in S3**.

> **These are operational recovery windows, not the compliance archive.** Long-horizon statutory
> retention (Companies Act 2006 etc.) is **Tier 2 and deliberately deferred** — it is a separate,
> longer-lived archive with its own lifecycle, not a bigger `retain FULL` number. Do not conflate the
> two: raising `retain FULL` to satisfy compliance would bloat the hot backup store and still wouldn't
> give the immutability/segregation a statutory archive needs. Design Tier 2 separately when it is
> picked up.

---

## 7. Monitoring (so a silent failure never becomes an outage again)

- Alert if `pg_stat_archiver.failed_count` increases, or `last_archived_wal` stops advancing.
- Alert if `pg_wal` size exceeds the baseline alarm threshold (> 2 GB sustained).
- Alert if the newest `wal-g backup-list` / `wal-g-mysql backup-list` entry is older than ~2 days.
- Alert on any dbx1 container in `Exited`/`Restarting`, and on the walg cron log files reporting errors.
