# Terraform — Server Provisioning

> ## ⚠ Never applied, and do not apply it as written
>
> **Status: unapplied reference template.** There is no `terraform.tfstate`, no `.terraform/` and no
> `terraform.tfvars` here, and the live firewalls are named nothing like the resource in `main.tf`.
> The running estate was provisioned by hand. Reviewed 2026-09-10.
>
> Three defects would bite immediately, so fix them before any first `apply`:
>
> | Defect | Consequence |
> |---|---|
> | `tpe_px1_rmt1` is declared as a Hetzner `cax41` | **rmt1 is a netcup VPS.** Applying this provisions a *fourth* server alongside the real one, charged monthly, that nothing in `ansible/inventory/` points at. rmt1 should have no resource here at all. |
> | `hcloud_firewall.tpe_firewall` opens **51820/udp** and not 41641/udp | 51820 was NetBird's port and NetBird is decommissioned. The current VPN is Headscale/Tailscale on **41641/udp**. Applying this closes the VPN's direct path and opens a port nothing listens on. |
> | The same firewall opens neither 80 nor 443 | tpe-px1 is the estate's only public ingress and terminates `headscale.thrillingpursuit.org` — which is the **tailnet enrollment path**. Attaching this firewall to px1 would strand every new peer and break ACME renewal. |
>
> Two smaller inaccuracies in the table below, uncorrected in `main.tf`: the SSH key resource
> uploads `~/.ssh/id_rsa.pub` while the estate's actual key is `~/.ssh/id_ed25519_tpe`, and `cx32`
> is an amd64 type, not ARM64 — the ARM line is `cax`.
>
> The authority for the provider firewall layer is `docs/TPE_External_Firewall_SOP.md`. The
> authority for addresses is `ansible/inventory/`. This directory is the authority for nothing
> until it has been corrected and applied once.

Provisions Hetzner Cloud servers and an SSH key resource. Only needed on initial setup or when rebuilding from scratch.

## Usage

```bash
cd terraform

# 1. Copy the example vars file and fill in your Hetzner API token
cp terraform.tfvars.example terraform.tfvars
# edit terraform.tfvars: set hcloud_token

# 2. Init and apply
terraform init
terraform apply

# 3. Copy the output IPs into ansible/inventory/hosts.yml
#    Set ansible_host for tpe-px1, tpe-px1-rmt1, tpe-dbx1
terraform output
```

## What it creates

| Resource | Details | Matches reality? |
|----------|---------|---|
| tpe-px1 | CX22, Falkenstein — Control Plane | Yes (amd64) |
| tpe-px1-rmt1 | CAX41 (ARM64), Falkenstein — Compute / Runtime | **No — this host is a netcup VPS.** Remove the resource. |
| tpe-dbx1 | CX32, Falkenstein — Database | Type is right; the old "(ARM64)" label was wrong — `cx32` is amd64 |
| `hcloud_firewall.tpe_firewall` | 22/tcp + 51820/udp in, all out | **No — see the warning above.** Wrong VPN port, missing 80/443 |
| SSH key | Uploads `~/.ssh/id_rsa.pub` | **No** — the estate's key is `~/.ssh/id_ed25519_tpe` |

## Files

- `main.tf` — resource definitions
- `terraform.tfvars.example` — template for required variables (safe to commit)
- `terraform.tfvars` — actual secrets, gitignored
- `terraform.tfstate` — state file, gitignored (keep a remote backend or back up manually)
