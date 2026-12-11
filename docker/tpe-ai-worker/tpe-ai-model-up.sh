#!/usr/bin/env bash
# s6-rc oneshot: run bootstrap.py once per model-chain activation.
#
# This script is activated only after Ansible runs `s6-rc -u change
# model-chain`, which it does only after proving private connectivity and
# emitting /etc/tpe-ai/worker.json.  If either precondition is missing, we
# fail immediately so the bundle stops before llama-server is released.
set -euo pipefail

log() { printf '[tpe-ai-model] %s\n' "$*" >&2; }

for required in /etc/tpe-ai/worker.json /opt/tpe-ai/model-manifest.json; do
  if [ ! -s "$required" ]; then
    log "FATAL: missing required file: $required"
    exit 1
  fi
done

if ! mountpoint -q /var/lib/tpe-ai; then
  log "FATAL: /var/lib/tpe-ai is not a mount point"
  exit 1
fi

cd /opt/tpe-ai
exec /usr/bin/python3 /opt/tpe-ai/bootstrap.py
