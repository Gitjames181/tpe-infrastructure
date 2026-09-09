**A THRILLING PURSUIT ENTERPRISES**

**External Firewall SOP**

Standard Operating Procedure | Build Phase & Production Phase | Ansible Playbook

|  | **tpe-px1** | **tpe-px1-rmt1** | **tpe-dbx1** |
| --- | --- | --- | --- |
| Provider | Hetzner Cloud | netcup VPS | Hetzner Cloud |
| Firewall | tpe-production-firewall-px1 | tpe-policy (SCP) | tpe-production-firewall-dbx1 |
| Role | Control Plane / NetBird Mgmt | Compute / Runtime | Database |
| Public IP | 89.167.82.220 | 152.53.116.230 | 204.168.152.247 |
| VPN IP | 100.66.201.11 | 100.126.51.211 | 100.115.16.40 |

This SOP defines the exact inbound and outbound firewall rules that must be applied at the cloud provider level (Hetzner Console and netcup SCP) for each phase of the TPE deployment lifecycle. It is the authoritative reference for all external firewall configuration.

# **1. Firewall Architecture Overview**

TPE uses a two-layer firewall model. The outer layer is managed at the cloud provider level (Hetzner Firewall / netcup SCP Firewall Policy). The inner layer is UFW managed by Ansible on each server. Both layers are required. Neither is a substitute for the other.

| **Layer** | **Tool** | **Managed By** | **Purpose** |
| --- | --- | --- | --- |
| Outer (provider) | Hetzner Firewall / netcup SCP | Manually via console or Ansible | First line — drops traffic before it reaches the OS |
| Inner (OS) | UFW (Uncomplicated Firewall) | Ansible role: ufw | Second line — VPN-subnet restriction, service isolation |

|  |  |
| --- | --- |
| **PRINCIPLE** | The public internet must never reach any TPE service directly. Only two things are publicly exposed on any server: WireGuard UDP 51820 (NetBird VPN) and SSH TCP 22 during the build phase only. Everything else routes over the VPN. |

## **1.1 Phase Definitions**

| **Phase** | **Description** | **SSH Open Publicly?** | **Duration** |
| --- | --- | --- | --- |
| BUILD | Servers freshly provisioned. VPN not yet active. Ansible bootstrap running over public IPs. | Yes — TCP 22 from any | Until VPN confirmed active on all nodes |
| PRODUCTION | VPN active and verified. All inter-server traffic over NetBird overlay. SSH accessible via VPN only. | No — remove from provider firewall | Permanent |

|  |  |
| --- | --- |
| **ACTION** | Transition from BUILD to PRODUCTION firewall rules is a manual step performed once, immediately after confirming SSH access to all three servers via their VPN IPs. Remove SSH TCP 22 from provider firewalls at that point. |

# **2. tpe-px1 — Hetzner Cloud (tpe-production-firewall-px1)**

tpe-px1 is the control plane. It runs the NetBird management stack (management API, signal server, STUN/TURN relay, dashboard) plus Komodo Core and Technitium DNS. It has the most public-facing ports during the build phase because NetBird management must be reachable by all peers during initial enrollment.

|  |  |
| --- | --- |
| **PHASE 1**  **BUILD** | Active from first provision until VPN is confirmed on all three servers |

### **Inbound — Build Phase**

| **Rule Name** | **Protocol** | **Port / Range** | **Source** | **Reason** | **Phase** |
| --- | --- | --- | --- | --- | --- |
| SSH | TCP | 22 | Any IPv4, Any IPv6 | Bootstrap Ansible access before VPN is active |
| ICMP | ICMP | — | Any IPv4, Any IPv6 | Ping / connectivity testing during build |
| NetBird WireGuard | UDP | 51820 | Any IPv4, Any IPv6 | VPN peer formation — must be public |
| NetBird Management API | TCP | 8090 | Any IPv4, Any IPv6 | Peer enrollment calls management HTTP API |
| NetBird Signal Server | TCP | 10000 | Any IPv4, Any IPv6 | Peer-to-peer signalling during VPN formation |
| NetBird STUN (coturn) | UDP | 3478 | Any IPv4, Any IPv6 | NAT traversal for peer connections |
| NetBird TURN Relay | UDP | 49125–65535 | Any IPv4, Any IPv6 | TURN relay range for coturn |
| NetBird Relay Server | TCP | 33080 | Any IPv4, Any IPv6 | NetBird relay fallback |

### **Outbound — Build Phase (and permanent)**

| **Rule Name** | **Protocol** | **Port / Range** | **Destination** | **Reason** | **Phase** |
| --- | --- | --- | --- | --- | --- |
| ICMP Any | ICMP | — | Any | Ping outbound, health checks |
| UDP Any | UDP | Any | Any | Package downloads, DNS, NetBird |
| TCP Any | TCP | Any | Any | apt, curl, Docker pulls, NetBird |

|  |  |
| --- | --- |
| **PHASE 2**  **PRODUCTION** | Active permanently once VPN is confirmed on all nodes |

### **Inbound — Production Phase**

| **Rule Name** | **Protocol** | **Port / Range** | **Source** | **Reason** | **Phase** |
| --- | --- | --- | --- | --- | --- |
| ICMP | ICMP | — | Any IPv4, Any IPv6 | Infrastructure monitoring ping |
| NetBird WireGuard | UDP | 51820 | Any IPv4, Any IPv6 | VPN peer formation — always public |
| NetBird Signal Server | TCP | 10000 | Any IPv4, Any IPv6 | Ongoing peer signalling |
| NetBird STUN (coturn) | UDP | 3478 | Any IPv4, Any IPv6 | NAT traversal for peer connections |
| NetBird TURN Relay | UDP | 49125–65535 | Any IPv4, Any IPv6 | TURN relay for peer fallback |
| NetBird Relay Server | TCP | 33080 | Any IPv4, Any IPv6 | Relay fallback for peer connections |
| NetBird Management API | TCP | 8090 | Any IPv4, Any IPv6 | Peers re-enrol, key rotation, policy sync |

|  |  |
| --- | --- |
| **REMOVE** | SSH TCP 22 must be deleted from tpe-production-firewall-px1 when transitioning to Production. SSH access continues via VPN (UFW allows 100.64.0.0/10 on port 22). |

|  |  |
| --- | --- |
| **KEEP** | NetBird Management API (8090) remains open in Production. Peers must be able to reach it for policy sync, key rotation, and new peer enrollment from any location. |

# **3. tpe-dbx1 — Hetzner Cloud (tpe-production-firewall-dbx1)**

tpe-dbx1 is the database server. It runs Postgres, Redis, pgBouncer, and WAL-G. It has the simplest firewall of all three servers — minimal public exposure in both phases. No NetBird management services run here; it is purely a peer in the VPN overlay.

|  |  |
| --- | --- |
| **PHASE 1**  **BUILD** | Active from first provision until VPN confirmed |

### **Inbound — Build Phase**

| **Rule Name** | **Protocol** | **Port / Range** | **Source** | **Reason** | **Phase** |
| --- | --- | --- | --- | --- | --- |
| SSH | TCP | 22 | Any IPv4, Any IPv6 | Bootstrap Ansible access before VPN |
| ICMP | ICMP | — | Any IPv4, Any IPv6 | Connectivity testing |
| NetBird WireGuard | UDP | 51820 | Any IPv4, Any IPv6 | VPN enrollment and peer formation |

### **Outbound — Build Phase (and permanent)**

| **Rule Name** | **Protocol** | **Port / Range** | **Destination** | **Reason** | **Phase** |
| --- | --- | --- | --- | --- | --- |
| ICMP Any | ICMP | — | Any | Ping, health checks |
| UDP Any | UDP | Any | Any | DNS, NetBird, package mirrors |
| TCP Any | TCP | Any | Any | apt, Docker, WAL-G S3 uploads |

|  |  |
| --- | --- |
| **PHASE 2**  **PRODUCTION** | Active permanently once VPN confirmed |

### **Inbound — Production Phase**

| **Rule Name** | **Protocol** | **Port / Range** | **Source** | **Reason** | **Phase** |
| --- | --- | --- | --- | --- | --- |
| ICMP | ICMP | — | Any IPv4, Any IPv6 | Infrastructure monitoring |
| NetBird WireGuard | UDP | 51820 | Any IPv4, Any IPv6 | VPN peer maintenance |

|  |  |
| --- | --- |
| **REMOVE** | SSH TCP 22 must be deleted from tpe-production-firewall-dbx1 when transitioning to Production. This is the most important firewall change — a database server with public SSH is unacceptable long-term. |

|  |  |
| --- | --- |
| **NOTE** | Postgres (5432), pgBouncer (6432), and Redis (6379) are never opened at the provider firewall layer. They are accessible only via the VPN, and restricted further by UFW to 100.64.0.0/10. |

# **4. tpe-px1-rmt1 — netcup VPS (tpe-policy)**

tpe-px1-rmt1 is the compute and runtime server. It runs Komodo Periphery and all Control Stack services (Kafka, APISIX, Airflow, Superset, Camel, Authentik). The netcup SCP firewall uses a rule-based policy rather than named firewall profiles. Rules evaluate top to bottom; the first match applies. Implicit drop-all inbound is applied by netcup at the end.

|  |  |
| --- | --- |
| **CRITICAL — netcup blocks outbound UDP/53 to third-party resolvers.** | This is enforced **upstream of the SCP policy**, not by any rule you can see or change in the panel. The "all outbound allowed" rows below describe the SCP ruleset accurately and are still misleading: on this host only netcup's own resolvers — `46.38.252.230` and `46.38.225.230` — answer a UDP/53 query. `1.1.1.1`, `8.8.8.8` and `9.9.9.9` time out silently. TCP/53, DNS-over-TLS (TCP/853), TCP/443 and ICMP to those same addresses all work, so the block is specific to UDP/53. Verified 2026-09-09. |

Consequence: a `/etc/resolv.conf` on this host listing only the VPN-internal resolver plus
public fallbacks has **zero working DNS whenever the VPN is down**, which is what locked
the box out on 2026-09-09 — `tailscaled` could not resolve the Headscale control server,
so the VPN could never re-establish itself. Fallback resolvers are therefore auto-detected
per provider and **proven with a live UDP/53 query** before being written, by the
`dns_client` Ansible role. Never hardcode public resolvers for this host. See
[DNS resilience](../README.md#dns-resilience--provider-fallback-resolvers).

Do not assume this is netcup-specific when provisioning elsewhere. Any provider may filter
outbound DNS; `dns_client` validates rather than assumes, which is why it is provider-agnostic.

|  |  |
| --- | --- |
| **PHASE 1**  **BUILD** | Active from first provision until VPN confirmed |

### **tpe-policy Rules — Build Phase**

| **Priority** | **Action** | **Direction** | **Protocol** | **Port** | **Reason** | **Phase** |
| --- | --- | --- | --- | --- | --- | --- |
| 8 | ACCEPT | INCOMING | TCP | 22 | Bootstrap Ansible over public IP |
| 9 | ACCEPT | INCOMING | UDP | 51820 | NetBird VPN peer formation |
| — | DROP (implicit) | INCOMING | ANY | ANY | netcup default — all other inbound dropped |
| 1–3 | DROP | OUTGOING | TCP | 25, 465, 587 | netcup default mail block — keep |
| 4–7 | ACCEPT | BOTH | ICMP | — | netcup Ping allow — keep |
| 11 | ACCEPT | OUTGOING | ANY | ANY | netcup implicit — all outbound allowed **by this policy**; UDP/53 to third-party resolvers is blocked upstream regardless (see callout above) |

|  |  |
| --- | --- |
| **PHASE 2**  **PRODUCTION** | Active permanently once VPN confirmed |

### **tpe-policy Rules — Production Phase**

| **Priority** | **Action** | **Direction** | **Protocol** | **Port** | **Reason** | **Phase** |
| --- | --- | --- | --- | --- | --- | --- |
| 9 | ACCEPT | INCOMING | UDP | 51820 | NetBird VPN — only public exposure in production |
| — | DROP (implicit) | INCOMING | ANY | ANY | netcup default — all other inbound dropped |
| 1–3 | DROP | OUTGOING | TCP | 25, 465, 587 | netcup default mail block — keep |
| 4–7 | ACCEPT | BOTH | ICMP | — | netcup Ping allow — keep |
| 11 | ACCEPT | OUTGOING | ANY | ANY | netcup implicit — all outbound allowed **by this policy**; UDP/53 to third-party resolvers is blocked upstream regardless (see callout above) |

|  |  |
| --- | --- |
| **REMOVE** | Rule 8 (SSH TCP 22 INCOMING ACCEPT) must be deleted from tpe-policy when transitioning to Production. All services on this server are accessed via the VPN overlay only. |

|  |  |
| --- | --- |
| **NOTE** | Kafka (9092), APISIX (9080), Airflow (8080), Superset (8088), Authentik (9000), and all other Control Stack ports are never opened at the provider firewall. They bind to the VPN IP (100.126.51.211) and are reachable only from within the NetBird overlay. |

# **5. Build → Production Transition Procedure**

Perform this procedure exactly once, after the bootstrap and server configuration playbooks complete successfully and NetBird is confirmed connected on all three nodes.

## **5.1 Verification Before Transition**

| **Check** | **Command** | **Expected** |
| --- | --- | --- |
| tpe-px1 VPN connected | ssh root@100.66.201.11 'netbird status' | Status: Connected |
| tpe-px1-rmt1 VPN connected | ssh root@100.126.51.211 'netbird status' | Status: Connected |
| tpe-dbx1 VPN connected | ssh root@100.115.16.40 'netbird status' | Status: Connected |
| SSH via VPN works (px1) | ssh root@100.66.201.11 'hostname' | tpe-px1 |
| SSH via VPN works (rmt1) | ssh root@100.126.51.211 'hostname' | tpe-px1-rmt1 |
| SSH via VPN works (dbx1) | ssh root@100.115.16.40 'hostname' | tpe-dbx1 |
| UFW SSH rule active (all) | ssh root@<vpn\_ip> 'ufw status | grep 22' | 22/tcp ALLOW 100.64.0.0/10 |
| **DNS survives VPN loss (all)** | `bash scripts/health-check.sh` — section 1 | All DNS resilience checks pass |

The DNS check is not optional. Every non-VPN nameserver in each host's `/etc/resolv.conf`
must answer a live UDP/53 query, `/etc/resolv.conf` must not have been rewritten to
Tailscale MagicDNS, and `tailscale debug prefs` must show `CorpDNS: false`. If a host's only
working resolver is reachable over the VPN, losing the VPN means `tailscaled` cannot resolve
the Headscale control server and the VPN can never come back on its own — with public SSH
removed, that is a bricked box needing console/KVM access. This is exactly how
tpe-px1-rmt1 was lost for 35 minutes on 2026-09-09.

|  |  |
| --- | --- |
| **CRITICAL** | Do not remove public SSH from provider firewalls until all six SSH-via-VPN checks **and the DNS resilience check** above pass. If you lock yourself out before VPN is working, recovery requires provider console/KVM access. |

> **Note:** the `100.66.x` / `100.126.x` / `100.115.16.x` addresses in this section are
> stale NetBird-era assignments. Current Headscale VPN IPs are `100.64.0.1` (tpe-px1),
> `100.64.0.2` (tpe-px1-rmt1) and `100.64.0.3` (tpe-dbx1) — see `ansible/inventory/`,
> which is the single source of truth.

## **5.2 Firewall Changes — Production Transition**

| **Server** | **Firewall** | **Action** | **Rule to Remove** |
| --- | --- | --- | --- |
| tpe-px1 | tpe-production-firewall-px1 (Hetzner) | DELETE rule | SSH — TCP 22 — Any IPv4/IPv6 |
| tpe-dbx1 | tpe-production-firewall-dbx1 (Hetzner) | DELETE rule | SSH — TCP 22 — Any IPv4/IPv6 |
| tpe-px1-rmt1 | tpe-policy (netcup SCP) | DELETE rule | Rule 8: ACCEPT INCOMING TCP 22 |

## **5.3 Post-Transition Verification**

| **Check** | **How** | **Expected** |
| --- | --- | --- |
| Public SSH blocked (px1) | ssh root@89.167.82.220 (should fail) | Connection refused / timeout |
| Public SSH blocked (rmt1) | ssh root@152.53.116.230 (should fail) | Connection refused / timeout |
| Public SSH blocked (dbx1) | ssh root@204.168.152.247 (should fail) | Connection refused / timeout |
| VPN SSH still works | ssh root@100.66.201.11 | tpe-px1 shell |
| NetBird management reachable | curl http://89.167.82.220:8090/api/users | 401 Unauthorized (expected) |
| No other public ports open | nmap -sS -p 1-65535 89.167.82.220 | Only UDP 51820, TCP 8090, 10000, 33080, 3478 |

# **6. Quick Reference — Final Production Ruleset**

## **tpe-px1 (Hetzner) — Production**

| **Direction** | **Protocol** | **Port** | **Source / Dest** | **Keep?** |
| --- | --- | --- | --- | --- |
| INBOUND | ICMP | — | Any | Yes |
| INBOUND | UDP | 51820 | Any | Yes |
| INBOUND | TCP | 10000 | Any | Yes |
| INBOUND | UDP | 3478 | Any | Yes |
| INBOUND | UDP | 49125–65535 | Any | Yes |
| INBOUND | TCP | 33080 | Any | Yes |
| INBOUND | TCP | 8090 | Any | Yes |
| INBOUND | TCP | 22 | Any | REMOVE on Production transition |
| OUTBOUND | ICMP / UDP / TCP | Any | Any | Yes — fully open |

## **tpe-dbx1 (Hetzner) — Production**

| **Direction** | **Protocol** | **Port** | **Source / Dest** | **Keep?** |
| --- | --- | --- | --- | --- |
| INBOUND | ICMP | — | Any | Yes |
| INBOUND | UDP | 51820 | Any | Yes |
| INBOUND | TCP | 22 | Any | REMOVE on Production transition |
| OUTBOUND | ICMP / UDP / TCP | Any | Any | Yes — fully open |

## **tpe-px1-rmt1 (netcup) — Production**

| **Priority** | **Direction** | **Protocol** | **Port** | **Action** | **Keep?** |
| --- | --- | --- | --- | --- | --- |
| 1–3 | OUTGOING | TCP | 25, 465, 587 | DROP | Yes — netcup default |
| 4–7 | BOTH | ICMP | — | ACCEPT | Yes — netcup default |
| 8 | INCOMING | TCP | 22 | ACCEPT | REMOVE on Production transition |
| 9 | INCOMING | UDP | 51820 | ACCEPT | Yes |
| 10 | INCOMING | ANY | ANY | DROP (implicit) | Yes — netcup default |
| 11 | OUTGOING | ANY | ANY | ACCEPT (implicit) | Yes — netcup default. **Exception:** UDP/53 to non-netcup resolvers is blocked upstream of this policy — use `46.38.252.230` / `46.38.225.230`. See §4. |

A Thrilling Pursuit Enterprises | External Firewall SOP v1.0 | Strictly Confidential
