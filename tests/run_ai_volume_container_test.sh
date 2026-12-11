#!/usr/bin/env bash
# GPU-free integration checks of the guard with actual Docker volume mounts.
set -euo pipefail
tpe_repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tpe_guard="$tpe_repo_root/docker/tpe-ai-worker/check-state-volume.py"
tpe_test_volume="tpe-ai-volume-contract-${GITHUB_RUN_ID:-local}-$$"
tpe_bad_volume="${tpe_test_volume}-bad"
tpe_log_dir="$(mktemp -d)"
tpe_test_image=python:3.12-slim

cleanup() {
  docker volume rm "$tpe_test_volume" "$tpe_bad_volume" >/dev/null 2>&1 || true
  rm -rf "$tpe_log_dir"
}
trap cleanup EXIT
docker pull "$tpe_test_image"
docker volume create "$tpe_test_volume" >/dev/null
docker volume create "$tpe_bad_volume" >/dev/null

run_guard() {
  docker run --rm \
    --mount "type=bind,source=$tpe_guard,target=/check-state-volume.py,readonly" \
    "$@" "$tpe_test_image" sh -ec '
      mkdir -p /workspace
      ln -s "${TPE_TEST_ALIAS_TARGET:-/workspace/tpe-ai-state}" /var/lib/tpe-ai
      exec python3 /check-state-volume.py --prepare
    '
}

must_reject() {
  local expected="$1"
  shift
  if "$@" >"$tpe_log_dir/rejection.log" 2>&1; then
    echo "ERROR: invalid state-volume layout was accepted" >&2
    return 1
  fi
  cat "$tpe_log_dir/rejection.log"
  grep -F "$expected" "$tpe_log_dir/rejection.log" >/dev/null
}

# A valid mounted volume must work before negative cases can count as passes.
run_guard --mount "type=volume,source=$tpe_test_volume,target=/workspace"
docker run --rm --mount "type=volume,source=$tpe_test_volume,target=/workspace" \
  "$tpe_test_image" sh -ec '
    ln -s /workspace/tpe-ai-state /var/lib/tpe-ai
    python3 -c '\''from pathlib import Path
root = Path("/var/lib/tpe-ai")
for name in ("models/revision/shard.gguf", "state/ssh/host-key", "state/tailscaled/tailscaled.state", "state/authorized_keys/root"):
    path = root / name
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(name)
'\''
  '

# New container, same volume: the model and identity files must survive.
run_guard --mount "type=volume,source=$tpe_test_volume,target=/workspace"
docker run --rm --mount "type=volume,source=$tpe_test_volume,target=/workspace" \
  "$tpe_test_image" sh -ec '
    ln -s /workspace/tpe-ai-state /var/lib/tpe-ai
    python3 -c '\''from pathlib import Path
root = Path("/var/lib/tpe-ai")
for name in ("models/revision/shard.gguf", "state/ssh/host-key", "state/tailscaled/tailscaled.state", "state/authorized_keys/root"):
    assert (root / name).read_text() == name
print("Container recreation retained model and identity files on the volume")
'\''
  '

must_reject "must be exactly one mounted volume" run_guard
must_reject "writable persistent filesystem" run_guard --tmpfs /workspace
must_reject "writable persistent filesystem" run_guard \
  --mount "type=volume,source=$tpe_test_volume,target=/workspace,readonly"
must_reject "refusing container-local state" run_guard \
  --mount "type=volume,source=$tpe_test_volume,target=/workspace" \
  --env TPE_TEST_ALIAS_TARGET=/tmp/container-state

docker run --rm --mount "type=volume,source=$tpe_bad_volume,target=/workspace" \
  "$tpe_test_image" sh -ec 'ln -s /tmp/escaped-state /workspace/tpe-ai-state'
must_reject "must be a real directory immediately inside" run_guard \
  --mount "type=volume,source=$tpe_bad_volume,target=/workspace"
echo "Docker state-volume contract passed"
