# Terraform — Server Provisioning

Provisions the three Hetzner Cloud servers and an SSH key resource. Only needed on initial setup or when rebuilding from scratch.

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

| Resource | Details |
|----------|---------|
| tpe-px1 | CX22, Falkenstein — Control Plane |
| tpe-px1-rmt1 | CAX41 (ARM64), Falkenstein — Compute / Runtime |
| tpe-dbx1 | CX32 (ARM64), Falkenstein — Database |
| SSH key | Uploads `~/.ssh/id_rsa.pub` to Hetzner, attached to all servers |

## Files

- `main.tf` — resource definitions
- `terraform.tfvars.example` — template for required variables (safe to commit)
- `terraform.tfvars` — actual secrets, gitignored
- `terraform.tfstate` — state file, gitignored (keep a remote backend or back up manually)
