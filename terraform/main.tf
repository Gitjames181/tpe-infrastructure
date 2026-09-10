# =============================================================================
# TPE INFRASTRUCTURE — TERRAFORM
#
# ⚠ NEVER APPLIED. DO NOT `terraform apply` THIS AS WRITTEN. Reviewed 2026-09-10.
#
# There is no tfstate, no .terraform/ and no tfvars in this directory, and the live Hetzner
# firewalls are named nothing like the resource below. The running estate was built by hand.
# Three defects would cost money or connectivity on a first apply:
#
#   1. tpe_px1_rmt1 is declared as a Hetzner cax41. That host is a NETCUP VPS. Applying this
#      creates a FOURTH server that nothing in ansible/inventory/ points at. Delete the resource.
#   2. tpe_firewall opens 51820/udp — NetBird's port. NetBird is decommissioned; the VPN is
#      Headscale/Tailscale on 41641/udp, which is not opened here at all.
#   3. tpe_firewall opens neither 80 nor 443, and tpe-px1 is the estate's only public ingress —
#      it terminates headscale.thrillingpursuit.org, which is the tailnet ENROLLMENT path.
#      Attaching this to px1 strands every new peer and breaks ACME renewal.
#
# Authority for the provider firewall layer: docs/TPE_External_Firewall_SOP.md
# Authority for addresses and host→provider mapping: ansible/inventory/
#
# Servers: tpe-px1 (Hetzner, amd64), tpe-dbx1 (Hetzner, amd64), tpe-px1-rmt1 (NETCUP, aarch64)
# VPN overlay: self-hosted Headscale + Tailscale on 100.64.0.0/10 — not NetBird
# =============================================================================

terraform {
  required_version = ">= 1.6.0"
  required_providers {
    hcloud = {
      source  = "hetznercloud/hcloud"
      version = "~> 1.47"
    }
  }
}

# -----------------------------------------------------------------------------
# PROVIDER
# Set HCLOUD_TOKEN in environment — never hardcode
# export HCLOUD_TOKEN=your_token_here
# -----------------------------------------------------------------------------
provider "hcloud" {
  token = var.hcloud_token
}

# =============================================================================
# VARIABLES
# =============================================================================

variable "hcloud_token" {
  description = "Hetzner Cloud API token"
  type        = string
  sensitive   = true
}

variable "ssh_public_key" {
  description = "SSH public key for server access"
  type        = string
}

variable "location" {
  description = "Primary Hetzner datacenter location"
  type        = string
  default     = "nbg1" # Nuremberg — change to fsn1 (Falkenstein) or hel1 (Helsinki) if preferred
}

# =============================================================================
# SSH KEY
# Uploads your public key to Hetzner — referenced by all servers
# =============================================================================

resource "hcloud_ssh_key" "tpe_key" {
  name       = "tpe-ops-key"
  public_key = var.ssh_public_key
}

# =============================================================================
# PRIVATE NETWORK
# Internal Hetzner network for low-latency inter-server traffic
# Sits beneath the NetBird VPN overlay — not a replacement for it
# =============================================================================

resource "hcloud_network" "tpe_network" {
  name     = "tpe-private-network"
  ip_range = "10.0.0.0/8"
}

resource "hcloud_network_subnet" "tpe_subnet" {
  network_id   = hcloud_network.tpe_network.id
  type         = "cloud"
  network_zone = "eu-central"
  ip_range     = "10.0.1.0/24"
}

# =============================================================================
# FIREWALL
# Applied to all servers at the Hetzner level (before OS firewall)
# UFW handles OS-level rules — this is the outer perimeter
# =============================================================================

resource "hcloud_firewall" "tpe_firewall" {
  name = "tpe-firewall"

  # SSH — restricted to your operator IP (set in tfvars)
  rule {
    direction  = "in"
    protocol   = "tcp"
    port       = "22"
    source_ips = var.operator_ips
  }

  # ⚠ WRONG PORT — this is NetBird's 51820 and NetBird no longer exists. The VPN is
  # Headscale/Tailscale, which uses 41641/udp. Left as-is rather than silently "fixed" because
  # nothing here has ever been applied and a plausible-looking correction in an unapplied,
  # otherwise-wrong file invites someone to trust the rest of it. Change it as part of correcting
  # the whole resource, against docs/TPE_External_Firewall_SOP.md §1, not on its own.
  #
  # Also missing from this firewall: 80/tcp and 443/tcp, which tpe-px1 requires. See the banner.
  rule {
    direction  = "in"
    protocol   = "udp"
    port       = "51820"
    source_ips = ["0.0.0.0/0", "::/0"]
  }

  # All outbound allowed
  rule {
    direction       = "out"
    protocol        = "tcp"
    port            = "any"
    destination_ips = ["0.0.0.0/0", "::/0"]
  }

  rule {
    direction       = "out"
    protocol        = "udp"
    port            = "any"
    destination_ips = ["0.0.0.0/0", "::/0"]
  }

  rule {
    direction       = "out"
    protocol        = "icmp"
    destination_ips = ["0.0.0.0/0", "::/0"]
  }
}

variable "operator_ips" {
  description = "Your operator IP(s) allowed SSH access during bootstrap"
  type        = list(string)
  default     = ["0.0.0.0/0"] # CHANGE THIS to your actual IP before apply
}

# =============================================================================
# SERVER DEFINITIONS
# =============================================================================

# -----------------------------------------------------------------------------
# tpe-px1 — Control Plane
# Komodo Core + MongoDB + Technitium DNS + NetBird server
# Lightweight — management only, no heavy workloads
# -----------------------------------------------------------------------------
resource "hcloud_server" "tpe_px1" {
  name        = "tpe-px1"
  server_type = "cx22"        # 2 vCPU / 4 GB RAM / 40 GB SSD
  image       = "ubuntu-24.04"
  location    = var.location
  ssh_keys    = [hcloud_ssh_key.tpe_key.id]
  firewall_ids = [hcloud_firewall.tpe_firewall.id]

  network {
    network_id = hcloud_network.tpe_network.id
    ip         = "10.0.1.1"
  }

  labels = {
    role        = "control"
    environment = "production"
    managed_by  = "terraform"
  }

  # Minimal cloud-init — Ansible handles all real configuration
  user_data = <<-EOF
    #cloud-config
    package_update: true
    package_upgrade: true
    packages:
      - python3
      - python3-pip
    runcmd:
      - hostnamectl set-hostname tpe-px1
  EOF

  depends_on = [hcloud_network_subnet.tpe_subnet]
}

# -----------------------------------------------------------------------------
# tpe-px1-rmt1 — Compute / Build / Runtime
# Komodo Periphery + Docker + Control Stack (all business services)
# 18 ARM vCPUs, 64 GB RAM — the workhorse
# -----------------------------------------------------------------------------
resource "hcloud_server" "tpe_px1_rmt1" {
  name        = "tpe-px1-rmt1"
  server_type = "cax41"       # 16 ARM vCPU / 32 GB RAM / 300 GB SSD
  image       = "ubuntu-24.04"
  location    = var.location
  ssh_keys    = [hcloud_ssh_key.tpe_key.id]
  firewall_ids = [hcloud_firewall.tpe_firewall.id]

  network {
    network_id = hcloud_network.tpe_network.id
    ip         = "10.0.1.2"
  }

  labels = {
    role        = "compute"
    environment = "production"
    managed_by  = "terraform"
  }

  user_data = <<-EOF
    #cloud-config
    package_update: true
    package_upgrade: true
    packages:
      - python3
      - python3-pip
    runcmd:
      - hostnamectl set-hostname tpe-px1-rmt1
  EOF

  depends_on = [hcloud_network_subnet.tpe_subnet]
}

# -----------------------------------------------------------------------------
# tpe-dbx1 — Database Server
# Postgres 16 + pgBouncer + Redis + WAL-G
# Stateful — never runs application code
# -----------------------------------------------------------------------------
resource "hcloud_server" "tpe_dbx1" {
  name        = "tpe-dbx1"
  server_type = "cx32"        # 4 vCPU / 8 GB RAM / 80 GB SSD
  image       = "ubuntu-24.04"
  location    = var.location
  ssh_keys    = [hcloud_ssh_key.tpe_key.id]
  firewall_ids = [hcloud_firewall.tpe_firewall.id]

  network {
    network_id = hcloud_network.tpe_network.id
    ip         = "10.0.1.3"
  }

  labels = {
    role        = "database"
    environment = "production"
    managed_by  = "terraform"
  }

  user_data = <<-EOF
    #cloud-config
    package_update: true
    package_upgrade: true
    packages:
      - python3
      - python3-pip
    runcmd:
      - hostnamectl set-hostname tpe-dbx1
  EOF

  depends_on = [hcloud_network_subnet.tpe_subnet]
}

# =============================================================================
# HETZNER OBJECT STORAGE BUCKET — WAL-G backups
# =============================================================================

resource "hcloud_primary_ip" "tpe_px1_ip" {
  name          = "tpe-px1-ip"
  datacenter    = "${var.location}-dc3"
  type          = "ipv4"
  assignee_type = "server"
  auto_delete   = false
}

# =============================================================================
# OUTPUTS
# Used by Ansible inventory after provisioning
# =============================================================================

output "tpe_px1_public_ip" {
  description = "tpe-px1 public IP — use for bootstrap SSH"
  value       = hcloud_server.tpe_px1.ipv4_address
}

output "tpe_px1_rmt1_public_ip" {
  description = "tpe-px1-rmt1 public IP — use for bootstrap SSH"
  value       = hcloud_server.tpe_px1_rmt1.ipv4_address
}

output "tpe_dbx1_public_ip" {
  description = "tpe-dbx1 public IP — use for bootstrap SSH"
  value       = hcloud_server.tpe_dbx1.ipv4_address
}

output "private_network_id" {
  description = "Hetzner private network ID"
  value       = hcloud_network.tpe_network.id
}
