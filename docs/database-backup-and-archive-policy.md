# Database Backup & Archive Policy

**Scope:** PostgreSQL production database server (WAL-G to S3)
**Document date:** 24 September 2026
**Review cadence:** Annually, and after any PostgreSQL major upgrade, host migration or key rotation

---

## 1. Objectives

- Protect against data loss and corruption with a recovery point of minutes (point-in-time recovery).
- Retain required business records for up to 20 years.
- Keep S3 storage costs proportionate by separating short-term recovery backups from long-term archives.

The policy has two tiers:

| Tier | Purpose | Retention |
|------|---------|-----------|
| **Tier 1** | Operational recovery (PITR) | About 5 weeks |
| **Tier 2** | Long-term archive | Monthly for 12-24 months; yearly for 20 years |

---

## 2. Tier 1: Operational Recovery

### 2.1 Design

Weekly full backup + daily differential backup + continuous WAL archiving.

- **Restore path:** last full backup, plus one differential, plus WAL replay to the target time. A restore never needs more than two base backups.
- **Recovery point:** minutes (limited by `archive_timeout`).
- **Retention:** 5 full backups (about 5 weeks), with their differentials and WAL.

### 2.2 Configuration

```bash
# WAL-G environment
WALG_DELTA_MAX_STEPS=6
WALG_DELTA_ORIGIN=LATEST_FULL      # differential, not chained incremental
WALG_DOWNLOAD_CONCURRENCY=<tune to available bandwidth>

# PostgreSQL
archive_mode = on
archive_timeout = 60-300           # seconds
archive_command = 'wal-g wal-push %p'
restore_command = 'wal-g wal-fetch %f %p'
```

### 2.3 Schedule

| Task | Frequency | Command |
|------|-----------|---------|
| Base backup (full or differential, chosen by WAL-G) | Daily | `wal-g backup-push $PGDATA` |
| Forced full backup | Weekly (if not automatic) and after major changes | `wal-g backup-push --full $PGDATA` |
| Retention cleanup | Weekly | `wal-g delete retain FULL 5 --confirm` |
| Garbage cleanup | Monthly | `wal-g delete garbage --confirm` |
| WAL integrity check | Weekly | `wal-g wal-verify integrity timeline` |

### 2.4 Why this design

- Fully incremental chains give the smallest storage, but restores are slow and one damaged link invalidates everything after it.
- A monthly full plus daily differential grows too large late in the month and leaves a single full backup as a month-long exposure.
- Weekly full plus differential keeps restores short and simple at a modest storage cost.
- If the database is small, daily full backups are an acceptable simplification.

### 2.5 Monitoring

- Alert if the newest entry in `wal-g backup-list` is older than about 26 hours.
- Alert on WAL archiving lag or failures (`pg_stat_archiver`).
- Alert on any failure of the weekly integrity check.

---

## 3. Tier 2: Long-Term Archive

### 3.1 Design

| Archive | Frequency | Retention |
|---------|-----------|-----------|
| Monthly logical export | Monthly | 12-24 months |
| Yearly archive (physical + logical) | Once a year, after financial year-end close | 20 years |

### 3.2 Why logical exports are included

Physical WAL-G backups can only be restored on the same PostgreSQL major version and CPU architecture. Over 20 years neither can be assumed. Every archive therefore includes a **logical export** (`pg_dump -Fc`, or CSV/Parquet for critical tables), which restores across versions and remains readable long-term. A physical backup may be kept alongside it for the near term.

### 3.3 Scope of archived data

Archive only what must be retained (for example orders, invoices, tax and customer records). Exclude sessions, caches, logs and other transient data. Retention obligations differ by jurisdiction and data type, and data-protection law limits how long personal data may be kept, so confirm the required periods with an accountant or legal adviser and record them here:

- Required retention period(s): _______________________
- Data categories in scope: _______________________
- Confirmed by / date: _______________________

### 3.4 Storage requirements

- Separate bucket (ideally a separate account and region) from the WAL-G prefix, so `wal-g delete` can never touch archives.
- Lifecycle rule moving archives to a cold class (for example Glacier Deep Archive).
- Object Lock (compliance or governance mode) so archives cannot be deleted or overwritten during the retention period.
- Server-side or client-side encryption in place. Encryption keys are held **offline, in at least two separate locations, for at least 20 years**.
- If a physical backup is preserved in place, use `wal-g backup-mark` to make it permanent, noting that it then also retains the WAL and delta parents it depends on.

### 3.5 Archive record

Log each archive in a register:

| Date | Type (monthly/yearly) | Location | Size | Checksum | PG version | Restore-tested (date) |
|------|-----------------------|----------|------|----------|------------|-----------------------|
|      |                       |          |      |          |            |                       |

---

## 4. Restore Testing

| Test | Frequency | Pass criteria |
|------|-----------|---------------|
| Full PITR restore to a scratch server | Quarterly | Database starts, recent data present, restore time recorded |
| Restore of one archive (logical export) to a current PostgreSQL version | Yearly | Data loads and row counts match the register |
| Restore of a monthly logical export | Yearly, sampled | Data loads cleanly |

The measured PITR restore time is the operating recovery time objective and should be recorded after every test.

---

## 5. Events That Require a Fresh Full Backup

Force `wal-g backup-push --full` after:

- A PostgreSQL major or minor upgrade
- A host or storage migration
- Encryption key rotation
- Any restore drill that reveals a chain or WAL gap

---

## 6. Storage Estimate

Tier 1 is typically **6-8 times the database size** (5 full backups, about 30 differentials and 5 weeks of WAL), depending on daily change rate. Tier 2 adds one compressed export per month and per year.

- Database size: _______________________
- Estimated daily change rate: _______________________
- Estimated Tier 1 footprint: _______________________

---

## 7. Responsibilities

| Item | Owner |
|------|-------|
| Backup jobs and monitoring | |
| Quarterly restore test | |
| Yearly archive creation and register update | |
| Key custody | |
| Annual policy review | |
