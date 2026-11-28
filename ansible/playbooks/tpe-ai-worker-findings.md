# Current disposition — 2026-11-28

The historical audit below is retained as evidence. Its public-SSH/supervisord fix suggestions
are superseded for the confirmed Ubuntu KVM rental by the owner's Headscale-only requirement.
See [the current runbook](../../docs/tpe-ai-worker-runbook.md).

| Finding | Implemented resolution | Live status |
|---|---|---|
| 1: forwarding denied | Dedicated VPN-source/key account; local forwarding only to loopback Ollama | Pending apply/probe |
| 2–5: container versus VM roles | Verify real systemd/KVM/TUN/GPU first; use native services and appropriate fleet roles; no Docker inference | Pending guest validation |
| 6: weak model-name check | Positive reviewed-model allowlist plus digest locking and cloud disabled | Local tests pass; GPU pending |
| 7: context cap | Documented 24 GiB VRAM budget; live generation/GPU-residency gate | Pending live check |
| 8–9: inventory drift | Explicit root bootstrap inventory; discovered private IP saved before lockdown; workers excluded from tpe_all | Pending enrollment |
| 10: unused vault | SOPS supplies Netdata; enrollment uses a short-lived one-use key with secret-safe logs | Pending live apply |
| 11: missing custom image | Install a pinned, checksummed native Ollama archive and reviewed helpers; no custom Vast image assertion | Pending apply |
| 12: public SSH mapping | Confirmed bootstrap 80.81.54.20:41235; never used by the runtime stack | External-denial gate pending |
| Additional: lateral access | Restricted server-side Headscale policy and preserved non-worker connectivity | Policy tests pass; live apply pending |
| Additional: reboot/public exposure | VPN-only SSH boot guard, IPv4/IPv6 firewall and real listener audit | Reboot/external checks pending |

This is implemented source, not a claim that the rental has already been hardened.

---

# tpe-ai-worker.yml — audit findings

Date: 2026-11-27
Reviewer: pre-deploy audit against a live Vast RTX 3090 rental (instance 62885470,
`vastai/base-image_cuda-13.4.2-auto/jupyter`). No changes applied. Use this as the
input to tomorrow's re-spec.

## Topology recap (so the findings make sense)

- `tpe-ai-stack` (github.com/Gitjames181/tpe-ai-stack) runs on `tpe-px1-rmt1`. It
  terminates `https://ai.tpe`, owns the SSH tunnel to the rental, and reaches Ollama
  at `127.0.0.1:11434` on the Vast container through that tunnel.
- `tpe-ai-worker.yml` configures the Vast rental itself — the GPU worker that holds
  and serves the model. It does not run the gateway or tunnel endpoint.
- The gateway reaches the worker over the **public SSH endpoint** and Vast's mapped
  port, not over the tailnet. The worker has no VPN interface.

Both pieces must agree on this before any fix below is safe.

## Hard problems — will fail, or break the design

### 1. SSH TCP forwarding is closed to the gateway

`roles/common/tasks/main.yml:102-117` installs this block into `sshd_config`:

```
AllowTcpForwarding no
Match Address 100.64.0.0/24
    AllowTcpForwarding yes
    PermitOpen 127.0.0.1:*
```

The gateway tunnels in from a non-100.64 address (its public IP, or whatever Vast's
ingress NAT presents), so the `Match` never fires. Global `no` wins. The tunnel
that is the entire point of the worker is blocked by our own hardening.

`playbooks/tpe-ai-worker.yml:105-110` then re-asserts `AllowTcpForwarding no` at
EOF, which is redundant with the common-role setting but contradicts the design.

**Fix shape:** on `ai_workers`, override the sshd stanza so forwarding is allowed
with `PermitOpen 127.0.0.1:11434` (or a `Match Address <gateway-public-ip>` clause
if we want to pin to the gateway specifically). Remove the post-task.

### 2. Baseline roles assume systemd; the Vast image runs supervisord

Playbook applies in order: `common`, `ufw`, `fail2ban`, `crowdsec`, `netdata`,
`docker`, `dns_client`. Every one of these ends in `systemd: state: started`:

- `roles/fail2ban/tasks/main.yml:34-37`
- `roles/crowdsec/tasks/main.yml:79, 101-157`
- `roles/netdata/tasks/main.yml:50-55`
- `roles/docker/tasks/main.yml:113-118`

The playbook header documents the image as supervisord-based
(`/opt/tpe-ai/start.sh`, `supervisord.conf`). If that image has no systemd init,
every `systemd:` task fails. If a future version of the image bundles systemd,
these could run — but then they would be fighting the image's own supervisord.

**Fix shape:** drop these roles from the playbook; the Vast host boundary already
provides isolation, and the gateway's tunnel is the only trust path in.

### 3. UFW cannot run in the container, and the rules are wrong anyway

`roles/ufw/tasks/main.yml` needs NET_ADMIN in the container (not granted by
default on Vast), runs `state: reset` wiping anything already there, then adds
VPN-only allow rules keyed on `100.64.0.0/10`. The worker has no VPN interface
and no tailnet route — if the rules somehow applied they would firewall the
gateway out, not protect the worker.

**Fix shape:** drop `ufw` from this playbook. Security model on Vast is: random
mapped SSH port + key-auth + the tunnel being the only exposed app.

### 4. `dns_client` has a cross-host assert that cannot succeed

`roles/dns_client/tasks/main.yml:229` probes internal `.tpe` resolution against
`hostvars[groups['control'][0]]['vpn_ip']`. The worker has no VPN route to that
address, so the probe always warns (currently non-fatal but noisy). The watchdog
cron it installs also assumes host cron is wired up inside the container.

**Fix shape:** either drop `dns_client` on `ai_workers` or run it with the
internal probe guarded off. The fallback-resolver detection itself is still
worthwhile; the internal check is not.

## Soft problems

### 5. `common` role tasks that don't fit a container

- `hostname: name: inventory_hostname` — the container's hostname is Vast's.
- Swap: `fallocate -l {{ swap_size_mb }}M /swapfile` + `swapon` — overlayfs
  typically rejects `fallocate`; `swapon` fails without CAP_SYS_ADMIN anyway.
- `sysctl` entries — most of these are either read-only in container net
  namespaces (`net.core.somaxconn`, `net.ipv4.tcp_max_syn_backlog`) or
  irrelevant (`vm.swappiness` with no swap).
- Installs `ufw`, `fail2ban`, `unattended-upgrades` packages — pointless if
  those roles are being dropped above.

**Fix shape:** branch `common` on group membership, or introduce a slim
`common_container` role that keeps only: timezone, apt update + essential
packages (`curl`, `jq`, `dnsutils`), the SSH hardening block (with the
forwarding fix from §1), unattended-upgrades config.

### 6. Model-name guardrail is a weak substring check

`playbooks/tpe-ai-worker.yml:42`:
```yaml
- "'cloud' not in (_tpe_ai_source_model | lower)"
```
Catches the literal substring `cloud`. Qwen's actual cloud tag pattern is
e.g. `qwen3-coder:480b-cloud`, so this works today, but a positive allowlist
(a regex like `^qwen3-coder:(30b|32b|…)$`) is stronger.

### 7. Context bound 2048–65536

Qwen3-Coder native context is 256K. The 65536 cap is conservative — fine as a
VRAM-budget guardrail on a 24 GB GPU, but not called out as such in the
playbook. One-line comment would make the number auditable.

## Wiring / minor

### 8. `vpn_subnet` in inventory is unreferenced

`inventory/hosts.yml:77` sets `vpn_subnet: 100.64.4.0/24` on
`tpe-ai-worker-1`. Nothing reads it — orphaned from the design-doc example or
cargo-culted. Drop unless we actually bring Tailscale onto the worker (which
would be a different design).

### 9. `ansible_user` not set

Falls through to the default. Vast rentals are typically `root`, so this works,
but making it explicit matches fleet standards.

### 10. Vault load in `pre_tasks` is unused

`playbooks/tpe-ai-worker.yml:28-31` loads `../vars/vault.yml` with `tags: always`.
Nothing downstream reads `vault_*` on the worker — the AI-related vault entries
(`vault_tpe_ai_vast_ssh_private_key`, `vault_tpe_ai_api_tokens`,
`vault_tpe_ai_tls_certificate_pem`/`_key_pem`) are consumed by the **gateway**
role `tpe_ai_host` on `tpe-px1-rmt1`. Harmless, but delete it or wire it to
something real.

### 11. `tpe-ai-stack` image isn't rented

Live instance paste shows `vastai/base-image_cuda-13.4.2-auto/jupyter`, Jupyter
launch mode. Playbook pre-task asserts `/opt/tpe-ai/start.sh` exists; this
rental will never pass that assert. Either re-rent with `tpe-ai-stack` image in
SSH launch mode, or fold the Dockerfile's work into Ansible roles (larger
change — see design doc in `docs/TPE_AI_INFRASTRUCTURE_PLAN.md`, deleted from
tree but preserved in commit `2133cc2`).

### 12. SSH port mismatch

Vast paste shows `Ports: 1666`; `inventory/hosts.yml:75` has `ansible_port: 17435`.
Confirm which is correct before next apply.

## What the re-spec should settle

- Container runtime contract: supervisord-only, systemd-only, or both tolerated.
  This decides which roles survive.
- Trust path to the worker: public SSH + tunnel (today's design) vs. tailscale-on-worker
  (more consistent with the rest of the fleet, but a different image).
- Image sourcing: keep the Dockerfile in `Gitjames181/tpe-ai-stack` and treat the
  playbook as pure config reconciliation, or absorb the Dockerfile into Ansible
  roles and run against the Vast base image.
- Which hardening belongs in Ansible vs. accepted as the Vast host's responsibility.
- Whether `common` splits into `common_vm` + `common_container`, or just gains
  group-conditional guards.

## Live run — 2026-11-27 (instance 62918173, `vastai/kvm:cuda-12.9.1-auto`)

Empirical confirmation of §11, with a correction to §2/§3:

- Inventory updated to `80.81.54.20:41235`; SSH reached on first attempt with
  `~/.ssh/id_ed25519_tpe` as root.
- Probe: Ubuntu 22.04.5 LTS, kernel 6.8.0-59-generic, `/usr/bin/systemctl`
  present, no `/opt/tpe-ai`, no `supervisorctl`. The `vastai/kvm:*` family is
  Vast's **KVM VM** product, not a container — the original audit framed every
  failure mode as "supervisord-only container". For KVM rentals, systemd is
  real, the baseline roles would at least *run*, and §2/§3 collapse to a
  narrower question (do we want fleet-standard hardening on an ephemeral
  rented VM) rather than an architectural impossibility.
- `ansible-playbook playbooks/tpe-ai-worker.yml --limit tpe-ai-worker-1`
  stopped at task 4, exactly as §11 predicted:

  ```
  TASK [Reject an unprepared rental or the wrong playbook target] ***
  fatal: [tpe-ai-worker-1]: FAILED! => {
      "assertion": "_ai_image.stat.exists",
      "evaluated_to": false,
      "msg": "Use the tpe-ai-stack Vast image with SSH launch mode ..."
  }
  PLAY RECAP: ok=3 changed=0 failed=1
  ```

- Full log: `/tmp/tpe-ai-worker-run.log` (local, not committed).

What this doesn't tell us yet: whether the baseline roles clean-apply on a
stock Vast KVM image, whether SSH forwarding re-opens cleanly for the gateway
after §1's lockdown, and whether Ollama ever actually serves a model. All of
those are still gated on getting past this assert — either by building and
publishing `tpe-ai-stack`, or by rewriting the playbook to not require it.

## Pointers

- Playbook: `ansible/playbooks/tpe-ai-worker.yml`
- Common role (sshd block): `ansible/roles/common/tasks/main.yml:95-121`
- Inventory entry: `ansible/inventory/hosts.yml:70-77`
- Design doc (deleted, recoverable): `git show 2133cc2:docs/TPE_AI_INFRASTRUCTURE_PLAN.md`
- Gateway side (not in this repo): `github.com/Gitjames181/tpe-ai-stack`
