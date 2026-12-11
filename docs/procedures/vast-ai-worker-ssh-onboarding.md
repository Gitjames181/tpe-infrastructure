# Vast.ai AI worker — SSH onboarding procedure (KVM mode)

> **Container-mode is the primary path now.** See
> [`vast-ai-worker-container-onboarding.md`](vast-ai-worker-container-onboarding.md)
> for rotating the worker as a Vast container with a baked GHCR image + a
> persistent Vast volume (`tpe_ai_runtime: container`). This runbook covers
> the legacy KVM escape hatch (`tpe_ai_runtime: kvm`).

This is the official, reproducible procedure for getting SSH working on a fresh
Vast.ai GPU instance before anything else (Ansible bootstrap, Headscale
enrollment, `tpe-ai-worker` playbook, model load) is attempted.

Follow it start to finish. Every phase has a **PASS gate**. Do not skip a gate.
Do not proceed past a failed one.

If this gate works, the downstream deploy flow in
[`docs/tpe-ai-worker-runbook.md`](../tpe-ai-worker-runbook.md) and
[`SWITCHING_AI_WORKER.md`](../../SWITCHING_AI_WORKER.md) will run cleanly. If
this gate doesn't work, every one of those steps will fail at "Gathering Facts"
and you will waste hours chasing a symptom.

---

## The one rule you must internalise

> **Vast.ai injects account-level SSH keys into an instance at the moment the
> instance is created. It does not inject them afterwards.**

Everything in this document follows from that rule:

- The key **must** be on your Vast account **before** you click "Rent".
- If the instance was already created without the key, you cannot reliably add
  it afterwards — not via `vastai attach ssh` (returns `success: True` but
  SSH still rejects), not via `vastai execute` (whitelisted to a handful of
  commands; `cat`/`echo`/`chmod` return `400 Invalid command given`), and not
  via the web "Terminal" button (it's a Jupyter terminal gated by the same
  broken auth).
- The only supported recovery for a keyless instance is **destroy and
  recreate** after the key has been registered.

If you remember nothing else, remember that.

---

## What you need in front of you

| Thing | Location | Current value |
|---|---|---|
| Public key to inject | `~/.ssh/id_ed25519_tpe.pub` | `ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGEOCKEXgdqwwskhJiHklBFwQn0r9jl18yNNb4CDaaDp james@tpe-control-26` |
| Fingerprint of that key | — | `SHA256:VPsHUxUDHK5Zk4KZn46UCUBpQMZ+h5zow7roCNsXhwU` |
| Private key on the controller Mac | `~/.ssh/id_ed25519_tpe` | — |
| Vast account keys page | <https://cloud.vast.ai/manage-keys/> | — |
| Vast instances page | <https://cloud.vast.ai/instances/> | — |
| `vastai` CLI | `pip install vastai` + `vastai set api-key <KEY>` | — |

> If you rotate the controller or the fleet key changes, update the public-key
> string and fingerprint in this file in the same commit that rotates the key.

---

## Phase 0 — Controller preconditions

**Purpose:** prove that the private key on this Mac actually matches the
public key you're about to register on Vast. One command settles it.

```sh
# Derive the pubkey from the private key and compare to what you're about to paste.
ssh-keygen -y -f ~/.ssh/id_ed25519_tpe
```

**PASS:** the base64 blob printed starts with `AAAAC3NzaC1lZDI1NTE5AAAAIGEOCKEX…`
(matches the public key above). The trailing comment may differ — only the
base64 matters.

**FAIL:** you do not have the private half of this key on this machine. **Stop.**
Do not generate a new key here; find the controller that has the matching
private key, or coordinate a fleet key rotation. Proceeding will just mint a
second identity and compound the mess.

Then set permissions the way sshd expects:

```sh
chmod 700 ~/.ssh
chmod 600 ~/.ssh/id_ed25519_tpe
chmod 644 ~/.ssh/id_ed25519_tpe.pub
```

---

## Phase 1 — Register the key on the Vast account (BEFORE any instance exists)

**Purpose:** put the key in the slot Vast actually reads at instance boot.

1. Open <https://cloud.vast.ai/manage-keys/>.
2. Paste the public key line **verbatim** — one line, no wrapping, no trailing
   edits, no missing `ssh-ed25519` prefix, no missing `james@tpe-control-26`
   comment.
3. Save.

**PASS:** the key appears in the account key list with the correct comment at
the end. Fingerprint, if Vast displays one, matches
`SHA256:VPsHUxUDHK5Zk4KZn46UCUBpQMZ+h5zow7roCNsXhwU`.

**FAIL:** paste is missing a prefix, truncated, or line-wrapped. Fix the paste.
Do not continue to Phase 2 until the key is clean in the list.

**Hard rule:** no instance gets created before this gate passes. "I'll add the
key after" does not work. There is no "after" on Vast.

---

## Phase 2 — Create the instance

**Purpose:** boot a fresh instance with your key already in
`/root/.ssh/authorized_keys`.

1. If a broken instance already exists (no injected key, SSH rejects), destroy it:
   ```sh
   vastai destroy instance <OLD_ID> -y
   ```
   Do **not** try to salvage it. See the "Anti-patterns" section for why.
2. Create a new instance from the chosen offer — either via
   <https://cloud.vast.ai/create/> or `vastai create instance …`.
3. Note the new host and port from the instance card, or:
   ```sh
   vastai show instances
   ```

**PASS:** instance status is `running`; you have `<NEW_HOST>` and `<NEW_PORT>`.

**FAIL:** instance stuck in `scheduling`/`loading`. Wait. If it never reaches
`running`, destroy and try a different offer.

Update the inventory while the values are in front of you:

- `ansible/inventory/hosts.yml` → `ai_workers.hosts.tpe-ai-worker.ansible_host`
  and `ansible_port`.
- `ansible/inventory/host_vars/tpe-ai-worker.yml` → `tpe_ai_worker.vast_instance_id`,
  `vast_host_id`, `vast_machine_id`.

---

## Phase 3 — SSH authentication gate (the hard stop)

**Purpose:** prove end-to-end that key auth works, before you spend any time
on Ansible, Headscale, or the model download.

```sh
ssh -i ~/.ssh/id_ed25519_tpe \
    -p <NEW_PORT> \
    -o IdentitiesOnly=yes \
    -o BatchMode=yes \
    -o ConnectTimeout=10 \
    root@<NEW_HOST> 'python3 --version && echo READY'
```

Flag-by-flag, because this command is load-bearing:

- `-i ~/.ssh/id_ed25519_tpe` — force the fleet key explicitly. Without this,
  ssh-agent may offer another key first and burn through the `MaxAuthTries`
  budget before yours is tried.
- `-o IdentitiesOnly=yes` — only use the key given by `-i`; ignore agent keys.
- `-o BatchMode=yes` — disables password prompts (Vast is key-only anyway).
  Makes failures loud instead of hanging on a prompt.
- `-o ConnectTimeout=10` — fail fast if the instance is unreachable.

**PASS:** output contains both `Python 3.` and `READY`.

**FAIL:** `Permission denied (publickey)`. **Stop.** Do not run Ansible, do not
run Headscale, do not run the playbook. This means one of:

1. The key wasn't on the account at instance creation time → destroy + recreate.
2. You created the instance with the wrong account → check which key is actually
   registered.
3. The key paste in Phase 1 was corrupted → fix it, destroy, recreate.

Verbose diagnosis if you want to confirm which key the client is offering and
how the server responds — the right one is
`SHA256:VPsHUxUDHK5Zk4KZn46UCUBpQMZ+h5zow7roCNsXhwU`:

```sh
ssh -vv -i ~/.ssh/id_ed25519_tpe -o IdentitiesOnly=yes \
    -p <NEW_PORT> root@<NEW_HOST> 2>&1 | \
    grep -E "Offering public key|Authentications that can continue|Permission denied"
```

---

## Phase 4 — Tunnel gate (optional, only if the worker exposes a local port)

**Purpose:** confirm a persistent `-L` tunnel survives Vast's NAT before any
caller (gateway, local browser) depends on it.

```sh
ssh -i ~/.ssh/id_ed25519_tpe \
    -p <NEW_PORT> \
    -o IdentitiesOnly=yes \
    -o ServerAliveInterval=30 \
    -o ServerAliveCountMax=3 \
    -N -f \
    -L 8080:localhost:8080 \
    root@<NEW_HOST>

lsof -iTCP:8080 -sTCP:LISTEN
```

- `-N` — do not run a remote command; this ssh is tunnel-only.
- `-f` — go to background after auth succeeds.
- `ServerAliveInterval=30` — Vast's NAT drops idle tunnels; this keeps the
  session warm.

**PASS:** `lsof` shows an ssh process listening on 8080 locally.

**FAIL:** tunnel did not establish. Check Phase 3 is still green, then recheck
the remote service is actually listening on 8080 inside the instance:

```sh
ssh -i ~/.ssh/id_ed25519_tpe -p <NEW_PORT> -o IdentitiesOnly=yes \
    root@<NEW_HOST> 'ss -ltnp | grep 8080'
```

Teardown when done:

```sh
pkill -f '<NEW_PORT>.*8080'
```

---

## Phase 5 — Ansible reachability gate

**Purpose:** prove Ansible can reach the host with the same creds the playbook
uses. This is the real deploy gate.

The inventory already pins the right key and port for `tpe-ai-worker` (see
`ansible/inventory/hosts.yml` and `ansible/inventory/host_vars/tpe-ai-worker.yml`),
so you only need:

```sh
cd /Users/falcon9/Documents/repos-inprogress/tpe-infrastructure/ansible
ansible tpe-ai-worker -m ping
```

**PASS:** `tpe-ai-worker | SUCCESS => {"ping": "pong"}`.

**FAIL:** any other output. **Stop.** Common causes:

- `UNREACHABLE` → wrong `ansible_host`/`ansible_port` in `hosts.yml`.
- `Permission denied (publickey)` → inventory is pointing at a key that isn't
  the one Vast injected. Recheck `ansible_ssh_private_key_file` in
  `hosts.yml` (`ai_workers` block).
- `no such identity: ~/.ssh/id_rsa` → inventory key path is wrong. The
  canonical fleet key is `~/.ssh/id_ed25519_tpe`.

---

## Phase 6 — Deploy

Only after every gate above is green. From this point, hand off to the main
runbooks:

```sh
cd /Users/falcon9/Documents/repos-inprogress/tpe-infrastructure/ansible
SOPS_AGE_KEY_FILE=~/.age/tpe.key \
  ansible-playbook playbooks/tpe-ai-worker.yml \
  --limit tpe-ai-worker
```

Full flow (bootstrap vars, dedicated tunnel key, Headscale enrollment, private
cutover) is in [`docs/tpe-ai-worker-runbook.md`](../tpe-ai-worker-runbook.md)
and [`SWITCHING_AI_WORKER.md`](../../SWITCHING_AI_WORKER.md). This procedure
exists only to guarantee SSH is up before you start that flow.

---

## Anti-patterns — things we tried that do not work

These are documented so you don't rediscover them under pressure.

| Thing that looks like it should work | What actually happens |
|---|---|
| `vastai attach ssh <ID> "<pubkey>"` on a running keyless instance | API returns `{"success": true, "msg": "SSH key added to instance."}` but the key is **not** written to `/root/.ssh/authorized_keys` on the running instance. SSH still rejects. |
| `vastai execute <ID> 'cat …'`, `'echo >> …'`, `'chmod …'` | Returns `400 Invalid command given`. `execute` is restricted to a whitelist (`ls`, `rm`, `du`-type commands) and only works on **stopped** instances. Cannot be used to fix auth. |
| The Vast "Terminal" button in the web UI | It's a Jupyter-backed terminal inside the container, gated by the **same** auth that is currently broken. It is not an out-of-band serial console. If SSH is dead, this usually is too. |
| Using `ssh` without `-i` and `-o IdentitiesOnly=yes` | ssh-agent offers other keys first, each counts against `MaxAuthTries`; by the time yours is tried, the server has already disconnected. You get `Permission denied (publickey)` even when the key *is* on the box. |
| `ssh-keyscan` + retry | Fixes host-key trust, not authentication. Useless for `Permission denied (publickey)`. |
| "Adding the key to the account after the instance was created" | Account-level keys are injected **at instance creation** only. Adding one afterwards does nothing to already-running instances. |
| "I'll just make a new key and add it" | Mints a second fleet identity that isn't in the inventory, the SOPS vault, or any playbook. Fix the original key path instead. |

The **only** reliable recovery for a keyless/misauth'd instance is:
**Phase 1 (register key on account) → destroy the instance → create a new instance
→ Phase 3 (gate).**

---

## Operator checklist

Tick every box before declaring "ready to deploy". If any box is unchecked,
you are not ready — no matter how close it feels.

- [ ] Phase 0: `ssh-keygen -y -f ~/.ssh/id_ed25519_tpe` prints the expected base64.
- [ ] Phase 0: private key is `chmod 600`.
- [ ] Phase 1: public key appears verbatim on <https://cloud.vast.ai/manage-keys/>.
- [ ] Phase 2: instance was created **after** Phase 1 passed.
- [ ] Phase 2: `ansible_host`, `ansible_port`, and the three `vast_*_id` fields updated in inventory.
- [ ] Phase 3: `ssh … 'python3 --version && echo READY'` prints both `Python 3.` and `READY`.
- [ ] Phase 4 (if tunnel is needed): `lsof -iTCP:8080 -sTCP:LISTEN` shows a listener.
- [ ] Phase 5: `ansible tpe-ai-worker -m ping` returns `SUCCESS => {"ping": "pong"}`.
- [ ] Only then: run `ansible-playbook playbooks/tpe-ai-worker.yml --limit tpe-ai-worker`.

---

## Why this document exists

On 2026-12-09 we burned roughly an hour on instance `64952560`
(`38.108.83.122:29896`) because the Vast account did not have the fleet key
registered at instance-creation time. Every attempted post-hoc fix
(`attach ssh`, `execute`, web Terminal) failed in a way that looked like it
might succeed on the next retry. The only recovery was destroy + recreate.

This procedure makes that path the default, not a last resort.
