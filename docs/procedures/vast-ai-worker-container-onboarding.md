# TPE AI worker — Vast container-mode onboarding

Use the custom `ghcr.io/gitjames181/tpe-ai-worker` image in Vast's
**Docker ENTRYPOINT** mode. The NVIDIA kernel driver comes from the Vast
host; the image supplies Ubuntu 24.04, CUDA userspace libraries, the pinned
llama-server build, s6 and Tailscale.

Mount the Vast persistent volume at **`/workspace`**. The image links
`/var/lib/tpe-ai` to `/workspace/tpe-ai-state`, preserving the worker
helpers' existing paths while keeping models, Tailscale state, SSH host
keys and authorized keys on the volume. The image refuses ordinary
directories, read-only/temporary mounts and redirected state links.
Volumes remain tied to their physical machine; another machine needs a
new volume and a fresh model download. KVM keeps its existing directory.

The first live smoke test confirmed Vast rejects `/var/lib/tpe-ai` as a
mount target. Do not pass that path to `--mount-path` or try a second bind
mount through `--env`: the latter was ignored in the live test.

Image-pull, cache-reuse and warm-up timings are targets until measured.
A published candidate is not evidence of GPU inference acceptance.

## Prerequisites

- Controller with Ansible, the repository's collections, SOPS/age, SSH,
  the Vast CLI and a working Headscale connection.
- A clean sibling `tpe-ai-stack` checkout at the revision declared in
  `ansible/roles/tpe_ai_worker/defaults/main.yml`.
- Dedicated administrator and gateway tunnel keys. The role requires
  distinct Ed25519 keys and the controller key among the administrator keys.
- SOPS access to the fleet secrets in `ansible/vars/vault.yml`.
- The published candidate currently permits anonymous GHCR pulls; no pull
  token is needed for this digest. If package visibility is later made
  private, provision a separate read-only `vast_ghcr_pull_token`.
- For CI: `TPE_AI_STACK_PAT` with read-only Contents access to the private
  stack repository. GHCR publishing uses the workflow's `GITHUB_TOKEN`.

## 1. Select a published candidate

Open the successful
[image workflow](https://github.com/Gitjames181/tpe-infrastructure/actions/workflows/build-tpe-ai-worker-image.yml)
and copy its `ghcr.io/gitjames181/tpe-ai-worker@sha256:...` reference.
Use this immutable reference for the rental and `tpe_ai_image_ref`.
Keep `:stable` unchanged until production acceptance.

The corrected candidate was published on 2026-12-11 by
[run #7](https://github.com/Gitjames181/tpe-infrastructure/actions/runs/48826056895),
from infrastructure commit `029e5b302eee6748d94dac282e96643eb992d377`.
Its content tag is `9ed9757118aa`; deploy this Linux amd64 manifest:

```text
ghcr.io/gitjames181/tpe-ai-worker@sha256:27e9a983b14981bc70888bea2967e4b9d44f9e21ac37a8365137d0548495ce70
```

The enclosing OCI index in the workflow summary is
`sha256:0141bc06df695a087fafc2131bc8302af719063c49ea1b0724599207d51602a5`.
CI passed real Docker volume/recreation checks. The published image was
also inspected to confirm its state symlink, tested guard, `/init`
entrypoint and anonymous registry access. Live GPU/network acceptance
remains pending.

The first image (tag `74a267a0fc23`, digest beginning `7d96faac`)
failed at the rejected mount target. Do not reuse it. Start the retry from
a fresh checkout of `main`: the old uncommitted smoke helper's
`os.path.ismount(/var/lib/tpe-ai)` check is incompatible with the corrected
state alias.

A push affecting the Docker files or pinned defaults triggers CI. An empty
commit does not match the workflow's path filter. A cold CUDA build can take
about an hour on the hosted runner; subsequent builds can reuse its cache.

## 2. Select a machine and its volume offer

For the production RTX 5090 profile:

```sh
vastai search offers 'gpu_name=RTX_5090 num_gpus=8 rentable=true cuda_vers>=12.8 inet_down>=500 verified=true'
```

Record the GPU offer ID and its **machine ID**. Search storage on that exact
machine, then use the returned **volume offer ID** to create storage:

```sh
vastai search volumes 'machine_id=<MACHINE_ID> disk_space>=1500'
vastai create volume <VOLUME_OFFER_ID> -s 1500 -n tpe-ai-model-cache-<MACHINE_ID>
```

GPU offer IDs, volume offer IDs and created volume IDs are distinct.
Record the created volume ID and use it with `--link-volume`. Check the
storage and transfer charges as well as the GPU price before renting.

For `rtx_5090_x8`, require at least **800 GiB of RAM allocated to the
rental and 32 vCPUs**, plus the model volume. Check the rental allocation,
not merely the machine's total RAM: container facts currently read host
memory and do not account for a smaller cgroup memory limit.

## 3. Prepare controller access

Confirm Ansible can reach `tpe_ai_control_host` and run the existing
Headscale container before launching the worker. Set
`tpe_ai_headscale_user` to the user assigned to the worker policy
(`default` is the role's current default).

On a first production bootstrap, the role creates a single-use key with a
ten-minute expiry on that controller, stages it in a root-only file under
`/run`, enrolls the worker, then removes the file. No manually stored
`tpe_ai_tailscale_authkey` is consumed by this path. A same-volume
replacement keeps its existing Tailscale identity.

The small smoke test does not run the production role, so its temporary
node needs separate, scoped enrollment before the image's startup VPN
guard expires.

## 4. Launch with the image ENTRYPOINT

Vast's CLI defaults to SSH mode, which replaces the image startup.
An empty trailing `--args ''` selects ENTRYPOINT mode. Omit `--ssh`,
`--jupyter` and `--onstart-cmd`.

The CLI's `--env` string requires **`-e` before the variable**, plus
inner quotes around the public key because it contains spaces.
`--direct` alone does not publish port 22.

```sh
vastai create instance <GPU_OFFER_ID> \
  --image ghcr.io/gitjames181/tpe-ai-worker@sha256:27e9a983b14981bc70888bea2967e4b9d44f9e21ac37a8365137d0548495ce70 \
  --disk 50 \
  --link-volume <VOLUME_ID> --mount-path /workspace \
  --env '-p 22:22 -e TPE_AI_BOOT_ROOT_PUBKEY="<CONTROLLER_PUBKEY>"' \
  --direct \
  --label tpe-ai-worker \
  --cancel-unavail --raw \
  --args ''
```

Replace the public-key placeholder with the contents of
`~/.ssh/id_ed25519_tpe.pub`.

Anonymous registry access to this exact candidate manifest returned HTTP
200 on 2026-12-11. The launch therefore omits `--login`. If using a private
package instead, add `--login '-u <GHCR_USER> -p <READ_PAT> ghcr.io'`
with a read-only pull credential supplied securely on the controller.
Keep credential values out of committed files and shell history.

Wait for `vastai show instance <ID> --raw` to report running. Read the
actual public mapping for **container port 22/tcp**; do not assume it is
`direct_port_start`.

The launch-mode, environment and volume-ID semantics above were checked
against the [Vast CLI source](https://github.com/vast-ai/vast-cli/blob/master/vast.py).

## 5. Prove bootstrap access

The image prints its ED25519 host-key fingerprint in the instance logs.
Read it through Vast's authenticated logs/console and pin the matching
key on the controller before the strict Ansible connection.

```sh
ssh -i ~/.ssh/id_ed25519_tpe -p <MAPPED_SSH_PORT> root@<PUBLIC_IP>
```

Inside the container:

```sh
mountpoint /workspace
python3 /opt/tpe-ai/bin/check-state-volume.py
nvidia-smi --query-gpu=name --format=csv,noheader
cat /opt/tpe-ai/llama/current/SOURCE_PIN
/opt/tpe-ai/llama/current/llama-server --list-devices
s6-svstat /run/service/sshd /run/service/tailscaled
```

`entrypoint-check` and `tailscaled-up` are s6-rc oneshots, not supervised
longruns; inspect their state with `s6-rc -a list`. On first boot,
`tailscaled-up` waits for enrollment. Enroll promptly after bootstrap SSH
becomes available.

## 6. Deploy a production-sized worker

Use a local bootstrap inventory overlay; keep public endpoints out of the
steady-state inventory. Create `.local/ai-worker-container-bootstrap.yml`
from the repository root and fill all placeholders:

```yaml
all:
  children:
    ai_workers:
      hosts:
        tpe-ai-worker:
          ansible_host: <PUBLIC_IP>
          ansible_port: <MAPPED_SSH_PORT>
          ansible_user: root
          ansible_ssh_private_key_file: ~/.ssh/id_ed25519_tpe
          tpe_ai_bootstrap: true
          tpe_ai_runtime: container
          tpe_ai_hardware_profile: rtx_5090_x8
          tpe_ai_image_ref: ghcr.io/gitjames181/tpe-ai-worker@sha256:27e9a983b14981bc70888bea2967e4b9d44f9e21ac37a8365137d0548495ce70
          tpe_ai_tunnel_public_key: "<DEDICATED_GATEWAY_ED25519_PUBLIC_KEY>"
          tpe_ai_worker:
            vast_instance_id: "<INSTANCE_ID>"
            vast_host_id: "<HOST_ID>"
            vast_machine_id: "<MACHINE_ID>"
            vast_volume_id: "<VOLUME_ID>"
            image_expected: ghcr.io/gitjames181/tpe-ai-worker@sha256:27e9a983b14981bc70888bea2967e4b9d44f9e21ac37a8365137d0548495ce70
```

Run from the Ansible directory so its configuration and collection paths
are used. The playbook loads SOPS itself; no separate Ansible-vault password
extraction is needed:

```sh
cd ansible
ansible-playbook -i inventory/hosts.yml \
  -i ../.local/ai-worker-container-bootstrap.yml \
  playbooks/tpe-ai-worker.yml --limit tpe-ai-worker
```

The container branch:

1. Requires the mounted volume, matching baked source pin and production
   hardware capacity before model preparation.
2. Enrolls userspace Tailscale and installs persistent administrator and
   forwarding keys.
3. Applies the Headscale ACL and publishes SSH with
   `tailscale serve --bg --tcp=22 tcp://127.0.0.1:22`.
4. Proves gateway TCP reachability and a new authenticated controller
   connection over the private endpoint **before** changing SSH listeners.
5. Validates the private sshd configuration, switches it to loopback and
   reconnects. Records `cutover_complete` only after private SSH succeeds
   and the actual SSH socket is loopback-only.
6. Audits listening sockets and the effective forwarding-only SSH policy.
7. Writes `worker.json` and reconciles the s6 model chain: stop inference,
   run model preparation, then start inference only if preparation succeeds.
8. Waits for local `/health` and runs the production acceptance checks.

The gateway key is restricted to local forwarding to
`127.0.0.1:11434`; it cannot open SSH sessions or remote forwards.
Headscale ACLs identify the peer before userspace proxying replaces its
source address with loopback.

## 7. Verify and record acceptance

From the controller:

```sh
nc -zv <PUBLIC_IP> <MAPPED_SSH_PORT>       # must not connect
ssh -i ~/.ssh/id_ed25519_tpe root@<VPN_IP>
```

Inside the worker:

```sh
cat /var/lib/tpe-ai/state/cutover_complete
cat /var/lib/tpe-ai/models/CACHED_REUSE
s6-svstat /run/service/tpe-ai-llama
curl --fail http://127.0.0.1:11434/health
```

Service output goes to the container logs. The current image does not
install an s6 log service at `/var/log/tpe-ai-llama/current`.

Record the image digest, source pins, machine/volume IDs, observed timings
and inference result. Promote only the exact accepted digest to `:stable`.

## Rotation and restart

For same-machine recreation, retain the volume and attach it at
`/workspace` in the new container. Persisted Tailscale state, SSH host keys and `cutover_complete`
restore private SSH.

**Re-run the playbook through the generated private inventory after a
restart or recreation.** The default s6 bundle deliberately excludes the
model chain; a recreated container also needs Ansible to re-emit
`/etc/tpe-ai/worker.json`. Private boot alone does not restart inference.

`CACHED_REUSE` allows the unchanged manifest and correctly sized regular
shards to skip rehashing after activation. It is a reuse check, not a fresh
cryptographic verification. Use `TPE_AI_FORCE_VERIFY=1` with the bootstrap
helper for a deliberate full verification while inference is stopped.

A different physical machine needs a new volume. Stopping an instance is
not a proof of successful recreation, and retained storage may still incur
charges.

## Budget smoke test

Use a single RTX 4090 and a 50 GB volume on the same machine. SM89 is
included in the image; RTX 3090's SM86 is not. Target less than $1/hour and
keep the total GPU, storage and transfer cost within the agreed smoke
budget.

Search without creating a rental:

```sh
vastai search offers \
  'gpu_name=RTX_4090 num_gpus=1 cpu_arch=amd64 cuda_vers>=12.8 rentable=true verified=true direct_port_count>=1 dph_total<1' \
  --type on-demand --storage 50 --order dph_total --limit 5 --raw
```

The search price includes the requested container storage; inspect separate
volume and transfer charges before choosing an offer. Use the returned
machine ID to search for a 50 GB volume on the same machine. Launch with
the pinned image above and label the disposable instance `tpe-ai-smoke`.

Use `search volumes` for that machine and then:

```sh
vastai create volume <VOLUME_OFFER_ID> -s 50 -n tpe-smoke
```

Validate image pull, mounted storage, `nvidia-smi`, llama-server
`--list-devices`, userspace Tailscale and SSH cutover. **Do not run the
production role against this small rental:** it correctly rejects the
GPU count, RAM and model-storage capacity.

`tests/fixtures/smoke-manifest.json` pins the official Qwen 0.5B Q4_K_M
GGUF at revision `9217f5db79a29953eb74d5343926648285ec7e67`, including its
SHA256 and 491,400,032-byte size. Use the diagnostic helper from the
controller, with the verified SSH endpoint (public during bootstrap or
private after cutover). Complete the smoke node's scoped Headscale
enrollment first so the startup VPN guard does not time out during testing:

```sh
scp -i ~/.ssh/id_ed25519_tpe -P <SSH_PORT> \
  scripts/ai_worker_image_smoke.py tests/fixtures/smoke-manifest.json \
  root@<SSH_HOST>:/tmp/
ssh -i ~/.ssh/id_ed25519_tpe -p <SSH_PORT> root@<SSH_HOST> \
  'python3 /tmp/ai_worker_image_smoke.py /tmp/smoke-manifest.json'
```

The helper requires the mounted volume and CUDA0 before downloading. It
checks the small model's hash, runs a temporary server on loopback port
11439, requires `/health`, generated text and full GPU layer placement,
then shuts that server down. The production model configuration and s6
model chain are not changed. This proves small-model GPU inference only;
DeepSeek capacity, quality and performance still need production acceptance.
SSH cutover and the gateway path must also be checked separately.

Destroy the smoke instance and delete its scratch volume when finished.
Retain the production model volume only when ongoing storage cost is intended.

## KVM rollback

Set `tpe_ai_runtime: kvm` **and rent a KVM-capable offer**, then point the
inventory at that guest. The runtime flag cannot convert a live container
to a VM. Follow `vast-ai-worker-ssh-onboarding.md` for the KVM path.
