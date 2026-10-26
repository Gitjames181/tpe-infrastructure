#!/usr/bin/env bash
# =============================================================================
# drift-apply.sh — apply a scoped Ansible run against a live host after a
# human-reviewed check report exists, and record the result into
# docs/drift/applied/.
#
# Usage:
#   scripts/drift-apply.sh --host <inventory-name> [--tags a,b] [--limit role]
#                          [--verify "cmd to run on host"]
#
# Behaviour:
#   * REFUSES to run without a matching docs/drift/actual-${host}-*.md
#     written in the last 30 minutes. Check-first is enforced.
#   * Runs ansible-playbook --diff (no --check), scoped by --tags / --limit.
#   * Captures start/end UTC timestamps and output.
#   * On success, appends docs/drift/applied/${TS}-${host}-${scope}.md with
#     HEAD SHA, hosts, scope, timings, redacted tail of output, and the
#     verification command's result.
#   * On failure, appends the same file with STATUS: FAILED and a
#     rollback hint.
#
# This script is for the lead integrator. It assumes you've reviewed the
# matching drift-check report and intend to apply.
# =============================================================================

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"

usage() {
  cat >&2 <<EOF
Usage: $0 --host <inventory-name> [--tags a,b] [--limit role] [--verify "cmd"]

Required:
  --host NAME       Inventory host name (e.g. tpe-dbx1).

Optional:
  --tags LIST       Comma-separated Ansible tags (match the preceding check).
  --limit PATTERN   Ansible --limit value.
  --verify CMD      Shell command executed over SSH to the host after apply.
                    Default: 'uptime'. Non-zero exit records as FAILED verify.
  -h | --help       This help.
EOF
  exit 2
}

HOST=""
TAGS=""
LIMIT=""
VERIFY="uptime"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --host)   HOST="${2:-}"; shift 2 ;;
    --tags)   TAGS="${2:-}"; shift 2 ;;
    --limit)  LIMIT="${2:-}"; shift 2 ;;
    --verify) VERIFY="${2:-}"; shift 2 ;;
    -h|--help) usage ;;
    *) echo "Unknown argument: $1" >&2; usage ;;
  esac
done

[[ -z "$HOST" ]] && usage

PLAYBOOK="ansible/playbooks/${HOST}.yml"
[[ -f "$PLAYBOOK" ]] || { echo "No per-host playbook at $PLAYBOOK" >&2; exit 2; }

# ---------------------------------------------------------------------------
# Enforce "check-first": a drift-check report for this host must exist and
# be <= 30 minutes old. Scope (tags/limit) is not checked for equality — the
# human reviewer is responsible for that — but we require the report to be
# recent so blind re-applies without review are blocked.
# ---------------------------------------------------------------------------
NOW_EPOCH="$(date -u +%s)"
STALE_SECONDS=1800   # 30 minutes

MATCH="$(ls -1t docs/drift/actual-${HOST}-*.md 2>/dev/null | head -1 || true)"
if [[ -z "$MATCH" ]]; then
  echo "REFUSING: no docs/drift/actual-${HOST}-*.md report found." >&2
  echo "Run scripts/drift-check.sh --host ${HOST} first and have a human review it." >&2
  exit 3
fi
MATCH_TS="$(basename "$MATCH" | sed -E "s/^actual-${HOST}-([0-9TZ]+)\.md$/\\1/")"
MATCH_EPOCH="$(date -ju -f "%Y%m%dT%H%M%SZ" "$MATCH_TS" +%s 2>/dev/null || \
               date -u -d "${MATCH_TS:0:4}-${MATCH_TS:4:2}-${MATCH_TS:6:2}T${MATCH_TS:9:2}:${MATCH_TS:11:2}:${MATCH_TS:13:2}Z" +%s 2>/dev/null || echo 0)"
if [[ $MATCH_EPOCH -eq 0 ]]; then
  echo "REFUSING: could not parse timestamp from $MATCH" >&2
  exit 3
fi
AGE=$(( NOW_EPOCH - MATCH_EPOCH ))
if (( AGE > STALE_SECONDS )); then
  echo "REFUSING: most recent drift-check report $MATCH is $((AGE/60)) minutes old." >&2
  echo "Re-run scripts/drift-check.sh --host ${HOST} within the last 30 minutes before applying." >&2
  exit 3
fi

echo "drift-apply: using recent check report $MATCH (${AGE}s old)" >&2

# ---------------------------------------------------------------------------
# SOPS/vault pre-flight (same as drift-check).
# ---------------------------------------------------------------------------
AGE_KEY_FROM_CFG=""
if [[ -f ansible/ansible.cfg ]]; then
  AGE_KEY_FROM_CFG="$(awk -F= '/^age_keyfile/ { gsub(/[[:space:]]/,"",$2); print $2 }' ansible/ansible.cfg | head -1)"
fi
AGE_KEY_FILE="${SOPS_AGE_KEY_FILE:-${AGE_KEY_FROM_CFG/#\~/$HOME}}"
if [[ -z "$AGE_KEY_FILE" || ! -r "$AGE_KEY_FILE" ]]; then
  echo "ERROR: Age key for SOPS not readable at '$AGE_KEY_FILE'." >&2
  exit 4
fi
export SOPS_AGE_KEY_FILE="$AGE_KEY_FILE"

# ---------------------------------------------------------------------------
# Build vault-key list for redaction of apply output.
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

redact() {
  local vault_pattern="${VAULT_KEYS:-__none__}"
  LC_ALL=C sed -E \
    -e "s/^([+-])[[:space:]]*(${vault_pattern})[[:space:]]*:.*/\\1  # REDACTED (vault key: \\2)/I" \
    -e "s/^([+-])[[:space:]]*([A-Za-z_][A-Za-z0-9_-]*)[[:space:]]*:[[:space:]]*(.*(password|secret|token|api[_-]?key|bearer|private[_-]?key).*)/\\1  # REDACTED (matched secret-pattern on key \\2)/I" \
    -e "s/^([+-])[[:space:]]*([A-Za-z_][A-Za-z0-9_-]*(password|secret|token|api[_-]?key|bearer|private[_-]?key)[A-Za-z0-9_-]*)[[:space:]]*:.*/\\1  # REDACTED (secret-shaped key \\2)/I" \
    -e "s/^([+-])?[[:space:]]*([A-Za-z_][A-Za-z0-9_]*(PASSWORD|SECRET|TOKEN|API_?KEY|BEARER|PRIVATE_?KEY)[A-Za-z0-9_]*)=.*/\\1  # REDACTED (env secret \\2)/" \
    -e "s/(-----BEGIN [A-Z ]*PRIVATE KEY-----).*(-----END [A-Z ]*PRIVATE KEY-----)/# REDACTED (private key material)/I"
}

# ---------------------------------------------------------------------------
# Compose & run.
# ---------------------------------------------------------------------------
CMD=(ansible-playbook "../${PLAYBOOK}" --diff)
[[ -n "$TAGS"  ]] && CMD+=(--tags "$TAGS")
[[ -n "$LIMIT" ]] && CMD+=(--limit "$LIMIT")

HEAD_SHA="$(git rev-parse HEAD 2>/dev/null || echo 'unknown')"
START_TS="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
START_EPOCH="$(date -u +%s)"

SCOPE_SLUG="$(echo "${TAGS:-fullplay}" | tr ',' '-' | tr -cd '[:alnum:]-')"
TS_FILE="$(date -u +%Y%m%dT%H%M%SZ)"
APPLIED="docs/drift/applied/${TS_FILE}-${HOST}-${SCOPE_SLUG}.md"
mkdir -p docs/drift/applied

RAW_LOG="$(mktemp -t drift-apply.XXXXXX)"
trap 'rm -f "$RAW_LOG"' EXIT

echo "drift-apply: running ${CMD[*]}" >&2
set +e
( cd ansible && "${CMD[@]}" ) >"$RAW_LOG" 2>&1
ANSIBLE_RC=$?
set -e

END_TS="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
END_EPOCH="$(date -u +%s)"
DURATION=$(( END_EPOCH - START_EPOCH ))

REDACTED_LOG="$(mktemp -t drift-apply-redacted.XXXXXX)"
redact <"$RAW_LOG" >"$REDACTED_LOG"
trap 'rm -f "$RAW_LOG" "$REDACTED_LOG"' EXIT

RECAP="$(grep -E '^\S+\s*:\s*ok=' "$REDACTED_LOG" || true)"
FAILED_TOTAL="$(echo "$RECAP" | awk 'match($0,/failed=[0-9]+/) { s=substr($0,RSTART+7,RLENGTH-7); gsub(/[^0-9]/,"",s); sum+=s } END{print sum+0}')"
UNREACHABLE_TOTAL="$(echo "$RECAP" | awk 'match($0,/unreachable=[0-9]+/) { s=substr($0,RSTART+12,RLENGTH-12); gsub(/[^0-9]/,"",s); sum+=s } END{print sum+0}')"

if [[ $ANSIBLE_RC -eq 0 && $FAILED_TOTAL -eq 0 && $UNREACHABLE_TOTAL -eq 0 ]]; then
  APPLY_STATUS="SUCCESS"
else
  APPLY_STATUS="FAILED (ansible rc=${ANSIBLE_RC} failed=${FAILED_TOTAL} unreachable=${UNREACHABLE_TOTAL})"
fi

# ---------------------------------------------------------------------------
# Verification. Ansible inventory names are also host aliases in SSH config
# for this estate; if not, this will fail cleanly and get recorded as FAILED.
# ---------------------------------------------------------------------------
VERIFY_OUT="$(mktemp -t drift-verify.XXXXXX)"
trap 'rm -f "$RAW_LOG" "$REDACTED_LOG" "$VERIFY_OUT"' EXIT

set +e
ssh -i "${HOME}/.ssh/id_ed25519_tpe" -o ConnectTimeout=10 -o BatchMode=yes "${HOST}" "$VERIFY" >"$VERIFY_OUT" 2>&1
VERIFY_RC=$?
set -e
if [[ $VERIFY_RC -eq 0 ]]; then VERIFY_STATUS="PASS"; else VERIFY_STATUS="FAIL (rc=$VERIFY_RC)"; fi

# ---------------------------------------------------------------------------
# Write applied record.
# ---------------------------------------------------------------------------
{
  echo "# Applied — ${HOST} / ${TAGS:-full-play} / ${LIMIT:-no-limit}"
  echo
  echo "- Infrastructure HEAD at apply: \`${HEAD_SHA}\`"
  echo "- Host (inventory name): \`${HOST}\`"
  echo "- Scope (tags): \`${TAGS:-<all>}\`"
  echo "- Scope (limit): \`${LIMIT:-<none>}\`"
  echo "- Playbook invoked: \`${PLAYBOOK}\`"
  echo "- Start (UTC): \`${START_TS}\`"
  echo "- End   (UTC): \`${END_TS}\`"
  echo "- Duration: \`${DURATION}s\`"
  echo "- Apply status: **${APPLY_STATUS}**"
  echo "- Check report consumed: \`${MATCH}\`"
  echo
  echo "## PLAY RECAP"
  echo
  echo '```'
  echo "${RECAP:-<no PLAY RECAP>}"
  echo '```'
  echo
  echo "## Apply output — last 30 lines (secrets redacted)"
  echo
  echo '```'
  tail -30 "$REDACTED_LOG"
  echo '```'
  echo
  echo "## Verification"
  echo
  echo "- Command: \`ssh ${HOST} '${VERIFY}'\`"
  echo "- Status: **${VERIFY_STATUS}**"
  echo
  echo '```'
  cat "$VERIFY_OUT"
  echo '```'
  if [[ "$APPLY_STATUS" != "SUCCESS" ]]; then
    echo
    echo "## Rollback suggestion"
    echo
    echo "- Inspect full redacted output in this file and the original check report (\`${MATCH}\`)."
    echo "- If a template was deployed and a service is unhealthy, revert the template"
    echo "  commit (${HEAD_SHA}) with \`git revert ${HEAD_SHA}\` and re-run"
    echo "  \`scripts/drift-check.sh --host ${HOST} --tags ${TAGS:-<original>}\` then"
    echo "  \`scripts/drift-apply.sh --host ${HOST} --tags ${TAGS:-<original>}\`."
    echo "- If the failure is mid-role, individual handlers may not have run; verify"
    echo "  service state on the host before re-applying."
  fi
} > "$APPLIED"

echo "drift-apply: record written to $APPLIED (apply: $APPLY_STATUS, verify: $VERIFY_STATUS)" >&2

if [[ "$APPLY_STATUS" == "SUCCESS" && "$VERIFY_STATUS" == "PASS" ]]; then
  exit 0
else
  exit 20
fi
