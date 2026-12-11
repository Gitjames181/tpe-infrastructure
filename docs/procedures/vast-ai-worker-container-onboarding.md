# TPE AI worker — Vast container-mode onboarding

Runbook for rotating `tpe-ai-worker` as a Vast.ai **container** rental backed
by a custom GHCR image + a same-host persistent volume. Supersedes
`vast-ai-worker-ssh-onboarding.md` for the container flow; the KVM flow
remains available as the escape hatch (`tpe_ai_runtime: kvm` in inventory).

Context: Vast KVM images can't be baked (whitelist is `docker.io/vastai/kvm/*`).
Container-mode rentals CAN pull a custom Docker image via `--image`. We
publish our image to `ghcr.io/gitjames181/tpe-ai-worker`; a Vast
persistent volume mounted at `/var/lib/tpe-ai/` carries the 850 GB model
weights, Tailscale state, SSH host keys, authorized_keys, and the
`cutover_complete` marker. Volumes are **same-host-only** — losing the
host means re-populating the cache from Hugging Face.

Expected wall-clock on rotation (measurement targets, not guarantees):
- Same-host re-rent: image pull + `CACHED_REUSE` short-circuit + warm-up →
  single-digit minutes.
- Fresh host: image pull + enrollment + ~2 h model download.

## Prerequisites

- Controller workstation with `ssh ... id_ed25519_tpe` + `sops` + `ansible`
  + `vastai` CLI.
- GHCR read-only PAT for Vast pulls (SOPS vault key `vast_ghcr_pull_token`).
- GHCR push PAT for CI (GitHub Actions secret; same-repo `GITHUB_TOKEN` works
  for `ghcr.io/gitjames181/*`).
- SOPS age key at `~/.age/tpe.key`; vault at `ansible/vars/vault.yml`.

## Step 1 — image available on GHCR

For a production rental use the digest from the latest successful
`build-tpe-ai-worker-image` run:

```
gh run list --workflow build-tpe-ai-worker-image --limit 1
```

Inspect the run summary for the `ghcr.io/gitjames181/tpe-ai-worker@sha256:<digest>`
reference. Paste it into `ansible/inventory/host_vars/tpe-ai-worker.yml` as
`tpe_ai_image_ref`. To iterate locally without CI:

```
cd docker/tpe-ai-worker
./build.sh --push        # requires `docker login ghcr.io` with push perms
```

The script reads pins from `ansible/roles/tpe_ai_worker/defaults/main.yml`
and prints the resulting image tag at the end.

## Step 2 — mint a short-lived Headscale pre-auth key

```
ssh tpe-px1 \
  docker exec headscale headscale preauthkeys create \
    --user default --expiration 24h --output json | jq -r .key
```

Place the key in the vault under `tpe_ai_tailscale_authkey`. The key is
single-use-capable; rotate per rental cadence.

## Step 3 — pick an offer and create the model-cache volume (one-time per host)

Recommended selectors for a production 8× RTX 5090 rental:

```
vastai search offers 'gpu_name=RTX_5090 num_gpus=8 rentable=true cuda_vers>=12.8 inet_down>=500 verified=true'
```

Pick an offer and record its `offer_id`. Then create the volume on that
exact offer (volumes are same-host-only):

```
vastai create volume <OFFER_ID> -s 1500 -n tpe-ai-model-cache-<host_id>
```

Record the returned volume_id in `ansible/inventory/host_vars/tpe-ai-worker.yml`
under `tpe_ai_worker.vast_volume_id`.

## Step 4 — launch the container

**Important**: `vastai create instance` defaults to SSH launch mode, which
replaces the image's ENTRYPOINT with Vast's own SSH launcher — our s6
service tree never runs. Pass an **empty trailing `--args ''`** to select
ENTRYPOINT mode. `--direct` does **not** auto-publish arbitrary ports —
supply `-p 22:22` inside `--env`. And Ansible cannot install its own first
login credential after it connects, so inject the admin pubkey at launch
via `--env TPE_AI_BOOT_ROOT_PUBKEY=...`:

```sh
vastai create instance <OFFER_ID> \
  --image ghcr.io/gitjames181/tpe-ai-worker@sha256:<DIGEST> \
  --login '-u <ghcr-bot-user> -p <READ_PAT> ghcr.io' \
  --disk 50 \
  --link-volume <VOLUME_ID> --mount-path /var/lib/tpe-ai \
  --env '-p 22:22 TPE_AI_BOOT_ROOT_PUBKEY=<CONTROLLER_PUBKEY>' \
  --direct \
  --label tpe-ai-worker \
  --cancel-unavail --raw \
  --args ''
```

`<CONTROLLER_PUBKEY>` is the contents of `~/.ssh/id_ed25519_tpe.pub`.

Wait for `vastai show instance <ID> --raw` to report `actual_status=running`.
Note the `public_ipaddr` and `direct_port_start` — paste them into
`ansible/inventory/hosts.yml` as `ansible_host` + `ansible_port` for
`tpe-ai-worker`, and the new instance ID into `host_vars/tpe-ai-worker.yml`
as `vast_instance_id`.

## Step 5 — SSH gate (pre-flight proof before Ansible)

Confirm the baked bootstrap sshd is listening via Vast's port mapping:

```
ssh -i ~/.ssh/id_ed25519_tpe -p <DIRECT_PORT> root@<PUBLIC_IP>
```

Inside the container, sanity-check:

```
mountpoint /var/lib/tpe-ai           # must print "is a mountpoint"
nvidia-smi --query-gpu=name --format=csv,noheader
cat /opt/tpe-ai/llama/current/SOURCE_PIN
s6-svstat /run/service/sshd /run/service/tailscaled /run/service/entrypoint-check
```

Exit when satisfied.

## Step 6 — run the role

```
ansible-playbook -i ansible/inventory/hosts.yml \
  --vault-password-file <(sops -d ansible/vars/vault.yml | yq .ansible_vault_password) \
  playbooks/tpe-ai-worker.yml --limit tpe-ai-worker
```

The role will:
1. Preflight-assert the container runtime + mounted volume + baked
   `SOURCE_PIN` matches the pinned llama.cpp SHA.
2. Enroll Tailscale under `--tun=userspace-networking` using the short-lived
   pre-auth key.
3. Install admin + tpe-ai-tunnel `authorized_keys` to
   `/var/lib/tpe-ai/state/authorized_keys/{root,tpe-ai-tunnel}` (persisted).
4. Publish loopback sshd over Tailscale with
   `tailscale serve --bg --tcp=22 tcp://127.0.0.1:22`.
5. Write `/var/lib/tpe-ai/state/cutover_complete` and repoint
   `/etc/ssh/sshd_config → /opt/tpe-ai/share/sshd_config.private`
   (listens only on 127.0.0.1).
6. Signal sshd via `s6-svc -r /run/service/sshd`.
7. Switch the Ansible connection to `ansible_host=<vpn_ip>` and open a
   fresh connection over Tailscale to prove the cutover.
8. Emit `/etc/tpe-ai/worker.json` for the selected hardware profile.
9. Activate the s6 `model-chain` bundle (`s6-rc -u change model-chain`),
   which runs `bootstrap.py` and then `llama-server` under supervision.
10. Wait for `http://127.0.0.1:11434/health` to return 200.

## Step 7 — verify post-cutover

```
# Public listener must be refused (sshd no longer binds 0.0.0.0)
nc -zv <PUBLIC_IP> <DIRECT_PORT>

# Admin SSH over Tailscale must succeed (your controller is a Tailscale peer)
ssh -i ~/.ssh/id_ed25519_tpe root@<VPN_IP>
```

Inside the worker:

```
cat /var/lib/tpe-ai/state/cutover_complete
ls -l /var/lib/tpe-ai/models/CACHED_REUSE      # present after a full verify
s6-svstat /run/service/tpe-ai-llama
curl -s http://127.0.0.1:11434/health
tail -n 50 /var/log/tpe-ai-llama/current
```

## Rotation

When the Vast host becomes unavailable or the rental completes:

1. `vastai destroy instance <ID>` (keep the volume for same-host re-rent).
2. Rent a fresh offer on the **same host** and re-launch with
   `--link-volume <VOLUME_ID>`.
3. On boot, `entrypoint-check` sees `cutover_complete` and starts in private
   mode immediately — sshd on loopback only, model cache intact. `bootstrap.py`
   short-circuits via `CACHED_REUSE` and `/health` comes back in minutes.

If the host is gone, create a new volume on a new offer; `bootstrap.py` runs
the full download path.

## Smoke rental (≤ $1 all-in)

For validating image + role plumbing without a production rental:

- Rent the cheapest **single RTX 4090** offer (SM89, covered by the image's
  `-DCMAKE_CUDA_ARCHITECTURES="89;90;120"`). RTX 3090 is SM86 — not in the
  arch list, don't use.
- Create a **50 GB** scratch volume on that offer for smoke only:
  `vastai create volume <OFFER_ID> -s 50 -n tpe-smoke`.
- Launch using the ENTRYPOINT-mode command above.
- Validate: image pulls; `s6-svstat` shows services up; sshd answers via the
  Vast direct port; manual `tailscale up --authkey=<...>` enrolls under
  userspace-networking; `tailscale serve --tcp=22 tcp://127.0.0.1:22` works
  against pinned 1.98.9; `nc -zv <PUBLIC_IP> <DIRECT_PORT>` refuses after
  the config swap.
- **Known gap**: the full Ansible role expects the production DeepSeek
  manifest; running it end-to-end with a smoke-sized model requires a
  parallel smoke manifest + bypass of `config.py`'s model-alias validator.
  Current smoke-manifest fixture at `tests/fixtures/smoke-manifest.json`
  is a stub — fill the pinned revision + SHA at smoke time or skip the
  model activation step entirely.
- Teardown: `vastai destroy instance <ID>` then
  `vastai delete volume <VOLUME_ID>` so storage charges stop.

## Rollback to KVM mode

Set `tpe_ai_runtime: kvm` in `host_vars/tpe-ai-worker.yml` and rent a Vast
KVM offer (`vastai search offers vms_enabled=true ...`). The old
`vast-ai-worker-ssh-onboarding.md` runbook remains the operational
reference for that path.
