#!/bin/bash
# =============================================================================
# TPE Infrastructure Health Check
#
# Run from a workstation with SSH access to all three nodes:
#   bash scripts/health-check.sh
#
# Exit 0 = everything green, 1 = at least one check failed.
#
# The DNS resilience checks in section 1 exist because of the 2026-09-09
# tpe-px1-rmt1 lockout. The old version of this script only asserted that
# komodo.tpe resolved — which it always did, because the internal resolver is
# nameserver #1 and answered everything while the VPN was up. Both public
# fallbacks on that host had been dead since provisioning and nothing noticed for
# six weeks; the fault only surfaced once the VPN dropped and the node could no
# longer reach its own control server to come back.
#
# So these checks deliberately test the resolvers that are NOT being used right
# now. A failure here means "this host will be unreachable after its next VPN
# interruption", which is exactly the class of problem that must never wait for
# an outage to be discovered.
# =============================================================================

set -uo pipefail

PX1=${PX1:-89.167.82.220}
PX1RMT=${PX1RMT:-152.53.116.230}
DBX1=${DBX1:-204.168.152.247}
SSH_KEY=${SSH_KEY:-~/.ssh/id_ed25519_tpe}
CONTROL_NAME=${CONTROL_NAME:-headscale.thrillingpursuit.org}

SSH="ssh -i $SSH_KEY -o ConnectTimeout=10 -o StrictHostKeyChecking=accept-new -o BatchMode=yes"
PASS=0; FAIL=0; WARN=0

check() {
  local label=$1; shift
  if eval "$@" &>/dev/null; then
    printf '  [PASS] %s\n' "$label"; PASS=$((PASS+1))
  else
    printf '  [FAIL] %s\n' "$label"; FAIL=$((FAIL+1))
  fi
}

warn_check() {
  local label=$1; shift
  if eval "$@" &>/dev/null; then
    printf '  [PASS] %s\n' "$label"; PASS=$((PASS+1))
  else
    printf '  [WARN] %s\n' "$label"; WARN=$((WARN+1))
  fi
}

# Checks the three SERVER nodes by name, via Headscale's JSON output.
#
# Two earlier versions of this check were wrong. `nodes list | grep -c online |
# grep -q 3` broke the moment a workstation or phone was enrolled, and would also
# have passed with a server down and two personal devices up. Matching hostnames
# in the table output then failed because headscale colours the column separators
# with ANSI escapes, so `| tpe-px1 |` never matches literally. JSON is the only
# stable contract here. Note `online` is present only when true.
servers_online() {
  $SSH root@"$PX1" 'docker exec headscale headscale nodes list --output json' 2>/dev/null \
    | python3 -c '
import json, sys
try:
    nodes = json.load(sys.stdin)
except Exception as exc:
    sys.exit("could not parse headscale JSON: %s" % exc)
online = {n.get("name") for n in nodes if n.get("online")}
missing = [h for h in ("tpe-px1", "tpe-px1-rmt1", "tpe-dbx1") if h not in online]
if missing:
    sys.exit("not online: " + ", ".join(missing))
'
}

echo "=== TPE Infrastructure Health Check ==="
echo

# -----------------------------------------------------------------------------
# 1. DNS resilience — must pass WHILE THE VPN IS UP
# -----------------------------------------------------------------------------
echo "1. DNS resilience (lockout prevention)"

# Every nameserver that is not the internal VPN-only resolver must answer a real
# UDP/53 query. This is the check that would have caught the netcup block on day
# one. Uses the same prober the playbook uses, so results are directly comparable.
fallbacks_answer='
  set -e
  ok=0; bad=""
  for ns in $(awk "/^[[:space:]]*nameserver/ {print \$2}" /etc/resolv.conf); do
    case "$ns" in
      100.64.*|100.6[5-9].*|100.[7-9][0-9].*|100.1[0-2][0-9].*|127.*|::1) continue ;;
    esac
    if /usr/local/sbin/tpe-dns-probe -q "$ns" '"$CONTROL_NAME"' --require-answer --timeout 3; then
      ok=$((ok+1))
    else
      bad="$bad $ns"
    fi
  done
  [ -n "$bad" ] && { echo "dead fallback resolvers:$bad" >&2; exit 1; }
  [ "$ok" -ge 1 ] || { echo "no non-VPN nameserver in resolv.conf at all" >&2; exit 1; }
'

for host_pair in "tpe-px1:$PX1" "tpe-px1-rmt1:$PX1RMT" "tpe-dbx1:$DBX1"; do
  name=${host_pair%%:*}; ip=${host_pair##*:}
  check "$name: fallback resolvers answer UDP/53" \
    "$SSH root@$ip '$fallbacks_answer'"
  # tailscaled rewriting resolv.conf to MagicDNS silently breaks .tpe AND removes
  # every VPN-independent resolver. Observed on tpe-dbx1 on 2026-09-09.
  check "$name: resolv.conf is not MagicDNS" \
    "$SSH root@$ip '! grep -q 100.100.100.100 /etc/resolv.conf'"
  check "$name: tailscale CorpDNS is false" \
    "$SSH root@$ip 'tailscale debug prefs | grep -q \"\\\"CorpDNS\\\": false\"'"
  warn_check "$name: DNS watchdog scheduled" \
    "$SSH root@$ip 'crontab -l | grep -q tpe-dns-watchdog'"
done
echo

# -----------------------------------------------------------------------------
# 2. VPN and internal DNS resolution
# -----------------------------------------------------------------------------
echo "2. VPN and internal DNS"
check "VPN: all 3 server nodes online" servers_online
check "DNS: tpe-px1"            "$SSH root@$PX1 'dig +short komodo.tpe @127.0.0.1 | grep -q 100.64.0.1'"
check "DNS: tpe-px1-rmt1"       "$SSH root@$PX1RMT 'dig +short komodo.tpe | grep -q 100.64.0.1'"
check "DNS: tpe-dbx1"           "$SSH root@$DBX1 'dig +short komodo.tpe | grep -q 100.64.0.1'"
echo

# -----------------------------------------------------------------------------
# 3. Services
# -----------------------------------------------------------------------------
echo "3. Services"
check "Authentik health"        "$SSH root@$PX1 'curl -sf http://127.0.0.1:19000/-/health/ready/'"
check "Komodo Core HTTP 200"    "$SSH root@$PX1 'curl -sf http://127.0.0.1:9120/ -o /dev/null'"
check "Technitium DNS API"      "$SSH root@$PX1 'curl -sf http://127.0.0.1:5380/ -o /dev/null'"
check "PostgreSQL accepting conns" "$SSH root@$DBX1 'docker exec postgres pg_isready'"
check "Redis auth enforced"     "$SSH root@$DBX1 'docker exec redis redis-cli ping 2>&1 | grep -q NOAUTH'"
check "Netdata VPN reachable"   "$SSH root@$PX1 'curl -sf http://100.64.0.1:19999/api/v1/info'"
check "Public Headscale HTTPS"  "curl -sf https://$CONTROL_NAME/health"
check "nginx .tpe ingress"      "$SSH root@$PX1 'curl -sk https://komodo.tpe/ -o /dev/null'"
check "TPE Agent healthy"       "$SSH root@$PX1RMT 'docker ps --filter name=tpe-agent --format {{.Status}} | grep -q healthy'"

# The ingress check above only ever exercised komodo.tpe, which nginx serves on
# tpe-px1. Every .tpe vhost proxying to a service on tpe-px1-rmt1 went untested,
# and several were returning 502 unnoticed.
#
# "Answered" means nginx reached its upstream and got an HTTP response. 401/403/404
# all count — the service is alive and simply declined this unauthenticated GET.
# 502/503/504 mean the upstream is down. 000 means curl got no HTTP response at
# all (DNS, TLS or connection failure), which must NOT be treated as a pass —
# checking only for "not 502" silently passes on a total failure.
ingress_answered() {
  local vhost=$1 code
  code=$($SSH root@"$PX1" "curl -sk -o /dev/null -w '%{http_code}' --max-time 8 https://$vhost.tpe/" 2>/dev/null)
  case "$code" in
    000|""|502|503|504) echo "$vhost.tpe -> ${code:-no response}" >&2; return 1 ;;
    *) return 0 ;;
  esac
}
for vhost in apisix airflow superset camel schema-registry netdata kafka; do
  check "ingress $vhost.tpe answers" "ingress_answered $vhost"
done

# tpe-agent.tpe gets its own check, because a status code is not enough to identify it.
# Its vhost pointed at 127.0.0.1:8082 for six weeks after tpe-mautic took that port, so
# the loop above recorded a PASS (302 -> /s/dashboard) for a container that did not exist
# at all — the tpe-agent image had been pruned and Ansible's build sentinel made it skip
# rebuilding. A code-only check cannot tell "the agent answered" from "something else
# answered on the port the agent used to have", so assert on the body: the agent exposes
# Spring Boot's health endpoint and nothing else over HTTP.
agent_is_really_the_agent() {
  $SSH root@"$PX1" "curl -sk --max-time 8 https://tpe-agent.tpe/actuator/health" 2>/dev/null \
    | grep -q '"status":"UP"'
}
check "ingress tpe-agent.tpe is the agent (not whoever owns its port)" agent_is_really_the_agent
echo

# -----------------------------------------------------------------------------
# 4. Security tooling
# -----------------------------------------------------------------------------
echo "4. Security tooling"
check "CrowdSec: tpe-px1"       "$SSH root@$PX1 'cscli version'"
check "CrowdSec: tpe-px1-rmt1"  "$SSH root@$PX1RMT 'cscli version'"
check "CrowdSec: tpe-dbx1"      "$SSH root@$DBX1 'cscli version'"
echo

echo "Results: $PASS passed, $FAIL failed, $WARN warnings"
if [ "$FAIL" -eq 0 ]; then
  exit 0
fi

cat <<EOF

Every check in this script exists because something broke. Look the failing check
up in INCIDENT_LOG.md at the repo root before diagnosing from scratch — it maps
symptoms and error strings to the incident that produced them.

A [FAIL] in section 1 means a host is one VPN interruption away from being
unreachable on its VPN IP. Triage on the affected host:

  /usr/local/sbin/tpe-dns-detect --verbose        # what resolvers exist here
  /usr/local/sbin/tpe-dns-probe <ip> $CONTROL_NAME  # does one actually answer
  /usr/local/sbin/tpe-dns-watchdog                # repair now, verbosely

Then re-run the dns_client role to make the fix permanent:
  cd ansible && ansible-playbook playbooks/<host>.yml --tags dns_client
EOF
exit 1
