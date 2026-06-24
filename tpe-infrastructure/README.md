# TPE Infrastructure

A Thrilling Pursuit Enterprises — Production Infrastructure as Code.
Company No. 15624052 | Incorporated in England and Wales

## Quick Start

```bash
# 1. Generate age key (once only)
age-keygen -o ~/.age/tpe.key

# 2. Add public key to .sops.yaml, then fill vault
sops ansible/vars/vault.yml

# 3. Provision servers on Hetzner
cd terraform && terraform init && terraform apply

# 4. Note public IPs, set in inventory, run bootstrap
cd ansible && ansible-playbook playbooks/bootstrap.yml

# 5. Switch inventory to VPN IPs (172.20.x.1), configure each server
ansible-playbook playbooks/tpe-px1.yml
ansible-playbook playbooks/tpe-px1-rmt1.yml
ansible-playbook playbooks/tpe-dbx1.yml

# 6. Register Periphery in Komodo UI, deploy Control Stack via Komodo
```

## Server Map

| Server | Role | VPN IP | Hetzner Type |
|--------|------|--------|--------------|
| tpe-px1 | Control Plane | 172.20.1.1 | CX22 |
| tpe-px1-rmt1 | Compute / Runtime | 172.20.2.1 | CAX41 |
| tpe-dbx1 | Database | 172.20.3.1 | CX32 |

## Structure

- `terraform/` — Server provisioning (Hetzner Cloud)
- `ansible/` — Host configuration (roles run on each server)
- `stacks/control/` — Control Stack compose (managed by Komodo)

## Key Principle

Git is the source of truth. Ansible owns host config. Komodo owns stacks.
After initial setup, push to Git — everything reconciles automatically.
