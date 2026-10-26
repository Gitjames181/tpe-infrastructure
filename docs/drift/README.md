# Drift tracking contract

This directory records configuration drift between what the Ansible repo says a
host should look like (the "intended" state) and what the host actually looks
like today (the "actual" state). Every applied correction is recorded here, by
host and by role, with the commit SHA that produced it and the verification run
after it landed.

The contract exists because the ops split in `CONSTITUTION.md` is strict and
easy to blur in a hurry: OS, SSH, firewall, Docker, networking, DNS, storage,
database service config, and core platform services belong in `ansible/roles/*`
and `ansible/inventory/*`; application code, compose files, mu-plugins and
Laravel source belong in the application repos. Drift that this directory
tracks is strictly the first category. Anything in the second category belongs
in its own application repo's history and is out of scope here.

## The three states

### Intended — what the repo says

The authoritative sources are, in this order of precedence:

1. `ansible/roles/*/templates/*` — the file contents that will land on hosts.
2. `ansible/roles/*/tasks/*.yml` — the actions the role performs.
3. `ansible/roles/*/defaults/main.yml` and `ansible/vars/*.yml` — variables
   templates and tasks consume.
4. `ansible/inventory/hosts.yml` and `ansible/inventory/host_vars/*.yml` —
   per-host overrides.
5. `ansible/playbooks/*.yml` — role composition per host.

`docs/drift/intended.md` is an index into the above. It is not a parallel copy;
it points at the real files. Treat the Ansible repo itself as the specification.

### Actual — what the host looks like today

`scripts/drift-check.sh` runs the host's playbook under `--check --diff`,
scoped by role/tag, with secret-bearing output redacted, and writes a
timestamped report to `docs/drift/actual-${host}-${YYYYMMDDTHHMMSSZ}.md`.
A non-empty diff means drift exists. A clean report (and exit 0) means the
host matches the repo under the scope checked.

**Check-mode limitations.** `--check` is informative but not complete:

- **Unsupported modules skip silently.** Some tasks (and most handlers) do
  not implement check mode and are reported as skipped rather than diffed.
  You will not see what they would do.
- **`check_mode: false` tasks still execute.** Tasks explicitly marked
  `check_mode: false` run during a check — usually fact-gathering shells. They
  do not mutate the host, but they produce side-effects the check author
  should know about.
- **Dependent reads of unpopulated facts.** Roles that gather facts via
  external tools inside a `check_mode: false` task may still not populate
  variables that later tasks read, and the later tasks then skip or diff
  against empty strings. The resulting diff can be misleading.

Mitigation: always run twice. First `drift-check.sh --host X --tags Y`, then
when the lead applies, `drift-apply.sh --host X --tags Y`, which captures the
real `--diff` output. Compare the two reports. If the apply diff contains
anything the check did not predict, record it under
`docs/drift/applied/*.md` as a check-mode gap.

### Applied — what we changed and when

`scripts/drift-apply.sh` writes to `docs/drift/applied/${timestamp}-${host}-${scope}.md`
on every real-apply run. Each file carries:

- infrastructure repo HEAD SHA at apply time
- hosts touched
- scope (tags/role/limit)
- start / end UTC timestamps
- redacted apply output (last ~30 lines)
- verification command run after apply and its exit status

The applied log is append-only. Treat it as the audit trail: if a host
behaves surprisingly, these files tell you what changed, when, and against
which repo revision.

## Boundary

This drift tracker covers infrastructure-owned surfaces only. Specifically:

- MySQL / Postgres / Redis service configuration (`ansible/roles/{mysql,postgres,redis}`)
- Docker engine, UFW, fail2ban, CrowdSec, Netdata, Technitium DNS,
  Authentik, Headscale, Tailscale (every `ansible/roles/*`)
- `/etc/*` on managed hosts via templates
- Playbook topology (which role runs on which host)

It does **not** cover:

- WordPress mu-plugin code (lives in `backends/`)
- Laravel / woointegration source (lives in `applications/woointegration/`)
- Storefront code (lives in `applications/tpe-design/`)
- Compose files that ship application services (live in their application
  repos; infra Compose for data-plane services like MySQL at `/opt/*/compose.yml`
  on the host is in-scope, and the compose template is in `ansible/roles/*/templates/`)

See `CONSTITUTION.md` for the authoritative version of this boundary.

## Workflow

1. Observe or suspect drift.
2. Run `make drift-check ARGS="--host tpe-dbx1 --tags mysql"` (or the
   equivalent script invocation directly).
3. Read `docs/drift/actual-${host}-*.md`. Decide whether the drift should be
   corrected forward (change the host to match the repo) or corrected
   backward (change the repo to match the host, because the host is right
   and the repo is wrong). The decision belongs to the human reviewing the
   report. Record it in the report before applying.
4. Commit any repo-side correction first.
5. Lead integrator runs `make drift-apply ARGS="..."` with the same scope.
6. The apply writes `docs/drift/applied/*.md`. Commit it.

## Why not just `ansible-playbook --check` ad-hoc?

Because:

- The redacted output is the record. `--check` to stdout is lost the moment
  the terminal scrolls.
- Scope matters. A whole-playbook check is noisy; scoped-by-role checks are
  the unit of review.
- The applied log is the audit trail the next on-call needs when they wake
  up to a surprise.
- Secrets must not land in a repo file. The scripts enforce redaction; a
  bare `ansible-playbook` run does not.

## Scripts

- `scripts/drift-check.sh --host <inventory-name> [--tags a,b] [--limit role]`
- `scripts/drift-apply.sh --host <inventory-name> [--tags a,b] [--limit role]`

The apply script refuses to run without a matching check report from within
the last 30 minutes. This is deliberate: no apply without a reviewed check.
