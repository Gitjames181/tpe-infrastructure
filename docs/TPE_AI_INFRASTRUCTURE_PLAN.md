# Persistent TPE AI infrastructure

Prepared 24 November 2026 for PROJ15. This change is opt-in and does not rent a GPU or deploy containers.

## Service boundary

The existing ARM64 compute host `tpe-px1-rmt1` provides the stable private endpoint `https://ai.tpe`. The new private `Gitjames181/tpe-ai-stack` repository owns a Komodo Stack named `ai-stack`, checked out at `/opt/stacks/tpe-ai-stack`. Its gateway and SSH tunnel run on this host; Ollama runs on the rented GPU. Ollama on the VPS alone would not use a remote GPU.

Ansible owns host DNS, TLS, secret files and the private nginx ingress. Komodo owns the application lifecycle, with Resource Sync disabled and `auto_update=false`, following the current tpe-support policy. Changing host secrets or the rental endpoint requires recreating both application containers; replacing a bind-mounted file alone does not rotate the running credential.

The existing `tpe-gpu-worker.yml` remains the separate enrichment-session profile. Do not attach a persistent inference rental to its session teardown, callback credentials or VM driver installation.

| Component | Contract |
|---|---|
| Host role | `tpe_ai_host`, disabled by default |
| Narrow host playbook | `ansible/playbooks/tpe-ai-host.yml` |
| Container worker playbook | `ansible/playbooks/tpe-ai-worker.yml` |
| Gateway host group | `ai_gateways`, initially tpe-px1-rmt1 |
| Rental inventory | `ai_workers`, empty until a specific rental is selected |
| Private DNS | `ai.tpe` to the gateway VPN address, only when enabled |
| Host ingress | VPN address only, TLS to host-loopback port 11435 |
| Application port | `127.0.0.1:11435`, never public |
| Rental inference bind | `127.0.0.1:11434` inside the Vast container |
| Public control path | Verified SSH endpoint and mapped provider port |

The gateway and tunnel share a container network namespace. This allows the gateway to reach the tunnel's loopback socket without opening an unauthenticated host or container-network service.

## Enable the host

Use the existing SOPS workflow. Put these values in the encrypted infrastructure vault:

- `vault_tpe_ai_vast_ssh_private_key`: dedicated rental access key.
- `vault_tpe_ai_api_tokens`: mapping of distinct caller labels to distinct 32-128 character URL-safe tokens.
- `vault_tpe_ai_tls_certificate_pem`: dedicated certificate chain containing the exact DNS SAN `ai.tpe`.
- `vault_tpe_ai_tls_private_key_pem`: its private key.

Set non-secret host variables:

```yaml
tpe_ai_enabled: true
tpe_ai_vast_ssh_host: SELECTED_PUBLIC_HOST
tpe_ai_vast_ssh_port: SELECTED_MAPPED_SSH_PORT
tpe_ai_vast_ssh_user: root
tpe_ai_vast_known_hosts: VERIFIED_KNOWN_HOSTS_RECORD
```

Verify the host key independently; `ssh-keyscan` alone is not verification. The initial DNS contract is specifically `ai.tpe`; changing `tpe_ai_hostname` also requires a matching DNS change. Do not reuse the existing estate certificate without checking its SANs. Clients must trust the issuer rather than disabling certificate verification.

From the existing Ansible control environment:

```sh
cd ansible
ansible-playbook playbooks/tpe-ai-host.yml --check --diff
ansible-playbook playbooks/tpe-ai-host.yml
```

Deploy the existing Technitium role through the normal control-host procedure to reconcile the conditional DNS record. The compute playbook includes the same host role under the `tpe_ai` tag. Ansible does not create a Komodo Stack, clone the application or bring containers up.

## Configure the rental

Build the custom image from `tpe-ai-stack/vast/Dockerfile` on an amd64 builder, publish it privately and record the immutable image digest. Select Vast's SSH launch mode and set `/opt/tpe-ai/start.sh` as the on-start command. Run `nvidia-smi` before relying on the instance. No host driver, systemd or Docker installation is performed inside this container.

Copy `inventory/ai-workers.example.yml` outside Git and supply the actual public SSH endpoint, mapped port, identity and verified known-hosts file. Inventory can override model, context and expected digest. Keep the application alias `tpe-code:latest` stable.

```sh
ANSIBLE_HOST_KEY_CHECKING=True ansible-playbook -i /secure/ai-workers.yml playbooks/tpe-ai-worker.yml --check --diff
ANSIBLE_HOST_KEY_CHECKING=True ansible-playbook -i /secure/ai-workers.yml playbooks/tpe-ai-worker.yml
```

The playbook writes non-secret configuration and reconciles a container-compatible supervisor. Completion does not mean the model has downloaded or is usable. Inspect bootstrap completion and `/workspace/tpe-ai/model-lock.json`, then exercise streaming inference through the private endpoint. Record the full model digest externally before replacing the rental.

## Today's sequence and acceptance

1. Publish the private stack repository and this infrastructure change.
2. Build the images and select one priced on-demand GPU trial. Start with one 24 GB GPU and Qwen3-Coder 30B at 16K context as a measured pilot, not a guaranteed fit or Sonnet replacement.
3. Configure the worker, SOPS material, host role and DNS; explicitly deploy `ai-stack` in Komodo.
4. Prove authentication, blocked management endpoints, TLS trust, streamed output, GPU residency and a real tool/edit/test cycle.
5. Stop/start the rental and verify on-start execution, tunnel recovery and inference. Record image/model digests and the instance contract.
6. Resume one bounded PROJ15 coding task. Consider a long-term/reserved contract only after the trial and recovery pass.

The cost policy is zero paid inference APIs or model subscriptions; server rental is permitted. No numeric rental ceiling or funded always-on policy has been supplied. Compute, disk and bandwidth must all be assessed against the actual offer; a stopped rental may still incur storage charges. This initial change has no automatic provider spend cap or lifecycle controller.

## Validation and rollback

Local verification covers the host role in Ansible check mode with synthetic credentials, worker playbook syntax and YAML parsing. The stack includes actual nginx tests against a mocked inference backend plus worker configuration/digest and SSH validation tests. Container builds, ARM64 execution, SOPS-backed production checks, GPU residency and real coding quality remain deployment gates.

If access must be withdrawn, stop `ai-stack` in Komodo. Setting `tpe_ai_enabled=false` skips future provisioning; it does not remove existing files, DNS or containers. Restore the previous reviewed configuration/source/image versions for rollback. Destroying or reserving a rental is a separate provider operation; no such operation is performed by these playbooks.

See the stack's `PLAN.md`, `RUNBOOK.md` and `REMAINING-WORK.md` for image builds, endpoint/client configuration, recovery and remaining work. The user's stated 269 pending PROJ15 tasks have not been marked complete by this infrastructure preparation.
