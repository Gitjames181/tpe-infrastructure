# Switching the TPE AI Worker

Runbook for moving `ai-stack` (Komodo on `tpe-px1-rmt1`) from one Vast.ai KVM
rental to another. Written 2026-12-05 after a 2 h incident that would have
been ~15 min with this checklist. Every step is here because something on
that run broke without it.

**Audience:** operator with `~/.age/tpe.key`, fleet SSH key
`~/.ssh/id_ed25519_tpe`, and a shell on the controller.

**Goal:** fresh worker enrolled on Headscale, Komodo stack pointed at it,
real DeepSeek V4.1 Flash generation flowing through `ai.tpe` end-to-end.
Time budget: ~25 min (plus the first-pull ~501 GB GGUF download — budget an
hour on a shared uplink).

---

## 0. Pre-rental check (do this BEFORE committing)

Inspect the candidate rental with the Vast CLI. Reject if any gate fails.

```sh
vastai show instance <ID> --raw | python3 -c 'import json,sys; d=json.load(sys.stdin); \
  print("is_bid:", d["is_bid"], " (must be False)"); \
  print("gpu_frac:", d["gpu_frac"], " (must be 1.0)"); \
  print("static_ip:", d["static_ip"]); \
  print("os_version:", d["os_version"], " (must be 22.04)"); \
  print("template:", d["template_name"], " (must be Ubuntu 22.04 VM)"); \
  print("cur_state:", d["cur_state"], " intended:", d["intended_status"]); \
  print("dph_total:", d["dph_total"]); \
  print("direct_ports:", d["direct_port_count"])'
```

Gates:

- `is_bid: false` — bid rentals get preempted mid-session, stack dies silently
- `gpu_frac: 1.0` — shared VRAM will OOM the 501 GB DeepSeek GGUF
- Total VRAM across all GPUs must clear ~560 GB (DeepSeek V4.1 Flash
  UD-Q4_K_XL = 501 GB weights + KV cache + headroom). Current target rental:
  4× H200 141 GB. A single 24 GB 3090 cannot host this model — reject.
- `os_version: "22.04"` — role `preflight` asserts 22.04 or 24.04
- `cur_state: "running"` and `intended_status: "running"` — if you stopped it,
  the stop may not have propagated yet; API is authoritative, UI lags
- Price displayed on the Vast UI while **stopped** is storage-only; the
  running rate is `dph_total` (4× H200 rentals typically run ~$6–10/hr)

---

## 1. Host-key verification

Pull the fingerprint from the Vast console (SSH Direct → Show Fingerprints).
Then from the controller:

```sh
PORT=<vast public port>   # e.g. 30309
HOST=<vast public ip>     # e.g. 94.242.59.214
ssh-keyscan -T 10 -t ed25519 -p "$PORT" "$HOST" | tee /tmp/keyscan
ssh-keygen -lf /tmp/keyscan        # compare SHA256 to console
```

If and only if the SHA256 matches, append to `~/.ssh/known_hosts`:

```sh
grep -v '^#' /tmp/keyscan >> ~/.ssh/known_hosts
rm /tmp/keyscan
```

Never trust `ssh-keyscan` without an out-of-band fingerprint comparison —
the runbook explicitly forbids blind trust.

---

## 2. Reviewed `tpe-ai-stack` checkout

The Ansible preflight asserts the `tpe-ai-stack` checkout is clean and at
`tpe_ai_stack_revision` (in `ansible/roles/tpe_ai_worker/defaults/main.yml`).
Either checkout that commit, or create a detached worktree so your working
copy stays put:

```sh
REV=$(awk -F'"' '/^tpe_ai_stack_revision:/{print $2}' \
  ansible/roles/tpe_ai_worker/defaults/main.yml)
git -C ../tpe-ai-stack worktree add --detach "../tpe-ai-stack-${REV:0:7}" "$REV"
```

Reference the worktree in step 4's vars file via `tpe_ai_stack_source_dir`.

---

## 3. Generate a dedicated tunnel key for the worker

One key per worker slot — never reuse worker-1's for worker-2. Worker-1's key
stays in its own Komodo stack's secret store.

```sh
HOSTNAME=tpe-ai-worker-2   # or whichever slot
ssh-keygen -t ed25519 -N "" \
  -C "tpe-ai-stack-${HOSTNAME}-$(date +%Y-%m-%d)" \
  -f ".local/${HOSTNAME}-tunnel-key"
```

The `.local/` tree is gitignored.

---

## 4. Stage inventory + vars

### `ansible/inventory/hosts.yml`

Add under `ai_workers.hosts:`

```yaml
tpe-ai-worker-N:
  ansible_host: <public ip>
  ansible_port: <public port>
  ansible_user: root
  ansible_ssh_private_key_file: ~/.ssh/id_ed25519_tpe
```

### `ansible/inventory/host_vars/tpe-ai-worker-N.yml`

```yaml
---
vpn_ip: "100.64.0.<assigned>"   # placeholder; real IP assigned by Headscale
tpe_ai_worker:
  vast_instance_id: "<ID>"
  vast_host_id:     "<host_id>"
  vast_machine_id:  "<machine_id>"
  gpu_model:        "H200"
  gpu_count:        4
  vram_gb:          564            # 4 × 141 GB
  max_cuda_version: "<cuda_max_good>"
  max_context_tokens: 1048576      # native DeepSeek V4.1 Flash ceiling
  image_expected:   "docker.io/vastai/kvm:cuda-12.9.1-auto"
```

### `.local/ai-worker-N-vars.yml`

```yaml
---
tpe_ai_stack_source_dir: /abs/path/to/tpe-ai-stack-<short-sha>
tpe_ai_tunnel_public_key: "ssh-ed25519 <paste from .local/<hostname>-tunnel-key.pub>"
tpe_ai_admin_vpn_ips: []
dns_fallback_resolvers:
  - 1.1.1.1
  - 9.9.9.9
```

### `.local/ai-worker-N-bootstrap.yml`

```yaml
all:
  children:
    ai_workers:
      hosts:
        tpe-ai-worker-N:
          ansible_host: <public ip>
          ansible_port: <public port>
          ansible_user: root
          tpe_ai_bootstrap: true
```

---

## 5. Bootstrap preflight (check mode)

```sh
cd ansible
ansible-playbook \
  -i inventory/hosts.yml \
  -i ../.local/ai-worker-N-bootstrap.yml \
  playbooks/tpe-ai-worker.yml \
  -e @../.local/ai-worker-N-vars.yml \
  --limit tpe-ai-worker-N --check --diff
```

Expect: all preflight asserts pass, playbook stops with the
"Bootstrap prerequisites passed" debug message. Nothing changed yet.

---

## 6. Real bootstrap

Same command **without** `--check`:

```sh
ansible-playbook \
  -i inventory/hosts.yml \
  -i ../.local/ai-worker-N-bootstrap.yml \
  playbooks/tpe-ai-worker.yml \
  -e @../.local/ai-worker-N-vars.yml \
  --limit tpe-ai-worker-N --diff
```

Expected end state: `ok=~194 changed=~51 failed=0`. Watch for these failure
modes — each one happened to us and has a specific fix:

| Symptom | Cause | Fix |
|---|---|---|
| `Prove a new authenticated private connection` task times out (`ssh: connect to host 100.64.0.X port 22: Operation timed out`) | Tailscale installed at a version Headscale 0.23.0 can't drive (disco works, WG handshake never completes). You'll see `rx 0` from host to worker. | Pinned in-role to `1.98.9`. If the pin ever drifts: `ssh root@<pub-ip> 'apt install --allow-downgrades tailscale=1.98.9 && apt-mark hold tailscale && systemctl restart tailscaled'`, then re-run the playbook. |
| Preflight fails with `_ai_gpu.rc == 0` after a prior run on the same rental | `common` role apt-upgraded `nvidia-utils` on the first pass; the kernel module in memory is now older than the userspace, `nvidia-smi` errors with `NVML: Driver/library version mismatch` | `ssh root@<pub-ip> 'reboot'`, wait ~60 s, re-run playbook. One-time per rental. |
| Bootstrap succeeds but worker's compose logs show `Permission denied (publickey)` | Komodo env still has worker-1's tunnel private key | See step 8 below — rotate `AI_WORKER_SSH_PRIVATE_KEY_B64` with new worker's key. |

After `PLAY RECAP` shows no failures:

- `.local/tpe-ai-worker-N-private.yml` exists — this is the Headscale-only
  inventory for future reconciliation
- `ssh -i ~/.ssh/id_ed25519_tpe root@<assigned_vpn_ip>` works from the
  controller
- `tailscale ping --tsmp 100.64.0.<assigned>` from rmt1 returns a pong

---

## 7. Decommission the old worker (if replacing, not adding)

Only if you're retiring the previous slot. If both run in parallel, skip.

```sh
# on tpe-px1 (control):
ssh root@100.64.0.1 \
  'docker exec headscale headscale nodes delete -i <old-node-id>'
# edit /opt/headscale/config/tpe-ai-workers.json on tpe-px1 and remove the
# old worker's entry; re-run the role's acl.yml by re-executing a reconcile
# against any remaining worker, which rewrites the policy.
```

Keep worker-1's Komodo stack and `.local/` artifacts if you ever restart the
old Vast rental — their VPN IP + keys stay valid, Headscale sees the node
come back.

---

## 8. Komodo stack env rotation

The `ai-stack` Komodo stack has **three** env vars that must point at the
new worker. If any is wrong the tunnel fails the SSH handshake and crashloops;
CrowdSec then bans rmt1 (section 11).

```sh
export SOPS_AGE_KEY_FILE=~/.age/tpe.key
K_KEY=$(sops -d --extract '["vault_komodo_api_key"]'    ansible/vars/vault.yml)
K_SEC=$(sops -d --extract '["vault_komodo_api_secret"]' ansible/vars/vault.yml)
STACK_ID=6b05780e90c0d8250253b72e   # ai-stack

# 1. Build the new values
NEW_IP=100.64.0.<assigned>                                    # from step 6
NEW_KH="$NEW_IP $(ssh root@$NEW_IP 'awk "{print \$1\" \"\$2}" /etc/ssh/ssh_host_ed25519_key.pub')"
NEW_KEY_B64=$(base64 -i .local/tpe-ai-worker-N-tunnel-key | tr -d '\n')

# 2. Fetch current env, replace only the three worker-scoped vars
curl -sS https://komodo.tpe/read -H "X-Api-Key: $K_KEY" -H "X-Api-Secret: $K_SEC" \
  -H "Content-Type: application/json" \
  -d "{\"type\":\"GetStack\",\"params\":{\"stack\":\"$STACK_ID\"}}" > /tmp/stack.json

python3 - "$NEW_IP" "$NEW_KH" "$NEW_KEY_B64" <<'PY' > /tmp/new_env.txt
import json, sys
ip, kh, b64 = sys.argv[1:4]
env = json.load(open("/tmp/stack.json"))["config"]["environment"] or ""
subs = {
  "AI_WORKER_VPN_IP": ip,
  "AI_WORKER_SSH_KNOWN_HOSTS": kh,
  "AI_WORKER_SSH_PRIVATE_KEY_B64": b64,
}
out = []
for line in env.splitlines():
  k = line.split("=", 1)[0].strip()
  out.append(f"{k}={subs[k]}" if k in subs else line)
sys.stdout.write("\n".join(out))
PY

# 3. Push back and redeploy
PAYLOAD=$(python3 -c 'import json; print(json.dumps({"type":"UpdateStack","params":{"id":"'"$STACK_ID"'","config":{"environment":open("/tmp/new_env.txt").read()}}}))')
curl -sS https://komodo.tpe/write -H "X-Api-Key: $K_KEY" -H "X-Api-Secret: $K_SEC" \
  -H "Content-Type: application/json" -d "$PAYLOAD" >/dev/null

curl -sS https://komodo.tpe/execute -H "X-Api-Key: $K_KEY" -H "X-Api-Secret: $K_SEC" \
  -H "Content-Type: application/json" \
  -d "{\"type\":\"DeployStack\",\"params\":{\"stack\":\"$STACK_ID\",\"stop_time\":0}}"

rm /tmp/stack.json /tmp/new_env.txt
unset K_KEY K_SEC NEW_KEY_B64
```

### Critical: the known_hosts shape

`AI_WORKER_SSH_KNOWN_HOSTS` is NOT an IP address. It is a **known_hosts line**:

```
<VPN_IP> ssh-ed25519 <base64 key>
```

e.g. `100.64.0.10 ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAA...`. The tunnel's
`docker/tunnel/start.sh` validates this with `ssh-keygen -F $AI_WORKER_VPN_IP`;
a bare IP (e.g. `100.64.0.2`) can never match and the container exits 2 with
`The verified host-key record does not match the worker Headscale IP`.

### What NOT to change

- `TPE_AI_API_KEY`, `WEBUI_ADMIN_EMAIL`, `WEBUI_ADMIN_PASSWORD`,
  `WEBUI_SECRET_KEY`, image pins (`ALPINE_IMAGE`, `NGINX_IMAGE`, `WEBUI_IMAGE`)
  — leave these alone, rotating them re-triggers unrelated reconciliation
- `AI_GATEWAY_PORT`, `AI_WEBUI_PORT` — host port pins; changing them breaks
  the rmt1 nginx vhost

---

## 9. OpenWebUI `tpe-ai-api` is NOT a DNS record

In the WebUI's **AI Connections** panel you'll see
`http://tpe-ai-api:8080/v1`. That's a **Docker network alias** registered on
the `ai` bridge in `docker-compose.yml`:

```yaml
tunnel:
  networks:
    ai:
      aliases: [tpe-ai-api]
```

The WebUI container resolves it via Docker's embedded DNS (same bridge),
reaches the tunnel's nginx on `8080`, which proxies to the SSH-forwarded
Ollama at `127.0.0.1:11434`. The browser never touches this URL because
`ENABLE_DIRECT_CONNECTIONS: "false"` and
`ENABLE_OPENAI_API_PASSTHROUGH: "false"` keep all upstream calls server-side.

**Do not change this to `ai-api.tpe`.** `ai-api.tpe` routes through rmt1's
public nginx vhost and would loop through authentik back to the stack — a
different trust path, requiring a bearer token, with the wrong CORS
behaviour. The two names serve different callers; keep both.

---

## 10. End-to-end verification

```sh
# a) Private SSH from the controller
ssh -i ~/.ssh/id_ed25519_tpe root@100.64.0.<N> 'hostname; nvidia-smi --query-gpu=memory.used --format=csv,noheader'

# b) rmt1 → worker TSMP (should be <200 ms)
ssh root@100.64.0.2 'tailscale ping --tsmp -c 3 100.64.0.<N>'

# c) Stack health from rmt1
ssh root@100.64.0.2 'docker ps --filter label=com.docker.compose.project=ai-stack --format "table {{.Names}}\t{{.Status}}"'
# expect three "healthy" lines (gateway, tunnel, ollama-webui)

# c2) CRITICAL: verify gateway is actually attached to tunnel's netns.
# Docker Compose's `network_mode: service:tunnel` + `depends_on.restart: true`
# follows an EXPLICIT `compose restart tunnel`, but does NOT follow tunnel's
# own crash-loop recovery. If tunnel restart-looped during step 8, gateway is
# still attached to the ORIGINAL (now-gone) netns — its nginx is healthy on
# some orphaned bridge no one can reach, and `/v1/chat/completions` through
# the Docker DNS alias returns "Connection refused" even though every
# container is "healthy".
ssh root@100.64.0.2 '
TUN_NS=$(readlink /proc/$(docker inspect --format "{{.State.Pid}}" ai-stack-tunnel-1)/ns/net)
GW_NS=$(readlink /proc/$(docker inspect --format "{{.State.Pid}}" ai-stack-gateway-1)/ns/net)
echo "tunnel netns:  $TUN_NS"
echo "gateway netns: $GW_NS"
[ "$TUN_NS" = "$GW_NS" ] && echo "OK shared" || echo "MISMATCH — run: cd /opt/stacks/tpe-ai && docker compose -p ai-stack up -d --force-recreate --no-deps gateway"
'

# d) Real chat completion through the full chain (uses WebUI's env API key)
ssh root@100.64.0.2 'API_KEY=$(sudo awk -F= "/^TPE_AI_API_KEY=/{print \$2}" /opt/stacks/tpe-ai/.env);
  docker exec ai-stack-ollama-webui-1 curl -sS --max-time 60 -X POST \
    -H "Authorization: Bearer $API_KEY" -H "Content-Type: application/json" \
    http://tpe-ai-api:8080/v1/chat/completions \
    -d "{\"model\":\"tpe-code:latest\",\"messages\":[{\"role\":\"user\",\"content\":\"Reply with exactly: ok\"}],\"stream\":false,\"max_tokens\":8}"'

# e) GPU residency (model loaded in VRAM, not CPU-swapped)
ssh -i ~/.ssh/id_ed25519_tpe root@100.64.0.<N> \
  'curl -sS http://127.0.0.1:11434/api/ps | python3 -m json.tool; nvidia-smi --query-gpu=memory.used --format=csv,noheader'
# memory.used summed across the 4 H200s should be ~501 GiB after the chat
# call above (DeepSeek V4.1 Flash UD-Q4_K_XL). Each H200 typically lands
# around ~125 GiB when Ollama splits the layers evenly.
```

If (d) succeeds, open `https://ai.tpe` in a browser and send a message —
should respond in <1 s for short prompts.

---

## 11. CrowdSec: unban if tunnel crashlooped during the fix

If step 8 took more than one deploy iteration, CrowdSec on the new worker
almost certainly banned rmt1 (`100.64.0.2`) under `crowdsecurity/ssh-bf` or
`ssh-slow-bf`. Symptom: `nc -zv 100.64.0.<N> 22` from rmt1 times out even
though controller SSH works.

```sh
ssh -i ~/.ssh/id_ed25519_tpe root@100.64.0.<N> 'cscli decisions list; cscli decisions delete --ip 100.64.0.2'
```

**Longer-term fix (not yet merged, TODO):** add a fleet-trust whitelist to
`ansible/roles/crowdsec/` so `100.64.0.1`, `100.64.0.2`, `100.64.0.5` never
trip SSH brute-force bans. Example parser drop-in:

```yaml
# /etc/crowdsec/parsers/s02-enrich/tpe-fleet-whitelist.yaml
name: tpe/fleet-whitelist
description: "Whitelist TPE Headscale control, gateway, and admin controller"
whitelist:
  reason: "TPE Headscale trusted fleet"
  ip:
    - "100.64.0.1"  # tpe-px1
    - "100.64.0.2"  # tpe-px1-rmt1 (gateway)
    - "100.64.0.5"  # operator controller (jamess-macbook-air)
```

Reload with `systemctl reload crowdsec`.

---

## 12. Clean up

```sh
# remove the detached tpe-ai-stack worktree if you created one
git -C ../tpe-ai-stack worktree remove ../tpe-ai-stack-<short-sha>

# remove any ssh-keyscan tmp files
rm -f /tmp/keyscan /tmp/stack.json /tmp/new_env.txt
```

Commit the inventory + host_vars changes to `tpe-infrastructure`. Do not
commit anything under `.local/` — it is gitignored and contains private
material.

---

## Troubleshooting matrix

Every failure mode seen during the 2026-12-05 switch, with the one-line fix.
Look up by **symptom** — in each row, the "cause" column is what the symptom
*actually* means (several of these masquerade as something else).

### A. Playbook-time failures

| Symptom | Cause | Fix |
|---|---|---|
| Preflight: `_ai_gpu.rc == 0` is false, `nvidia-smi` prints `Failed to initialize NVML: Driver/library version mismatch` | The role's `common` → `apt upgrade` pulled newer `nvidia-utils`; kernel module in memory is older | `ssh root@<pub> 'reboot'`, wait 60 s, re-run playbook. One-time per rental. |
| Preflight: `tpe_ai_stack_revision` assertion fails | `../tpe-ai-stack` HEAD ≠ pinned revision | Either `git -C ../tpe-ai-stack checkout --detach <revision>` or create a detached worktree (preferred — keeps main clean) and point `tpe_ai_stack_source_dir` at it |
| Preflight: `tpe_ai_tunnel_public_key.split()[1] not in tpe_ai_admin_authorized_keys` | The vars file reused `~/.ssh/id_ed25519_tpe.pub` as the tunnel key | Generate a dedicated Ed25519 key per worker slot (step 3) |
| Preflight: `ansible_virtualization_type in ['kvm','qemu']` fails | You're on a Vast container template, not a KVM VM | Re-rent with image `vastai/kvm:cuda-12.9.1-auto` or the explicit "Ubuntu 22.04 VM" template |
| Playbook fails at **`Prove a new authenticated private connection before any lockdown`** with `ssh: connect to host 100.64.0.X port 22: Operation timed out` | Tailscale installed at a version Headscale 0.23.0 can't drive. Disco works (`tailscale ping` returns pongs) but WireGuard handshakes never complete. Peer stats show `tx > 0 rx 0`. | Pinned in-role to `1.98.9`. Manual rescue: `ssh root@<pub> 'apt install --allow-downgrades tailscale=1.98.9 && apt-mark hold tailscale && systemctl restart tailscaled'`, then re-run playbook. |
| TSMP from rmt1 → worker **works** but TCP `nc -zv 100.64.0.X 22` **times out** | CrowdSec on the new worker has banned `100.64.0.2` (see B below) | `ssh root@<worker-vpn> 'cscli decisions delete --ip 100.64.0.2'` |
| Playbook succeeds everywhere **except** `Install tpe-ai-stack-firewall` on rmt1 | nft rule syntax changed or `br-tpe-ai-ssh` not present | Check `nft --check -f <role template>`; if bridge missing, the compose stack hasn't been brought up yet — sequence: finish bootstrap, deploy stack, re-run `--tags=gateway_firewall` |

### B. CrowdSec ban cycle

| Symptom | Cause | Fix |
|---|---|---|
| Tunnel container loops with `ssh: connect to host 100.64.0.X port 22: Operation timed out` **and** `cscli decisions list` on worker shows `100.64.0.2` banned under `crowdsecurity/ssh-bf` or `ssh-slow-bf` | After ~5 failed SSH handshakes (wrong known_hosts or wrong private key) CrowdSec flagged rmt1 as attacker | **Fix root cause first** (B or C row below). *Then* unban: `cscli decisions delete --ip 100.64.0.2`. If you unban before fixing the key, CrowdSec will reban within ~30 s. |
| Repeated rebans after unban | Tunnel still mis-authing | Stop the tunnel (`docker compose -p ai-stack stop tunnel`), fix env, `docker compose -p ai-stack up -d tunnel`, unban one last time |
| Controller (100.64.0.5) also banned | Operator ran too many ssh-keyscan probes against worker's :22 | Same unban + whitelist (section 11) |

### C. Komodo stack deploy failures

| Symptom | Cause | Fix |
|---|---|---|
| `Compose Pull` stage fails with `pull access denied for tpe-ai-{tunnel,gateway,webui}` | Buildable services lack `pull_policy: build` in compose | Already fixed upstream at `Gitjames181/tpe-ai-stack@e564de1`. If a future refactor drops it, re-add (see Appendix A). |
| Tunnel logs loop `The verified host-key record does not match the worker Headscale IP` | `AI_WORKER_SSH_KNOWN_HOSTS` is NOT a known_hosts line (common mistake: set to the gateway IP `100.64.0.2` or just the worker IP) | Set to `<VPN_IP> ssh-ed25519 <base64>` — a line `ssh-keygen -F <VPN_IP>` must match. See step 8. |
| Tunnel logs loop `Permission denied (publickey)` and `tpe-ai-tunnel@100.64.0.X: Permission denied` | `AI_WORKER_SSH_PRIVATE_KEY_B64` is the previous worker's key half, not the current slot's | Rotate: `base64 -i .local/<hostname>-tunnel-key \| tr -d '\n'`; patch via `UpdateStack` (step 8). |
| Tunnel logs loop `ssh: connect to host 100.64.0.X port 22: Operation timed out` after env is correct | CrowdSec ban (see B) | Unban then watch tunnel flip to `healthy` within 30 s |
| Tunnel logs loop `Invalid base64 SSH key` | `AI_WORKER_SSH_PRIVATE_KEY_B64` has literal newline-encoded characters or was produced by a tool that URL-encoded `+/=` | Re-encode with `base64 -i <keyfile> \| tr -d '\n'` — must be one continuous string |
| Tunnel logs `AI_WORKER_VPN_IP must be an enrolled Headscale IPv4 address in 100.64.0.0/10` | VPN_IP typo, outside Headscale's prefix, or Vast private IP (10.0.2.15) accidentally pasted | Check `.local/<hostname>-private.yml`'s `vpn_ip` field; paste that value |
| Deploy `status: Complete success: True` but tunnel still crashlooping | Komodo deployed the compose file; your env update didn't actually save. Check by re-fetching `GetStack`. | Re-run `UpdateStack`; the write API swallows some malformed payloads silently |

### D. "Everything's healthy but it doesn't work" class

| Symptom | Cause | Fix |
|---|---|---|
| All three containers `healthy`; WebUI chat returns "Could not connect to server"; `docker exec webui curl http://tpe-ai-api:8080/v1/models` → "Connection refused" | Gateway's netns orphaned from tunnel's (see Appendix B). `network_mode: service:tunnel` + `depends_on.restart: true` does not follow a container's self-restart via `restart: unless-stopped` — only explicit `docker compose restart tunnel`. | `cd /opt/stacks/tpe-ai && docker compose -p ai-stack up -d --force-recreate --no-deps gateway`. Verify with: `diff <(readlink /proc/$(docker inspect --format '{{.State.Pid}}' ai-stack-tunnel-1)/ns/net) <(readlink /proc/$(docker inspect --format '{{.State.Pid}}' ai-stack-gateway-1)/ns/net)` — empty output means fixed. |
| Gateway healthcheck passes but external requests RST | Same as above — healthcheck runs `wget http://127.0.0.1:8080/healthz` which loops back inside gateway's orphaned netns | Same fix |
| WebUI's own `/ollama/api/version` returns 200 but chat still fails | 200 is WebUI returning its own stub endpoint, NOT a call to the upstream gateway. Don't use this as a health signal. | Only `/v1/chat/completions` through `tpe-ai-api:8080` proves the chain |
| `nvidia-smi` shows 0 MiB VRAM used and `/api/ps` returns `"models": []` right after bootstrap | Ollama's `keep_alive` evicted the model after 5 minutes idle | Issue one chat completion; Ollama reloads automatically (first reload from NVMe is ~15–40 s for the 501 GB GGUF). `size_vram` rises to ~501 GiB when hot. |
| `ai.tpe` returns 502 Bad Gateway but `ai-api.tpe` returns 200 (or vice-versa) | nginx vhost config on rmt1 points at wrong upstream IP. Stack bridge IP changed after `docker compose down`/`up` cycles and nginx wasn't reloaded. | On rmt1: `ansible-playbook -i inventory/hosts.yml playbooks/tpe-px1-rmt1.yml --tags=custom_nginx --diff`. Or: `docker inspect ai-stack-ollama-webui-1 --format '{{range .NetworkSettings.Networks}}{{.IPAddress}} {{end}}'` to find the actual upstream, then reload nginx |
| ai-stack logs show `connection reset by peer` from WebUI to gateway | Usually netns orphan (first row). Confirm with netns diff before touching anything else. | |

### E. Red herrings (do not chase these)

| Symptom | Looks like | Actually | What to do |
|---|---|---|---|
| Vast host NAT seems to break WG | `tx N rx 0` on peer stats, direct peering doesn't work | Tailscale version drift (A table). We spent ~45 min on this one. | Verify fleet Tailscale version match FIRST |
| `AI_WORKER_SSH_KNOWN_HOSTS` previously set to `100.64.0.2` and "it worked" | Something broke the validation today | The pinned `tpe-ai-stack` commit `9da4956` added strict `ssh-keygen -F` validation. Older deploys may have accepted a bare IP; current ones never did. | Use the full known_hosts line |
| WebUI Connections panel shows `http://tpe-ai-api:8080/v1` | DNS doesn't resolve this outside the container | Docker embedded DNS alias, intentional, works only inside the `ai` bridge. Browser never calls it (ENABLE_DIRECT_CONNECTIONS=false). | Leave alone. `ai-api.tpe` is for different (external) callers and serves a different auth path. |
| nft `tpe_ai_stack` chain shows large drop counts on `br-tpe-ai-ssh` | Looks like a firewall rule blocks the tunnel | Those packets were the tunnel's failed SSH retries while CrowdSec banned rmt1 — effect, not cause. | Check CrowdSec decisions before touching the nft table |

### F. Verification commands (one-liners you want when things look wrong)

```sh
# Tailscale version uniformity across the fleet
for ip in 100.64.0.1 100.64.0.2 100.64.0.3 100.64.0.<worker>; do
  ssh -o BatchMode=yes -i ~/.ssh/id_ed25519_tpe root@$ip 'tailscale version | head -1' 2>/dev/null \
    | awk -v ip="$ip" '{print ip,$0}'
done

# Komodo stack live state (needs K_KEY/K_SEC from vault)
curl -sS https://komodo.tpe/read -H "X-Api-Key: $K_KEY" -H "X-Api-Secret: $K_SEC" \
  -H "Content-Type: application/json" \
  -d '{"type":"ListStacks","params":{"query":{"names":["ai-stack"]}}}' \
  | python3 -c 'import json,sys; [print(s["name"],s["info"].get("state"),s["info"].get("latest_hash"),s["info"].get("deployed_hash")) for s in json.load(sys.stdin)]'

# All CrowdSec decisions involving the fleet
for ip in 100.64.0.<worker>; do
  echo "--- $ip ---"
  ssh -o BatchMode=yes -i ~/.ssh/id_ed25519_tpe root@$ip 'cscli decisions list' 2>/dev/null
done

# Gateway/tunnel netns parity
ssh root@100.64.0.2 '
TUN_PID=$(docker inspect --format "{{.State.Pid}}" ai-stack-tunnel-1)
GW_PID=$(docker inspect --format "{{.State.Pid}}" ai-stack-gateway-1)
TUN_NS=$(readlink /proc/$TUN_PID/ns/net); GW_NS=$(readlink /proc/$GW_PID/ns/net)
[ "$TUN_NS" = "$GW_NS" ] && echo OK || echo "MISMATCH tun=$TUN_NS gw=$GW_NS"'

# Full chain real-inference ping
ssh root@100.64.0.2 '
API_KEY=$(sudo awk -F= "/^TPE_AI_API_KEY=/{print \$2}" /opt/stacks/tpe-ai/.env);
docker exec ai-stack-ollama-webui-1 curl -sS --max-time 60 -X POST \
  -H "Authorization: Bearer $API_KEY" -H "Content-Type: application/json" \
  http://tpe-ai-api:8080/v1/chat/completions \
  -d "{\"model\":\"tpe-code:latest\",\"messages\":[{\"role\":\"user\",\"content\":\"ping\"}],\"stream\":false,\"max_tokens\":4}"'
```

---

## Appendix A: the `docker-compose.yml` `pull_policy: build` fix

If `Compose Pull` in Komodo fails with `pull access denied for
tpe-ai-{tunnel,gateway,webui}`, the stack's compose file is missing
`pull_policy: build` on each buildable service. Fixed upstream in
`Gitjames181/tpe-ai-stack@e564de1`. If a future refactor drops this, Komodo's
Deploy will try to pull locally-built images from Docker Hub, fail, and never
reach `compose up`.

```yaml
services:
  tunnel:
    image: tpe-ai-tunnel:2.0.0
    pull_policy: build     # ← keeps Komodo's compose pull from failing
    build: {...}
```

## Appendix B: Gateway orphaned-netns detection (compose quirk)

If the tunnel container crash-looped during this run (wrong env vars, missing
authkey, CrowdSec ban), its container may have been recreated. Docker
Compose's `network_mode: service:tunnel` only re-attaches dependents on
**explicit** `docker compose restart tunnel`, not on the container's own
`restart: unless-stopped` recovery. The symptom is counter-intuitive:

- `docker ps` shows gateway `Up (healthy)` — but it's isolated.
- `docker exec gateway /healthz` returns 200 — because it's talking to its
  own loopback in a dead netns.
- Browser hits `ai.tpe`, WebUI returns login page, model list is empty, chat
  returns "Could not connect to server".

Confirm with:
```sh
diff <(readlink /proc/$(docker inspect --format '{{.State.Pid}}' ai-stack-tunnel-1)/ns/net) \
     <(readlink /proc/$(docker inspect --format '{{.State.Pid}}' ai-stack-gateway-1)/ns/net)
```

Non-empty output ⇒ mismatch. Fix:
```sh
cd /opt/stacks/tpe-ai && docker compose -p ai-stack up -d --force-recreate --no-deps gateway
```

(The runbook includes this check at step 10 c2.)

## Appendix C: Known non-fatal noise

- `sudo: unable to resolve host tpe-ai-worker-N` — hostname isn't in `/etc/hosts`,
  harmless, sudo still works
- Ansible deprecation warnings (`INJECT_FACTS_AS_VARS`, `apt_repository`) —
  repo-wide, pre-existing
- `# Some peers are advertising routes but --accept-routes is false` in
  `tailscale status` — intentional (CONSTITUTION.md forbids accepting routes
  on workers)
