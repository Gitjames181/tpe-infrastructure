# Recovering or replacing the TPE AI worker

This recovery uses **llama.cpp**, serving **DeepSeek-V4-Pro-0813 UD-Q4_K_XL**.
“Llama” is the inference runtime, not a Meta Llama model. It retains the existing
Komodo gateway/UI and the single `ansible/playbooks/tpe-ai-worker.yml` playbook.
These are deployment instructions, not a record of a successful live rollout.

## Required worker

| Resource | Reviewed recovery profile |
|---|---|
| Guest | Native Ubuntu 24.04 x86_64 KVM/QEMU, real systemd and /dev/net/tun |
| GPU | 4 dedicated H200 141 GB GPUs, all visible inside the guest |
| RAM | At least 256 GB; 512 GB recommended for loading headroom |
| CPU | At least 16 vCPUs |
| Storage | At least 900 GiB usable model filesystem capacity; 1.2 TB recommended |
| Model | Twenty shards, 849,683,927,055 bytes total (849.68 GB / 791.33 GiB) |
| Context | 65,536 tokens, one inference slot |
| Network | Working private TCP from controller and gateway after Headscale enrollment |

This profile is an admission check, not a throughput or context-memory benchmark. Real
GPU loading, a tool round trip and a PROJ15 edit/test cycle remain acceptance gates.
One H200 or the former 24 GB RTX 3090 cannot hold this selected quantization on the GPU.

The pinned b13056 CUDA 12.8 release binaries were built on Ubuntu 24.04. Ubuntu 22.04
is rejected before host changes; do not replace system libraries or upgrade the OS inside
this model swap. A working guest NVIDIA driver is required. The pinned runtime must list
four CUDA devices before any weights are downloaded. Base fleet hardening remains enabled;
a distribution-wide package upgrade is excluded from this worker provisioning run.
OS/kernel/driver maintenance still needs a separate coordinated patch-and-reboot procedure.

Source pins are in the role defaults and the stack's `worker/model-manifest.json`.
The model uses immutable Hugging Face revision
`6d053616d152293da72569f56b861466f10ace7d`, with exact byte lengths and SHA-256 for
every shard. Nothing pulls a moving model tag. A slow/shared uplink can require many hours.

## Prepare the controller

Use the authorized Headscale-connected controller with Ansible, SOPS/age, fleet SSH keys,
and sibling `tpe-infrastructure` / `tpe-ai-stack` checkouts. Verify the guest's SSH
fingerprint against the provider console, and verify the delegated control/compute hosts'
keys. Confirm console recovery works before closing public SSH. A provider public IP may
remain allocated; steady-state services must not listen on it.

From the infrastructure repository:

```sh
ansible-galaxy collection install -r ansible/requirements.yml
git -C ../tpe-ai-stack fetch origin fix/ai-worker-llama-recovery
AI_WORKER_STACK_REVISION=$(awk -F'"' '/^tpe_ai_stack_revision:/{print $2}' ansible/roles/tpe_ai_worker/defaults/main.yml)
git -C ../tpe-ai-stack worktree add --detach ../tpe-ai-stack-reviewed "$AI_WORKER_STACK_REVISION"
mkdir -p .local
```

Create `.local/ai-worker-bootstrap.yml` (gitignored) with the new rental's public endpoint
and an intentional worker name. Pick a hostname that does not collide with a live entry in
`ansible/inventory/hosts.yml`; public bootstrap IPs stay out of tracked inventory.

```yaml
---
all:
  children:
    ai_workers:
      hosts:
        tpe-ai-worker-h200:
          ansible_host: 192.0.2.10          # replace with the rental's public IP
          ansible_port: 22222               # replace with the rental's SSH port
          ansible_user: root
          ansible_ssh_private_key_file: ~/.ssh/id_ed25519_tpe
          tpe_ai_bootstrap: true
```

Create `.local/ai-worker-vars.yml`:

```yaml
tpe_ai_stack_source_dir: /absolute/path/to/tpe-ai-stack-reviewed
tpe_ai_tunnel_public_key: ssh-ed25519 REPLACE_WITH_DEDICATED_TUNNEL_PUBLIC_KEY
tpe_ai_admin_vpn_ips: []
```

Use a separate tunnel key from the fleet admin key. Preserve an existing matching tunnel
key when recovering the same worker. Its private half belongs in Komodo's secret store,
never in this repository or the worker. Do not override the reviewed stack revision with
an uncommitted checkout. A new rental identity must not silently replace an existing
Headscale registry entry; inspect/revoke the old node and reconcile its registry deliberately.

## Bootstrap once, then use private inventory

From `tpe-infrastructure/ansible`, using the worker name chosen above:

```sh
ansible-playbook -i inventory/hosts.yml -i ../.local/ai-worker-bootstrap.yml \
  playbooks/tpe-ai-worker.yml --limit tpe-ai-worker-h200 \
  -e @../.local/ai-worker-vars.yml --check --diff
ansible-playbook -i inventory/hosts.yml -i ../.local/ai-worker-bootstrap.yml \
  playbooks/tpe-ai-worker.yml --limit tpe-ai-worker-h200 \
  -e @../.local/ai-worker-vars.yml --diff
```

Bootstrap check mode validates prerequisites and stops before enrollment. It cannot simulate
a VPN address that has not been assigned. The actual run must complete this sequence:

1. Validate the clean pinned runtime checkout, VM, GPU, RAM and storage.
2. Apply fleet base configuration and prove independent DNS fallbacks.
3. Enroll in the configured Headscale server; verify its URL, state, IP and kernel interface.
4. Establish a fresh authenticated private SSH connection and write private inventory.
5. Apply Headscale ACLs; prove gateway-to-worker **TCP 22**, not only discovery pings.
6. Bind SSH to the VPN IP; disable legacy services; apply UFW, fail2ban, CrowdSec,
   Netdata, DNS and the gateway's existing host-owned transport firewall.
7. Recheck private TCP, effective SSH policy and actual listeners before runtime setup.
8. Install the checksum-pinned native CUDA runtime, verify its four GPUs, download/resume
   and hash all model shards, then start loopback inference.
9. Require model health, structured tool use, completed tool-result handling and GPU offload.

Once private inventory has been emitted, every retry uses it, including after a failed
download. If private access fails earlier, stop and diagnose the tailnet/provider path;
a successful `tailscale ping` does not establish working TCP.

```sh
ansible-playbook -i inventory/hosts.yml -i ../.local/tpe-ai-worker-h200-private.yml \
  playbooks/tpe-ai-worker.yml --limit tpe-ai-worker-h200 \
  -e @../.local/ai-worker-vars.yml --check --diff
ansible-playbook -i inventory/hosts.yml -i ../.local/tpe-ai-worker-h200-private.yml \
  playbooks/tpe-ai-worker.yml --limit tpe-ai-worker-h200 \
  -e @../.local/ai-worker-vars.yml --diff
```

A failure after cutover does not justify reopening public SSH. Recover through the private
inventory or authenticated provider console. Helpers and units check the enrolled Headscale
identity again at service startup. Raw inference remains `127.0.0.1:11434`.

## Model recovery

Inspect `journalctl -u tpe-ai-model -u tpe-ai-llama` on the worker. Partial downloads
remain as `.gguf.part` and resume at the pinned URL. A complete file with the wrong size
or hash is refused; inspect/remove only that corrupt shard before retrying. Valid shards
are reused. Old Qwen weights are not automatically deleted.

`tpe-ai-model.service` verifies all shards before `tpe-ai-llama.service` starts, including
after reboot. A model/runtime configuration change stops inference before reconciliation.
The retired `tpe-ai-ollama.service` is masked. Existing local legacy unit definitions are
archived with a `.tpe-ai-disabled` suffix before masking; they are not a public fallback.

## Reconnect Komodo and accept the worker

Set the emitted Headscale IP, full verified known_hosts line and matching tunnel private key
in Komodo. Retain API/WebUI secrets and the WebUI volume. Deploy the paired stack revision
and recreate all three services together so gateway and tunnel share the same namespace.
Keep `auto_update=false` and Resource Sync disabled. Never use `down -v`.

The WebUI connection stays `http://tpe-ai-api:8080/v1`; that is a Docker service alias.
The existing infrastructure-owned nginx front door provides `ai.tpe` / `ai-api.tpe`.
Do not overwrite its main configuration or edit generated .env files as the durable source.

Run the stack's `scripts/smoke.py` with the API key supplied securely. Then record private
and unauthorized-peer tests, probes of only this rental's assigned public mappings (IPv6
too if assigned), VPN outage/recovery, a guest reboot, whole-stack recreation and a real
PROJ15 edit/test cycle. Model tool support alone does not prove unattended project completion.

See [the full network acceptance runbook](docs/tpe-ai-worker-runbook.md).
