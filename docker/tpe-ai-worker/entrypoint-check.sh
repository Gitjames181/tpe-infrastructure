#!/usr/bin/env bash
# s6-rc oneshot: run before any longrun service.
# Fail-closed guards:
#   - /workspace must be a writable volume mount; /var/lib/tpe-ai must be
#     the image's symlink to its real /workspace/tpe-ai-state directory.
#   - On first boot, seed persistent state from the baked image defaults and
#     the admin pubkey supplied via $TPE_AI_BOOT_ROOT_PUBKEY.
#   - Choose the sshd config variant based on whether a prior enrollment
#     persisted a cutover marker to the volume.
# Any non-zero exit here fails the default bundle; s6-overlay then exits the
# container and Vast surfaces it as unhealthy — intentional, so misconfigured
# rentals don't silently serve stale state.
set -euo pipefail

STATE_ROOT=/var/lib/tpe-ai
STATE_DIR="$STATE_ROOT/state"
MODELS_DIR="$STATE_ROOT/models"
SSH_STATE_DIR="$STATE_DIR/ssh"
AK_DIR="$STATE_DIR/authorized_keys"
TS_STATE_DIR="$STATE_DIR/tailscaled"
CUTOVER_MARKER="$STATE_DIR/cutover_complete"

log() { printf '[entrypoint-check] %s\n' "$*" >&2; }
die() { log "FATAL: $*"; exit 1; }

# 1. Validate the actual volume mount before creating any persistent state.
# Vast rejects /var/lib/* mount targets. The alias preserves the worker's
# existing paths without requiring privileged bind mounts inside the image.
python3 /opt/tpe-ai/bin/check-state-volume.py --prepare

# 2. Create the on-volume layout idempotently.
# sshd opens authorized_keys as the authenticating user. Public-key paths
# must be traversable by tpe-ai-tunnel; private identity directories stay 0700.
# StrictModes checks the resolved authorized_keys parent chain, including
# /workspace. Keep the dedicated volume root root-owned and non-writable.
install -d -m 0755 -o root -g root /workspace "$STATE_ROOT" "$STATE_DIR" "$AK_DIR"
install -d -m 0700 -o root -g root "$SSH_STATE_DIR" "$TS_STATE_DIR"
install -d -m 0755 -o root -g root "$MODELS_DIR"

# 3. Persist SSH host keys. On first boot we generate them into the state dir,
#    then every subsequent boot reuses the volume copies.
need_keys=0
for t in rsa ecdsa ed25519; do
  if [ ! -s "$SSH_STATE_DIR/ssh_host_${t}_key" ]; then
    need_keys=1
  fi
done
if [ "$need_keys" = "1" ]; then
  log "generating SSH host keys into volume ($SSH_STATE_DIR)"
  ssh-keygen -A -f /tmp/hkg >/dev/null 2>&1 || true
  # ssh-keygen -A writes to /etc/ssh/ by default; be explicit:
  for t in rsa ecdsa ed25519; do
    target="$SSH_STATE_DIR/ssh_host_${t}_key"
    if [ ! -s "$target" ]; then
      ssh-keygen -q -t "$t" -f "$target" -N '' -C "tpe-ai-worker"
    fi
  done
fi
# Public fingerprints let the operator pin the first SSH connection using
# Vast's authenticated instance logs; private host keys never leave the volume.
log "SSH host-key fingerprint (verify through the provider before first SSH):"
ssh-keygen -lf "$SSH_STATE_DIR/ssh_host_ed25519_key.pub"
install -d -m 0755 /etc/ssh
for f in "$SSH_STATE_DIR"/ssh_host_*; do
  base="$(basename "$f")"
  # Replace any stale copy in /etc/ssh with a symlink to the persisted key.
  rm -f "/etc/ssh/$base"
  ln -s "$f" "/etc/ssh/$base"
done

# 4. Seed /etc/ssh/authorized_keys mapping to persistent files.
#    sshd's AuthorizedKeysFile directive in the baked config points at
#    /var/lib/tpe-ai/state/authorized_keys/%u, so each user's keys live on
#    the volume. On first boot, seed root's keys from the launch env.
if [ ! -s "$AK_DIR/root" ]; then
  if [ -n "${TPE_AI_BOOT_ROOT_PUBKEY:-}" ]; then
    log "seeding root authorized_keys from TPE_AI_BOOT_ROOT_PUBKEY"
    install -m 0600 -o root -g root /dev/null "$AK_DIR/root"
    printf '%s\n' "$TPE_AI_BOOT_ROOT_PUBKEY" > "$AK_DIR/root"
  else
    # No bootstrap credential + no persisted credential means nobody can get
    # in. Refuse rather than let the container serve.
    die "no persisted root authorized_keys and no TPE_AI_BOOT_ROOT_PUBKEY env — cannot bootstrap SSH."
  fi
fi
chmod 0600 "$AK_DIR/root"
if [ -f "$AK_DIR/tpe-ai-tunnel" ]; then
  chmod 0644 "$AK_DIR/tpe-ai-tunnel"
fi

# 5. Choose the sshd config variant. Marker present = Ansible has already
#    completed cutover to private listener. Marker absent = this is a fresh
#    bootstrap or a replacement container on a volume that hasn't been
#    through enrollment yet.
if [ -s "$CUTOVER_MARKER" ]; then
  variant=private
else
  variant=bootstrap
fi
log "selecting sshd config variant: $variant"
rm -f /etc/ssh/sshd_config
ln -s "/opt/tpe-ai/share/sshd_config.$variant" /etc/ssh/sshd_config

# 6. Prepare the run dir sshd needs.
install -d -m 0755 /run/sshd

# 7. Tailscale state dir (daemon re-auths from here on reattach).
install -d -m 0700 -o root -g root "$TS_STATE_DIR"

# 8. GPU sanity check — if nvidia-smi fails to find any devices in the
#    container's namespace, there's no point continuing.
if ! nvidia-smi --query-gpu=name --format=csv,noheader >/dev/null 2>&1; then
  die "nvidia-smi reports no GPUs — host missing nvidia-container-runtime or device whitelist."
fi

log "ready: variant=$variant mount=/workspace state=$STATE_ROOT"
