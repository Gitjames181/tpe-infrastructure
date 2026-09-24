# WAL-G Tier 1 (Operational) Backup Retention Procedure

**Scope:** Operational recovery only — short-window, fast-restore backups on primary storage (tpe-dbx1).
**Out of scope (deferred):** Tier 2 archive/compliance retention (long-horizon, cold storage, statutory 3–6yr). To be designed separately.

---

## 1. The core mechanic (why the numbers below are what they are)

`wal-g delete retain FULL N` keeps the **N most recent full backups and all deltas anchored to them**. Deltas are chained to their own full only — never to inception — so retention operates on whole **chains**, not individual files.

- **Postgres** uses delta backups (`WALG_DELTA_MAX_STEPS=6`): a chain is `FULL → d1 → d2 → ... → d6`, then a new standalone `FULL` starts the next chain. Pruning deletes the oldest *entire chain* at once, not day by day. This makes the window jump in ~weekly steps rather than sliding daily.
- **MySQL** backups (`mysqldump`) have no delta support — every push is a standalone full. Pruning removes exactly one dump per day, giving a smooth daily sliding window.

## 2. Why keep more than 1 full

A single retained full is a single point of failure: if that full is corrupted, truncated by a crash mid-push, or silently broken, there is no fallback restore path — and corruption is often only discovered *at restore time*, potentially weeks after the fact. Keeping a second full gives an independent restore path if the newest one is bad. This is redundancy against backup failure, not an argument for hoarding history — long-horizon retention belongs to Tier 2.

## 3. Chosen Tier 1 policy

| Engine | Policy | Effective behavior | Rationale |
|---|---|---|---|
| **Postgres** | `wal-g delete retain FULL 2 --confirm` | Current chain + 1 prior full (each chain ≈ 7 days of deltas) → ~2 weeks of restorable history, in weekly jumps | Minimal redundancy: always one fallback full if the newest chain is bad, without hoarding a month+ of overlapping chains |
| **MySQL** | `wal-g-mysql delete retain FULL 7 --confirm` | Exactly 7 most recent daily dumps, smooth daily rolling window | No deltas to leverage — dumps are cheap/small, so a full week gives comfortable operational recovery range at negligible extra cost |

Adjust `FULL 2` for Postgres upward (e.g. `FULL 3`) only if disk headroom on tpe-dbx1 allows and a longer operational (not archival) window is wanted. Do not use these settings to satisfy any compliance/statutory retention requirement — see §5.

## 4. What gets deleted, concretely

**Postgres (`FULL 2`):** once a 3rd full backup completes, the oldest full **and its entire delta chain (up to 6 deltas)** are deleted as a single unit. The oldest available restore point jumps from "~2 weeks ago" to "~1 week ago" in one step, not gradually.

**MySQL (`FULL 7`):** once the 8th daily dump completes, the oldest single dump is deleted. The oldest available restore point moves back exactly one day, every day.

## 5. Explicit non-goals of this policy

- Does **not** preserve the inception backup.
- Does **not** meet UK Companies Act statutory retention (3–6 years).
- Is **not** the compliance/archive layer — that is Tier 2, deliberately deferred and must use a separate storage prefix/bucket untouched by this delete cron.

## 6. Implementation

1. Confirm current `WALG_DELTA_MAX_STEPS` value for Postgres (chain length assumption above assumes 6 — recheck against live config before relying on the ~weekly cadence estimate).
2. Add pruning as the final step of each nightly backup job, after the backup-push completes successfully:
   ```bash
   # Postgres
   wal-g delete retain FULL 2 --confirm

   # MySQL
   wal-g-mysql delete retain FULL 7 --confirm
   ```
3. Schedule via existing Komodo GitOps cron/Resource Sync pattern on tpe-dbx1, consistent with how other tpe-storage jobs are orchestrated.
4. Do not point this cron at any future Tier 2 archive storage prefix once that is built.

## 7. Review triggers

Revisit this policy if:
- Available disk on tpe-dbx1 changes materially.
- `WALG_DELTA_MAX_STEPS` changes (alters Postgres chain length and thus effective window).
- Tier 2 archive tier is implemented (may allow trimming Tier 1 further once long-term retention is guaranteed elsewhere).
