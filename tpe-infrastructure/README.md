# TPE Infrastructure

A Thrilling Pursuit Enterprises — Production Infrastructure as Code.
Company No. 15624052 | Incorporated in England and Wales

## Quick Start

```bash
# 1. Generate age key (once only)
age-keygen -o ~/.age/tpe.key

# 2. Add public key to .sops.yaml, fill in vault secrets, then encrypt
sops ansible/vars/vault.yml

# 3. Install required Ansible collections
cd ansible && ansible-galaxy collection install -r requirements.yml

# 4. Provision servers on Hetzner
cd ../terraform && terraform init && terraform apply

# 5. Set public IPs from Terraform output in ansible/inventory/hosts.yml
#    Deploy NetBird management server and enroll all servers into VPN
cd ../ansible && ansible-playbook playbooks/netbird-init.yml

# 6. Run full bootstrap (SSH locks down to VPN after this)
ansible-playbook playbooks/bootstrap.yml

# 7. Switch inventory ansible_host values to VPN IPs (172.20.x.1), configure each server
ansible-playbook playbooks/tpe-px1.yml
ansible-playbook playbooks/tpe-px1-rmt1.yml
ansible-playbook playbooks/tpe-dbx1.yml

# 8. Register Periphery in Komodo UI, deploy Control Stack via Komodo
```

> All playbooks must be run from the `ansible/` directory so that `ansible.cfg` is picked up correctly.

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

## Post-Deployment Checklist

After all playbooks complete, verify each service is healthy:

### All Servers
- [ ] NetBird VPN enrolled — `netbird status` shows `Connected` (see note below)
- [ ] VPN IPs reachable — `ping 172.20.1.1`, `172.20.2.1`, `172.20.3.1`
- [ ] UFW active — `ufw status` shows default deny with expected rules
- [ ] Fail2ban running — `systemctl status fail2ban`
- [ ] CrowdSec running — `cscli metrics` returns data
- [ ] Netdata accessible at `http://<vpn-ip>:19999`

### tpe-px1 (Control Plane)
- [ ] Komodo Core UI accessible at `http://172.20.1.1:9090`
- [ ] Komodo MongoDB healthy — `docker ps` shows `komodo-mongo` running
- [ ] Technitium DNS accessible at `http://172.20.1.1:5380`
- [ ] DNS resolving — `dig @172.20.1.1 google.com` returns results

### tpe-dbx1 (Database)
- [ ] Postgres healthy — `docker exec postgres pg_isready`
- [ ] pgBouncer healthy — `docker ps` shows `pgbouncer` running
- [ ] Redis healthy — `docker exec redis redis-cli ping` returns `PONG`
- [ ] WAL-G backup test — `docker exec postgres wal-g backup-list`

### tpe-px1-rmt1 (Compute)
- [ ] Komodo Periphery registered in Komodo UI
- [ ] Netdata streaming — metrics from tpe-px1 and tpe-dbx1 visible in parent dashboard

### Final
- [ ] Switch `ansible_host` values in `inventory/hosts.yml` back to VPN IPs
- [ ] Commit updated inventory to Git

## NetBird Bootstrap

On a cold start, run `netbird-init.yml` first. This deploys the self-hosted NetBird management server on tpe-px1, generates a setup key, and enrolls all three servers automatically — before `bootstrap.yml` locks down SSH to VPN only.

```bash
# Cold start — run in order:
ansible-playbook playbooks/netbird-init.yml   # deploy management + enroll all servers
ansible-playbook playbooks/bootstrap.yml       # full hardening (VPN already up, SSH locks down)
```

After this, all subsequent runs go over VPN and SSH is never exposed publicly again.

## Key Principle

Git is the source of truth. Ansible owns host config. Komodo owns stacks.
After initial setup, push to Git — everything reconciles automatically.
