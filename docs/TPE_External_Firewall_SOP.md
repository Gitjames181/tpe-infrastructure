**A THRILLING PURSUIT ENTERPRISES**

**External Firewall SOP**

Standard Operating Procedure | Build Phase & Production Phase

|  | **tpe-px1** | **tpe-px1-rmt1** | **tpe-dbx1** |
| --- | --- | --- | --- |
| Provider | Hetzner Cloud | netcup VPS | Hetzner Cloud |
| Firewall | Hetzner Cloud Firewall | tpe-policy (SCP) | Hetzner Cloud Firewall |
| Role | Control plane — Headscale, Komodo Core, Technitium DNS, **the only public ingress** | Compute / runtime | Database |
| Arch | amd64 | **aarch64** | amd64 |
| Public IP | 89.167.82.220 | 152.53.116.230 | 204.168.152.247 |
| VPN IP | 100.64.0.1 | 100.64.0.2 | 100.64.0.3 |

This SOP defines the inbound and outbound rules that must be applied at the **cloud provider
level** (Hetzner Console and netcup SCP) for each phase of the TPE deployment lifecycle. The
OS-level layer is `ansible/roles/ufw`, which is code and needs no procedure.

> ### ⚠ Revised 2026-09-10 — this document previously described a VPN that no longer exists
>
> Every port table in the earlier version was written for **NetBird**: UDP 51820, the management
> API on TCP 8090, signal on 10000, STUN on 3478, a TURN range of 49125–65535 and relay on 33080.
> NetBird was replaced by **self-hosted Headscale/Tailscale** and none of those ports are used by
> anything now. Following the old tables would have done two harmful things at once: left six
> unnecessary public ports open, and **omitted the one port the current VPN actually wants**
> (41641/udp). The old §5 verification steps also ran `netbird status` against `100.66.x` /
> `100.126.x` / `100.115.16.x` addresses that have not existed since the migration.
>
> **Authoritative sources, in order.** `ansible/inventory/` for addresses; `ansible/roles/ufw` for
> the OS layer; `CONSTITUTION.md` Article 6 for the policy this implements. This document is the
> authority only for the *provider* layer, which is not codified anywhere — see §0.

# **0. What is and is not codified**

The provider layer is the one part of this estate with **no working automation**, which is why it
needs an SOP at all. Be aware of three things before you touch it:

| | State |
| --- | --- |
| netcup SCP policy (`tpe-policy`) | Manual only. netcup exposes no API this repo uses. |
| Hetzner firewall | **`terraform/main.tf` declares one and it has never been applied** — there is no `terraform.tfstate`, no `.terraform/` and no `terraform.tfvars` in the repo. The live firewalls were created by hand and this repo does not know their contents. |
| OS firewall (ufw) | Fully codified, `ansible/roles/ufw`. Re-asserted on every deploy. |

> **Do not run `terraform apply` to "fix" the firewall.** `terraform/main.tf` is an unapplied
> reference template and it is wrong in ways that would cost real money and real confusion. It
> declares a single firewall named `tpe-firewall` opening 22/tcp and **51820/udp** — the dead
> NetBird port — and neither 41641/udp nor 80/443. Worse, it declares `tpe-px1-rmt1` as a Hetzner
> `cax41`; rmt1 is a **netcup** VPS, so applying it would provision a **fourth server** alongside
> the real one. See the note added to `terraform/README.md`.

**Two layers, both required.** The provider layer drops traffic before it reaches the OS. ufw
enforces the VPN-subnet scoping. Neither substitutes for the other, and there is one class of
traffic **neither** can filter: tailnet traffic to published Docker ports, which is governed only
by the bind address in the compose file. See `CONSTITUTION.md` Article 7.

|  |  |
| --- | --- |
| **PRINCIPLE** | The public internet reaches exactly three things: **41641/udp** (Tailscale WireGuard, all hosts), **22/tcp** (build phase only, all hosts), and **80+443/tcp on tpe-px1 alone**. Everything else is reachable only across the tailnet. |

**Why 80/443 are public on tpe-px1 and nowhere else.** px1 terminates
`headscale.thrillingpursuit.org`; Headscale's `server_url` is that HTTPS name and it binds
`127.0.0.1:8085` behind nginx, so **443 is the tailnet enrollment path** and closing it strands
every new peer. Port 80 is needed for ACME `http-01` renewal of that certificate. rmt1 and dbx1
serve only internal `.tpe` vhosts, so their 80/443 are scoped to `100.64.0.0/10` by ufw and must
stay closed at the provider. Until 2026-09-10 they were world-open in ufw *and* bound `0.0.0.0`,
and the netcup policy was the only thing preventing public access to every internal vhost via a
spoofed `Host:` header — an undocumented dependency on someone else's firewall. See
`INCIDENT_LOG.md` INC-2026-09-10-13.

## **0.1 Phase Definitions**

| **Phase** | **Description** | **SSH open publicly?** | **Duration** |
| --- | --- | --- | --- |
| BUILD | Servers freshly provisioned. VPN not yet active. Ansible bootstrapping over public IPs. | Yes — TCP 22, ideally from operator IPs only | Until the §3.1 checks pass |
| PRODUCTION | Tailnet up and proven. Inter-host traffic over the overlay. SSH via VPN only. | No — remove at the provider | Permanent |

|  |  |
| --- | --- |
| **ACTION** | The BUILD → PRODUCTION transition is a manual step performed once. Do not perform it until **every** check in §3.1 passes, including the DNS resilience check. |

# **1. Required rules — all three hosts**

### Inbound

| **Rule** | **Proto** | **Port** | **Source** | **Which hosts** | **Phase** |
| --- | --- | --- | --- | --- | --- |
| Tailscale WireGuard | UDP | 41641 | Any v4 + v6 | all | both |
| SSH | TCP | 22 | operator IPs (Any if unavoidable) | all | **BUILD only** |
| ICMP | ICMP | — | Any v4 + v6 | all | both |
| HTTP | TCP | 80 | Any v4 + v6 | **tpe-px1 only** | both |
| HTTPS | TCP | 443 | Any v4 + v6 | **tpe-px1 only** | both |
| OpenVPN | UDP | 1194 | Any v4 + v6 | **tpe-px1 only** | both |

Nothing else. In particular: Headscale's own port (8085) is **not** opened — it binds loopback and
is reached through nginx on 443. Postgres (5432), pgBouncer (6432), Redis (6379), MySQL (3306),
Technitium (53), Netdata (19999), Komodo Core (9120), Komodo Periphery (8120) and every
control-stack port (9080/9443/9180, 8080, 8088, 8090, 9092, 8081) are tailnet-only and must never
appear at the provider layer. **SIP (5060) and the RTP range (16384:32768) are tailnet-only too;**
remote endpoints reach them by tunnelling onto the OpenVPN subnet first — the 1194/udp row above
is the ONLY row that carries SIP traffic, and it carries it encrypted.

**1194/udp was added 2026-10-29** (role + ufw + CONSTITUTION.md Article 6 amendment) and the
**Hetzner Cloud Firewall rule was opened on 2026-10-30** — the service is live. Driver: a
Yealink SIP-T31P registering as a FusionPBX extension from outside the tailnet; the T31P has no
Tailscale client, but it does have an OpenVPN client in firmware. Clients land on `10.9.0.0/24`,
which is itself scoped by two iptables chains (`OPENVPN-SIP-INPUT` + `OPENVPN-SIP-FORWARD`,
installed by `ansible/roles/openvpn_server`) that permit SIP (5060) + RTP (16384:32768) to
`100.64.0.2` and drop everything else. The provider firewall rule is the FIRST gate — the OS
layer's ufw `1194/udp` is the second, and `OPENVPN-SIP-{INPUT,FORWARD}` are the third — all
three must be in place or the service is unreachable.

**Verified live from an external client 2026-10-30** (not a tailnet peer; test ran from an
Alpine container on an operator workstation with the host's tailscale0 route explicitly
blackholed inside the container net namespace):

- Raw UDP probes land on tpe-px1 eth0 per `tcpdump -i eth0 'udp port 1194'`.
- Authenticated connect completes (TLSv1.3 TLS_AES_256_GCM_SHA384, mutual x509 verify, server
  push limited to `route 100.64.0.2 255.255.255.255,route-gateway 10.9.0.1,topology subnet,
  ifconfig 10.9.0.2 255.255.255.0,cipher AES-256-GCM`).
- Positive probe `100.64.0.2:5060/udp open sip`.
- Negative probes to `100.64.0.1:{22,443,53,19999}` and `100.64.0.3:5432` have no route
  (`/32` is the only push, longer-prefix match wins over the simulated blackhole for 100.64.0.2
  only). Probes to `100.64.0.2:{22,443,8080}/tcp` and `9999/udp` return `filtered` — the SYN
  reaches `OPENVPN-SIP-FORWARD` on tpe-px1 and is dropped silently.
- Revocation enforcement works: three disposable certs now in the CRL;
  server log carries `CRL: loaded 1 CRLs` + `VERIFY ERROR: depth=0, error=certificate revoked:
  CN=…, serial=…` + `Sent fatal SSL alert: certificate revoked`.

See `ansible/roles/openvpn_server/README.md` § *Validation* for the complete evidence table
including commands run and dates.

### Outbound

| **Rule** | **Proto** | **Port** | **Destination** |
| --- | --- | --- | --- |
| All | TCP / UDP / ICMP | any | Any |

Outbound is fully open at both providers **except** two upstream blocks you cannot see in either
panel — see §2.2 (netcup UDP/53) and the netcup mail-port DROP rules.

## **1.1 No DERP server runs here, so there is no STUN or TURN to open**

`roles/headscale/templates/config.yaml.j2` sets `derp.server.enabled: false` and pulls the public
map from `https://controlplane.tailscale.com/derpmap/default`. That is the whole reason the old
STUN/TURN/relay rows are gone rather than renamed: relaying is Tailscale's public infrastructure,
reached **outbound**. Nothing inbound is required for it.

The trade-off is a live dependency, and it is currently load-bearing:

> **Measured 2026-09-10 — px1 ↔ rmt1 is relayed, not direct.** `tailscale status` on tpe-px1:
>
> ```
> 100.64.0.5  jamess-macbook-air   active; direct 41.133.206.140:63509, tx 75431132 rx 11639428
> 100.64.0.2  tpe-px1-rmt1         active; relay "nue", tx 7464952 rx 34556088
> ```
>
> A workstation behind consumer NAT gets a **direct** path; the two servers do not. Every byte
> between the control plane and the compute host — including all Komodo Core → Periphery traffic —
> is being relayed through a third party's DERP node in Nuremberg. It is still end-to-end
> encrypted, so this is not a confidentiality problem; it is a **latency, throughput and
> availability** problem, and an unrecorded dependency.
>
> **Likely cause and the fix to try:** 41641/udp is not accepted inbound at either provider (the
> netcup policy still lists 51820, and the Hetzner firewalls were built by hand from the same
> stale table). Add the 41641/udp rule from §1 on both, then re-check. Direct beats relay as soon
> as one side can accept inbound. Confirm with `tailscale status` — the word `relay` should be
> replaced by `direct`.
>
> Note the macbook's direct path proves both providers' firewalls are **stateful**: px1's outbound
> UDP creates return state, so hole-punching works without an inbound rule when both peers
> participate. Server-to-server it evidently does not hold. Do not conclude from "the VPN works"
> that 41641 is open.

# **2. Per-provider notes**

## **2.1 Hetzner Cloud — tpe-px1 and tpe-dbx1**

Hetzner Cloud Firewalls are stateful and attach to servers by ID or label. The live firewalls were
created in the console and their contents are not in this repo, so treat §1 as the target state and
reconcile by inspection:

```bash
# Requires a read-only HCLOUD_TOKEN; hcloud CLI is not a repo dependency
hcloud firewall list
hcloud firewall describe <name>
```

If you adopt Terraform for this later, fix the three defects in §0 first — and give rmt1 no
Hetzner resource at all.

> **Measured baseline, from off-network, 2026-09-10.** `nc -z` from a workstation outside the estate:
>
> | Port | tpe-px1 | tpe-px1-rmt1 | tpe-dbx1 |
> |---|---|---|---|
> | 22 | **open** | **open** | **open** |
> | 80 | **open** | refused | refused |
> | 443 | **open** | refused | refused |
> | 8082 | refused | refused | refused |
>
> Three things this establishes. First, the estate is still in **BUILD** phase — 22 is public on all
> three, so §3 has not been performed. Second, the target surface for 80/443 is already in force *at
> the provider layer*: ufw still permits 80/443 from anywhere on rmt1 and dbx1, so something upstream
> is refusing them. Third — and this is why Terraform's single shared firewall is wrong — **px1
> allows 80/443 while dbx1 refuses them**, so the live Hetzner setup has at least two distinct
> firewalls. `terraform/main.tf` attaches one `tpe_firewall` to both.
>
> Re-run this table after §3 and after any ufw deploy. The 8082 refusals are the FreeSWITCH shadow
> being contained by the provider layer only — see §2.2.

**dbx1 is the one to be strictest with.** It holds Postgres, MySQL and the WAL-G backup origin. Its
only legitimate public inbound rules are 41641/udp and ICMP. If public SSH is still open on dbx1
after the transition, that is the finding to fix before anything else in this document.

## **2.2 netcup SCP — tpe-px1-rmt1 (`tpe-policy`)**

netcup uses a rule-based policy rather than named profiles. Rules evaluate top to bottom, first
match applies, and netcup appends an implicit drop-all inbound.

|  |  |
| --- | --- |
| **CRITICAL — netcup blocks outbound UDP/53 to third-party resolvers.** | This is enforced **upstream of the SCP policy**, not by any rule you can see or change in the panel. The "all outbound allowed" rows are accurate about the ruleset and still misleading: on this host only netcup's own resolvers — `46.38.252.230` and `46.38.225.230` — answer a UDP/53 query. `1.1.1.1`, `8.8.8.8` and `9.9.9.9` time out silently. TCP/53, DNS-over-TLS (TCP/853), TCP/443 and ICMP to those same addresses all work, so the block is specific to UDP/53. Verified 2026-09-09. |

Consequence: a `/etc/resolv.conf` on this host listing only the VPN-internal resolver plus
public fallbacks has **zero working DNS whenever the VPN is down**, which is what locked
the box out on 2026-09-09 — `tailscaled` could not resolve the Headscale control server,
so the VPN could never re-establish itself. Fallback resolvers are therefore auto-detected
per provider and **proven with a live UDP/53 query** before being written, by the
`dns_client` Ansible role. Never hardcode public resolvers for this host. See
[DNS resilience](../README.md#dns-resilience--provider-fallback-resolvers).

Do not assume this is netcup-specific when provisioning elsewhere. Any provider may filter
outbound DNS; `dns_client` validates rather than assumes, which is why it is provider-agnostic.

### **`tpe-policy` — target ruleset**

| **Priority** | **Action** | **Direction** | **Proto** | **Port** | **Reason** | **Phase** |
| --- | --- | --- | --- | --- | --- | --- |
| 1–3 | DROP | OUTGOING | TCP | 25, 465, 587 | netcup default mail block — keep | both |
| 4–7 | ACCEPT | BOTH | ICMP | — | netcup Ping allow — keep | both |
| 8 | ACCEPT | INCOMING | TCP | 22 | Bootstrap Ansible over the public IP | **BUILD only — remove** |
| 9 | ACCEPT | INCOMING | UDP | **41641** | Tailscale WireGuard. **Replaces the old 51820 (NetBird) rule** — see §1.1 for what leaving it stale is costing. | both |
| — | DROP (implicit) | INCOMING | ANY | ANY | netcup default — everything else | both |
| 11 | ACCEPT | OUTGOING | ANY | ANY | netcup implicit. **Exception:** UDP/53 to non-netcup resolvers is blocked upstream regardless — see the callout above. | both |

|  |  |
| --- | --- |
| **DO NOT OPEN 80/443 HERE** | rmt1's nginx serves only internal `.tpe` vhosts. ufw now scopes 80/443 to `100.64.0.0/10` on this host, but that is the second layer, not the first. |

> **This host has a listener neither repo manages.** FreeSWITCH runs on rmt1 as a hand-started
> process — `systemctl is-enabled freeswitch` returns *not-found* — bound to the **public** IPv4
> and IPv6 on 8081/8082 plus `0.0.0.0:8021` (ESL). It belongs to the FusionPBX estate and is
> defined in neither this repo nor `tpe-control`. The netcup drop-all is the only thing keeping it
> off the internet. Note also that ufw mirrors bare port rules to IPv6 but **CIDR-scoped rules are
> IPv4-only**, so the v6 surface and the v4 surface are not the same set. If you ever add an
> inbound ACCEPT to `tpe-policy`, re-check `ss -ltnp` first. See `CONSTITUTION.md` V-8.

> **The OS layer on rmt1 also carries telephony rules that live outside Ansible.** `ufw status`
> on 2026-09-10 showed ESL 8021/tcp from `172.16.0.0/12`, SIP 5060/udp+tcp and RTP
> 16384:32768/udp from the tailnet — none of which were in `roles/ufw`, which begins with
> `state: reset`. The next deploy would have deleted all four. They have since been transcribed
> into the role verbatim. If you add more by hand, add them there too. See `CONSTITUTION.md` V-10.

# **3. Build → Production Transition Procedure**

Perform once, after the bootstrap and configuration playbooks complete and the tailnet is proven on
all three nodes.

## **3.1 Verification before transition — all of it, no exceptions**

| **Check** | **Command** | **Expected** |
| --- | --- | --- |
| px1 tailnet up | `ssh root@100.64.0.1 'tailscale status'` | self + peers listed, no `logged out` |
| rmt1 tailnet up | `ssh root@100.64.0.2 'tailscale status'` | as above |
| dbx1 tailnet up | `ssh root@100.64.0.3 'tailscale status'` | as above |
| SSH via VPN (px1) | `ssh root@100.64.0.1 'hostname'` | `tpe-px1` |
| SSH via VPN (rmt1) | `ssh root@100.64.0.2 'hostname'` | `tpe-px1-rmt1` |
| SSH via VPN (dbx1) | `ssh root@100.64.0.3 'hostname'` | `tpe-dbx1` |
| ufw SSH rule active | `ssh root@<vpn_ip> 'ufw status \| grep 22'` | `22/tcp ALLOW Anywhere` |
| **DNS survives VPN loss** | `bash scripts/health-check.sh` — section 1 | all DNS resilience checks pass |
| Headscale reachable publicly | `curl -s https://headscale.thrillingpursuit.org/health` | `{"status":"pass"}` (HTTP 200) — proves 443 is open on px1 and enrollment works. Verified from off-network 2026-09-10. |

Use `~/.ssh/id_ed25519_tpe`. Note ufw allows 22 from anywhere by design — the OS layer keeps SSH
open deliberately so that removing it at the provider is a single reversible change made in one
place, with fail2ban and CrowdSec behind it.

The DNS check is not optional. Every non-VPN nameserver in each host's `/etc/resolv.conf`
must answer a live UDP/53 query, `/etc/resolv.conf` must not have been rewritten to
Tailscale MagicDNS, and `tailscale debug prefs` must show `CorpDNS: false`. If a host's only
working resolver is reachable over the VPN, losing the VPN means `tailscaled` cannot resolve
the Headscale control server and the VPN can never come back on its own — with public SSH
removed, that is a bricked box needing console/KVM access. This is exactly how
tpe-px1-rmt1 was lost for 35 minutes on 2026-09-09.

|  |  |
| --- | --- |
| **CRITICAL** | Do not remove public SSH until all six SSH-via-VPN checks **and** the DNS resilience check pass. Recovery from a lockout requires provider console/KVM. |

## **3.2 Firewall changes**

| **Server** | **Firewall** | **Action** |
| --- | --- | --- |
| tpe-px1 | Hetzner Cloud Firewall | DELETE SSH TCP 22. **Keep 80, 443, 41641/udp, ICMP.** |
| tpe-dbx1 | Hetzner Cloud Firewall | DELETE SSH TCP 22. Keep only 41641/udp and ICMP. |
| tpe-px1-rmt1 | `tpe-policy` (netcup SCP) | DELETE rule 8 (TCP 22). Keep 41641/udp, the mail DROPs and the ICMP ACCEPTs. |

If you have not yet replaced 51820/udp with 41641/udp (§1.1), do that **before** removing SSH, not
after. Changing the VPN's transport and closing your out-of-band access in the same maintenance
window is how you lose a host.

## **3.3 Post-transition verification**

| **Check** | **How** | **Expected** |
| --- | --- | --- |
| Public SSH blocked (px1) | `nc -vz 89.167.82.220 22` | refused / timeout |
| Public SSH blocked (rmt1) | `nc -vz 152.53.116.230 22` | refused / timeout |
| Public SSH blocked (dbx1) | `nc -vz 204.168.152.247 22` | refused / timeout |
| VPN SSH still works | `ssh root@100.64.0.1 'hostname'` | `tpe-px1` |
| Public ingress still works | `curl -s https://headscale.thrillingpursuit.org/health` | `{"status":"pass"}` |
| rmt1 internal vhosts NOT public | `nc -vz 152.53.116.230 80` and `443` | refused |
| rmt1 has no stray public listener | `nc -vz 152.53.116.230 8082` | refused (see the FreeSWITCH note in §2.2) |
| Nothing else TCP-open | `nmap -Pn -p 1-65535 <public_ip>` | px1: 80, 443 only. rmt1/dbx1: nothing. |
| UDP ingress on px1 is 41641 + 1194 only | `nmap -Pn -sU -p 41641,1194,500,4500 89.167.82.220` | 41641 and 1194 open or `open|filtered`; everything else `closed`. UDP scan without the extra ports is misleading — see nmap's `-sU` caveats. |
| OpenVPN accepts a TLS probe | `(sleep 1; printf '') \| openvpn --remote 89.167.82.220 1194 udp --proto udp --nobind --connect-retry 1 --tls-exit --verify-x509-name does-not-exist --remote-cert-tls server --client --dev tun 2>&1 \| head -5` | Logs show `Attempting to establish TCP connection` → `TLS Error` (expected — probe has no cert). A `Connection refused` or silence means the port is not actually reachable. |

Run the `nc` checks from a network **outside** the tailnet and outside the estate — from px1 they
prove nothing, and a host in the tailnet will succeed for the wrong reason. Run `nmap` against the
v6 address too where one exists; the v6 surface has diverged from the v4 surface on rmt1 before.

# **4. Quick reference — final production ruleset**

## **tpe-px1 (Hetzner)**

| **Direction** | **Proto** | **Port** | **Source / Dest** | **Keep?** |
| --- | --- | --- | --- | --- |
| INBOUND | UDP | 41641 | Any | Yes — Tailscale |
| INBOUND | UDP | 1194 | Any | Yes — OpenVPN (added 2026-10-29 at ufw / CONSTITUTION.md; Hetzner Cloud Firewall opened 2026-10-30; verified live) |
| INBOUND | TCP | 80 | Any | Yes — ACME http-01 + redirect |
| INBOUND | TCP | 443 | Any | Yes — public ingress + Headscale enrollment |
| INBOUND | ICMP | — | Any | Yes |
| INBOUND | TCP | 22 | operator IPs | **REMOVE on transition** |
| OUTBOUND | TCP / UDP / ICMP | any | Any | Yes — fully open |

## **tpe-dbx1 (Hetzner)**

| **Direction** | **Proto** | **Port** | **Source / Dest** | **Keep?** |
| --- | --- | --- | --- | --- |
| INBOUND | UDP | 41641 | Any | Yes — Tailscale |
| INBOUND | ICMP | — | Any | Yes |
| INBOUND | TCP | 22 | operator IPs | **REMOVE on transition** |
| OUTBOUND | TCP / UDP / ICMP | any | Any | Yes — includes WAL-G S3 uploads |

## **tpe-px1-rmt1 (netcup `tpe-policy`)**

| **Priority** | **Direction** | **Proto** | **Port** | **Action** | **Keep?** |
| --- | --- | --- | --- | --- | --- |
| 1–3 | OUTGOING | TCP | 25, 465, 587 | DROP | Yes — netcup default |
| 4–7 | BOTH | ICMP | — | ACCEPT | Yes — netcup default |
| 8 | INCOMING | TCP | 22 | ACCEPT | **REMOVE on transition** |
| 9 | INCOMING | UDP | **41641** | ACCEPT | Yes — **replaces 51820** |
| 10 | INCOMING | ANY | ANY | DROP (implicit) | Yes — netcup default |
| 11 | OUTGOING | ANY | ANY | ACCEPT (implicit) | Yes. **Exception:** UDP/53 to non-netcup resolvers is blocked upstream — use `46.38.252.230` / `46.38.225.230`. See §2.2. |

A Thrilling Pursuit Enterprises | External Firewall SOP v2.0 | Revised 2026-09-10
