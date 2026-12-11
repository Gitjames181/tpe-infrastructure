#!/usr/bin/env bash
# s6-rc oneshot: wait for tailscaled to reach BackendState=Running.
# On a fresh volume the daemon starts unauthenticated; Ansible completes
# `tailscale up --authkey=...` and this poll succeeds.  On reattach the
# daemon re-auths from persisted state automatically and this becomes a
# near-instant check.
set -euo pipefail

TIMEOUT=${TPE_AI_TAILSCALED_UP_TIMEOUT:-600}
INTERVAL=2
DEADLINE=$(( $(date +%s) + TIMEOUT ))
STATE_RUN_DIR=/run/tpe-ai
install -d -m 0755 "$STATE_RUN_DIR"

log() { printf '[tailscaled-up] %s\n' "$*" >&2; }

while :; do
  now=$(date +%s)
  if [ "$now" -ge "$DEADLINE" ]; then
    log "timeout waiting for tailscaled to reach BackendState=Running after ${TIMEOUT}s"
    tailscale status --json >&2 || true
    exit 1
  fi
  if status=$(tailscale status --json 2>/dev/null); then
    state=$(printf '%s' "$status" | jq -r '.BackendState // ""')
    ips=$(printf '%s' "$status" | jq -r '.Self.TailscaleIPs // [] | .[]' | grep -E '^100\.' || true)
    if [ "$state" = "Running" ] && [ -n "$ips" ]; then
      ipv4=$(printf '%s\n' "$ips" | head -n 1)
      printf '%s\n' "$ipv4" > "$STATE_RUN_DIR/vpn_ip"
      log "backend=Running ip=$ipv4"
      exit 0
    fi
    log "waiting (state=${state:-unknown})"
  else
    log "tailscaled socket not yet accepting status queries"
  fi
  sleep "$INTERVAL"
done
