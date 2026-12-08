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

Copy the bootstrap example into `.local/ai-worker-bootstrap.yml` and edit the endpoint first.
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
Helpers and the nine-shard manifest come from the exact clean stack checkout. The selected
DeepSeek V4.1 Flash UD-Q4_K_XL model is pinned to an immutable publisher revision and each
shard's byte length/SHA-256. Alias `tpe-code:latest` and port 11434 are retained, at 65,536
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

## Live acceptance record

Record date, instance ID, source commits and outputs without secrets:

1. Positive private SSH/gateway/WebUI generation, verified host key and GPU residency.
2. Negative unauthorized-peer SSH, raw inference and worker-to-database/Komodo tests.
3. Negative external tests against **only assigned** public mappings, including IPv6 if assigned.
   A shared Vast host has other tenants; never treat a whole-host scan as this rental's audit.
   The stack's `scripts/check-public-ports.py` requires a reachable same-family positive
   control before and after the probes; a disconnected observer cannot report a pass.
4. A guest reboot, VPN interruption/recovery and stack recreation with preserved WebUI data.
5. A real PROJ15 coding edit/test cycle via the self-hosted model.

The authoring workspace has no live fleet credentials or tailnet membership. These live gates
remain unverified until executed by the authorized controller. No implementation or scan can
promise absolute security or remove the trust placed in the rented host's operator.
