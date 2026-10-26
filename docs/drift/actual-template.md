# Drift finding — <host> / <role or scope>

<!--
Template for a drift report written by `scripts/drift-check.sh`.
The script fills in Metadata and Diff automatically. The human reviewer
fills in "Interpretation" and "Action proposed" before applying anything.

The applied log in docs/drift/applied/ then records what actually happened.
-->

## Metadata

- **Host (inventory name):** `tpe-dbx1`
- **Scope (tags / limit):** `--tags mysql`
- **Playbook invoked:** `ansible/playbooks/tpe-dbx1.yml`
- **Repo HEAD at check time:** `<SHA>`
- **Checked at (UTC):** `<YYYY-MM-DDTHH:MM:SSZ>`
- **Operator:** `<initials or handle>`
- **Secret redaction applied:** yes (vault.yml keys + password/token/secret/apikey/bearer/private-key patterns)

## Summary

- Tasks that would change: `<n>`
- Tasks skipped (unsupported in check-mode): `<n>`
- Tasks marked `check_mode: false` that ran: `<n>`
- Handlers that would fire: `<list>`

## Diff (secrets redacted)

```diff
<--- paste the --diff output here, after redaction. Any line containing
     anything that even looks like a credential must be replaced with
     `# REDACTED` before this file is committed. If the file was written
     by scripts/drift-check.sh, redaction has already happened; do not
     disable it. -->
```

## Check-mode gaps worth noting

<!--
Call out specifically:
- Any tasks reported as "skipped" that would normally run.
- Any role whose first task gathers facts via a shell/command and whose
  later tasks depend on those facts — because that chain is unreliable
  in check mode.
- Any handler that would normally restart a service — those are not
  rehearsed by --check.
-->

## Interpretation

<!--
Explain, in human terms, what the diff is really saying. The question to
answer is: *is the host wrong or is the repo wrong?*
- If the host is wrong: the repo stays, we apply forward.
- If the repo is wrong: we commit a repo-side fix FIRST, re-run drift-check,
  then apply once the diff is empty or expected.
Record which it is.
-->

## Action proposed

<!--
One of:
- "Apply forward: `make drift-apply ARGS='--host X --tags Y'`"
- "Repo correction first: PR with ..., then re-check"
- "No action: diff is expected (document why)"
- "Escalate: diff touches surface outside this agent's allowlist"
-->

## Appendix — raw check invocation

```
<the exact command drift-check.sh ran>
```
