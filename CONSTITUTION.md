# TPE Infrastructure — Constitution

The design rules this platform is built on, and why each one exists.

**This document outranks convenience.** If a fix requires violating an article, the fix is
wrong — not the article. Find a remedy that holds the line, or amend the article openly
under [Article 0](#article-0--amendment). Silently trading an invariant for a working
service is how this platform acquired most of the faults in
[`INCIDENT_LOG.md`](INCIDENT_LOG.md).

Almost every article below was paid for by an outage. The incident log records *what
broke*; this file records *what must stay true*. Read them together: an article without its
incident looks like bureaucracy, and an incident without its article gets re-caused.

## Contents

- [Article 0 — Amendment](#article-0--amendment)
- **I. Control and recovery** — [1](#article-1--ansible-connects-over-the-public-ip-never-the-vpn) · [2](#article-2--every-host-has-vpn-independent-dns-proven-not-assumed) · [3](#article-3--etcresolvconf-has-exactly-one-owner) · [4](#article-4--a-host-must-be-able-to-recover-itself-unattended)
- **II. Network exposure** — [5](#article-5--three-binding-tiers-nothing-binds-a-public-interface) · [6](#article-6--nginx-is-the-only-ingress-and-the-public-surface-is-a-closed-set) · [7](#article-7--never-rely-on-ufw-to-filter-tailnet-traffic-to-containers)
- **III. Change management** — [8](#article-8--the-playbook-is-the-only-way-to-change-a-host) · [9](#article-9--durable-mechanisms-only) · [10](#article-10--idempotence-is-mandatory-and---check---diff-must-complete) · [11](#article-11--detect-do-not-hardcode-the-stack-is-provider-agnostic)
- **IV. Secrets** — [12](#article-12--secrets-live-in-sops-never-in-a-template-a-var-file-or-a-transcript)
- **V. Observability** — [13](#article-13--a-check-must-be-able-to-fail-while-the-system-is-still-up) · [14](#article-14--no_log-must-never-hide-a-failure-from-the-operator)
- **VI. Structure** — [15](#article-15--role-order-is-load-bearing) · [16](#article-16--group-membership-drives-configuration-not-hostnames) · [17](#article-17--architecture-is-a-variable-not-an-assumption)
- **VII. Data** — [18](#article-18--one-general-purpose-application-role-per-database-engine)
- [Register of current violations](#register-of-current-violations)

---

## Article 0 — Amendment

An article may be changed. It may not be **ignored**.

To amend: edit this file in the same commit as the change that requires it, state what the
new rule is, and record what you are accepting in exchange. If an article is being relaxed
because a remedy was too expensive, say so plainly — "we accepted X to avoid Y" is a
legitimate engineering decision and a useful record. An undocumented exception is not.

If you are about to violate an article to fix an outage, that is allowed — restore service
first. But the violation gets an entry in the [violations register](#register-of-current-violations)
before you close the ticket, with the constitutional remedy named. Temporary is fine.
Untracked is not.

---

## I. Control and recovery

### Article 1 — Ansible connects over the public IP, never the VPN

`ansible_host` in `inventory/hosts.yml` is **always** the public IP. `vpn_ip` (in
`host_vars/`) is used only in config templates, container port bindings, and firewall
rules. It is never an SSH target.

**Why.** If the VPN were the control path, losing the VPN would also lose your ability to
repair the VPN. That is not hypothetical — it is [INC-2026-09-09-01](INCIDENT_LOG.md), where
a node was unreachable on its VPN IP and the only reason it was recoverable at all is that
Ansible does not depend on the overlay.

**Forbidden.** Putting a `100.64.0.x` address in `ansible_host`. Adding a `.tpe` name to
`ansible_host`. Any bootstrap step that requires the VPN to be up before the VPN can be
configured — `tailscale-enrol.yml` runs `serial: 1` precisely to avoid that.

### Article 2 — Every host has VPN-independent DNS, proven not assumed

Every host's `/etc/resolv.conf` is the internal resolver (`100.64.0.1`) followed by
**exactly two** fallback resolvers that are **not** reachable only over the VPN. glibc's
`MAXNS` is 3, so two is the maximum, and fewer than two is a single point of failure.

Every fallback must be **proven with a live UDP/53 query for a real name before it is
written**. A resolver that does not answer is never used.

**Why.** [INC-2026-09-09-01](INCIDENT_LOG.md). rmt1 had three resolvers configured and two
of them — `1.1.1.1` and `8.8.8.8` — had never worked for a single day, because netcup
blackholes outbound UDP/53 to third parties. Nothing noticed for six weeks, because the
internal resolver was first in the list and answered everything while the VPN was up. When
the VPN dropped, the host had zero DNS, `tailscaled` could not resolve the control server,
and the VPN could never re-establish itself. **A configured resolver is not a working
resolver.**

**Forbidden.** Writing any resolver that has not answered a probe on this specific host.
Assuming a public resolver is reachable because it is reachable somewhere else. Trusting a
provider's firewall panel — netcup's reports all outbound traffic as allowed, and the UDP/53
block is enforced upstream of it.

**Enforced by.** `roles/dns_client` (`tpe-dns-detect`, `tpe-dns-probe`,
`tpe-dns-watchdog`), an `assert` that aborts the play before the template if zero
resolvers validate, and `scripts/health-check.sh` section 1.

### Article 3 — `/etc/resolv.conf` has exactly one owner

That owner is `roles/dns_client`. No other role, script, or daemon writes it.

**Why.** It previously had three owners: the `technitium_dns` role (via a cross-host
`delegate_to` fan-out), `tailscaled` (via MagicDNS when `CorpDNS: true`), and whatever
`resolvectl` had left behind. [INC-2026-09-09-02](INCIDENT_LOG.md) is what that produced —
tpe-dbx1 quietly carrying `CorpDNS: true`, so tailscaled rewrote the file to
`100.100.100.100` on every restart, which breaks all `.tpe` resolution *and* strips every
VPN-independent resolver, reproducing Article 2's failure on a second host.

**Consequences that follow.** `technitium_dns` no longer touches `resolv.conf`; its
fan-out is deleted. The `tailscale` role runs `tailscale set --accept-dns=false` on **every
run**, not just at enrolment, because `--accept-dns=false` on `tailscale up` applies only at
enrolment and an already-enrolled node keeps `CorpDNS: true` in its persisted prefs. To fix
DNS, use `--tags dns_client` — never `--tags technitium_dns`.

### Article 4 — A host must be able to recover itself unattended

Assume every host will reboot without warning, at the worst possible moment, with the VPN
down. It must come back on its own.

**Why.** [INC-2026-09-09-01](INCIDENT_LOG.md) was a *self-sealing* failure: the condition
that broke DNS was the same condition that prevented DNS from being repaired. No amount of
correct configuration helps if the failure mode removes the path to apply it.

**Requires.** Runtime self-healing, not just correct deploy-time state —
`tpe-dns-watchdog` runs from cron, repairs drift, re-detects fallbacks if one dies, and
restarts `tailscaled` under a rate limit. And an out-of-band repair path that does not need
Ansible: `scripts/dns-client-apply.sh` exists for a box that is already locked out.
`tpe-dns-probe` is pure python3 with no dependency on `dig`, because a locked-out host may
not have `dnsutils` and cannot install it.

---

## II. Network exposure

### Article 5 — Three binding tiers; nothing binds a public interface

Every container port binding is one of exactly three forms. There is no fourth.

| Tier | Binding | For | Reached via |
|---|---|---|---|
| 1 | `127.0.0.1:PORT:PORT` | anything a human or browser uses | nginx `.tpe` vhost only |
| 2 | `{{ vpn_ip }}:PORT:PORT` | data services consumed by *other hosts* | the tailnet, directly |
| 3 | `network_mode: host` | **only** a service that must own a wildcard or privileged port | — |

Tier 1 is authentik (19000), komodo-core (9120), headscale (8085) and **tpe-agent (8083)**.
Tier 2 is postgres (5432), pgBouncer (6432), redis (6379), mysql (3306), Komodo Periphery
(8120), and **every control-stack service** — apisix (9080/9443/9180), airflow (8080),
superset (8088), camel (8090), kafka (9092), schema-registry (8081) — all on `100.64.0.2`.

Two corrections to what this table used to say, both material:

- **The control stack is tier 2, not tier 1.** It publishes on `100.64.0.2`, and always has
  in the definition that actually runs. The `127.0.0.1` claim came from the dead second copy of
  the stack ([V-5](#v-5--the-control-stack-had-two-sources-of-truth-and-this-repo-maintained-the-dead-one)),
  and reading it as authoritative is what produced the reversed diagnosis retracted at
  [INC-2026-09-10-07b](INCIDENT_LOG.md#inc-2026-09-10-07). Kafka's 9093 is **not** published at
  all — it is the KRaft controller quorum port and nothing off-host needs it.
- **tpe-agent is 8083, not 8082.** `tpe-mautic` took 8082
  ([INC-2026-09-10-11](INCIDENT_LOG.md#inc-2026-09-10-11)). The authoritative value is
  `tpe_agent_host_port` in `roles/tpe_agent/defaults/main.yml`; nothing else should carry a
  literal.

**Choosing between tier 1 and tier 2 is a real decision, not a formality.** Tier 2 is directly
reachable by *every* device on the tailnet, including phones and workstations, and per
[Article 7](#article-7--never-rely-on-ufw-to-filter-tailnet-traffic-to-containers) **no firewall
rule can narrow that** — the bind address is the whole boundary. So tier 2 is for services whose
protocol is not HTTP or whose clients are other hosts; anything a browser talks to belongs in
tier 1 behind nginx, where TLS, Authentik and ModSecurity apply. The cost of tier 1 is that
loopback-bound services are unreachable from a workstation without an SSH tunnel; that is the
correct trade, and it is why `docs/CONTROL_PANEL.md` documents a tunnel.

**Tier 3 requires a justification written in the compose template.** Technitium DNS
qualifies: it must own port 53 on `0.0.0.0` to serve the `.tpe` zone. That is the only
currently legitimate instance.

**Why.** `0.0.0.0` bindings bypass every layer of this design at once — nginx's TLS and
auth, the ufw policy, and the VPN boundary — and Docker publishes them by inserting rules
*ahead* of ufw, so `ufw status` will show the port as denied while it is in fact open to the
internet. Tier 3 has the same effect: it exposes the port on the public IPv4 **and IPv6**
address, and is currently survivable only because `INPUT`/`ip6tables` policy `DROP` happens
to hold with no ufw rule permitting it. That is load-bearing and invisible.

**Forbidden.** A bare `- "8080:8080"`. Any `0.0.0.0` binding. Reaching for tier 3 to work
around a source-IP or routing problem — see [Article 7](#article-7--never-rely-on-ufw-to-filter-tailnet-traffic-to-containers)
and the [violations register](#register-of-current-violations).

### Article 6 — nginx is the only ingress, and the public surface is a closed set

ufw is `default deny` incoming, `default allow` outgoing. The **only** ports open on the
public interface are:

| Port | Purpose | Which hosts |
|---|---|---|
| 22/tcp | SSH — key-only, `PasswordAuthentication no`, fail2ban + CrowdSec | all |
| 41641/udp | Tailscale WireGuard — required for the VPN to form at all | all |
| 80/tcp | ACME challenge and redirect to HTTPS | **`groups['control']` only** |
| 443/tcp | all public application ingress, via nginx | **`groups['control']` only** |
| 1194/udp | OpenVPN — authenticated remote SIP endpoints onto `10.9.0.0/24` | **`groups['control']` only** |

Everything else is scoped to `src: 100.64.0.0/10` — Technitium's 53/udp+tcp, Netdata's
19999. Adding a service means adding an nginx `.tpe` vhost, **not** opening a port.

**80/443 are public on the control plane only, and that is deliberate.** tpe-px1 is the sole
public ingress. rmt1's and dbx1's nginx exist to serve `.tpe` vhosts over the tailnet, and they
have no public role, so a world-open 80/443 there is surface with no purpose. It used to be open
on all three, which combined with `listen 0.0.0.0:80` meant every internal `.tpe` vhost on rmt1
was reachable from the internet with a spoofed `Host:` header — `apisix.tpe` was the implicit
`default_server`. Probes from two separate networks showed the ports refused, so the netcup
external firewall was the only thing holding, and nothing in this repo recorded that dependency.
Both halves of the fix are needed and neither is sufficient alone: the ufw scoping here, and
`listen 100.64.0.2:…` in the vhosts. See
[INC-2026-09-10-13](INCIDENT_LOG.md#inc-2026-09-10-13).

**Why.** One TLS-terminating, authenticating, logged entry point is the entire security
model. Each additional public port is a surface that is not covered by Authentik, not
covered by ModSecurity, and not in the reviewed set.

**"nginx is the only ingress" is the rule, not currently the fact.** FreeSWITCH on rmt1 listens
on the public IPv4 *and* IPv6 at 8082, plus `0.0.0.0:8021`, as a hand-started process in neither
this repo nor `tpe-control`
([V-8](#v-8--freeswitch-on-rmt1-is-unmanaged-and-publicly-bound)). Treat any claim that the public
surface is closed as needing `ss -ltnp` on the host to confirm — the ufw config describes what
Ansible asked for, not what is listening.

**Two asymmetries in how ufw renders these rules, both verified by `ufw status` on 2026-09-10.**
Rules with no source (`22/tcp`, `80/tcp`, `443/tcp`, `41641/udp`) are mirrored automatically to
IPv6. Rules **scoped to a v4 CIDR are v4-only** — `53/tcp` and `19999/tcp` from `100.64.0.0/10`
have no v6 counterpart, so a service that also listens on v6 is protected on one family and not
the other. Prefer a loopback or VPN bind over a CIDR-scoped rule whenever the service speaks v6.

**The role is authoritative, not additive.** `roles/ufw` opens with `state: reset`, so any rule not
in the role is deleted on the next run. Adding a rule by hand on a host is therefore not a
workaround with a cost later — it is a change with an expiry date. See
[V-10](#v-10--the-ufw-role-would-have-deleted-the-telephony-estates-firewall-rules).

**Amendment 2026-10-29 — OpenVPN on tpe-px1 (Article 0).** The closed set now carries `1194/udp` on
`groups['control']`, for authenticated remote SIP endpoints (initial driver: a Yealink SIP-T31P
registering as a FusionPBX extension across the public internet, where the stack is otherwise
tailnet-only and the T31P does not run a Tailscale client). Rationale: terminating anywhere else
would stand up a second public ingress and violate the "sole public ingress" property more severely
than extending the set by one UDP port on `tpe-px1`.

- **Accepted in exchange.** 41641/udp is no longer the only public tunnel listener. The other four
  rows of the table are unchanged — public SIP (5060/udp+tcp) and RTP (16384:32768/udp) stay closed
  on *every* host; the OpenVPN concentrator does not expose SIP or RTP, it carries them from the
  client to `100.64.0.2` across the tailnet.
- **Enforcement is at the OpenVPN gateway, not at rmt1's UFW.** OpenVPN clients land on
  `10.9.0.0/24`, and `roles/openvpn_server` installs an `OPENVPN-SIP-FILTER` iptables chain inserted
  at FORWARD position 1 on `tpe-px1`. That chain allows `tun+ -o tailscale0` only for
  `100.64.0.2:5060/udp`, `100.64.0.2:5060/tcp` and `100.64.0.2:16384-32768/udp`, and drops the rest.
  Placement before Tailscale's `ts-forward` ACCEPT and before `DOCKER-USER` is deliberate — those
  jump targets terminate the chain and would make a filter rule anywhere else a no-op, per
  [Article 7](#article-7--never-rely-on-ufw-to-filter-tailnet-traffic-to-containers). **Do not state
  rmt1's UFW as the primary isolation layer**; the rmt1 rule for `10.9.0.0/24` is defence in depth
  for the host-port path that FreeSWITCH (`network_mode: host`) exposes, nothing more.
- **Authentication.** x509 only, mutual: `tls-server`/`tls-client`, `remote-cert-tls client` on the
  server, `remote-cert-tls server` on the client (so a stolen client cert cannot be used to
  impersonate the server). Server cert signed by a role-managed CA; CA material in SOPS
  ([Article 12](#article-12--secrets-live-in-sops-never-in-a-template-a-var-file-or-a-transcript)).
  No `auth-user-pass` — Yealink has no interactive input.
- **`tls-crypt` is held, pending vendor documentation.** `tls-crypt` would make unauthenticated
  probes see noise rather than an OpenVPN handshake, and is strictly stronger than the older
  `tls-auth`. This repo does not ship a "firmware ≥ x.y" threshold because the mapping of a
  Yealink firmware version to supported OpenVPN control-channel directives is not something this
  repo can verify without the vendor's own documentation in hand. Current behaviour: `tls-auth`
  with a pre-shared `ta.key` on both ends — HMACs the control channel; the behaviour this role
  targets today is `tls-auth` against clients explicitly configured for it. Upgrade path to
  `tls-crypt` is documented in `roles/openvpn_server/README.md` and is a one-flag flip, gated on
  vendor documentation confirming the directive is accepted.
- **Management socket is loopback-bound.** `management 127.0.0.1 7505` with
  `management-client-auth`; no world-reachable control plane.
- **No `redirect-gateway`.** The server pushes `route 100.64.0.2 255.255.255.255` and nothing else;
  the client's default route is untouched. Keeps the overlay narrowly scoped to the PBX.

Still owed by this amendment: `tpe-px1`'s provider firewall (Hetzner Cloud Firewall) must be opened
to 1194/udp. That is manual provider-layer state per
[`docs/TPE_External_Firewall_SOP.md`](docs/TPE_External_Firewall_SOP.md), not codified anywhere —
the SOP has a new row for this port.

### Article 7 — Never rely on ufw to filter tailnet traffic to containers

ufw does not filter it. Not partially — **at all**.

`ts-input -i tailscale0 -j ACCEPT` is rule 1 of `INPUT`. For DNAT'd container traffic,
`ts-forward`'s `-j ACCEPT` terminates the `FORWARD` chain before `DOCKER-USER` or
`ufw-before-forward` are ever evaluated. So: adding a ufw rule for a VPN-published container
port is a **no-op**, and a missing ufw rule is **never** the cause of that class of failure.
Stop looking there.

**And the source IP you receive is not the one that was sent.** Traffic from a tailnet peer
to a published Docker port arrives with the **Docker bridge gateway** as its source, never
the peer's `100.64.0.x`. Chain: Docker DNATs the packet → it becomes *forwarded* rather than
locally delivered → `filter ts-forward -i tailscale0 -j MARK --set-xmark 0x40000/0xff0000`
stamps it → `nat ts-postrouting -m mark --mark 0x40000/0xff0000 -j MASQUERADE`, the **first**
rule in nat POSTROUTING, rewrites the source.

**Therefore: an app-level IP allowlist on a tier-2 port cannot be trusted, and will fail
closed.** That is [INC-2026-09-10-03](INCIDENT_LOG.md) — Periphery rejecting Core with
`requesting ip ::ffff:192.168.0.1 not allowed`.

**And it is intermittent, which is worse.** Whether the MARK is applied depends on who owns
position 1 of `filter FORWARD`; Docker and tailscaled both insert at the top and the last to
install wins. tailscaled needs several seconds after its unit activates to reach the control
plane and install rules, so **on a normal boot tailscale reliably wins**. A service that
works is one where an Ansible run happened to restart Docker after tailscaled — and it will
break on the next reboot.

**The constitutional remedy is to remove the masquerade, not to abandon tier 2.** tailscaled
installs that rule only because `--snat-subnet-routes` defaults on. **No host in this fleet
advertises routes** — `AdvertiseRoutes: null` everywhere, `tailscale up` passes
`--accept-routes` but never `--advertise-routes` — so on this fleet the rule has no
legitimate function whatsoever. It only corrupts source addresses. `tailscale set
--snat-subnet-routes=false`, applied on every run in `roles/tailscale/tasks/main.yml`
alongside the existing `tailscale set --accept-dns=false`, fixes it fleet-wide without
weakening any binding.

**The remedy is proven, not reasoned.** Two probes to the same published container port on
tpe-px1-rmt1, from tpe-px1 over the tailnet, recorded in APISIX's own access log:

```
GET /masq-probe-marker   from 10.10.0.1     # before  — source rewritten to the bridge gateway
GET /snat-off-probe      from 100.64.0.1    # after   — source preserved
```

`tailscale debug prefs` then shows `"NoSNAT": true`. Note that this pref is **persisted**, so a
stale `false` reappears at boot on any host the role has not run against — which is why the fix
belongs in the role rather than being applied by hand ([Article 9](#article-9--durable-mechanisms-only)).

**Corollary for container exposure.** Because ufw cannot filter this traffic at all, **the bind
address in compose is the only boundary that exists** for a container port. `127.0.0.1:` or a
specific VPN IP — never `0.0.0.0`, and never a firewall rule as the control. See
[INC-2026-09-10-13](INCIDENT_LOG.md), where internal vhosts were bound `0.0.0.0` with 80/443
world-open in ufw on hosts that are not public ingress, contained only by netcup's external
firewall.

---

## III. Change management

### Article 8 — The playbook is the only way to change a host

No hand-edits. If a change is worth making on a host, it is worth putting in a role.

**Why.** [INC-2026-09-10-07](INCIDENT_LOG.md). rmt1's nginx config had been hand-edited to
add WebSocket directives that Airflow and Superset genuinely need; the template lacked them,
so **every deploy silently deleted them**. dbx1's `my.cnf` had `mysql_native_password=ON`
added by hand to let a client authenticate; every deploy removed it. Both had presumably
been re-applied by hand more than once, with no record anywhere.

**Corollary.** A hand-edit is not just lost — it is lost *silently, at the least convenient
moment*, and it makes the host's real configuration undiscoverable from the repo. If you
must patch live to restore service, open a follow-up in the same session and land it in the
role.

**But do not assume the template is right and the hand-edit wrong.** This article previously went
on to say that one of those hand-edits *was* the bug — that `proxy_pass http://100.64.0.2:8080`
matched nothing and the template's `127.0.0.1` would have fixed a 502. **That was backwards.** The
control stack publishes on `100.64.0.2`; the hand edit was correct and applying the template would
have 502'd four vhosts instead of one. Retracted at
[INC-2026-09-10-07b](INCIDENT_LOG.md#inc-2026-09-10-07).

The reason a competent operator had to edit that file by hand is the real finding: **the template
was owned by the wrong repo entirely** ([INC-2026-09-10-10](INCIDENT_LOG.md#inc-2026-09-10-10)).
So the corollary to the corollary is: when you find a hand-edit, first ask *why someone had to make
it*. A recurring hand-edit usually means the repo does not own the thing it claims to own, and
reverting it is the fastest way to break production while believing you are enforcing this article.

### Article 9 — Durable mechanisms only

A fix that does not survive a reboot is not a fix. Reboots are exactly when this platform
breaks.

**Why.** Two incidents, same shape:

- [INC-2026-09-10-09](INCIDENT_LOG.md) — binfmt registered by hand with
  `tonistiigi/binfmt --install amd64`, which writes handlers straight into the kernel and is
  lost on reboot. `tpe-camel` worked until 2026-09-09, then crash-looped 300+ times with
  `exec format error`. The durable form is the `qemu-user-static` **package**, which ships
  `/usr/lib/binfmt.d/qemu-*.conf` for `systemd-binfmt.service` to re-register at every boot.
- [INC-2026-09-10-03](INCIDENT_LOG.md) — netfilter rule ordering that happened to be
  favourable until the next boot reshuffled it.

**Test to apply.** If it is not in a package, a systemd unit, `/usr/lib/*.d/`, a cron job,
or a playbook, it does not exist. "It works now" is not evidence; reboot and re-check.

### Article 10 — Idempotence is mandatory, and `--check --diff` must complete

`ansible-playbook playbooks/deploy.yml --check --diff` must run to completion on all
hosts, and its output must be readable — meaning every `changed` item is either a real
pending change or a **documented** benign exception.

**Why.** It could not run at all until 2026-09-10. Four roles aborted it —
[INC-2026-09-10-06](INCIDENT_LOG.md) — so there was no way to preview any change to this
infrastructure, and [INC-2026-09-10-07](INCIDENT_LOG.md)'s silent config reversions were
invisible for as long as that was true. **A check run that cannot complete is not a safety
net.** The drift was found within minutes of the check run first working.

**Rules that follow.**

- Ansible skips `uri`, `command` and `shell` under `--check`. Any read-only probe whose
  result is consumed by `set_fact`, `until`, or a filter **must** carry
  `check_mode: false`. If it changes something, use `when: not ansible_check_mode` instead.
- `delegate_to: localhost` inherits the play's `become: true` and will try to sudo on the
  operator's own laptop. Local tasks need `become: false`.
- Benign churn must be enumerated, not tolerated silently — see the "Not a fault" section
  of [`INCIDENT_LOG.md`](INCIDENT_LOG.md). Anything reporting `changed` that is not listed
  there is a real finding.

**Run it before every real deploy, and read the diffs.** That is the whole control.

### Article 11 — Detect, do not hardcode: the stack is provider-agnostic

No role contains a provider-specific value. Not a resolver, not a mirror, not an IP range.
Anything that varies by provider is either detected at runtime or lives in `host_vars/`.

**Why.** This playbook is intended to be usable by someone who does not provision with
Hetzner. It already spans two providers and two CPU architectures, and the provider
difference is precisely what caused [INC-2026-09-09-01](INCIDENT_LOG.md) — a resolver list
that was correct on Hetzner and fatal on netcup.

**The test that matters.** `roles/dns_client` was verified by removing the netcup override
entirely and confirming detection independently reproduced `46.38.252.230` /
`46.38.225.230` on netcup and `185.12.64.1` / `185.12.64.2` on the Hetzner nodes. **If a
role only works because a host_var tells it the answer, it is not provider-agnostic** — it
is hardcoded with extra steps.

**Forbidden.** A provider's resolver IP in `roles/`. Assuming a provider's stated firewall
policy is the effective one. Assuming a host's arch — see
[Article 17](#article-17--architecture-is-a-variable-not-an-assumption).

---

## IV. Secrets

### Article 12 — Secrets live in SOPS, never in a template, a var file, or a transcript

All secrets are in `ansible/vars/vault.yml`, encrypted with SOPS + age, loaded via
`community.sops.load_vars` in each playbook's `pre_tasks`, and referenced with the
`vault_` prefix. The age key is read from `~/.age/tpe.key` (`ansible.cfg`, `[community.sops]
age_keyfile`; `SOPS_AGE_KEY_FILE` for older `community.sops`).

**Rules.**

- Every secret-bearing variable is named `vault_*`. If it does not have the prefix, it is
  not a secret and must not be one.
- Never commit a decrypted vault. Never paste a decrypted value into a commit message,
  an issue, a log, or an AI transcript.
- `no_log: true` on tasks that genuinely interpolate a secret — subject to
  [Article 14](#article-14--no_log-must-never-hide-a-failure-from-the-operator).
- Diagnostics must not require a credential where a cheaper check exists. Pulling a
  database root password into a terminal to answer a config question is the wrong trade;
  read the config file instead.

---

## V. Observability

### Article 13 — A check must be able to fail while the system is still up

A check that only fails during an outage has not detected anything. It has confirmed the
outage you already knew about.

**Why.** This is the article that would have prevented most of this log. Four separate
checks were structurally incapable of failing — [INC-2026-09-10-04](INCIDENT_LOG.md):

- Periphery's healthcheck grepped its response for `not allowed`, so the container was
  reported **healthy precisely because it was rejecting Core**.
- The node check `nodes list | grep -c online | grep -q 3` would have **passed with a
  server down and two personal phones enrolled**.
- The ingress check tested only `komodo.tpe`, so every vhost on rmt1 went untested and four
  were 502 for an unknown length of time.
- Checking for "not 502" **passes on `000`** — no HTTP response at all — scoring a total
  failure as success.

**Rules that follow.**

- **Test what is not currently in use.** `health-check.sh` section 1 probes the fallback
  resolvers *while the internal one is answering everything*, because that is the only
  moment the fault is fixable. A `[FAIL]` there means "this host will be unreachable after
  its next VPN interruption".
- **Assert the positive, and enumerate what counts.** Not "no error" but "this specific
  thing answered". Prefer a machine-readable contract: the node check parses
  `headscale nodes list --output json`, because the table output has ANSI colour escapes in
  the column separators and cannot be matched literally.
- **A new check must be shown to fail.** Break the thing deliberately and watch it go red
  before you trust it. The DNS assert was proven with
  `-e '{"dns_candidate_resolvers": ["192.0.2.1"]}'` — extra vars outrank `set_fact`, so it
  forces the probe loop against a blackhole and confirms the play aborts *before* the
  template writes anything.
- **Every check earns its place by an incident,** and says which one. `health-check.sh`
  points at `INCIDENT_LOG.md` on failure for this reason.

### Article 14 — `no_log` must never hide a failure from the operator

`no_log: true` suppresses the task result, including the reason it failed.

**Why.** `redis : Verify Redis is responding` burned all 10 retries and failed reporting
only `{"attempts": 10}` — [INC-2026-09-10-06](INCIDENT_LOG.md). Redis was healthy the whole
time; the real cause was an empty register under `--check`. The suppression turned a
one-line fix into a hunt.

**Rules.** Do not put `no_log: true` on a task with `until`/`retries` unless its output
genuinely contains a secret. Where both are needed, split the task: an unlogged one that
uses the secret, and a logged one that reports state.

---

## VI. Structure

### Article 15 — Role order is load-bearing

The order in each node playbook is not stylistic:

```
common → ufw → fail2ban → crowdsec → netdata → docker → custom_nginx
       → <app roles> → dns_client
```

- `common` first — packages, timezone, SSH hardening — everything else assumes it.
- `ufw` before anything that opens a port, so the deny-by-default policy is never absent.
- `docker` before any role that runs a container, and before `custom_nginx`, whose vhosts
  proxy to those containers.
- `dns_client` **last**, so it observes and validates the final state of the host's
  resolvers, after any role that might have disturbed them.
- `deploy.yml` orders whole playbooks for the same reason: `headscale-server` →
  `tailscale-enrol` (`serial: 1`) → px1 → rmt1 → dbx1. Periphery cannot register with a
  Core that does not exist yet.

**Also ordering, but at boot.** Docker and tailscaled race for position 1 of
`filter FORWARD` ([Article 7](#article-7--never-rely-on-ufw-to-filter-tailnet-traffic-to-containers)).
Do not reorder unit dependencies to "fix" a source-IP problem — it is a race, and winning it
once is not a fix.

**`AllowTcpForwarding` is deferred to `post_tasks` on purpose.** Setting it during the
`common` role breaks Ansible's own sftp file transfer mid-play, so `playbooks/tpe-dbx1.yml`
re-applies `AllowTcpForwarding no` after all copies complete. This means two tasks report
`changed` on every dbx1 run, permanently. **That is correct. Do not "fix" it.**

### Article 16 — Group membership drives configuration, not hostnames

Config is selected by inventory group — `control`, `compute`, `database`, `tpe_all` — via
`inventory_hostname in groups['compute']` and `hostvars[groups['control'][0]]`. Never by
matching a hostname string.

**Why.** It is what makes a second compute node possible without editing templates, and it
is why `tpe-internal.conf.j2` renders the right vhosts per role. `PERIPHERY_CORE_URL`
resolves Core's address through `hostvars[groups['control'][0]]['vpn_ip']` rather than a
literal `100.64.0.1` for the same reason.

**Forbidden.** `when: inventory_hostname == 'tpe-px1-rmt1'`. A literal `100.64.0.x` in a
template where a `vpn_ip` lookup would do.

### Article 17 — Architecture is a variable, not an assumption

tpe-px1-rmt1 is `aarch64`. The other two are `amd64`. Anything arch-sensitive branches on
`ansible_architecture`, and `host_vars` carries what cannot be detected — rmt1 sets
`apt_mirror: http://de.ports.ubuntu.com/ubuntu-ports`, because the standard archive has no
arm64 packages.

**Why.** [INC-2026-09-10-09](INCIDENT_LOG.md). And note the constraint it exposed: some
upstream images are single-arch amd64-only on every tag, with no arm64 build to switch to.
Where that is unavoidable, `platform: linux/amd64` plus durable binfmt emulation
([Article 9](#article-9--durable-mechanisms-only)) is the answer — but prefer a
multi-arch image, and check before adopting a dependency.

**Also.** `custom_nginx_package_url` points at an `amd64` `.deb` in px1's `host_vars`. A
second nginx host on arm64 needs its own artefact. This is correctly placed in `host_vars`
rather than the role; keep it that way.

---

## VII. Data

### Article 18 — One general-purpose application role per database engine

Every application on a database engine connects as that engine's **single general-purpose
role**, and that role owns every application database on it. Per-application roles are not
created.

| Engine | Host | Role | Password |
|---|---|---|---|
| PostgreSQL 16 | `100.64.0.3:5432` | `tpe_app` | `vault_pg_app_password` |
| MySQL 8.4 | `100.64.0.3:3306` | `tpe_mysql_app` | `vault_mysql_app_password` |

`tpe_admin` (`vault_pg_superuser`) and `root` (`vault_mysql_root_user`) remain superusers for
administration only. **No application connects as a superuser**, and the general-purpose role
is not a superuser either.

The `<prefix>_<purpose>` convention still governs **database names** — `af_workflow`,
`ss_analytics`, `rc_mailstore`, `vk_taskboard`, `fpbx_telecom`. It no longer implies a matching
`_svc` role.

**Why.** Chosen deliberately for manageable credentials: one password per engine to rotate,
one role's privileges to reason about, and no way for a stack to be pointed at a role that
does not exist. The alternative had already cost six weeks —
[INC-2026-09-10-18](INCIDENT_LOG.md#inc-2026-09-10-18): the control stack asked for a role
named `airflow`, no such role had ever existed, and Postgres reports a nonexistent role with
the **same** message as a wrong password (`password authentication failed for user "airflow"`).
A proliferation of per-app roles is exactly the condition that makes that error unreadable.

**What is accepted in exchange, stated plainly per [Article 0](#article-0--amendment).** This
removes per-application database isolation. Any stack holding `tpe_app`'s password can read and
write **every** application database on that engine, so a single leaked env field is an
engine-wide exposure rather than a one-application one, and one rotation touches every stack at
once. That is the cost of the simplicity, it is accepted knowingly, and it raises the stakes on
[Article 12](#article-12--secrets-live-in-sops-never-in-a-template-a-var-file-or-a-transcript):
the SOPS vault is the only copy of this credential, and `vault_pg_app_password` must never be
regenerated per-stack.

**Consequences that are not optional.**

- The vault is the **source of truth** for these two passwords. A stack copies the value; it
  never generates its own. A stack whose database password differs from the vault's is a fault,
  not a variant.
- Ownership must actually be transferred, not assumed. Creating a database as one role and
  connecting as another gives `permission denied for schema public` on Postgres 16, which no
  longer grants `CREATE` on `public` to `PUBLIC`. Transfer with `ALTER DATABASE … OWNER TO`,
  `REASSIGN OWNED BY … TO` **inside** the database, and `ALTER SCHEMA public OWNER TO`.
- **Never hand-encode a password.** `vault_pg_app_password` contains `%` and `&`, and these
  credentials end up in SQLAlchemy URIs where `%q` is an invalid percent-escape — a *parse*
  error that reads nothing like an authentication failure. Encode at the point of use, in code
  (`urllib.parse.quote_plus`), never in the stored value; a hand-encoded secret gets encoded
  twice by the next person and fails to authenticate.
- Verify a credential with the application's own driver, over the real network path, from
  inside the stack's own network. Not with `psql` from the database host — that tests neither
  the route nor the client.

**Migrated 2026-09-10.** `af_workflow` (was `af_svc`) and `ss_analytics` (was `ss_svc`)
transferred to `tpe_app`; both were empty, so nothing was reassigned in anger. `af_svc` and
`ss_svc` are now unused and were left in place rather than dropped — see the violations
register. The four other stacks on rmt1 (`rc_mailstore`, `vk_taskboard`, `pydio`,
`fpbx_telecom`) live in their own repos and have **not** been converged yet.

---

## Register of current violations

Known, tracked departures from the above. Each names the constitutional remedy.

### V-1 — Komodo Periphery ran `network_mode: host` (reverted; awaiting a reboot to close)

- **Violates:** [Article 5](#article-5--three-binding-tiers-nothing-binds-a-public-interface) (tier 3 without a wildcard-port justification)
- **Introduced:** 2026-09-10, fixing [INC-2026-09-10-03](INCIDENT_LOG.md)
- **Status:** **remedy applied in the repo *and* confirmed live on rmt1 on 2026-09-10; awaiting a
  reboot of rmt1 to close.** Kept in the register until that verification passes, because the
  failure it addresses is a boot-time race and the remedy rests on a runtime pref.

> **Applied and verified live.** `tailscale set --snat-subnet-routes=false` is enforced on every
> run in `roles/tailscale/tasks/main.yml`, and `roles/komodo_periphery/templates/compose.yml.j2`
> is back to tier 2 (`ports: - "{{ vpn_ip }}:8120:8120"`, no `network_mode: host`). The heading
> above is kept in the past tense deliberately: the violation is what *was* done, not what is
> deployed.
>
> Measured on the hosts on 2026-09-10, not inferred from the repo: `NoSNAT: true` on rmt1,
> `ss -ltn` showing `LISTEN 100.64.0.2:8120` on a bridge netns rather than host, and Komodo
> Core's nightly prune — which failed with `operation timed out` on 09-06 through 09-09 —
> succeeding since. Source-IP preservation is separately confirmed by the probe pair recorded
> under [Article 7](#article-7--never-rely-on-ufw-to-filter-tailnet-traffic-to-containers).
>
> **What remains is the reboot check**, and it is not a formality. `NoSNAT` is a runtime pref, and
> it was found `false` on tpe-px1 during the same verification — harmless on px1, but proof that
> the pref drifts per host. Until rmt1 has rebooted and still shows `NoSNAT: true` with Core
> connected, treat this as accepted-with-a-known-remedy rather than resolved.
>
> The original analysis is kept below because it is the reasoning that justifies the change.

Periphery was tier 2 (`{{ vpn_ip }}:8120:8120`) and was moved to tier 3 to work around the
Tailscale MASQUERADE described in [Article 7](#article-7--never-rely-on-ufw-to-filter-tailnet-traffic-to-containers).
It works — host-netns traffic arrives via `INPUT` and never traverses FORWARD/POSTROUTING,
so the real peer IP survives — but it is the wrong trade:

- It exposes 8120 on rmt1's public IPv4 **and IPv6** addresses. That is closed today only
  because `INPUT`/`ip6tables` policy `DROP` holds with no permitting ufw rule. The
  protection is real but incidental, undocumented in ufw, and invisible to `ufw status`.
- It makes Periphery the second tier-3 service, weakening a rule that had exactly one
  justified exception (Technitium, which must own `:53` on `0.0.0.0`).
- It treats a fleet-wide netfilter defect as a per-service networking choice, so the next
  service to hit the same masquerade will be "fixed" the same way.

**Constitutional remedy.** Add `tailscale set --snat-subnet-routes=false` to
`roles/tailscale/tasks/main.yml`, immediately alongside the existing
`tailscale set --accept-dns=false`, which already establishes exactly this pattern —
enforced on every run, `changed_when: false`, guarded by `when: not ansible_check_mode`.
Then restore Periphery to tier 2 (`ports: - "{{ vpn_ip }}:8120:8120"`, remove
`network_mode: host`) and confirm Core connects.

Safe on this fleet because **no host advertises routes** (`AdvertiseRoutes: null`
everywhere; `tailscale up` passes `--accept-routes`, never `--advertise-routes`), so the
masquerade has no legitimate function to lose. It was originally declined only to avoid
touching Tailscale configuration — a smaller concern than a permanently public port and a
weakened invariant.

**Verify after applying:** Core reaches Periphery; `ss -ltnp` shows 8120 bound to
`100.64.0.2` and **not** `0.0.0.0`; the `tpe-agent` and control stacks deploy from Komodo;
and the tier-2 path still works after a **reboot** of rmt1 — that is the condition that
exposed the fault, so it is the condition that must clear it
([Article 9](#article-9--durable-mechanisms-only)).

### V-2 — `mysql_native_password` is enabled

- **Violates:** nothing outright, but the reason it is `true` is Article 8 drift
- **Status:** open question, deliberately not decided unilaterally

`ansible/roles/mysql/defaults/main.yml` sets `mysql_native_password_enabled: true` because
that is what tpe-dbx1 actually had ([INC-2026-09-10-07c](INCIDENT_LOG.md)). It is a
deprecated, weaker auth plugin that MySQL 8.4 ships disabled. If no client still requires
it, the correct value is `false` — set it to `false` rather than deleting the line, so the
decision remains visible. Resolving this needs a look at `mysql.user`, subject to
[Article 12](#article-12--secrets-live-in-sops-never-in-a-template-a-var-file-or-a-transcript).

### V-3 — `postgres` pg_hba template is dead config

- **Violates:** [Article 6](#article-6--nginx-is-the-only-ingress-and-the-public-surface-is-a-closed-set) in effect — a restriction believed enforced is not
- **Status:** open, needs planning rather than a patch

The pg_hba template is mounted at a path postgres never reads, so the intended VPN-only
database restriction **is not enforced**. Correcting the mount path will break every
existing client at once, so this needs a migration, not a fix. Recorded here so nobody
assumes the restriction is live.

### V-4 — `hetzner_internal_ip` is set on a netcup host

- **Violates:** [Article 11](#article-11--detect-do-not-hardcode-the-stack-is-provider-agnostic)
- **Status:** cosmetic; read by nothing

`inventory/hosts.yml` sets `hetzner_internal_ip: 10.0.1.2` on tpe-px1-rmt1, which is a
netcup VPS. Nothing reads the variable. It should be removed or renamed to something
provider-neutral, and the ufw rule permitting `10.0.1.0/24` should be re-examined at the
same time — it is currently applied on a host that has no such network.

### V-5 — The control stack had two sources of truth, and this repo maintained the dead one

- **Violates:** [Article 8](#article-8--the-playbook-is-the-only-way-to-change-a-host) at the level
  of the whole repo — "the playbook is the only way to change a host" is meaningless when two
  playbooks-of-record disagree about what the host should be
- **Introduced:** 2026-07-28, when `stacks/control/` and `Gitjames181/tpe-control` were created
  independently. Undetected for six weeks.
- **Status:** **RESOLVED 2026-09-10.** Kept in the register as a standing rule, below.

Full analysis: [INC-2026-09-10-10](INCIDENT_LOG.md#inc-2026-09-10-10). `stacks/control/` is
deleted; the five control-stack vhosts are out of `tpe-internal.conf.j2`; `tpe-control` owns the
stack and its vhost content, delivered by an Ansible-managed `include` shim plus a systemd path
unit.

**The rule this establishes, which is now constitutional in force:** *every artefact deployed to a
host has exactly one repository that defines it.* Where two repos must cooperate — as here — the
seam is named explicitly and both sides document it:

| Seam | Ansible owns | `tpe-control` owns |
|---|---|---|
| nginx | `/etc/nginx/conf.d/00-tpe-control.conf` (the `include` + `$connection_upgrade` map), the reload path unit, the nginx package itself | every file under `nginx/conf.d/` |
| Compose | `PERIPHERY_REPO_DIR: /opt/stacks`, and the Docker/binfmt host state the stack depends on | `compose.yml`, `config/`, `routes/`, `komodo/` |
| DNS | every `.tpe` record, including this stack's | nothing |
| Secrets | its own roles' secrets only | the stack's, via Komodo's store |

**How to detect a recurrence cheaply, because this one hid for six weeks:** a stack that has been
deployed even once leaves Docker volumes behind. `docker volume ls` showed only `control-stack_*`
and never `control_*`. If a directory Ansible writes has no corresponding volumes, containers, or
mtime changes, nothing is running it.

### V-6 — Three competing stores for the same secrets

- **Violates:** [Article 12](#article-12--secrets-live-in-sops-never-in-a-template-a-var-file-or-a-transcript) in spirit — SOPS was honoured, singularity was not
- **Status:** **decided 2026-09-10; one drifted value still OPEN**

Ansible's SOPS vault, Komodo's Stack environment, and `tpe-control/secrets/control.secrets.enc.yaml`
all claimed the same Airflow/Superset credentials. Nothing reconciled them, and the third **did not
exist** — `.sops.yaml`'s `path_regex` matched only the plaintext filename, so the encrypted file was
never producible.

**Decided:** Komodo's store is the runtime source; the SOPS file in `tpe-control` is the offline
record; Ansible's vault holds no control-stack secrets. Documented in
`tpe-control/secrets/README.md`.

**Still open:** Airflow cannot authenticate to Postgres (`FATAL: password authentication failed for
user "airflow"`). Reconciling it needs role introspection on tpe-dbx1, which is not authorised, so
the `vault_airflow_*` entries are **deliberately retained** — annotated as dead in
`scripts/vault-init.sh` rather than deleted, because they are the only offline record of the
candidate password. Delete them once Airflow authenticates.

**Amendment to Article 12, stated openly per [Article 0](#article-0--amendment):** "secrets live in
SOPS" is necessary but insufficient. The rule is now *one authoritative store per secret, named in
writing*. A second copy is allowed only when it is explicitly labelled as a non-authoritative
record, as the SOPS file now is.

### V-7 — One plaintext GitHub PAT is on disk in **five** clones on tpe-px1-rmt1

- **Violates:** [Article 12](#article-12--secrets-live-in-sops-never-in-a-template-a-var-file-or-a-transcript) directly
- **Status:** **OPEN — blocked on the token owner rotating it**

`.git/config` embeds a `ghp_…` token in the `origin` URL, so it is readable by anything that can
read that file, included in any backup of `/opt/stacks`, and printed by `git remote -v` — from where
it reaches logs and scrollback.

> **Scope corrected 2026-09-10: it is not one clone, it is all five.** `/opt/stacks/` holds
> `tpe-admin`, `tpe-control`, `tpe-marketing`, `tpe-storage` and `tpe-support`, every one with a
> credential in its origin URL. Comparing SHA-256 fingerprints of the credential portion (without
> printing it) returns **the same value for all five** — a single token, reused.

That changes the remediation in one crucial way: **rotating the token breaks all five stacks at
once**, not just the control stack. Komodo will fail to pull for every one of them, and the failure
will look like five unrelated problems.

**Remedy, in this order:**

1. Set up Komodo's git-account integration (or a deploy key per repo) **first**, so a working
   credential path exists before the current one dies.
2. Re-point all five clones — `for d in /opt/stacks/*/; do git -C "$d" remote set-url origin …; done`.
3. Revoke the token on GitHub.
4. Verify: `for d in /opt/stacks/*/; do git -C "$d" remote -v; done` shows no credential anywhere,
   and Komodo can still pull each stack.

Also worth assuming the token is compromised rather than merely exposed: a PAT that has sat in
plaintext on a host with a publicly reachable service, in every backup, for an unknown period,
should be treated as leaked. Check its scopes — if it is a classic PAT with `repo`, it has write
access to every repository the account owns, not only these five. See
[INC-2026-09-10-12](INCIDENT_LOG.md#inc-2026-09-10-12).

### V-8 — A second, hand-started FreeSWITCH shadows the managed one

- **Violates:** [Article 5](#article-5--three-binding-tiers-nothing-binds-a-public-interface)
  (public interface binds), [Article 8](#article-8--the-playbook-is-the-only-way-to-change-a-host)
  (started by hand), [Article 9](#article-9--durable-mechanisms-only) (no systemd unit — will not
  survive a reboot)
- **Status:** **OPEN — documented gap, deliberately not changed**

> **Corrected 2026-09-10.** This entry previously said FreeSWITCH "lives in neither repo" and that
> the FusionPBX/Mautic estate was unmanaged. **Both were wrong.** That estate is deployed by Komodo
> from four further GitHub repos, cloned alongside `tpe-control` in `/opt/stacks/` — see
> [V-12](#v-12--the-nginx-hand-copy-pattern-is-estate-wide-and-every-repo-copy-is-wrong-the-same-way).
> `tpe-freeswitch` is a **healthy container** in the `support-stack` project. The violation is
> narrower and stranger than described: there are **two FreeSWITCH instances running at once.**

| | Managed instance | Shadow instance |
|---|---|---|
| What | `tpe-freeswitch` container, `support-stack` project, `/opt/stacks/tpe-support` | `/usr/bin/freeswitch -nonat -nf`, pid 82386 |
| Binds | `100.64.0.2:8081` (via docker-proxy) | public IPv4 `:8081 :8082`, public IPv6 `:8081 :8082`, and `0.0.0.0:8021` (ESL) |
| Managed by | Komodo, from a git repo | nobody. `systemctl is-enabled freeswitch` → `not-found` |
| Survives reboot | Yes | **No** |

**The shadow was started 2026-09-09 at 19:32** — during the DNS lockout
([INC-2026-09-09-01](INCIDENT_LOG.md#inc-2026-09-09-01)). The obvious reading is that someone
hand-started a native FreeSWITCH to restore calls while the box was broken, and never removed it
once the container came back. It has been running in parallel ever since.

That makes this more than an unmanaged process: two SIP stacks on one host contend for
registrations and media, and the two are configured differently — only the shadow exposes ESL on
`0.0.0.0` and verto on the public interface. Also note port **8081 has three separate owners on
three addresses** (CrowdSec on loopback, the container on the VPN IP, the shadow on the public IPs),
which is why any port-based reasoning on this host must be per-address.

Not adopted or killed here: stopping a live telephony process is an outward-facing change to
someone else's production system, and the right fix is probably "remove the shadow", which drops
whatever calls it currently holds. Full detail and recommended actions:
[INC-2026-09-10-14](INCIDENT_LOG.md#inc-2026-09-10-14).

Note that the IPv6 binds are **not** covered by the ufw tightening in
[INC-2026-09-10-13](INCIDENT_LOG.md#inc-2026-09-10-13) — bare port rules are mirrored to v6, but
CIDR-scoped ones are not.

### V-9 — The internal `.tpe` certificate expires 2027-07-28 with nothing renewing it

- **Violates:** [Article 9](#article-9--durable-mechanisms-only) — a mechanism that works once is
  not a durable mechanism
- **Status:** **OPEN — dated, not urgent, and certain**

`/etc/ssl/tpe-internal/tpe-internal.{crt,key}` is a self-signed `CN=tpe.internal` certificate,
365 days, issued **2026-07-28**, created by a `creates:`-guarded task. The guard means the task
never runs again, so nothing renews it: on **2027-07-28** every `.tpe` HTTPS vhost begins serving
an expired certificate simultaneously — including the ingress `scripts/health-check.sh` probes.

This is worse than an ordinary expiry because the failure is fleet-wide, dated, and currently
tracked nowhere except this entry.

**Remedy options, in order of preference:**

1. A small internal CA with an Ansible-managed renewal task (also unblocks trusting `.tpe` from
   workstation applications — see the open item in `docs/CONTROL_PANEL.md`).
2. At minimum, drop the `creates:` guard for a validity check so the cert is reissued when it is
   within, say, 30 days of expiry.

Do **not** simply lengthen the validity period; that converts a dated problem into an undated one.

### V-10 — The `ufw` role would have deleted the telephony estate's firewall rules

- **Violates:** [Article 8](#article-8--the-playbook-is-the-only-way-to-change-a-host) — but read
  the corollary, because the hand-edit was not the mistake here
- **Status:** **RESOLVED 2026-09-10** — the four rules are now in the role

`roles/ufw/tasks/main.yml` opens with `ufw: state: reset`. That is deliberate and correct: it makes
the role authoritative, so the firewall is exactly what the repo says and nothing accumulates
unattributed. The consequence is that **any rule not in the role is deleted on the next run.**

`ufw status` on tpe-px1-rmt1 on 2026-09-10 showed four rules present in neither this repo nor
`tpe-control`:

| Rule | Source | Belongs to |
|---|---|---|
| `8021/tcp` | `172.16.0.0/12` (Docker bridge range) | FusionPBX ESL |
| `5060/udp` | `100.64.0.0/10` | SIP signalling |
| `5060/tcp` | `100.64.0.0/10` | SIP signalling |
| `16384:32768/udp` | `100.64.0.0/10` | RTP media |

The next `deploy.yml` run would have wiped all four and dropped every call on the FusionPBX
estate — a total telephony outage caused by a *successful*, green, idempotent Ansible run. Nothing
would have looked wrong.

**Fixed by transcribing them into the role verbatim**, scoped to `groups['compute']`, so the reset
is non-destructive. Adoption for safety only: nobody in this repo chose those values, and codifying
a rule is not the same as endorsing it. FreeSWITCH itself remains unmanaged ([V-8](#v-8--freeswitch-on-rmt1-is-unmanaged-and-publicly-bound)) —
firewall rules cannot fix a service with no systemd unit.

**Lesson.** A role that resets before it asserts has a hidden second contract: *it must contain
every rule the host needs, not merely every rule this repo cares about.* Before editing a
destructive-by-design role, read the live state on every host in its group and reconcile. And per
the Article 8 corollary — the hand-added rules were not sloppiness, they were someone doing
necessary work in the only place available to them. The repo not owning the telephony estate is
the actual defect.

### V-11 — Terraform is an unapplied third source of truth for the firewall

- **Violates:** [Article 8](#article-8--the-playbook-is-the-only-way-to-change-a-host) and the
  one-repo-per-artefact rule established in [V-5](#v-5--the-control-stack-had-two-sources-of-truth-and-this-repo-maintained-the-dead-one)
- **Status:** **OPEN** — annotated with explicit do-not-apply warnings; the decision to correct or
  delete the directory is the owner's

`terraform/main.tf` declares the servers and a `hcloud_firewall`, and **has never been applied** —
no `terraform.tfstate`, no `.terraform/`, no `terraform.tfvars`, and the live firewalls are named
nothing like the resource. So the provider firewall layer has three descriptions: this file,
`docs/TPE_External_Firewall_SOP.md`, and whatever is actually in the two consoles. Exactly the
V-5 pattern, one layer down.

Applying it as written would:

1. **Provision a fourth server.** `tpe_px1_rmt1` is declared as a Hetzner `cax41`; rmt1 is a
   **netcup** VPS. Terraform has no way to know the real host exists.
2. **Open the wrong VPN port** — 51820/udp (NetBird, decommissioned) rather than 41641/udp.
3. **Close public ingress.** The firewall opens neither 80 nor 443, and tpe-px1 terminates
   `headscale.thrillingpursuit.org`, which is the tailnet *enrollment* path. Attaching it to px1
   strands every new peer and breaks ACME renewal.

It also uploads `~/.ssh/id_rsa.pub` while the estate's key is `~/.ssh/id_ed25519_tpe`.

**Remedy:** either correct it against the SOP — dropping the rmt1 resource entirely, since
Terraform cannot manage a netcup host — and apply it once with `import` for the existing servers, or
delete the directory and let the SOP be the single authority for a manual layer. Both are
defensible; leaving it as an unapplied template that *looks* authoritative is not.

**Lesson.** Unapplied IaC is not neutral documentation. It is a confident, machine-readable,
wrong answer that outranks prose in a reader's mind — and its defects are invisible precisely
because nothing ever ran it and failed.

### V-12 — The nginx hand-copy pattern is estate-wide, and every repo copy is wrong the same way

- **Violates:** [Article 8](#article-8--the-playbook-is-the-only-way-to-change-a-host) — but see the
  corollary; the hand-copies are the *correct* version
- **Status:** **OPEN for four of five stacks.** Solved for `tpe-control` by the include shim + path
  unit; generalising it is blocked on a fix in repos this project does not own.

`/opt/stacks/` on rmt1 contains **five** Komodo-deployed stacks, not one:

| Clone | Compose project | Containers | `.tpe` vhost |
|---|---|---|---|
| `tpe-control` | `control-stack` | apisix, airflow ×2, camel, etcd, kafka, schema-registry, superset | `apisix`, `airflow`, `superset`, `camel`, `kafka`, `schema-registry` |
| `tpe-support` | `support-stack` | fusionpbx, freeswitch | `fusionpbx` |
| `tpe-admin` | `admin-stack` | vikunja, roundcube | `admin`, `mail` |
| `tpe-marketing` | `marketing-stack` | mautic, mautic-cron | `mautic` |
| `tpe-storage` | `storage-stack` | pydio-cells | `files` |

So the "five unmanaged vhosts" this register previously described are **not unmanaged** — each stack
repo ships its own vhost, as `<name>.tpe.nginx.conf` at the repo root. What is unmanaged is the
*delivery*: nothing installs them. Somebody has been copying each file into
`/etc/nginx/conf.d/<name>.conf` by hand, which the mtimes confirm — 2026-08-16, 08-24, 08-24, 08-30,
09-03, all different, all weeks apart.

**And every single hand-copy makes the same one-line correction.** Diffing all five:

```
< ssl_certificate     /etc/ssl/certs/<name>.tpe.crt;      # repo — this file does not exist
> ssl_certificate     /etc/ssl/tpe-internal/tpe-internal.crt;   # host — the real shared cert
```

Five repos independently assume a per-vhost certificate that nothing issues. The deployed
hand-edits point at the shared `CN=tpe.internal` cert that `roles/custom_nginx` actually creates.
**The hand-edits are right and all five repos are wrong** — the third time this exact inversion has
appeared, after `tpe-internal.conf.j2`'s upstreams
([INC-2026-09-10-07b, retracted](INCIDENT_LOG.md#inc-2026-09-10-07)) and the ufw telephony rules
([V-10](#v-10--the-ufw-role-would-have-deleted-the-telephony-estates-firewall-rules)).

**Why the shim was not simply widened to all five.** The obvious generalisation —
`include /opt/stacks/*/*.tpe.nginx.conf;` — would make nginx read the repo versions, which reference
certificate files that do not exist. `nginx -t` then fails, the path unit's `nginx -t && systemctl
reload` guard correctly refuses to reload, and the vhosts silently stop tracking their repos. (That
the guard catches it is a good sign for the design; it is not a reason to trigger it.) The
prerequisite is fixing the cert path in each of the four other repos, which are outside this
project's scope.

**Remedy, for the owner:**

1. In each of `tpe-admin`, `tpe-marketing`, `tpe-storage`, `tpe-support`, change the
   `ssl_certificate` / `ssl_certificate_key` pair to `/etc/ssl/tpe-internal/tpe-internal.{crt,key}`
   — i.e. adopt what is already deployed, so the change is behaviour-neutral.
2. Widen the include shim in `roles/custom_nginx` to cover them, and delete the five hand-copies
   from `/etc/nginx/conf.d/` in the same change — leaving both in place gives nginx duplicate
   `server_name` blocks.
3. Consider adding the vhost to a `nginx/conf.d/` subdirectory in each repo, matching
   `tpe-control`'s layout, so one glob covers everything.

**Lesson.** The pattern was already there to be copied. `tpe-control` was not a special case needing
a bespoke solution — it was the fifth instance of one problem, and the estate had been absorbing that
problem by hand for six weeks. When you find yourself designing a mechanism for one artefact, check
whether its siblings have the same need; and when five independent repos are all wrong in the same
place, the defect is in the shared assumption, not the repos.

### V-13 — `af_svc` and `ss_svc` still exist, unused, and four stacks are unconverged

- **Violates:** [Article 18](#article-18--one-general-purpose-application-role-per-database-engine) — residually
- **Status:** open, low urgency, deliberately not resolved unilaterally

Adopting Article 18 on 2026-09-10 transferred `af_workflow` and `ss_analytics` to `tpe_app`. Two
things were left behind.

**The old roles were not dropped.** `af_svc` and `ss_svc` now own nothing and nothing connects
as them, but they exist with passwords that were set earlier that day, and this transcript
contains those passwords. An unused role with a live password is a credential with no owner to
notice its misuse. `DROP ROLE af_svc; DROP ROLE ss_svc;` is the remedy and should succeed now
that `REASSIGN OWNED` has run — but dropping roles is not reversible, and nothing was verified
about whether some tool outside these two repos references them. Confirm, then drop.

**Only this repo's stacks were converged.** `rc_mailstore`, `vk_taskboard`, `pydio` and
`fpbx_telecom` are deployed from `tpe-admin`, `tpe-storage` and `tpe-support` — repos this
project does not own — so their connecting roles were left exactly as they are. Until they are
converged, Article 18 describes the intent for the engine and the fact for two databases out of
six. Note that `authentik`, `fpbx_telecom` and `pydio` were *already* owned by `tpe_app` before
this change, which is what made the convention look inconsistent enough to be worth settling.

**Lesson.** A standard adopted for the databases you can reach is a standard with a footnote.
Write the footnote down, or the next reader will take the article as a description of the whole
engine and be wrong about two thirds of it.
