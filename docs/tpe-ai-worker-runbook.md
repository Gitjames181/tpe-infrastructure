# Headscale-only AI worker rollout

Status: implementation and local checks; live deployment is not certified by a source commit.
The selected recovery profile is four H200 141 GB GPUs in an Ubuntu 24.04 x86_64 KVM
with systemd and TUN, serving DeepSeek V4.1 Flash through native llama.cpp. See
[the recovery procedure](../SWITCHING_AI_WORKER.md) for exact capacity gates and commands.
The stopped rental has not been inspected or restarted by this source repair.

## Controller prerequisites

Use an authorized controller already on the TPE Headscale network, with Python, Ansible,
SOPS/age and the fleet administrator key. Keep strict SSH host-key checking enabled. Verify
host-key fingerprints for the guest and delegated control/compute hosts through a trusted
channel before bootstrap; do not blindly trust `ssh-keyscan`.

Install the declared collections with `ansible-galaxy collection install -r ansible/requirements.yml`.
Check out tpe-infrastructure and tpe-ai-stack as sibling directories, or set the explicit stack
source path. The stack must be clean and at the full reviewed commit supplied below.
Use the exact published stack revision in the role defaults; the recovery procedure shows
how to create a clean detached worktree. Komodo keeps its own deployment checkout.

Create a dedicated Ed25519 tunnel key separately from the fleet administrator key. Put its
private half only in Komodo's secret storage; supply the public half to Ansible. The current
controller's noninteractive administrator key must be in `tpe_ai_admin_authorized_keys`; the
playbook proves this before changing the listener. The SOPS vault supplies the monitoring key.
A one-use Headscale enrollment key is generated on the control node, hidden from logs, staged
in root-only `/run`, consumed and deleted. It is not a reusable bootstrap credential.

Create `.local/ai-worker-vars.yml` on the controller (public inputs only):

```yaml
tpe_ai_stack_source_dir: /absolute/path/to/tpe-ai-stack
tpe_ai_tunnel_public_key: ssh-ed25519 REPLACE_WITH_DEDICATED_PUBLIC_KEY
# The controller's public key file defaults to ansible_ssh_private_key_file + .pub.
# Add any other explicitly authorized administrators' VPN IPs here.
tpe_ai_admin_vpn_ips: []
```

## Single-playbook bootstrap and private cutover

Create `.local/ai-worker-bootstrap.yml` (gitignored) with the new rental's public
endpoint. The hostname must not collide with any live entry in
`ansible/inventory/hosts.yml`:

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

From `tpe-infrastructure/ansible`:

```sh
ansible-playbook -i inventory/hosts.yml -i ../.local/ai-worker-bootstrap.yml \
  playbooks/tpe-ai-worker.yml -e @../.local/ai-worker-vars.yml --check --diff
ansible-playbook -i inventory/hosts.yml -i ../.local/ai-worker-bootstrap.yml \
  playbooks/tpe-ai-worker.yml -e @../.local/ai-worker-vars.yml --diff
```

The first-bootstrap check validates available prerequisites, then stops before enrollment:
there is no assigned VPN address to simulate yet. It does not claim to be a complete dry-run.
After bootstrap, the full private `--check --diff` path is available.

The playbook establishes two proven non-VPN DNS fallbacks before enrollment, forces
`accept-dns=false`, disables advertised/accepted subnet routes and Tailscale SSH, verifies
Headscale's URL/interface/address, then pins the verified guest host key for the private IP.
It resets its connection and proves private administration before touching the final SSH policy.
The generated `.local/tpe-ai-worker-h200-private.yml` is written **before** closing public access,
so it is available even if a later model download fails. Retry using this file:

```sh
ansible-playbook -i inventory/hosts.yml -i ../.local/tpe-ai-worker-h200-private.yml \
  playbooks/tpe-ai-worker.yml -e @../.local/ai-worker-vars.yml --check --diff
ansible-playbook -i inventory/hosts.yml -i ../.local/tpe-ai-worker-h200-private.yml \
  playbooks/tpe-ai-worker.yml -e @../.local/ai-worker-vars.yml --diff
```

Do not rerun the public bootstrap inventory after the private listener is active. Recovery
from VPN loss uses the authenticated provider console; the SSH unit waits for the expected
VPN address and never falls back to a wildcard. Verify the provider console works before cutover.
The existing UFW profile resets its rules authoritatively; this known fleet behavior can report
changes on repeated runs. No destructive reset is performed on unrelated fleet hosts.

## Headscale isolation

The policy allows gateway/admin → worker SSH, control/compute → worker monitoring, worker →
control DNS and worker → compute metric streaming. All other worker/fleet paths are denied,
including database access, Komodo, arbitrary fleet SSH and worker-to-worker traffic. Raw inference
is not reachable directly even from permitted peers. SSH adds source/key restrictions and
permits only local forwarding to `127.0.0.1:11434` for `tpe-ai-tunnel`.

The existing no-policy fleet baseline is preserved between non-worker addresses by excluding
registered worker IPs from the broad peer rules. IPv4/IPv6 use the controller's configured
prefixes. A custom policy is never overwritten; it must first be reconciled explicitly. The
registry lives at `/opt/headscale/config/tpe-ai-workers.json`. Identity/address changes are
rejected; revoke and remove the old worker before intentionally replacing it. Ordinary
Headscale playbook runs preserve the managed policy. Controller config is rolled back if
activation/health/loaded-policy verification fails.

## Native inference and monitoring

The VM uses `common`, the dedicated UFW profile, fail2ban, CrowdSec, Netdata and `dns_client`.
It uses neither Docker nor supervisord for inference. Checksum-pinned llama.cpp b13056 CUDA
12.8 binaries and runtime libraries are installed together and run as unprivileged `tpe-ai`.
The native archive requires Ubuntu 24.04; unsupported guests fail before provisioning.
Helpers and the twenty-shard manifest come from the exact clean stack checkout. The selected
DeepSeek V4-Pro UD-Q4_K_XL model is pinned to an immutable publisher revision and each
shard's byte length/SHA-256. Alias `DeepSeek-V4-Pro-0813-UD-Q4_K_XL` and port 11434 are retained, at 65,536
context tokens and one slot. No inference cloud fallback is configured.

`tpe-ai-model.service` completes downloads and verifies all shards before
`tpe-ai-llama.service` starts. Interrupted downloads resume; corrupt shards fail closed.
Both units recheck Headscale identity/interface at startup. On a configuration change,
inference stops before reconciliation. Private inventory survives a subsequent model failure.
Before weights download, the role checks the actual CUDA runtime sees all four GPUs.
It checks gateway TCP reachability, effective SSH policy and listeners before runtime setup.

Postchecks require a completed structured tool call and tool-result round trip, GPU layer
offload evidence from the current service invocation, and the private listener policy. A unit being active is not
sufficient. Private monitoring credentials remain SOPS-backed and hidden from Ansible diffs.

## Komodo and private DNS

The same worker playbook installs `tpe-ai-stack-firewall` on rmt1. Its own nftables table
filters the two fixed Compose bridges before the host's ordinary filter chains:
`br-tpe-ai-ssh` may initiate only TCP 22 to this worker through `tailscale0`, while
`br-tpe-ai-app` permits same-network application traffic only. Both block new connections
to host services; established host-initiated responses remain allowed. Docker's start
precondition reapplies the rules before container autostart. Applying the role does not
restart existing Docker workloads or flush other tables. No Traefik/privileged firewall
container is added. Verify `nft list table inet tpe_ai_stack` and allowed/denied traffic
on rmt1; recreate old Compose networks to apply the fixed bridge names, keeping data volumes.
These rules are validated with `nft --check` before installation; the authoring workspace
cannot execute kernel validation because Netlink sockets are restricted.

Set the worker's emitted private IP, verified host-key record and matching dedicated tunnel
private key in Komodo. Set the internal API and WebUI secrets there too. Build/deploy the
three-service tpe-ai-stack together. `auto_update=false`; Resource Sync is disabled.

Technitium records:

| Name | A record | Purpose |
|---|---|---|
| ai.tpe | 100.64.0.2 | WebUI through existing private nginx |
| ai-api.tpe | 100.64.0.2 | Authenticated API through existing private nginx |
| tpe-ai-worker-h200.tpe | Assigned worker VPN IP | Optional administration label; stack uses the pinned IP |

Enable `custom_nginx_ai_enabled: true` for the compute host through its existing playbook.
Its TLS certificate must explicitly cover `ai.tpe` and `ai-api.tpe`; wildcard `*.tpe` is not
sufficient for all clients. The defaults list both SANs for future issuance. The ingress task
refuses a mismatched existing certificate rather than silently rotating the shared trust
anchor. Coordinate certificate renewal and distribution first if the current cert lacks them.
Do not overwrite the host nginx main config from the AI stack. The enabled ingress tasks
checksum, back up and remove the recognized original `conf.d/ai-gateway.conf` so Compose
can take 11435. A locally modified copy is refused for review; no unknown vhost is deleted.

## Hardware profiles

Two reviewed worker profiles are supported. Only one runs on a given rental.

### h200 (default)

Four H200 141 GB GPUs in an Ubuntu 24.04 KVM. Non-Engram weights plus MoE experts live
on the GPUs; `--n-gpu-layers all` with `--tensor-split 1,1,1,1`; CPU overrides disabled.
The reviewed capacity gate requires exactly four H200 ≥ 130 GB, host RAM ≥ 240 GB, 16 vCPUs
and ≥ 650 GiB model filesystem. This path was qualified before the recovery branch merged.

### hybrid_4x_rtx4090 (provisional until live-qualified)

Four RTX 4090 24 GB in an Ubuntu 24.04 KVM. The Engram (`per_layer_token_embd.weight`,
202.8 GB MXFP8) stays on NVMe via `--load-mode mmap --lazy-mode on`; MoE routed experts
(`blk.N.ffn_(up|gate|down)_exps.weight`, ≈272 GB Q4) are pinned to CPU RAM via a
pair of `--override-tensor` rules; the remaining ~26 GB of non-expert weights plus the
~5 GB MLA KV cache go to the four GPUs (`--tensor-split 1,1,1,1`, `--n-gpu-layers all`).
Capacity gate: four RTX 4090 ≥ 23 GB, host RAM ≥ `NON_ENGRAM_BYTES // GiB + 30` GiB
(≈ 308 GiB for the current quant — Engram is intentionally not required to be resident),
≥ 32 vCPUs and ≥ 1 TB model filesystem.

Memory budget — computed from the pinned manifest, not measured yet:

| Category | Pinned size | Placement | Notes |
|---|---|---|---|
| Non-expert weights (attention, shared FFN, routing, norms, embed, output) | ≈26 GB (shards 1+9 + the non-expert slice of 2-7) | 4× GPU, split 1,1,1,1 | ≈6.5 GB per GPU |
| KV cache @ 65 536 ctx, MLA head_kv=1 | ≈5 GB | 4× GPU | ≈1.3 GB per GPU |
| Activation + compute scratch | ≈4 GB | 4× GPU | ≈1 GB per GPU |
| MoE routed experts | ≈272 GB (bulk of shards 2-7) | CPU RAM — resident | The "no SSD paging" constraint |
| Engram `per_layer_token_embd.weight` | 202.8 GB (shard 8, MXFP8) | NVMe mmap — intentionally paged | Hot rows cached in free RAM |
| OS + Python + page-cache working set | ≈30 GB | RAM | Dynamic |

These numbers reconcile with Unsloth's published ~297.9 GB non-Engram / ~202.8 GB Engram
split exactly, using the pinned manifest's bytes. **Actual per-GPU VRAM headroom and
sustained throughput remain an open live-qualification item.**

Switch to this profile only with the dedicated inventory variable:

```yaml
# .local/ai-worker-vars.yml
tpe_ai_hardware_profile: hybrid_4x_rtx4090
```

All other `tpe_ai_hybrid_*` defaults are reviewed and should not be overridden casually.
`tpe_ai_hybrid_override_tensors` is whitelisted at both ends (worker config.py and role
preflight); an unknown pattern refuses to validate.

## Pinned llama.cpp build

UD-Q4_K_XL ships its Engram in MXFP8. Mainline `ggml-org/llama.cpp` merged `deepseek41`
support in PR #31086 but **explicitly dropped MXFP8 handling in that same merge** — the
tagged release binaries (including b13056) misread the Engram as F8_E4M3 and return
wrong output with no error. Unsloth's own guide points at
[`danielhanchen/llama.cpp` branch `deepseek41`, head `b72050d03ae14bb3cb5138ecefab3f3f65157d31`](https://github.com/danielhanchen/llama.cpp/tree/deepseek41)
as the only build with verified MXFP8 Engram support. No release asset exists for it.

The role therefore clones that exact commit onto the worker and runs a one-shot CUDA
source build before any model bytes are downloaded. The pinned SHA is recorded into
`/opt/tpe-ai/llama/<version>/SOURCE_PIN` for the closing audit. First-boot cost is the
build time (≈20–30 min on 4× RTX 4090 host, less on an H200 host). Subsequent reruns
skip the build when `build/bin/llama-server` already exists.

## Manual operator commands (controller workstation)

Both profiles share the same playbook; the only difference is `tpe_ai_hardware_profile`
in your private `.local/ai-worker-vars.yml`. The controller must already hold a valid
fleet key and Headscale session; this stack has no public provisioning path.

```sh
# First-boot check from the public bootstrap inventory (see role preflight):
ansible-playbook -i inventory/hosts.yml -i ../.local/ai-worker-bootstrap.yml \
  playbooks/tpe-ai-worker.yml -e @../.local/ai-worker-vars.yml --check --diff

# Private bootstrap run (writes .local/tpe-ai-worker-h200-private.yml or the matching
# hybrid private inventory before closing public access):
ansible-playbook -i inventory/hosts.yml -i ../.local/ai-worker-bootstrap.yml \
  playbooks/tpe-ai-worker.yml -e @../.local/ai-worker-vars.yml --diff

# Steady-state reruns use the private inventory the first run emitted:
ansible-playbook -i inventory/hosts.yml -i ../.local/tpe-ai-worker-h200-private.yml \
  playbooks/tpe-ai-worker.yml -e @../.local/ai-worker-vars.yml --check --diff
ansible-playbook -i inventory/hosts.yml -i ../.local/tpe-ai-worker-h200-private.yml \
  playbooks/tpe-ai-worker.yml -e @../.local/ai-worker-vars.yml --diff
```

## Live qualification (hybrid_4x_rtx4090)

The hybrid profile cannot be declared production-ready until the following live checks
pass against the actual rental. Run after the playbook's `verify.yml` postchecks:

1. **Confirm the pinned source build loaded**. On the worker:
   ```sh
   cat /opt/tpe-ai/llama/current/SOURCE_PIN
   /opt/tpe-ai/llama/current/llama-server --version 2>&1 | head -3
   ```
   The SHA must match `tpe_ai_llama_git_sha`.
2. **Confirm Engram and expert overrides took effect**. In the current invocation's journal:
   ```sh
   journalctl -u tpe-ai-llama --since 'last boot' | \
       grep -E 'tensor .+ buffer type overriden to (CPU|CUDA[0-9]+)'
   ```
   Expect at least one line showing `per_layer_token_embd.weight ... -> CPU` and one per
   layer for `blk.N.ffn_(up|gate|down)_exps.weight ... -> CPU`.
3. **Measure per-GPU residency** after the first chat completion:
   ```sh
   nvidia-smi --query-gpu=index,memory.used,memory.total --format=csv,noheader,nounits
   ```
   All four GPUs should be above the baseline driver footprint. Document the actual values.
4. **Measure prompt-processing and generation speed**. From the gateway peer, across
   `ai-api.tpe`:
   ```sh
   curl -sS https://ai-api.tpe/v1/chat/completions \
       -H "Authorization: Bearer $TPE_AI_API_KEY" -H 'Content-Type: application/json' \
       --data '{"model":"DeepSeek-V4-Pro-0813-UD-Q4_K_XL","messages":[{"role":"user","content":"write a one-line haiku about tests."}],"max_tokens":128,"temperature":0}'
   ```
   Repeat with a longer prompt (≈1 500 tokens) and record `timings.prompt_per_second` and
   `timings.predicted_per_second` from each response.
5. **Context-pressure sanity**. A single request with 60 000-token input should complete
   without OOM and finish with `stop`, not `length`.
6. **Isolated disposable coding fixture**. Exercise the same model → tool-call →
   test-run path PROJ15 would use, but against a scratch tree only. Do **not** run
   a real PROJ15 packet: application task state is managed elsewhere and must not
   be touched by a hardware-qualification probe.

   ```sh
   fixture=$(mktemp -d)
   trap 'rm -rf "$fixture"' EXIT
   cat >"$fixture/prompt.json" <<'JSON'
   {"model":"DeepSeek-V4-Pro-0813-UD-Q4_K_XL","max_tokens":1024,"temperature":0,
    "messages":[{"role":"user","content":
     "Write Python 3 for /tmp/fixture/is_even.py exporting def is_even(n: int) -> bool. Also write /tmp/fixture/test_is_even.py as pytest asserting is_even(0) is True, is_even(1) is False, is_even(-4) is True. Reply ONLY with a fenced ```json block containing {\"files\":{\"is_even.py\":\"...\",\"test_is_even.py\":\"...\"}}."}]}
   JSON
   curl -sS --fail https://ai-api.tpe/v1/chat/completions \
     -H "Authorization: Bearer $TPE_AI_API_KEY" -H 'Content-Type: application/json' \
     --data @"$fixture/prompt.json" >"$fixture/response.json"
   python3 -I - <<PY
   import json, pathlib, re, sys
   r = json.loads(pathlib.Path("$fixture/response.json").read_text())
   body = r["choices"][0]["message"]["content"]
   match = re.search(r"```json\s*(\{.*?\})\s*```", body, re.S)
   if not match: sys.exit("no json block in reply")
   files = json.loads(match.group(1))["files"]
   for name, text in files.items():
       (pathlib.Path("$fixture") / name).write_text(text)
   PY
   ( cd "$fixture" && python3 -I -m pytest -q test_is_even.py )
   ```

   Pass criteria: `curl` exits 0, both files are written into `$fixture`, `pytest`
   exits 0. Fail the gate (don't mask it) if the model emits anything outside the
   JSON block, if either file is absent, or if a test fails. No files outside
   `$fixture` are read or written; no project task tracker is invoked.

**None of these numbers have been measured yet.** The capacity gate and argv tests pass
locally; live performance, RAM headroom and NVMe paging behaviour remain pending.

## Live acceptance record

Record date, instance ID, source commits and outputs without secrets:

1. Positive private SSH/gateway/WebUI generation, verified host key and GPU residency.
2. Negative unauthorized-peer SSH, raw inference and worker-to-database/Komodo tests.
3. Negative external tests against **only assigned** public mappings, including IPv6 if assigned.
   A shared Vast host has other tenants; never treat a whole-host scan as this rental's audit.
   The stack's `scripts/check-public-ports.py` requires a reachable same-family positive
   control before and after the probes; a disconnected observer cannot report a pass.
4. A guest reboot, VPN interruption/recovery and stack recreation with preserved WebUI data.
5. The disposable coding fixture in step 6 above completed with `pytest` exit 0
   and its scratch directory was removed. **Do not record a real PROJ15 packet
   run here**: project task state is tracked separately and must not be mutated
   by hardware qualification.

The authoring workspace has no live fleet credentials or tailnet membership. These live gates
remain unverified until executed by the authorized controller. No implementation or scan can
promise absolute security or remove the trust placed in the rented host's operator.
