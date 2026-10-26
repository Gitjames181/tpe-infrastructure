#!/usr/bin/env bash
# =============================================================================
# drift-check.sh — rehearse a scoped Ansible run against a live host and record
# what would change, with secrets redacted.
#
# Usage:
#   scripts/drift-check.sh --host <inventory-name> [--tags a,b] [--limit role]
#
# Behaviour:
#   * Finds the matching per-host playbook under ansible/playbooks/.
#   * Invokes ansible-playbook --check --diff, scoped by --tags / --limit.
#   * Redacts anything that looks like a secret (vault.yml variable names,
#     plus a pattern list for password/token/key/bearer in YAML and env shapes).
#   * Writes the redacted report to docs/drift/actual-${host}-${UTC}.md.
#   * Exits 0 if no change would be made, non-zero if drift exists.
#   * Prints the first 20 lines of the written report to stdout.
#
# This script never applies changes. For applying, see scripts/drift-apply.sh.
# =============================================================================

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"

usage() {
  cat >&2 <<EOF
Usage: $0 --host <inventory-name> [--tags a,b] [--limit role]

Required:
  --host NAME       Inventory host name (e.g. tpe-dbx1, tpe-px1, tpe-px1-rmt1).

Optional:
  --tags LIST       Comma-separated Ansible tags to scope the check.
  --limit PATTERN   Ansible --limit value (host, group, or pattern).
  -h | --help       This help.
EOF
  exit 2
}

HOST=""
TAGS=""
LIMIT=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --host)  HOST="${2:-}"; shift 2 ;;
    --tags)  TAGS="${2:-}"; shift 2 ;;
    --limit) LIMIT="${2:-}"; shift 2 ;;
    -h|--help) usage ;;
    *) echo "Unknown argument: $1" >&2; usage ;;
  esac
done

[[ -z "$HOST" ]] && usage

PLAYBOOK="ansible/playbooks/${HOST}.yml"
if [[ ! -f "$PLAYBOOK" ]]; then
  echo "No per-host playbook at $PLAYBOOK" >&2
  echo "Available:" >&2
  ls ansible/playbooks/*.yml >&2
  exit 2
fi

# ---------------------------------------------------------------------------
# Resolve vault / SOPS secret delivery mechanism from ansible.cfg + env.
# This repo encrypts vars/vault.yml via SOPS (community.sops) using Age; the
# key path is in ansible.cfg under [community.sops] and also honoured via
# SOPS_AGE_KEY_FILE. We require the key to be readable; if it isn't, we
# stop early rather than produce a check that silently diffs against
# un-decrypted content.
# ---------------------------------------------------------------------------
AGE_KEY_FROM_CFG=""
if [[ -f ansible/ansible.cfg ]]; then
  AGE_KEY_FROM_CFG="$(awk -F= '/^age_keyfile/ { gsub(/[[:space:]]/,"",$2); print $2 }' ansible/ansible.cfg | head -1)"
fi
AGE_KEY_FILE="${SOPS_AGE_KEY_FILE:-${AGE_KEY_FROM_CFG/#\~/$HOME}}"
if [[ -z "$AGE_KEY_FILE" || ! -r "$AGE_KEY_FILE" ]]; then
  echo "ERROR: Age key for SOPS not readable at '$AGE_KEY_FILE'." >&2
  echo "Set SOPS_AGE_KEY_FILE or ensure ~/.age/tpe.key exists." >&2
  echo "drift-check requires vault password + SOPS; aborting until lead integrator supplies." >&2
  exit 3
fi
export SOPS_AGE_KEY_FILE="$AGE_KEY_FILE"

# ---------------------------------------------------------------------------
# Build the vault variable name set we'll scrub out of diff output.
# We cannot read the plaintext vault; we parse the SOPS-encrypted YAML for
# top-level mapping keys (lines matching `^[a-zA-Z_][a-zA-Z0-9_]*:` outside
# the sops: footer). Those are the variable NAMES we must never emit values
# for in a report.
# ---------------------------------------------------------------------------
VAULT_FILE="ansible/vars/vault.yml"
VAULT_KEYS=""
if [[ -f "$VAULT_FILE" ]]; then
  VAULT_KEYS="$(awk '
    /^sops:/ { in_sops=1 }
    !in_sops && /^[A-Za-z_][A-Za-z0-9_]*:/ {
      split($1, a, ":"); print a[1]
    }
  ' "$VAULT_FILE" | sort -u | tr "\n" "|" | sed "s/|$//")"
fi

# ---------------------------------------------------------------------------
# Redaction filter. Applies to raw ansible --diff output.
# Patterns (case-insensitive) that match a sensitive line are replaced
# wholesale with `# REDACTED` so the key name itself doesn't leak context.
# Also redacts bash-env shapes (FOO_PASSWORD=...).
# ---------------------------------------------------------------------------
redact() {
  local vault_pattern="${VAULT_KEYS:-__none__}"
  LC_ALL=C sed -E \
    -e "s/^([+-])[[:space:]]*(${vault_pattern})[[:space:]]*:.*/\\1  # REDACTED (vault key: \\2)/I" \
    -e "s/^([+-])[[:space:]]*([A-Za-z_][A-Za-z0-9_-]*)[[:space:]]*:[[:space:]]*(.*(password|secret|token|api[_-]?key|bearer|private[_-]?key).*)/\\1  # REDACTED (matched secret-pattern on key \\2)/I" \
    -e "s/^([+-])[[:space:]]*([A-Za-z_][A-Za-z0-9_-]*(password|secret|token|api[_-]?key|bearer|private[_-]?key)[A-Za-z0-9_-]*)[[:space:]]*:.*/\\1  # REDACTED (secret-shaped key \\2)/I" \
    -e "s/^([+-])?[[:space:]]*([A-Za-z_][A-Za-z0-9_]*(PASSWORD|SECRET|TOKEN|API_?KEY|BEARER|PRIVATE_?KEY)[A-Za-z0-9_]*)=.*/\\1  # REDACTED (env secret \\2)/" \
    -e "s/(-----BEGIN [A-Z ]*PRIVATE KEY-----).*(-----END [A-Z ]*PRIVATE KEY-----)/# REDACTED (private key material)/I"
}

TS="$(date -u +%Y%m%dT%H%M%SZ)"
REPORT="docs/drift/actual-${HOST}-${TS}.md"
mkdir -p docs/drift

# ---------------------------------------------------------------------------
# Compose and run ansible-playbook. Capture both stdout and stderr; redact.
# ---------------------------------------------------------------------------
CMD=(ansible-playbook "../${PLAYBOOK}" --check --diff)
[[ -n "$TAGS"  ]] && CMD+=(--tags "$TAGS")
[[ -n "$LIMIT" ]] && CMD+=(--limit "$LIMIT")

HEAD_SHA="$(git rev-parse HEAD 2>/dev/null || echo 'unknown')"

echo "drift-check: host=$HOST tags='${TAGS:-}' limit='${LIMIT:-}'" >&2
echo "drift-check: HEAD=$HEAD_SHA" >&2
echo "drift-check: running ${CMD[*]}" >&2

RAW_LOG="$(mktemp -t drift-check.XXXXXX)"
trap 'rm -f "$RAW_LOG"' EXIT

set +e
( cd ansible && "${CMD[@]}" ) >"$RAW_LOG" 2>&1
ANSIBLE_RC=$?
set -e

REDACTED_LOG="$(mktemp -t drift-check-redacted.XXXXXX)"
redact <"$RAW_LOG" >"$REDACTED_LOG"
trap 'rm -f "$RAW_LOG" "$REDACTED_LOG"' EXIT

# ---------------------------------------------------------------------------
# Summarise. Ansible's PLAY RECAP is the canonical "did anything change" line.
#   changed=0 and failed=0  ⇒ no drift.
#   changed>0               ⇒ drift exists.
#   failed>0                ⇒ check could not complete; treat as drift unknown.
# ---------------------------------------------------------------------------
RECAP="$(grep -E '^\S+\s*:\s*ok=' "$REDACTED_LOG" || true)"
CHANGED_TOTAL="$(echo "$RECAP" | awk 'match($0,/changed=[0-9]+/) { s=substr($0,RSTART+8,RLENGTH-8); gsub(/[^0-9]/,"",s); sum+=s } END{print sum+0}')"
FAILED_TOTAL="$(echo "$RECAP" | awk 'match($0,/failed=[0-9]+/)  { s=substr($0,RSTART+7,RLENGTH-7); gsub(/[^0-9]/,"",s); sum+=s } END{print sum+0}')"
UNREACHABLE_TOTAL="$(echo "$RECAP" | awk 'match($0,/unreachable=[0-9]+/) { s=substr($0,RSTART+12,RLENGTH-12); gsub(/[^0-9]/,"",s); sum+=s } END{print sum+0}')"

if   [[ $ANSIBLE_RC -ne 0 ]]; then STATUS="ERROR (ansible rc=$ANSIBLE_RC)"
elif [[ $FAILED_TOTAL -gt 0 || $UNREACHABLE_TOTAL -gt 0 ]]; then STATUS="ERROR (failed=$FAILED_TOTAL unreachable=$UNREACHABLE_TOTAL)"
elif [[ $CHANGED_TOTAL -gt 0 ]]; then STATUS="DRIFT (changed=$CHANGED_TOTAL)"
else STATUS="CLEAN"
fi

{
  echo "# Drift finding — ${HOST} / ${TAGS:-full-play} / ${LIMIT:-no-limit}"
  echo
  echo "## Metadata"
  echo
  echo "- Host (inventory name): \`${HOST}\`"
  echo "- Scope (tags): \`${TAGS:-<all>}\`"
  echo "- Scope (limit): \`${LIMIT:-<none>}\`"
  echo "- Playbook invoked: \`${PLAYBOOK}\`"
  echo "- Repo HEAD at check time: \`${HEAD_SHA}\`"
  echo "- Checked at (UTC): \`${TS}\`"
  echo "- Status: **${STATUS}**"
  echo "- Secret redaction applied: yes (vault.yml top-level keys + password/token/secret/api_key/bearer/private_key patterns + env-shape secrets)"
  echo
  echo "## Summary (PLAY RECAP)"
  echo
  echo '```'
  echo "${RECAP:-<no PLAY RECAP captured>}"
  echo '```'
  echo
  echo "## Check-mode caveats"
  echo
  echo "- Tasks that do not implement check mode are shown as skipped; the"
  echo "  real \`--diff\` on apply may reveal changes this report missed."
  echo "- Tasks marked \`check_mode: false\` still execute during a check."
  echo "- Facts gathered in \`check_mode: false\` tasks may still be empty for"
  echo "  dependents and lead to misleading diffs."
  echo "- Compare this report to the one \`drift-apply.sh\` writes under"
  echo "  \`docs/drift/applied/\` after a real apply."
  echo
  echo "## Diff (secrets redacted)"
  echo
  echo '```diff'
  cat "$REDACTED_LOG"
  echo '```'
  echo
  echo "## Interpretation"
  echo
  echo "<!-- TODO (human reviewer): is the host wrong, or is the repo wrong? -->"
  echo
  echo "## Action proposed"
  echo
  echo "<!-- TODO (human reviewer): apply-forward / repo-fix-first / no-action / escalate -->"
  echo
  echo "## Appendix — raw check invocation"
  echo
  echo '```'
  echo "(cd ansible && ${CMD[*]})"
  echo '```'
} > "$REPORT"

echo "drift-check: report written to $REPORT (status: $STATUS)" >&2
echo "----- first 20 lines of $REPORT -----" >&2
head -20 "$REPORT" >&2
echo "-------------------------------------" >&2

# Exit 0 only if clean. Non-zero on drift so CI/humans know.
case "$STATUS" in
  CLEAN) exit 0 ;;
  DRIFT*) exit 10 ;;
  *) exit 11 ;;
esac
