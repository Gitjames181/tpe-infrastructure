# Baselines

Target operating parameters and their rationale for TPE infrastructure — the "what
good looks like" reference for resource usage, configuration, and expected footprints.

A baseline is not an incident and not a runbook. Incidents (root cause + recovery of a
specific fault) live in [`INCIDENT_LOG.md`](../INCIDENT_LOG.md); operational procedures
live alongside their roles. A baseline records the **steady-state numbers a component
should hold** and the settings that bound it, so drift is obvious and "is this normal?"
has a written answer.

| Baseline | Scope |
|---|---|
| [`postgres-wal-and-archiving.md`](./postgres-wal-and-archiving.md) | tpe-dbx1 Postgres WAL footprint bounds and archiving invariant |
