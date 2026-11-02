# TPE Infrastructure — Incident Log

Every fault that has taken a service down, or that was found latent and would have,
gets an entry here. The purpose is traceability: when something breaks, grep this file
for the error string **before** re-diagnosing it from scratch. Several entries below
describe faults that had already been diagnosed once, forgotten, and then rediscovered
the hard way.

## How to use this file

1. Take the literal error text, the failing hostname, or the port and grep this file.
2. Start at the [symptom index](#symptom-index) — it maps observable symptoms to entries.
3. Each entry records **root cause**, **why it was not detected sooner**, and **what now
   prevents recurrence**. If an entry says a check was added, that check is the thing to
   run first.

Entry IDs are `INC-<discovery date>-<nn>`. Discovery date, not occurrence date — several
of these were latent for weeks. Status is one of `RESOLVED`, `MITIGATED` (fixed in repo,
not yet applied to hosts), or `OPEN`.

## Conventions

| Host | Public IP | VPN IP | Provider | Arch |
|---|---|---|---|---|
| tpe-px1 | 89.167.82.220 | 100.64.0.1 | Hetzner | amd64 |
| tpe-px1-rmt1 | 152.53.116.230 | 100.64.0.2 | netcup | **arm64** |
| tpe-dbx1 | 204.168.152.247 | 100.64.0.3 | Hetzner | amd64 |

VPN is self-hosted Headscale/Tailscale on `100.64.0.0/10` (RFC 6598 CGNAT). Internal DNS
is Technitium on `100.64.0.1`, serving the `.tpe` zone, reachable **only over the VPN**.
Control server is `headscale.thrillingpursuit.org`.

---

## Symptom index

| Symptom / error string | Entry |
|---|---|
| Host unreachable on both public IP and VPN IP after a reboot or VPS reactivation | [INC-2026-09-09-01](#inc-2026-09-09-01) |
| `;; connection timed out; no servers could be reached` for any name, VPN down | [INC-2026-09-09-01](#inc-2026-09-09-01) |
| `tailscaled` logs cannot resolve `headscale.thrillingpursuit.org` | [INC-2026-09-09-01](#inc-2026-09-09-01) |
| `.tpe` names stop resolving after `systemctl restart tailscaled` or a reboot | [INC-2026-09-09-02](#inc-2026-09-09-02) |
| `/etc/resolv.conf` contains `100.100.100.100` and nothing else | [INC-2026-09-09-02](#inc-2026-09-09-02) |
| Komodo Core shows a Periphery server as unreachable / stacks will not deploy | [INC-2026-09-10-03](#inc-2026-09-10-03) |
| `requesting ip ::ffff:192.168.0.1 not allowed` in Periphery logs | [INC-2026-09-10-03](#inc-2026-09-10-03) |
| `failed to prune images on server … operation timed out` in Komodo Core's log | [INC-2026-09-10-03](#inc-2026-09-10-03) |
| A probe of Periphery returns HTTP code `000` / curl exits 1, but `nc -z` says the port is open | [INC-2026-09-10-03](#inc-2026-09-10-03) — it serves HTTPS; use `curl -k https://` |
| An app-level IP allowlist rejects a tailnet peer that is definitely in the list | [INC-2026-09-10-03](#inc-2026-09-10-03) |
| A ufw rule for a published Docker port has no effect | [INC-2026-09-10-03](#inc-2026-09-10-03) |
| `docker ps` reports a container healthy while the service is refusing all callers | [INC-2026-09-10-04](#inc-2026-09-10-04) |
| Health check passes while a server node is offline | [INC-2026-09-10-04](#inc-2026-09-10-04) |
| `UNREACHABLE`, `no such identity: ~/.ssh/id_rsa: No such file or directory` | [INC-2026-09-10-05](#inc-2026-09-10-05) |
| `Permission denied (publickey,password)` from every host at Gathering Facts | [INC-2026-09-10-05](#inc-2026-09-10-05) |
| `object of type 'dict' has no attribute 'json'` under `--check` | [INC-2026-09-10-06](#inc-2026-09-10-06) |
| `object of type 'list' has no attribute 2` under `--check` | [INC-2026-09-10-06](#inc-2026-09-10-06) |
| `sudo: a password is required` on the operator's own workstation | [INC-2026-09-10-06](#inc-2026-09-10-06) |
| A task fails after all retries reporting only `{"attempts": N}` | [INC-2026-09-10-06](#inc-2026-09-10-06) |
| A hand-edit to a config file on a host disappears after the next deploy | [INC-2026-09-10-07](#inc-2026-09-10-07) |
| `airflow.tpe` / `superset.tpe` websockets or log streaming broken | [INC-2026-09-10-07](#inc-2026-09-10-07) |
| MySQL client cannot authenticate after a deploy | [INC-2026-09-10-07](#inc-2026-09-10-07) |
| `502 Bad Gateway` on a `.tpe` vhost | [INC-2026-09-10-08](#inc-2026-09-10-08) |
| `exec format error` from a container on tpe-px1-rmt1 | [INC-2026-09-10-09](#inc-2026-09-10-09) |
| A foreign-architecture container works until the host reboots | [INC-2026-09-10-09](#inc-2026-09-10-09) |
| A fix to the control stack does not stick, or two diagnoses contradict each other | [INC-2026-09-10-10](#inc-2026-09-10-10) |
| `FATAL: password authentication failed for user "airflow"` | [INC-2026-09-10-18](#inc-2026-09-10-18) — the role does not exist; Postgres says this for a missing role too |
| A service is `healthy` and serves pages, but its database is empty / never written to | [INC-2026-09-10-18](#inc-2026-09-10-18) — check whether the image reads your env var at all |
| Superset works but no dashboard or user you created is present | [INC-2026-09-10-18](#inc-2026-09-10-18) — it was on SQLite in `superset_data` |
| The same secret has different values in Ansible's vault, Komodo, and a SOPS file | [INC-2026-09-10-10](#inc-2026-09-10-10) |
| `sops --encrypt` produces a file no `creation_rules` entry matches | [INC-2026-09-10-10](#inc-2026-09-10-10) |
| A container is `unhealthy` but the service answers fine | [INC-2026-09-10-08](#inc-2026-09-10-08) |
| `/bin/sh: 1: curl: not found` in a healthcheck | [INC-2026-09-10-08](#inc-2026-09-10-08) |
| `apisix.tpe` returns 404 on `/` | [INC-2026-09-10-08](#inc-2026-09-10-08) |
| A container runs with zero bytes of log output and never opens its port | [INC-2026-09-10-08](#inc-2026-09-10-08) |
| A `.tpe` vhost answers with a completely different application | [INC-2026-09-10-11](#inc-2026-09-10-11) |
| Ansible never rebuilds an image that does not exist | [INC-2026-09-10-11](#inc-2026-09-10-11) |
| `ghp_` / a token visible in `git remote -v` | [INC-2026-09-10-12](#inc-2026-09-10-12) |
| An internal-only vhost is bound `0.0.0.0` / reachable with a spoofed `Host:` header | [INC-2026-09-10-13](#inc-2026-09-10-13) |
| A ufw rule does not restrict a container port on the tailnet | [INC-2026-09-10-13](#inc-2026-09-10-13), [INC-2026-09-10-03](#inc-2026-09-10-03) |
| A service on rmt1 has no systemd unit / disappears after reboot | [INC-2026-09-10-14](#inc-2026-09-10-14) |
| Something unexpected owns port 8081, 8082 or 8021 on tpe-px1-rmt1 | [INC-2026-09-10-14](#inc-2026-09-10-14) |
| A document or `.tf` file still names NetBird, 51820, `100.66.x`, `100.126.x` or `100.115.16.x` | [INC-2026-09-10-15](#inc-2026-09-10-15) |
| `tailscale status` shows `relay "nue"` instead of `direct` between two servers | [INC-2026-09-10-15](#inc-2026-09-10-15) |
| A firewall port table lists STUN/TURN/signal ports nothing listens on | [INC-2026-09-10-15](#inc-2026-09-10-15) |
| `terraform apply` would create a server that already exists elsewhere | [INC-2026-09-10-15](#inc-2026-09-10-15) |
| SIP registers but no call connects, or calls connect with no audio, after a deploy | [INC-2026-09-10-16](#inc-2026-09-10-16) |
| A ufw rule you added by hand has vanished | [INC-2026-09-10-16](#inc-2026-09-10-16) |
| A rule is enforced on IPv4 but not IPv6 | [INC-2026-09-10-16](#inc-2026-09-10-16) |
| A successful, all-green Ansible run caused an outage | [INC-2026-09-10-16](#inc-2026-09-10-16) |
| A `.tpe` vhost exists in `/etc/nginx/conf.d/` but in no Ansible template | [INC-2026-09-10-17](#inc-2026-09-10-17) |
| `nginx -t` fails on a missing `ssl_certificate` file after wiring in a repo's vhost | [INC-2026-09-10-17](#inc-2026-09-10-17) |
| Two instances of the same service are running, one containerised and one native | [INC-2026-09-10-14](#inc-2026-09-10-14) |
| `files.tpe` returns 503 | [INC-2026-09-10-17](#inc-2026-09-10-17) (running-but-not-serving) / [INC-2026-09-15-19](#inc-2026-09-15-19) (resolved) |
| Pydio upload fails `you are not allowed to upload here (403)` with correct ACLs | [INC-2026-09-15-19](#inc-2026-09-15-19) |
| Cells gateway logs `path.not.writeable` / `Unknown datasource undefined` | [INC-2026-09-15-19](#inc-2026-09-15-19) |
| `cells admin file create-bench` fails `Bucket name contains invalid characters` | [INC-2026-09-15-19](#inc-2026-09-15-19) |
| Browser `ERR_CERT_AUTHORITY_INVALID` / "certificate has no `subjectAltName`" on a `.tpe` host | [INC-2026-09-15-19](#inc-2026-09-15-19) |
| An upload/fetch XHR fails but the server logs show the request never arrived | [INC-2026-09-15-19](#inc-2026-09-15-19) |
| A Docker named volume is mounted at a path the image never writes to (state on the writable layer) | [INC-2026-09-15-19](#inc-2026-09-15-19) |
| `cURL error 60: SSL: certificate subject name 'tpe.internal' does not match target hostname` from a Laravel app | [INC-2026-10-05-21](#inc-2026-10-05-21) |
| OIDC login round-trip succeeds at Authentik but dumps the user back on the Laravel login screen with no visible error | [INC-2026-10-05-21](#inc-2026-10-05-21) |
| `token_exchange_failed` in Laravel log on `/auth/callback`, no application error page shown | [INC-2026-10-05-21](#inc-2026-10-05-21) |
| A SAN was added to a `.tpe` cert on one host but server-to-server calls still fail on another | [INC-2026-10-05-21](#inc-2026-10-05-21) |
| A token in a `.git/config` — check **all** of `/opt/stacks/*/`, not one | [INC-2026-09-10-12](#inc-2026-09-10-12) |
| `AllowTcpForwarding` reported changed on every single tpe-dbx1 run | [Not a fault](#not-a-fault--known-benign-churn) |
| tpe-dbx1 enterprise apps go offline every ~9–10 days | [INC-2026-09-24-20](#inc-2026-09-24-20) |
| `postgres` container in `Restarting` loop; `df` shows the data volume 100% full | [INC-2026-09-24-20](#inc-2026-09-24-20) |
| `FATAL: could not write to file "pg_wal/xlogtemp.NN": No space left on device` | [INC-2026-09-24-20](#inc-2026-09-24-20) |
| `pg_wal` is hundreds of GB while every database is a few MB | [INC-2026-09-24-20](#inc-2026-09-24-20) |
| Thousands of `.ready` files and ~1 `.done` in `pg_wal/archive_status/` | [INC-2026-09-24-20](#inc-2026-09-24-20) |
| `archive_command` / `wal-g wal-push` fails; WAL never recycles | [INC-2026-09-24-20](#inc-2026-09-24-20) |
| `wal-g: command not found` / `sh: /usr/local/bin/wal-g: not found` / exit 127 (file exists) | [INC-2026-09-24-20](#inc-2026-09-24-20) |
| `walg-runner` / `base-backup.sh` container `Exited (127)` | [INC-2026-09-24-20](#inc-2026-09-24-20) |
| `wal-g-mysql backup-list` shows no new entries for days while cron fires daily | [INC-2026-10-07-22](#inc-2026-10-07-22) |
| `/var/log/walg-mysql-backup.log` does not exist on tpe-dbx1 but the crontab line is present | [INC-2026-10-07-22](#inc-2026-10-07-22) |
| `syslog` shows `CRON[...]: (root) CMD (set -a && source ...)` dispatched but no walg output anywhere | [INC-2026-10-07-22](#inc-2026-10-07-22) |
| `/bin/sh: 1: source: not found` from a cron body that uses `source` to load an env file | [INC-2026-10-07-22](#inc-2026-10-07-22) |
| Komodo renders the `ssl-stack` Stack as **down** while LE renewals + nginx reloads keep working | [INC-2026-10-09-23](#inc-2026-10-09-23) |
| `komodo-core` logs `Failed to refresh Stack cache … did not find any Repo matching <24-hex>` every hour | [INC-2026-10-09-23](#inc-2026-10-09-23) |
| A Komodo Stack is targeted at a server that does not run Periphery, and its state is perpetually stale | [INC-2026-10-09-23](#inc-2026-10-09-23) |
| A Komodo Stack has zero containers reported *and* nothing is actually broken | [INC-2026-10-09-23](#inc-2026-10-09-23) — the stack is run-to-completion by design |
| Chrome reports `net::ERR_FAILED` on a `.tpe` host while the host nginx serves 200 OK on a direct probe | [INC-2026-10-09-24](#inc-2026-10-09-24) |
| `admin.tpe` / Vikunja refuses to load with no error in nginx logs and the client IP is not in access.log | [INC-2026-10-09-24](#inc-2026-10-09-24) |
| An SPA on `.tpe` 'is down' only in one browser — Firefox works, Chrome doesn't | [INC-2026-10-09-24](#inc-2026-10-09-24) — stale service worker, not a server fault |
| `ssh root@89.167.82.220` and `https://headscale.thrillingpursuit.org` both time out from one laptop while external probers reach them fine | [INC-2026-11-02-25](#inc-2026-11-02-25) — host-side reputation DROP, not transit |
| `tailscale up` hangs/fails on a specific ISP but works after tethering to another | [INC-2026-11-02-25](#inc-2026-11-02-25) — tether = new source IP, bypasses the ban |
| ICMP 100% loss + every TCP port times out from one source IP only; nine external probers reach the host fine | [INC-2026-11-02-25](#inc-2026-11-02-25) — CrowdSec `firewall-bouncer` `DROP` against the CAPI community ipset |
| Same source IP banned by two independent components (CrowdSec on one host, fail2ban on another) on the same day — pattern is source reputation, not any one host's config | [INC-2026-11-02-25](#inc-2026-11-02-25) |

---

## INC-2026-09-09-01

### tpe-px1-rmt1 self-sealing DNS lockout after VPS reactivation

- **Status:** RESOLVED
- **Severity:** High — total loss of a node, unrecoverable without console access
- **Discovered:** 2026-09-09
- **Latent since:** provisioning (~6 weeks)
- **Hosts:** tpe-px1-rmt1 (tpe-dbx1 found in the same latent state — see INC-2026-09-09-02)
- **Duration:** ~35 minutes unreachable

#### What was observed

The netcup VPS hosting tpe-px1-rmt1 was suspended over an unpaid bill and then
reactivated. After reactivation the box would not respond to ping and SSH timed out,
while the provider panel showed it up with network traffic sitting at baseline for
~25 minutes. It was unreachable on **both** its public IP and its VPN IP.

#### Root cause

`/etc/resolv.conf` on rmt1 listed, in order:

```
nameserver 100.64.0.1     # Technitium, reachable ONLY over the VPN
nameserver 1.1.1.1        # unreachable from netcup
nameserver 8.8.8.8        # unreachable from netcup
```

**netcup blocks outbound UDP/53 to third-party resolvers.** Only netcup's own resolvers
answer. So the two "fallbacks" had never worked, on any day, since the host was built.

That produces a self-sealing lockout:

1. VPN drops (any reboot, any provider maintenance, any suspension).
2. `100.64.0.1` is unreachable, because it is only reachable *over the VPN*.
3. `1.1.1.1` and `8.8.8.8` are unreachable, because netcup blocks UDP/53 to them.
4. The host now has zero working DNS.
5. `tailscaled` cannot resolve `headscale.thrillingpursuit.org`, so it cannot reach the
   control server.
6. The VPN can therefore never re-establish itself, so step 2 never clears.

The node cannot recover on its own, ever. It is bricked from the network's point of
view until someone intervenes out of band.

#### Why it was not detected sooner

The internal resolver is nameserver #1 and answered every query correctly for six weeks
while the VPN was up. Nothing ever exercised the fallbacks. The pre-existing health
check asserted only that `komodo.tpe` resolved — which it always did, for exactly the
same reason. **The fault was undetectable by design until the moment it became fatal.**

#### What netcup actually blocks

Confirmed by direct probing from rmt1:

| Path | Works? |
|---|---|
| UDP/53 to `1.1.1.1`, `8.8.8.8`, any third-party resolver | **No** |
| UDP/53 to `46.38.252.230`, `46.38.225.230` (netcup's own) | Yes |
| TCP/53 to third parties | Yes |
| DoT (853) | Yes |
| TCP/443 | Yes |
| ICMP | Yes |

The block is enforced **upstream of the netcup SCP firewall policy** — the SCP panel
reports all outbound traffic as allowed, and that report is misleading. Do not assume
this behaviour is netcup-specific when provisioning elsewhere; assume any provider may
do it and detect rather than hardcode.

#### Fix

New `ansible/roles/dns_client/` role, wired into all five playbooks under
`tags: [dns_client, dns]`. It is provider-agnostic by requirement — nothing about
Hetzner or netcup is hardcoded anywhere in it.

- `tpe-dns-detect` — 8-source ordered detection chain for candidate resolvers, with
  `ipaddress`-based filtering. Sources include DHCP leases, cloud-init, systemd-resolved
  global config, and the pre-existing resolv.conf.
- `tpe-dns-probe` — pure-python3 UDP/53 prober, deliberately no dependency on `dig`,
  because a locked-out box may not have `dnsutils` installed.
- **Every candidate is proven with a live UDP/53 query for a real name before it is
  written.** A resolver that does not answer is never used. This is the whole point:
  the original failure was three configured resolvers, two of which had never worked.
- `tpe-dns-watchdog` — cron job that repairs drift, re-detects fallbacks if one dies,
  and restarts `tailscaled` at a rate limit if DNS is unrecoverable.
- glibc's `MAXNS` is 3, so the written file is the internal resolver plus exactly two
  proven fallbacks.
- `technitium_dns` no longer writes `resolv.conf` at all; its cross-host `delegate_to`
  fan-out was deleted. **`/etc/resolv.conf` is owned by `dns_client`.** Use
  `--tags dns_client`, not `--tags technitium_dns`.
- `scripts/dns-client-apply.sh` — Ansible-free recovery script for a box that is already
  locked out and cannot be reached by a playbook.

#### Verification

- Detection independently found `185.12.64.1` / `185.12.64.2` on the two Hetzner nodes
  and `46.38.252.230` / `46.38.225.230` on netcup, **with no host_vars override present**
  — proving detection does the work, not a hardcoded value. The earlier netcup
  `dns_fallback_resolvers` override was deleted.
- Validation demonstrably rejects bad candidates: IPv6 candidates (`2a01:4ff:ff00::add:1`,
  `2a01:4ff:ff00::add:2`, `2a03:4000:…`) were probed and refused on all hosts. px1's
  contaminated `1.1.1.1` / `8.8.8.8` entries (inherited from `resolvectl-global`) ranked
  below the provider's own and were never selected.
- Idempotent: `37 ok / 0 changed` on all three hosts for both `--check --diff` and a real
  run.
- Live watchdog tests on rmt1 all passed — MagicDNS clobber repaired, `systemctl restart
  tailscaled` survived, blackholed fallback recovered by re-detection.
- **Negative test** proving it refuses to write an unproven resolver. Extra vars outrank
  `set_fact`, so this forces the probe loop to test only a blackhole:

  ```
  ansible-playbook playbooks/tpe-px1.yml --tags dns_client --check \
    -e '{"dns_candidate_resolvers": ["192.0.2.1"]}'
  ```

  Result: `fatal: "assertion": "dns_chosen_fallbacks | length > 0", "evaluated_to": false`
  — the assert aborts the play **before** the resolv.conf template, which is the correct
  ordering. px1's `/etc/resolv.conf` was confirmed byte-identical afterwards
  (md5 `9b72aee14e023e83d7b4e4490c0c8fae`, matching `/etc/tpe/resolv.conf.known-good`),
  with `komodo.tpe` → `100.64.0.1` and `headscale.thrillingpursuit.org` →
  `89.167.82.220` both still resolving.

#### Prevention

`scripts/health-check.sh` section 1 now tests, on every host, **the resolvers that are
not currently being used** — it fails while the VPN is still up. A `[FAIL]` there means
"this host will be unreachable after its next VPN interruption". This check is now a
blocking row in `docs/TPE_External_Firewall_SOP.md` §5.1.

#### Triage commands

```
/usr/local/sbin/tpe-dns-detect --verbose                        # what resolvers exist here
/usr/local/sbin/tpe-dns-probe <ip> headscale.thrillingpursuit.org   # does one actually answer
/usr/local/sbin/tpe-dns-watchdog                                # repair now, verbosely
cd ansible && ansible-playbook playbooks/<host>.yml --tags dns_client
```

---

## INC-2026-09-09-02

### Tailscale MagicDNS silently clobbers /etc/resolv.conf on restart

- **Status:** RESOLVED
- **Severity:** High — same lockout mechanism as INC-2026-09-09-01, on a second host
- **Discovered:** 2026-09-09, while patching hosts for INC-2026-09-09-01
- **Hosts:** tpe-dbx1 (found in this state), all hosts susceptible

#### What was observed

tpe-dbx1 was found with `CorpDNS: true` in its persisted tailscaled prefs. With that set,
`tailscaled` rewrites `/etc/resolv.conf` to `100.100.100.100` on **every** restart.

#### Root cause

Two independent consequences, both bad:

1. MagicDNS does **not** serve the `.tpe` zone under self-hosted Headscale, so all `.tpe`
   resolution breaks immediately.
2. It removes every VPN-independent resolver from the file, which reproduces
   INC-2026-09-09-01 exactly — the host is then one VPN interruption from being bricked.

tpe-dbx1 was sitting in this state and nothing had reported it.

#### Fix

`CorpDNS` forced false; `/etc/resolv.conf` ownership consolidated into the `dns_client`
role; `tpe-dns-watchdog` detects and repairs a clobbered file at runtime rather than
waiting for the next deploy.

#### Prevention

Three checks per host in `scripts/health-check.sh` section 1:

```
<host>: resolv.conf is not MagicDNS     # greps for 100.100.100.100
<host>: tailscale CorpDNS is false      # reads tailscale debug prefs
<host>: DNS watchdog scheduled          # warn-level, greps crontab
```

---

## INC-2026-09-10-03

### Komodo Core could not connect to Periphery — Tailscale MASQUERADE corrupted the source IP

- **Status:** RESOLVED — root cause confirmed, remedy applied, and **re-verified live on rmt1
  on 2026-09-10** (see *Verification* below). A reboot of rmt1 is still outstanding to close
  [CONSTITUTION.md V-1](CONSTITUTION.md), because the pref this relies on is a runtime pref.
- **Severity:** High — no stack could be deployed to tpe-px1-rmt1
- **Discovered:** 2026-09-10
- **Hosts:** tpe-px1-rmt1 (mechanism applies to every host in the fleet)

#### What was observed

Komodo Core on tpe-px1 could not reach Komodo Periphery on tpe-px1-rmt1. Periphery was
returning 401 to Core, logging:

```
requesting ip ::ffff:192.168.0.1 not allowed
```

Periphery's allowlist is `PERIPHERY_ALLOWED_IPS: 100.64.0.1` — Core's VPN IP, which is
correct. It was being handed the wrong source address.

**This was not DNS and it was not ufw.**

#### Root cause

With Periphery's port published as `100.64.0.2:8120:8120`:

1. Core on tpe-px1 connects to `100.64.0.2:8120`. The packet arrives on `tailscale0` on
   rmt1.
2. Docker's DNAT rewrites the destination to the container's bridge address. **This
   reclassifies the packet as *forwarded* rather than locally delivered**, so it
   traverses `filter FORWARD` instead of `INPUT`.
3. tailscaled's rule
   `filter ts-forward -i tailscale0 -j MARK --set-xmark 0x40000/0xff0000`
   stamps it, because it ingressed on `tailscale0`.
4. `nat ts-postrouting -m mark --mark 0x40000/0xff0000 -j MASQUERADE` — the **first**
   rule in nat POSTROUTING — rewrites the source address to the output interface's
   address: the Docker bridge gateway, `192.168.0.1`.
5. Periphery sees `192.168.0.1` instead of `100.64.0.1`, finds no allowlist match, and
   returns 401.

Confirmed by packet counters on the DNAT and MASQUERADE rules on rmt1, not inferred.

**Why that MASQUERADE exists at all:** tailscaled installs it because
`--snat-subnet-routes` defaults on (`NoSNAT: false`, `NetfilterMode: 2`). **No host in
this fleet advertises routes** — `AdvertiseRoutes: null` everywhere — so on this fleet the
rule has no legitimate function whatsoever. It only corrupts source addresses.

#### Why it looked intermittent — the dangerous part

Whether step 3 happens depends on who owns **position 1 of `filter FORWARD`**. Docker and
tailscaled both insert their jump at the top of that chain, so the last one to install
rules wins.

- If Docker's jumps are first, the DNAT'd packet is ACCEPTed by the `DOCKER` filter chain.
  ACCEPT terminates the whole table, `ts-forward` never runs, no mark, no masquerade — the
  real source IP survives and everything works.
- tailscaled needs several seconds after its unit goes active to reach the control plane
  and install its rules, so **on a normal boot tailscale reliably wins.**

Therefore: any *working* Periphery was one where an Ansible run happened to restart Docker
**after** tailscaled — and it was guaranteed to break on the next reboot. A VPS suspension
and reactivation is a reboot. tpe-dbx1 demonstrates the race is not simply about unit
order: docker's unit activated 2 seconds *after* tailscaled, yet `ts-forward` still holds
position 1.

#### Two corollaries worth remembering

- **ufw does not filter this traffic at all, and a ufw rule could never have fixed it.**
  `ts-forward`'s `-j ACCEPT` terminates the FORWARD chain before `DOCKER-USER` and
  `ufw-before-forward` are ever reached, and `ts-input -i tailscale0 -j ACCEPT` is rule 1
  of INPUT. Adding a ufw rule for such a port is a no-op; a missing ufw rule is never the
  cause of this class of failure.
- **Any app-level IP allowlist on a VPN-published container port is affected**, not just
  Periphery's. It will silently fail closed after a reboot.

#### Fix

Two remedies were written. **Only the second one is in force — do not read the first as current.**

*Interim workaround, since reverted.* `network_mode: host` on the Periphery container.
Host-netns traffic is delivered via `INPUT`, so it never traverses FORWARD or POSTROUTING and
the real peer IP survives. It worked, but it published 8120 on rmt1's public IPv4 **and** IPv6
addresses, protected only by a `DROP` policy that `ufw status` cannot show you, and it treated a
fleet-wide netfilter defect as a per-service networking choice. The template carried an inline
**"Do not reinstate `ports:`"** note; **that note is now obsolete and has been removed.**

*Adopted fix.* `tailscale set --snat-subnet-routes=false`, enforced on every run in
`roles/tailscale/tasks/main.yml` beside the existing `--accept-dns=false`, plus Periphery
restored to tier 2 — `ports: - "{{ vpn_ip }}:8120:8120"`, no `network_mode: host`. This removes
the masquerade rather than routing around it, and is safe on this fleet because no host
advertises routes (`AdvertiseRoutes: null` everywhere). An earlier revision of this entry said
that option "was declined to avoid changing Tailscale configuration" — **it was subsequently
adopted, and that sentence no longer describes reality.**

#### Verification, 2026-09-10

Measured on the live hosts, not inferred from the repo:

| Check | Result |
|---|---|
| `tailscale debug prefs` on rmt1 | `"NoSNAT": true` |
| `ss -ltn` on rmt1 | `LISTEN 100.64.0.2:8120` — published port, bridge netns, not host |
| `docker inspect komodo-periphery` network | `komodo-periphery_default` (i.e. `network_mode: host` is gone) |
| `nc -z 100.64.0.2 8120` from px1 | open |
| `curl -sk https://100.64.0.2:8120/health` from px1 | `404` — immediate response, so the transport is healthy |
| `komodo-core` log | nightly prune failed `operation timed out` on 09-06, 09-07, 09-08, 09-09 and **not since** |

**Core's observed failure mode was a timeout, not a 401.** Both are real and they are the same
root cause seen from two sides: Periphery logs the rejection (`requesting ip … not allowed`),
while Core — which gets no usable reply — reports `error sending request for url
(https://100.64.0.2:8120/): operation timed out`. When searching logs for this incident, grep
Core for `timed out` and Periphery for `not allowed`; grepping Core for `401` finds nothing.

> **Periphery speaks HTTPS, not HTTP.** Its startup config logs `ssl_enabled: true` with
> `bind_ip: "[::]"`, and it serves a self-signed cert, so probes need `curl -k https://`. A
> plain `http://` probe returns curl exit 1 / code `000`, which looks exactly like an
> unreachable host. That cost time during this verification — an `http://` probe was briefly
> misread as the fault having returned. The container healthcheck in
> `roles/komodo_periphery/templates/compose.yml.j2` correctly uses `curl -sk https://…`.

#### The allowlist is the *only* authentication

Periphery's startup config on rmt1 logs `passkeys: []` alongside
`allowed_ips: [100.64.0.1/32]`. There is no passkey configured, so **the source IP is the
entire authentication boundary** for an API that can run arbitrary Docker and Compose
operations on the host. That reframes this incident: the masquerade was not merely a
connectivity bug, it was corrupting the one field Periphery authenticates on. Combined with
the corollary above — ufw cannot filter this traffic at all — the correctness of that source
address is load-bearing security, not just plumbing. Adding a passkey is worth doing and is
not yet done.

#### Caveat introduced by the adopted fix

`--snat-subnet-routes=false` sets a **runtime pref**, persisted in tailscaled's state. It is
re-asserted by Ansible on every run, but between runs a `tailscale up` invoked by hand without
the flag can silently restore `NoSNAT: false` and reintroduce the fault. `NoSNAT` was observed
as `false` on **tpe-px1** during this verification while `true` on rmt1 — harmless there, since
px1 publishes nothing whose allowlist depends on it, but it demonstrates the pref drifts per
host. Check `tailscale debug prefs | grep NoSNAT` on any host where an app-level IP allowlist
matters, and re-check after every reboot.

#### Note

`komodo_periphery : Pull and start Komodo Periphery` reports `changed` on every run
because the task uses `pull: always`. That is **not** evidence of drift.

---

## INC-2026-09-10-04

### Health checks reported success while services were failing

- **Status:** RESOLVED
- **Severity:** High — this is the reason every other entry in this log went unnoticed
- **Discovered:** 2026-09-10
- **Hosts:** all

Four separate checks were structurally incapable of detecting the thing they existed to
detect. Recording them together because the pattern matters more than the instances: **a
check that cannot fail is worse than no check, because it is trusted.**

#### 4a — Periphery's healthcheck asserted the failure was success

The container healthcheck grepped Periphery's response for `not allowed`. So the
container was reported **healthy precisely because it was 401ing Core** (INC-2026-09-10-03).
Docker health status actively concealed a total outage.

Fixed to assert Periphery *answers* at all. The replacement carries an explicit comment
that a local probe still receives 401 — `127.0.0.1` is not in `allowed_ips` — so the check
only proves liveness, and the Core→Periphery path is deliberately **not** covered by it.

#### 4b — Node check passed with a server offline

`headscale nodes list | grep -c online | grep -q 3` broke the moment any workstation or
phone was enrolled in the tailnet, and would have **passed with a server down and two
personal devices up**.

The first replacement matched hostnames in the table output and never matched anything,
because headscale colours the column separators with ANSI escapes, so `| tpe-px1 |` is
never a literal match. Now uses `--output json` parsed by python3, keyed on the `online`
field, asserting the three server names specifically. Note `online` is present only when
true.

#### 4c — Ingress check only ever tested one vhost

`scripts/health-check.sh` tested `komodo.tpe` and nothing else. `komodo.tpe` is served on
tpe-px1. **Every `.tpe` vhost proxying to a service on tpe-px1-rmt1 was untested**, and
four of them were returning 502 unnoticed — see INC-2026-09-10-08.

Now loops over `apisix airflow superset camel netdata tpe-agent`.

#### 4d — The obvious fix for 4c would also have been wrong

Checking for "not 502" **passes on `000`**, which is what curl returns when it gets no
HTTP response at all — DNS failure, TLS failure, connection refused. That is a total
failure scoring as a pass. The implemented check treats `000`, empty, `502`, `503` and
`504` as failures, and accepts 401/403/404 as success, since those prove nginx reached
its upstream and the service declined an unauthenticated GET.

#### Prevention principle

Recorded at the top of `scripts/health-check.sh`: checks must be written to fail **while
the system is still up**. A check that only fails during an outage has not detected
anything.

---

## INC-2026-09-10-05

### Every Ansible run failed at Gathering Facts — inventory pointed at a non-existent SSH key

- **Status:** RESOLVED
- **Severity:** Medium — no host could be managed or repaired by playbook
- **Discovered:** 2026-09-10
- **Hosts:** all

#### What was observed

```
UNREACHABLE! => "msg": "Failed to connect to the host via ssh:
  no such identity: /Users/falcon9/.ssh/id_rsa: No such file or directory
  root@<host>: Permission denied (publickey,password)."
```

Every playbook, every host, at Gathering Facts.

#### Root cause

`ansible/inventory/hosts.yml` set `ansible_ssh_private_key_file: ~/.ssh/id_rsa`. That file
does not exist. The key actually enrolled in every host's `authorized_keys` is
`~/.ssh/id_ed25519_tpe`.

This is worth its own entry because of *when* it was found: while trying to apply the fix
for INC-2026-09-09-01. **The repair tooling was broken at the same time as the thing it
was needed to repair.**

#### Fix

`ansible/inventory/hosts.yml` corrected, with an inline comment recording the failure mode
and noting the override `-e ansible_ssh_private_key_file=...` for operators whose key lives
elsewhere. `README.md` carried the same stale path in its SSH examples and was corrected,
with `-i` added to all three.

Verified: `ansible all -m ping` → 3× SUCCESS.

---

## INC-2026-09-10-06

### `deploy.yml --check` had never been able to complete

- **Status:** RESOLVED
- **Severity:** Medium — no dry run possible, so no safe way to preview any change
- **Discovered:** 2026-09-10
- **Hosts:** all

#### What was observed

`ansible-playbook playbooks/deploy.yml --check --diff` aborted early on every attempt, at
a different task each time as each was fixed. tpe-dbx1 was reaching only 25 tasks before
dying.

#### Root cause

Ansible skips `uri`, `command` and `shell` tasks under `--check`. Any task that registers
one and then consumes `.json`, `.stdout` or `.rc` therefore breaks — the register exists
but is empty. Four independent instances:

| Task | Failure under `--check` |
|---|---|
| `technitium_dns : Set Technitium session token` | `object of type 'dict' has no attribute 'json'` — the login `uri` was skipped |
| `tpe_agent : Compute tpe-agent source checksum` | `sudo: a password is required` — see below |
| `tpe_agent : Get docker group GID` | `object of type 'list' has no attribute 2` — `.split(':')[2]` on empty stdout |
| `redis : Verify Redis is responding` | burned all 10 retries then failed; `until` could never be satisfied against empty stdout |

The `tpe_agent` checksum task is a distinct bug, not a check-mode one: it used
`local_action`, which **inherits the play's `become: true`**, so it attempted to sudo on
the *operator's own laptop*. Hashing local source files needs no privileges.

The redis failure was the hardest to diagnose because `no_log: true` suppressed the
reason, reporting only `{"attempts": 10}`. Redis was healthy the entire time.

#### Fix

`check_mode: false` on each read-only probe, each with a comment recording the specific
failure it prevents. The checksum task additionally moved to `delegate_to: localhost` with
`become: false`, and the deprecated `module:` mapping form removed.

`mysql : Wait for MySQL to be healthy` was given the same treatment pre-emptively — it is
structurally identical to the redis task and the run had simply never reached it.

Audited and confirmed to need no change: `postgres` skips cleanly; `headscale` and both
`tailscale` verify tasks already carry `when: not ansible_check_mode`.

#### Verification

First fully clean run, all roles, all hosts:

```
tpe-dbx1      : ok=111  changed=4  unreachable=0  failed=0  skipped=70
tpe-px1       : ok=131  changed=7  unreachable=0  failed=0  skipped=97
tpe-px1-rmt1  : ok=100  changed=9  unreachable=0  failed=0  skipped=64
```

#### Lesson

`no_log: true` on a task with `until`/`retries` will hide the cause of its own failure.
Consider `no_log` only on the tasks that genuinely carry secrets in their output.

---

## INC-2026-09-10-07

### Hand-edits on live hosts silently reverted by every deploy

- **Status:** MITIGATED — fixed in repo, not yet applied to hosts
- **Severity:** Medium
- **Discovered:** 2026-09-10, by reading the `--check --diff` output enabled by INC-2026-09-10-06
- **Hosts:** tpe-px1-rmt1, tpe-dbx1

Found only because `--check --diff` could finally run. Each of these is config that exists
on a live host, is absent from the template, and was therefore being **deleted on every
single deploy** — then presumably re-added by hand, with no record.

#### 7a — nginx WebSocket directives on tpe-px1-rmt1

`/etc/nginx/conf.d/tpe-internal.conf` had been hand-edited to add, for the `airflow.tpe`
(8080) and `superset.tpe` (8088) blocks:

```
proxy_http_version 1.1;
proxy_set_header Upgrade $http_upgrade;
proxy_set_header Connection "upgrade";
proxy_read_timeout 300s;
```

Airflow's UI needs websockets for log streaming and task state updates, and DAG/task views
exceed the 60s default read timeout. Superset issues long-running analytical queries
against `db.tpe`. The template lacked all four directives, so every deploy broke both UIs.

Folded into `ansible/roles/custom_nginx/templates/tpe-internal.conf.j2`, matching the
pattern already present for `authentik.tpe` (19000) and `komodo.tpe` (9120).

#### 7b — RETRACTED. This entry was backwards.

**What it said:** the live file's hand-edited `proxy_pass http://100.64.0.2:8080` matched
nothing, the template's `127.0.0.1` was correct, and applying the template would repair
`airflow.tpe`.

**What is actually true:** the hand edit was **correct** and the template was the bug.
`/opt/stacks/tpe-control/compose.yml` publishes every control-stack port on `100.64.0.2`, not
loopback — so `proxy_pass http://100.64.0.2:8080` is right. Applying the template as written
would have pointed four vhosts (`apisix`, `airflow`, `superset`, `camel`) at a loopback port
nothing binds and turned one 502 into four.

**How the error was made, because the mechanism matters:** `ss -ltnp | grep 8080` was read as
"only `127.0.0.1:8080` is bound". That output was from a moment when Airflow was in its restart
loop, and — more importantly — `127.0.0.1:8080` belongs to a *different* service. The control
stack's own binding was never checked against `compose.yml`. **A port-scan snapshot is not
evidence of what a service is configured to bind; the compose file is.** The same class of
mistake produced the `tpe-agent` false pass in INC-2026-09-10-08: something answered on the
port, so the port was assumed to belong to the expected service.

`airflow.tpe`'s real cause is credentials, not routing: `FATAL: password authentication failed
for user "airflow"` against Postgres on `100.64.0.3`. See INC-2026-09-10-10.

The five control-stack vhosts have since been removed from
`tpe-internal.conf.j2` entirely — they belong to the `tpe-control` repo, which had the correct
`100.64.0.2` upstreams all along. See [INC-2026-09-10-10](#inc-2026-09-10-10) for the
two-sources-of-truth finding that made this possible in the first place.

#### 7c — `mysql_native_password` on tpe-dbx1

`/opt/mysql/config/my.cnf` contained `mysql_native_password=ON`, absent from the template.
MySQL 8.4 ships that plugin **disabled**, so it had been enabled deliberately to let some
client authenticate — and every deploy removed it again, breaking that client's login.

Now templated as `mysql_native_password = {{ mysql_native_password_enabled | ternary('ON', 'OFF') }}`
with a new `ansible/roles/mysql/defaults/main.yml` defaulting to `true`, i.e. preserving
the live state rather than silently changing authentication behaviour.

**Open question, deliberately not decided unilaterally:** `mysql_native_password` is a
deprecated and weaker auth plugin. The default is `true` only because that is what the
host actually has. If no client still requires it the correct value is `false` — set it to
`false` rather than deleting the line, so the decision stays visible. Determining which
users depend on it requires querying `mysql.user` with the root credential.

#### Lesson

`--check --diff` is the only thing that surfaces this class of fault, which is why
INC-2026-09-10-06 mattered more than it first appeared. Run it before every real deploy
and read the diffs.

---

## INC-2026-09-10-08

### Four `.tpe` vhosts returning 502, undetected

- **Status:** PARTLY RESOLVED — three of the four diagnosed and fixed in repo; airflow blocked
- **Severity:** Medium
- **Discovered:** 2026-09-10, immediately on widening the ingress check (INC-2026-09-10-04c)
- **Hosts:** tpe-px1-rmt1

These were **not** caused by the INC-2026-09-09-01 outage. They were already 502 before
it; the health check simply never looked at them.

**The table below was revised on 2026-09-10 after the causes were measured rather than inferred.
Three of the four first-pass diagnoses were wrong.** Kept visible on purpose — the wrong guesses
are the useful part.

| vhost | Then | Now | Actual cause |
|---|---|---|---|
| `airflow.tpe` | 502, "hand-edited proxy_pass" | **502, still OPEN** | Not routing at all. `tpe-airflow-webserver` and `-scheduler` restart-loop on `FATAL: password authentication failed for user "airflow"` against Postgres at `100.64.0.3`. See [INC-2026-09-10-10](#inc-2026-09-10-10). |
| `apisix.tpe` | 502, "restart-looping, no network attached" | **404 — working** | APISIX was never broken. It serves correctly and 404s `/` because **no routes are provisioned** (they live in etcd, pushed via the admin API on 9180). It reported `unhealthy` for a separate reason: its healthcheck ran `curl`, and `apache/apisix:3.9.0-debian` contains no `curl`, `wget`, `nc` or `python3` — only `bash`, `openssl` and `/usr/bin/apisix`. `/bin/sh: 1: curl: not found`, exit 1, forever. Healthcheck replaced with a bash `/dev/tcp` connect. |
| `superset.tpe` | 502, "not yet diagnosed" | **302 — working** | Startup timing. The 502 was observed during Superset's boot; it has a 60 s `start_period` for a reason. Nothing to fix. |
| `camel.tpe` | 502, "exec format error / binfmt" | **502 → fixed in repo** | The binfmt fault ([INC-2026-09-10-09](#inc-2026-09-10-09)) was real and *is* fixed — `qemu-user-static 1:8.2.2+ds` is installed and `/usr/lib/binfmt.d/qemu-x86_64.conf` is present. But camel stayed down for an unrelated reason that the `exec format error` had masked: the image's ENTRYPOINT is only the CLI (`jbang … camel@apache/camel`) and the compose entry passed **no arguments at all**, so the CLI printed usage and did nothing. Zero bytes of log output, 8090 never opened, `routes/` held only `.gitkeep`. Its healthcheck also probed `/actuator/health`, a Spring Boot path camel-jbang does not serve under any configuration. |

Also in that sweep, and worse than any of the above:

| vhost | Reported | Actually |
|---|---|---|
| `tpe-agent.tpe` | **PASS** (302) | **False pass — it was serving Mautic.** No `tpe-agent` container existed; the vhost proxied `127.0.0.1:8082`, which `tpe-mautic` had taken over. See [INC-2026-09-10-11](#inc-2026-09-10-11). |
| `netdata.tpe` | 200 | Genuinely fine — but it is *host-level* netdata, not part of the control stack, so it was never evidence about the stack either way. |

#### Lesson

Every wrong diagnosis in the first table came from inferring a cause from a symptom that had more
than one explanation: a 502 was read as bad routing, `unhealthy` as a broken service, an
`exec format error` as *the* reason a container was down. In each case the cheap measurement —
read `compose.yml`, run the healthcheck command by hand, check what the entrypoint actually
receives — gave a different answer. **`unhealthy` describes the healthcheck, not the service.**

---

## INC-2026-09-10-09

### tpe-camel crash-looped 300+ times — binfmt emulation did not survive the reboot

- **Status:** MITIGATED — fixed in repo, not yet applied to hosts
- **Severity:** Medium — one service down continuously
- **Manifested:** 2026-09-09, on the reboot that caused INC-2026-09-09-01
- **Diagnosed:** 2026-09-10
- **Hosts:** tpe-px1-rmt1 (aarch64 — the only affected host, and only because of its arch)

#### What was observed

`tpe-camel` restart-looping with `exec format error`, 300+ restarts.

#### Root cause

tpe-px1-rmt1 is `aarch64`. The control stack's `camel` service pins
`apache/camel-jbang`, which upstream publishes as an **amd64-only single-arch manifest on
every tag** — there is no arm64 build to switch to. The compose entry therefore sets
`platform: linux/amd64` and depends on binfmt emulation being registered on the host.

That registration had been done by hand with `tonistiigi/binfmt --install amd64`. **That
method writes handlers directly into the kernel and is silently lost on reboot.** So camel
worked until the host restarted, then failed permanently with `exec format error` — and the
restart in question was the one that produced INC-2026-09-09-01.

#### Fix

Install the **package**, `qemu-user-static`, rather than running the container. The package
ships `/usr/lib/binfmt.d/qemu-*.conf`, which `systemd-binfmt.service` re-registers on
every boot, so it is durable across restarts. Added to `ansible/roles/docker/tasks/main.yml`
gated on `ansible_architecture == 'aarch64'`.

`systemd-binfmt` is a static oneshot and cannot be enabled — it is pulled in at boot — so
the role restarts it once, only when the package actually changed, to register handlers
immediately rather than waiting for the next reboot.

#### Lesson

This is the same failure shape as INC-2026-09-10-03: **a hand-applied kernel- or
netfilter-level change that works until reboot, in a system where reboots are exactly when
things break.** If a fix is not in `/usr/lib/binfmt.d`, a systemd unit, or a playbook, it
does not survive and it will fail at the worst moment. Prefer the durable mechanism even
when the ad-hoc one is quicker.

---

## INC-2026-09-10-10

### The control stack had two divergent definitions, and Ansible maintained the dead one

- **Status:** RESOLVED in repo — `tpe-control` is now the single source of truth. One consequence
  (Airflow's password) is still OPEN and blocked.
- **Severity:** **High** — this is the root cause of most of INC-2026-09-10-07 and -08, and it is
  the answer to "what was actually wrong with the control stack".
- **Discovered:** 2026-09-10, while trying to reconcile a hand-edit that kept reverting
- **Hosts:** tpe-px1-rmt1

#### What was observed

Fixes to the control stack did not stick. Diagnoses contradicted each other. Vhosts pointed at
ports nothing bound. The same secret existed in three places with three different values.

#### Root cause

Two complete, divergent definitions of the same stack existed, both actively maintained:

| | `tpe-infrastructure/stacks/control/` | `Gitjames181/tpe-control` |
|---|---|---|
| Deployed by | Ansible `copy` → `/opt/stacks/control/` | Komodo git clone → `/opt/stacks/tpe-control/` |
| Last changed | **2026-07-28**, initial commit | 12 commits, actively fixed |
| Live? | **No** | **Yes — this is what runs** |
| etcd image | `bitnami/etcd:3.5` (**delisted from Docker Hub**) | `gcr.io/etcd-development/etcd:v3.5.9` |
| `superset-init` | absent → Superset starts unmigrated | present |
| Kafka `CLUSTER_ID` | `"tpe-kafka-cluster-001"` — **not valid base64url** | valid UUID |
| Port bindings | `127.0.0.1:` | `100.64.0.2:` |
| `config/apisix.yml` | mounted but **never copied to the host** — dangling | present in the clone |
| camel `platform:` | **absent**, though `roles/docker` asserted in a comment that it was set | `linux/amd64` |
| Extra services | `authentik-server`, `authentik-worker`, `airflow-db`, `superset-db`, `superset-redis`, `tpe-agent` | none |

**The decisive evidence** that `/opt/stacks/control` had never run: no `control_*` Docker volumes
exist on the host. Only `control-stack_*` do, belonging to the live Komodo project. A stack that
has been deployed even once leaves volumes behind. The directory's mtime was also unchanged since
2026-07-28 despite Ansible rewriting the files on every run — because the content it wrote was
byte-identical to what was already there.

Every fault the audit found in the Ansible copy had **already been fixed** in `tpe-control`. So
Ansible rewrote a corpse on every run while Komodo ran the living stack, and any measurement of
one was used to reason about the other.

The `authentik-server`/`authentik-worker` pair in the dead copy deserves separate note: it was a
**second Authentik sharing the `authentik` database on `db.tpe:6432`** with the Ansible-managed
one on tpe-px1. Had that copy ever deployed, two independent Authentik instances would have run
migrations against one schema.

The same split existed for ingress. `roles/custom_nginx` owned
`/etc/nginx/conf.d/tpe-internal.conf` with five control-stack vhosts, while `tpe-control/nginx/`
carried per-service configs that **nothing installed** — no nginx service in its `compose.yml`, no
mount, no reference in its Komodo TOML. The live file had been hand-edited on 2026-08-27 with the
correct `100.64.0.2` upstreams; every deploy reverted it (INC-2026-09-10-07), and the reversion
was then mistaken for the fix (7b).

And for secrets — **three competing stores**, which is what broke Airflow:

| Store | Fed | Status |
|---|---|---|
| Ansible SOPS vault (`vault_airflow_*`, `vault_superset_*`) | `/opt/stacks/control/.env` — the **dead** copy | now annotated dead in `scripts/vault-init.sh` |
| Komodo's own Stack environment | the **live** stack | **authoritative**, and drifted |
| `tpe-control/secrets/control.secrets.enc.yaml` | nothing | **does not exist** — `.sops.yaml`'s `path_regex` matched only the *plaintext* filename, so the encrypted file was never producible |

#### Fix

`tpe-control` is the single source of truth for the stack and its vhosts. In this repo:

- `stacks/control/` deleted; the four control-stack tasks removed from `playbooks/tpe-px1-rmt1.yml`;
  a one-shot task removes `/opt/stacks/control` from the host.
- The five control-stack vhosts removed from `tpe-internal.conf.j2`. Ansible now installs only a
  shim, `/etc/nginx/conf.d/00-tpe-control.conf`, holding the `$connection_upgrade` map plus
  `include /opt/stacks/tpe-control/nginx/conf.d/*.conf;` — and a **systemd path unit** on that
  directory running `nginx -t && systemctl reload nginx`. A path unit rather than a handler
  because Periphery runs as a *container* and cannot reload the host's nginx after a git pull.
  The `nginx -t` guard is load-bearing: the same nginx serves an unrelated FusionPBX/Mautic estate.
- `tpe-agent` stays wholly in Ansible with its own stack at `/opt/tpe-agent` — it is tooling for
  managing the tech stack, so it must not be one of the things the GitOps stack deploys
  ([INC-2026-09-10-11](#inc-2026-09-10-11)).
- DNS stays Ansible's job. `schema-registry` was added — a vhost had existed in `tpe-control` with
  no record to resolve it.
- Komodo's store is the runtime secret source; the SOPS file is the offline record.
  `tpe-control/secrets/README.md` documents the split and `.sops.yaml`'s regex is fixed.

#### Airflow's credential — RESOLVED 2026-09-10, and it was never a credential

> **Superseded.** This section previously read: *"Airflow's `AIRFLOW_DB_PASSWORD` must be
> reconciled with the actual `airflow` role on tpe-dbx1 … this needs role introspection on dbx1,
> which is not authorised."* The introspection was authorised, and the premise was wrong.
> **There is no `airflow` role and no `airflow` database.** No password would ever have worked.
> See [INC-2026-09-10-18](#inc-2026-09-10-18).

The `vault_airflow_*` / `vault_superset_*` entries in `scripts/vault-init.sh` can now be removed
— they were retained only as the offline record of a candidate password that turns out to be
irrelevant, since the role it was for does not exist.

#### Lesson

Two sources of truth is not "some duplication to clean up later" — it actively generates false
diagnoses, because every measurement is ambiguous about which definition it reflects. The tell was
available for six weeks and cheap to check: **an undeployed stack has no volumes.** When a fix
does not stick, stop fixing and establish which artefact is live first.

---

## INC-2026-09-10-11

### `tpe-agent.tpe` served someone else's application, and every health check passed

- **Status:** RESOLVED in repo, not yet applied to hosts
- **Severity:** Medium — no impact, but the monitoring failure is the serious part
- **Duration:** roughly six weeks (from `tpe-mautic`'s deployment to 2026-09-10)
- **Hosts:** tpe-px1-rmt1

#### What was observed

`https://tpe-agent.tpe/` returned 302 → `/s/dashboard`. The ingress check counted it as a pass.

#### Root cause

Three faults stacked, each of which alone would have been visible:

1. **The image did not exist.** `docker images tpe-agent` was empty.
2. **The build sentinel said otherwise.** `/opt/tpe-agent/.build_hash` was present from a
   2026-07-28 build, and `roles/tpe_agent` used only that file to decide whether to rebuild. So
   every subsequent run skipped the build. The jar was still there
   (`target/tpe-agent-1.0.0.jar`, 47 MB) — only the image had been pruned. **A sentinel that
   records "I did the work" is not the same as checking the work is still there.**
3. **Something else answered on its port.** The vhost proxied `127.0.0.1:8082`; `tpe-mautic`
   had taken that port (docker-proxy pid 3103). So the check got a healthy-looking 302 from an
   entirely different application, for a container that did not exist.

#### Fix

- `roles/tpe_agent` now also runs `docker image inspect` and rebuilds if the image is genuinely
  absent, rather than trusting the hash alone.
- The agent moved to `127.0.0.1:8083` (verified free), defined once as `tpe_agent_host_port` in
  `roles/tpe_agent/defaults/main.yml`. The vhost reads it from there instead of hardcoding.
- The agent gained its own compose stack at `/opt/tpe-agent` (`compose.yml` + `.env`, `pull:
  never` — the image exists in no registry). It previously had no definition of its own at all;
  its only one was inside the deleted `stacks/control/compose.yml`.
- `scripts/health-check.sh` now asserts on the **response body** for this vhost —
  `"status":"UP"` from `/actuator/health` — not the status code.

#### Lesson

A status-code check cannot distinguish "the service answered" from "something else answered on the
port the service used to have". Where a port can be squatted — which is anywhere ports are
assigned by hand — the check has to assert on something only the intended service would say. And
a build guard must verify the artefact, not remember the action.

---

## INC-2026-09-10-12

### A plaintext GitHub PAT is embedded in the git remote URL on tpe-px1-rmt1

- **Status:** **OPEN — requires the token owner to rotate it**
- **Severity:** **High** — a live credential in plaintext on disk
- **Discovered:** 2026-09-10
- **Hosts:** tpe-px1-rmt1

`/opt/stacks/tpe-control/.git/config` has an `origin` URL of the form
`https://token:ghp_n4v2…@github.com/Gitjames181/tpe-control`.

The token is readable by anything that can read that file, is copied into any backup of
`/opt/stacks`, and appears in the output of `git remote -v` — so it can leak into logs and
terminal scrollback without anyone intending to expose it.

> #### Scope corrected 2026-09-10 — it is five clones, and one token
>
> `/opt/stacks/` holds five Komodo-deployed clones ([INC-2026-09-10-17](#inc-2026-09-10-17)), and
> **every one** has a credential in its origin URL: `tpe-admin`, `tpe-control`, `tpe-marketing`,
> `tpe-storage`, `tpe-support`. Comparing SHA-256 fingerprints of the credential portion — without
> printing it — gives the **same value for all five**. One token, reused five times.
>
> This changes the order of operations. **Revoking first now breaks all five stacks**, and Komodo
> will surface it as five unrelated pull failures. The safe sequence is below.

#### Required actions, in order

1. **Establish the replacement first.** Set up Komodo's git-account integration, or a deploy key per
   repo, and confirm it can authenticate — *before* the current credential dies.
2. Re-point **all five** clones:
   `for d in /opt/stacks/*/; do [ -d "$d/.git" ] && git -C "$d" remote set-url origin <clean-url>; done`
3. **Revoke** `ghp_n4v2…` on GitHub.
4. Verify: `for d in /opt/stacks/*/; do git -C "$d" remote -v; done` shows no credential, and Komodo
   can still pull every stack.

Treat the token as **compromised, not merely exposed** — it has sat in plaintext for an unknown
period on a host that also runs publicly bound services, and in every backup taken since. Check its
scopes: a classic PAT with `repo` has write access to every repository the account owns, not only
these five.

Rotation is the token owner's to perform, so this entry stays OPEN.

#### Lesson

An HTTPS clone with credentials in the URL is convenient exactly once, at setup, and then persists
as plaintext indefinitely. Where a tool offers a credential store — Komodo does — use it.

And when you find a leaked credential, **enumerate before you remediate**. The first instance found
is rarely the only one: the same setup step that embedded it in one clone almost certainly ran four
more times. Rotating on the strength of a single sighting would have been a self-inflicted outage
across four stacks nobody had connected to the finding.

---

## INC-2026-09-10-13

### Internal `.tpe` vhosts were two of three layers away from being publicly reachable

- **Status:** RESOLVED in repo, not yet applied to hosts. **Latent, not an active breach.**
- **Severity:** Medium — defence-in-depth, contained by a firewall that is not ours
- **Discovered:** 2026-09-10
- **Hosts:** tpe-px1-rmt1, tpe-dbx1

#### What was observed

On every host, `roles/ufw` opened 80 and 443 to the world, and every internal vhost in
`tpe-internal.conf.j2` used a bare `listen 80; listen 443 ssl;` — i.e. `0.0.0.0`. Only tpe-px1 is
public ingress; the other two serve internal `.tpe` names only.

Two of the three layers would therefore have allowed anyone to reach every internal vhost with a
spoofed `Host:` header, with whichever server block parsed first acting as `default_server`.

#### Why it was not exploitable

**netcup's external firewall** — which is not ours, is not in this repo, and nobody here
configured — was the only thing blocking it. Probes from two separate networks (a workstation and
tpe-px1) on 2026-09-10 confirmed 80, 443 and 8082 were all refused on rmt1 and only 22 connected.
So this closes a latent hole. It is recorded at Medium rather than Low because the sole control was
external, undocumented, and could be changed by someone with no knowledge of this estate.

#### Fix — both halves are required

- `roles/ufw`: world-open 80/443 is now gated `when: inventory_hostname in groups['control']`.
  Non-control nodes get the same ports restricted to `src: 100.64.0.0/10`.
- Every internal vhost binds explicitly: `listen {{ vpn_ip }}:80` / `:443 ssl` in
  `tpe-internal.conf.j2`, and `listen 100.64.0.2:…` in `tpe-control`'s own configs (which already
  did this — adopting them fixed it for free).

Either half alone leaves a path open. Keep both.

#### An important limitation of the ufw half

**ufw cannot filter tailnet traffic to published container ports at all.** `tailscaled` installs
`ts-input -i tailscale0 -j ACCEPT` as INPUT rule 1, and `ts-forward`'s ACCEPT terminates FORWARD
before `DOCKER-USER` is reached. So for anything in a container, the **bind address in compose is
the only boundary** — `127.0.0.1` or a specific VPN IP — and no firewall rule will narrow it
further. This is the same netfilter arrangement behind INC-2026-09-10-03.

#### Note on blast radius

Tightening ufw on rmt1 also makes that host's hand-managed FusionPBX/Mautic vhosts (`admin`,
`files`, `fusionpbx`, `mail`, `mautic`) VPN-only *at the firewall*. The probes above show they were
already unreachable publicly, so this should be behaviour-neutral — but it touches an estate that
lives in neither repo and was flagged explicitly rather than applied quietly.

---

## INC-2026-09-10-14

### A second, hand-started FreeSWITCH shadows the managed one on tpe-px1-rmt1

- **Status:** **OPEN — documented gap, deliberately not changed**
- **Severity:** Medium
- **Discovered:** 2026-09-10, while tracing what owned port 8082
- **Hosts:** tpe-px1-rmt1

> ### Corrected 2026-09-10 — the estate is managed; the duplicate is the problem
>
> This entry was originally titled "…and in neither repo", and the paragraph below said the
> FusionPBX/Mautic estate was unmanaged. **That was wrong.** `docker inspect` shows `tpe-freeswitch`
> is a **healthy container** in the `support-stack` project, deployed by Komodo from
> `/opt/stacks/tpe-support` — one of five stack repos on this host
> ([INC-2026-09-10-17](#inc-2026-09-10-17)).
>
> So the fault is not an absence of management. It is that **two FreeSWITCH instances are running
> simultaneously**, one managed and one not:
>
> | | Managed | Shadow |
> |---|---|---|
> | What | `tpe-freeswitch` container, `support-stack` | `/usr/bin/freeswitch -nonat -nf`, pid 82386 |
> | Binds | `100.64.0.2:8081` via docker-proxy | public v4 `:8081 :8082`, public v6 `:8081 :8082`, `0.0.0.0:8021` |
> | Survives reboot | Yes | No |
>
> **The shadow started 2026-09-09 at 19:32:58** — during the DNS lockout
> ([INC-2026-09-09-01](#inc-2026-09-09-01)). The likely story: someone hand-started a native
> FreeSWITCH to get calls flowing while the box was broken, and never removed it after the container
> returned. Two SIP stacks then contend for registrations and media, and only the shadow exposes
> ESL on `0.0.0.0` and verto publicly.
>
> **How the original error was made, because the mechanism repeats.** `ps` showed a native
> `/usr/bin/freeswitch` and `systemctl is-enabled` returned `not-found`, which is conclusive
> evidence that *that process* is unmanaged — and I generalised it to the whole estate without
> running `docker ps`. The five nginx vhosts appearing in no Ansible template seemed to confirm it.
> **"This process is unmanaged" and "this service is unmanaged" are different claims**, and on a
> host running six compose projects the second one needs `docker ps` before it is safe to make.

`/usr/bin/freeswitch -nonat -nf`, pid 82386, started by hand:
`systemctl is-active freeswitch` → `inactive`, `is-enabled` → `not-found`. **It will not survive a
reboot**, and rmt1 has already demonstrated (INC-2026-09-09-01, INC-2026-09-10-09) that reboots
are when this estate breaks. Note that on reboot the *container* returns and the shadow does not —
so the post-reboot configuration differs from the current one, and whichever behaviour anyone is
relying on today may not be the behaviour they get.

Its listeners:

| Socket | Note |
|---|---|
| `152.53.116.230:8081`, `:8082` | verto, on the **public** IPv4 |
| `[2a0a:4cc0:c0:3609:…]:8081`, `:8082` | the same on public IPv6 — and **IPv6 is not covered by the ufw rules in INC-2026-09-10-13**, which are v4 CIDRs |
| `0.0.0.0:8021` | **the ESL control socket** — Event Socket Layer is a remote-control interface for the switch |

It also unknowingly caused the `tpe-agent` false pass: the *container* port 8082 collision was
Mautic's, but public 8082 is FreeSWITCH's, which is why 8082 looked busy from two directions at
once.

Port **8081 has three owners on three addresses** on this host — CrowdSec on `127.0.0.1`, the
managed container on `100.64.0.2`, and the shadow on both public addresses. Any port-based reasoning
here has to be per-address or it will produce a confident wrong answer.

#### Why nothing was changed

Stopping a live telephony process is an outward-facing change to someone else's production system,
and here the likely correct action — remove the shadow, keep the container — drops whatever calls
the shadow currently holds. That is a decision with a maintenance window attached, not a fix to
apply mid-session. Recorded as a gap for the owner to action.

#### Recommended actions, for whoever owns the PBX

1. **Decide which instance is authoritative.** Almost certainly the container: it is in a repo, it
   is healthy, and it survives reboot. Then stop the shadow (`kill 82386`) in a window, and confirm
   registrations and media move to the container rather than assuming they will.
2. Do **not** simply give the shadow a systemd unit — the earlier version of this entry recommended
   that, before the container was known about. Making a duplicate durable is worse than leaving it
   transient.
3. If verto *is* needed publicly, publish it from the container behind the ingress that already
   fronts `fusionpbx.tpe`, rather than from a process bound to the public v4 and v6 addresses.
4. Bind ESL to `127.0.0.1`. A `0.0.0.0` remote-control socket needs a specific justification. At
   present the only thing keeping it off the internet is the netcup drop-all plus a ufw rule scoped
   to `172.16.0.0/12` that was itself unmanaged until [INC-2026-09-10-16](#inc-2026-09-10-16).
5. The estate's *nginx delivery* is the genuinely unowned part — see
   [INC-2026-09-10-17](#inc-2026-09-10-17). Ansible's `custom_nginx` role runs on this host, so one
   careless template change still reaches all five vhosts.

---

## INC-2026-09-10-15

### The external firewall SOP, and Terraform, both described a VPN that no longer exists

- **Status:** **RESOLVED (SOP rewritten) / OPEN (Terraform annotated, not corrected)**
- **Severity:** **High** — following either document would have broken the VPN or public ingress
- **Discovered:** 2026-09-10, while correcting the records after INC-2026-09-10-13
- **Hosts:** all three, at the provider layer

The provider firewall layer had **three** descriptions and no automation:

| Source | State |
|---|---|
| `docs/TPE_External_Firewall_SOP.md` v1.0 | Every port table written for NetBird |
| `terraform/main.tf` | Declares an `hcloud_firewall` — **never applied** (no tfstate, no `.terraform/`, no tfvars) |
| The Hetzner and netcup consoles | Built by hand; contents unknown to this repo |

The SOP prescribed opening UDP 51820, TCP 8090 (management API), TCP 10000 (signal), UDP 3478
(STUN), UDP 49125–65535 (TURN) and TCP 33080 (relay). **None of those are used by anything.**
NetBird was replaced by self-hosted Headscale/Tailscale. Meanwhile the SOP never mentioned:

- **41641/udp** — the port the current VPN actually wants;
- **80/443 on tpe-px1** — which are load-bearing, because Headscale's `server_url` is
  `https://headscale.thrillingpursuit.org` and it binds `127.0.0.1:8085` behind nginx. **443 is the
  tailnet enrollment path.** Verified from off-network: `GET /health` → 200 `{"status":"pass"}`.

So the SOP was not merely stale. Its §5.2 said to delete SSH and its §6 "Final Production Ruleset"
listed six ports, all wrong — an operator executing it faithfully would have opened a useless
public surface, left the VPN's direct path closed, and had no rule for the ingress that keeps the
VPN joinable.

#### The measured cost of the stale port, which was not theoretical

`tailscale status` on tpe-px1:

```
100.64.0.5  jamess-macbook-air   active; direct 41.133.206.140:63509, tx 75431132 rx 11639428
100.64.0.2  tpe-px1-rmt1         active; relay "nue", tx 7464952 rx 34556088
```

A laptop behind consumer NAT gets a **direct** path. The two servers do **not** — every byte
between the control plane and the compute host, including all Komodo Core → Periphery traffic, is
relayed through Tailscale's public DERP node in Nuremberg. Headscale runs no DERP of its own
(`derp.server.enabled: false`, public map from `controlplane.tailscale.com`), so this is a live
third-party dependency on the control plane's own management path. Still end-to-end encrypted, so
not a confidentiality issue — a latency, throughput and availability one.

The laptop's direct path also proves both providers' firewalls are **stateful**: px1's outbound UDP
creates return state, so hole-punching succeeds with no inbound rule when both peers participate.
Server-to-server it evidently does not. **Do not infer from "the VPN works" that 41641 is open.**

#### Terraform is the same class of problem, one layer down

`terraform/main.tf` would, if applied: provision a **fourth server** (`tpe_px1_rmt1` is declared a
Hetzner `cax41`; rmt1 is a **netcup** VPS), open 51820/udp instead of 41641/udp, and open neither
80 nor 443. Recorded as `CONSTITUTION.md` V-11 and annotated in-file; correcting or deleting the
directory is the owner's decision.

#### Fix

- SOP rewritten as **v2.0**: correct addresses, a §0 stating what is and is not codified, the
  Tailscale/Headscale port set, the DERP-relay finding with the rule to try, per-provider sections,
  and verification steps that use `tailscale status` and off-network `nc`.
- `terraform/main.tf` and `terraform/README.md` given explicit do-not-apply banners naming all
  three defects.
- The netcup UDP/53 callout and the DNS-resilience gate were **kept verbatim** — they are correct
  and load-bearing.

#### Lesson

**A migration is not finished when the new thing works; it is finished when nothing still tells you
how to operate the old thing.** NetBird had been gone for weeks and the estate was healthy, so
nothing forced these documents to be read — and a procedure is only ever read at the moment it is
executed, which is the worst moment to discover it is wrong. When you decommission a technology,
grep the whole repo for its name that day: `netbird`, `51820`, and the old address ranges would
each have found this in seconds.

---

## INC-2026-09-10-16

### The `ufw` role resets before it asserts, and would have dropped every phone call

- **Status:** **RESOLVED 2026-09-10** — the four rules are now in the role
- **Severity:** **High** — a total telephony outage caused by a *successful* Ansible run
- **Discovered:** 2026-09-10, while verifying the 80/443 tightening on all three hosts
- **Hosts:** tpe-px1-rmt1

`roles/ufw/tasks/main.yml` begins with `ufw: state: reset`. This is deliberate and right — it makes
the role authoritative, so the firewall is exactly what the repo says. The hidden second contract is
that **the role must then contain every rule the host needs, not merely every rule this repo cares
about.**

`ufw status` on rmt1 showed four rules present in neither this repo nor `tpe-control`:

| Rule | Source | Belongs to |
|---|---|---|
| `8021/tcp` | `172.16.0.0/12` — the Docker bridge range, not the tailnet | FusionPBX ESL |
| `5060/udp` | `100.64.0.0/10` | SIP signalling |
| `5060/tcp` | `100.64.0.0/10` | SIP signalling |
| `16384:32768/udp` | `100.64.0.0/10` | RTP media |

The next `deploy.yml` run deletes all four. SIP and RTP blocked means no calls connect and no audio
flows — and `ansible-playbook` would have reported `failed=0`, every task green. **Nothing would
have looked wrong.** Note also that the ESL rule is the only thing keeping FreeSWITCH's
`0.0.0.0:8021` control socket off the public interface at the OS layer
([INC-2026-09-10-14](#inc-2026-09-10-14)); removing it widens a remote-control interface.

#### Fix

The four rules are transcribed into the role verbatim, scoped to `groups['compute']`, with the
reset's new contract documented at the top of the file. Adoption for safety only — nobody in this
repo chose those values, and codifying a rule is not endorsing it.

#### Two side findings from the same sweep

- **The 80/443 tightening is in the repo but not on any host.** All three still show
  `80/tcp ALLOW Anywhere` and `443/tcp ALLOW Anywhere`. px1 is supposed to, so px1's output proves
  nothing either way; rmt1 and dbx1 confirm the change is undeployed. INC-2026-09-10-13 closes when
  a deploy has run, not now.
- **ufw's IPv6 handling is asymmetric.** Bare port rules are mirrored to v6 automatically
  (`80/tcp (v6)`, `22/tcp (v6)` are present); rules **scoped to a v4 CIDR are v4-only** — `53/tcp`
  and `19999/tcp` from `100.64.0.0/10` have no v6 counterpart. A service listening on both families
  is protected on one. Prefer a loopback or VPN bind over a CIDR-scoped rule.

#### Lesson

**Idempotent and safe are different properties.** A destructive-by-design role converges the host
to the repo's model of it; if that model is incomplete, convergence *is* the outage, and every
signal you have says success. Before editing such a role, read the live state on every host in its
group and reconcile. And per `CONSTITUTION.md` Article 8's corollary: the hand-added rules were not
sloppiness — they were someone doing necessary work in the only place available to them. That the
repo does not own the telephony estate is the real defect.

---

## INC-2026-09-10-17

### Five stacks, one pattern: every stack repo ships an nginx vhost, and every one is hand-copied and hand-corrected

- **Status:** **RESOLVED for `tpe-control`** (include shim + path unit). **OPEN for the other four**,
  blocked on a one-line fix in repos this project does not own.
- **Severity:** Medium — no outage, but it is the mechanism behind three separate misdiagnoses
- **Discovered:** 2026-09-10, while verifying that the nginx shim had not disturbed the other vhosts
- **Hosts:** tpe-px1-rmt1

`/opt/stacks/` holds **five** Komodo-deployed clones, not one. This was invisible for the whole
investigation because every command that would have shown it was aimed at `tpe-control`:

| Clone | Compose project | Containers | `.tpe` vhost(s) |
|---|---|---|---|
| `tpe-control` | `control-stack` | apisix, airflow ×2, camel, etcd, kafka, schema-registry, superset | `apisix`, `airflow`, `superset`, `camel`, `kafka`, `schema-registry` |
| `tpe-support` | `support-stack` | fusionpbx, freeswitch | `fusionpbx` |
| `tpe-admin` | `admin-stack` | vikunja, roundcube | `admin`, `mail` |
| `tpe-marketing` | `marketing-stack` | mautic, mautic-cron | `mautic` |
| `tpe-storage` | `storage-stack` | pydio-cells | `files` |
| `control` | — | none, ever | — (the dead Ansible copy, now deleted) |

**So `admin`, `files`, `fusionpbx`, `mail` and `mautic` were never unmanaged services.** Each stack
repo ships its own vhost as `<name>.tpe.nginx.conf` at the repo root. What is unmanaged is the
**delivery**: nothing installs them, because Komodo Periphery runs as a container and cannot reload
the host's nginx. Someone has been copying each file into `/etc/nginx/conf.d/<name>.conf` by hand.
The mtimes are the fingerprint — 2026-08-16 (`files`), 08-24 (`admin`, `mail`), 08-30 (`mautic`),
09-03 (`fusionpbx`) — five separate manual events over six weeks.

#### Every hand-copy makes the identical correction

Diffing all five deployed files against their repo sources produces exactly one hunk each:

```
< ssl_certificate     /etc/ssl/certs/<name>.tpe.crt;              # repo: file does not exist
< ssl_certificate_key /etc/ssl/private/<name>.tpe.key;
> ssl_certificate     /etc/ssl/tpe-internal/tpe-internal.crt;     # host: the real shared cert
> ssl_certificate_key /etc/ssl/tpe-internal/tpe-internal.key;
```

Five repos independently assume a per-vhost certificate that nothing issues. The deployed versions
point at the shared self-signed `CN=tpe.internal` cert that `roles/custom_nginx` actually creates.
**The hand-edits are correct; all five repos are wrong.**

That is the third occurrence of this inversion: the `tpe-internal.conf` upstreams
([7b, retracted](#inc-2026-09-10-07)), the ufw telephony rules
([INC-2026-09-10-16](#inc-2026-09-10-16)), and now these. In all three the hand-edit was the truth
and the checked-in version was the fiction.

#### Why the shim was not simply widened

The obvious generalisation is `include /opt/stacks/*/*.tpe.nginx.conf;`. It would make nginx read the
**repo** versions, whose certificate files do not exist, so `nginx -t` fails, the path unit's
`nginx -t && systemctl reload nginx` guard refuses the reload, and the vhosts quietly stop tracking
their repos while appearing configured. The guard catching this is a good sign for the design; it is
not a reason to trigger it.

#### Fix

- `tpe-control`: done — `/etc/nginx/conf.d/00-tpe-control.conf` includes
  `/opt/stacks/tpe-control/nginx/conf.d/*.conf`, with a systemd path unit running
  `nginx -t && systemctl reload nginx` on change.
- The other four: for the owner, in this order — (1) change the `ssl_certificate` pair in each repo
  to the shared cert, which is behaviour-neutral because it matches what is already deployed;
  (2) widen the shim and delete the five hand-copies in the *same* change, since leaving both gives
  nginx duplicate `server_name` blocks; (3) optionally move each vhost into a `nginx/conf.d/`
  subdirectory so one glob covers every stack.

#### Also observed while probing

`files.tpe` returns **503** from px1 (`admin` 200, `mail` 200, `fusionpbx` 302, `mautic` 302).
`tpe-pydio-cells` is `Up 9 hours` with no healthcheck, so nginx is reaching a container that is
running but not serving. Pre-existing, in someone else's stack, and nothing in this session touched
it — recorded so it is not later attributed to the nginx work.

#### Lesson

**The pattern was already there to be copied.** `tpe-control` looked like a unique problem needing a
bespoke mechanism; it was the fifth instance of one problem the estate had been absorbing by hand for
six weeks. Two habits would have caught it on day one: run `docker ps` and read the *whole* output
rather than grepping for what you expect, and run `ls /opt/stacks/` before concluding anything about
what deploys there. When you find yourself designing a mechanism for one artefact, check whether its
siblings need the same thing — and when five independent repos are wrong in the same place, the
defect is in a shared assumption, not in five repos.

---

## INC-2026-09-10-18

### Airflow addressed a database that never existed, and Superset silently ran on SQLite

- **Status:** RESOLVED — fixed in `tpe-control`, credentials set and verified on tpe-dbx1
- **Severity:** High — Airflow was down for roughly six weeks; Superset was worse, because it
  looked fine
- **Discovered:** 2026-09-10, on being authorised to introspect Postgres roles on tpe-dbx1
- **Hosts:** tpe-px1-rmt1 (clients), tpe-dbx1 (databases)

#### What was observed

`tpe-airflow-webserver` and `-scheduler` restart-looping on:

```
FATAL:  password authentication failed for user "airflow"
```

Meanwhile `tpe-superset` reported `healthy` and `superset.tpe` answered 302, so Superset was
recorded as working in every previous entry in this log.

#### Root cause — two faults with one shape

**Airflow: the role and database do not exist.** One `\l` on dbx1 settled a question that had
been open for six weeks:

| Database | Owner | Application |
|---|---|---|
| `af_workflow` | `af_svc` → **`tpe_app`** (see below) | **Airflow** |
| `ss_analytics` | `ss_svc` → **`tpe_app`** (see below) | **Superset** |
| `rc_mailstore` | `rc_svc` | Roundcube |
| `vk_taskboard` | `vk_svc` | Vikunja |
| `authentik`, `fpbx_telecom`, `pydio` | `tpe_app` | Authentik, FusionPBX, Pydio |
| `tpe_primary` | `tpe_admin` | — |

dbx1 uses a `<prefix>_<purpose>` convention with a dedicated owner role per application. The
stack asked for user `airflow`, database `airflow`. **Neither has ever existed**, so no value of
`AIRFLOW_DB_PASSWORD` could have worked, and the entire hunt for "the real password" was chasing
something that was not the fault.

**PostgreSQL made this maximally misleading, and this log had already flagged it.**
[INC-2026-09-10-10](#inc-2026-09-10-10) recorded that Postgres returns an identical
`FATAL: password authentication failed for user "X"` whether `X` has a different password or
does not exist — deliberate, so an attacker cannot enumerate roles. That was written as the
*reason introspection was needed*, and then the error message was still taken at face value.
The message names the failed role; it does not assert that the role exists.

**Superset: the setting was inert, and it failed upward.** `apache/superset:3.1.3` hardcodes its
metadata database in `superset/config.py`:

```python
SQLALCHEMY_DATABASE_URI = (
    f"""sqlite:///{os.path.join(DATA_DIR, "superset.db")}?check_same_thread=false"""
)
```

There is no `os.environ.get()` around it. The `DATABASE_URL` this stack passed is **read by
nothing**, and so is `REDIS_URL`. Superset had been running on
`/app/superset_home/superset.db` — 73,728 bytes, created 2026-08-26 — inside the `superset_data`
volume. It was never talking to dbx1 at all, and the `ss_analytics` database was untouched.

The asymmetry is the point. Airflow's misconfiguration failed **loudly** and got attention.
Superset's failed **upward** into a working-looking service with a passing healthcheck, so it
was recorded as the one part of the control stack that worked.

#### Fix

- `compose.yml` now interpolates `${AIRFLOW_DB_USER}` / `${AIRFLOW_DB_NAME}` /
  `${AIRFLOW_DB_PORT}` rather than hardcoding `airflow`, so the real names are supplied as
  environment and visible in one place.
- `config/superset_config.py` added and wired via `SUPERSET_CONFIG_PATH`, which
  `superset/config.py` execs last. It builds `SQLALCHEMY_DATABASE_URI` from the environment and
  **raises `RuntimeError` on any empty variable** rather than defaulting — a silent fall back to
  SQLite is the exact failure it exists to prevent, and it is invisible from outside the
  container. It also makes `SUPERSET_REDIS_URL` real (Flask-Caching `CACHE_CONFIG`), and treats
  it as optional so an empty value gives a clean in-process cache instead of a broken one.
- `af_svc` and `ss_svc` passwords were reset via `ALTER ROLE` and **verified from inside the
  stack's own Docker network on rmt1, using airflow's own `psycopg2`** — not from the database
  host, and not with `psql`, so the test exercised the real client, the real network path and the
  real driver:

  ```
  OK ('af_svc', 'af_workflow')
  OK ('ss_svc', 'ss_analytics')
  ```

- Passwords are generated alphanumeric-only. They are interpolated into a SQLAlchemy URI, where
  `/ + @ : #` require percent-encoding and otherwise produce a URI parse error that looks nothing
  like an authentication problem.
- `superset fab create-admin` is now `|| true`-guarded. It exits non-zero when the admin already
  exists, and it gated Superset's startup, so the first deploy would have succeeded and **every**
  subsequent deploy would have refused to start Superset. `superset db upgrade` and `superset init`
  are deliberately left unguarded — they are idempotent, and their failures must stay fatal.
- `.env.example` and `secrets/control.secrets.yaml.template` rewritten: every variable compose
  references is present (verified mechanically by diffing `${VAR}` occurrences against the file,
  in both directions), each with its generation command and a note on which are optional.

#### Both init containers were then removed

The fix above was written with `airflow-init` and `superset-init` still present. A one-shot init
container is the upstream pattern, but it necessarily leaves an `Exited (0)` container behind
after a *successful* deploy, and at a glance that is indistinguishable from a crash. On a stack
whose faults hid inside healthy-looking output for six weeks, two containers that are permanently
exited-and-fine are exactly the wrong thing to add. Both were folded into their long-running
service instead, and in both cases by reading the image rather than assuming:

| | Mechanism | Verified by |
|---|---|---|
| Airflow | `/entrypoint` runs the `_AIRFLOW_DB_MIGRATE` and `_AIRFLOW_WWW_USER_CREATE` hooks **unconditionally**, before `exec "airflow" "$@"`, so `command: webserver` migrates and then serves in one container | reading `/entrypoint` lines 253-263 in `apache/airflow:2.9.1` |
| Superset | no equivalent hook, so `db upgrade && init && {create-admin \|\| true} && exec /usr/bin/run-server.sh` is the container's own command; `run-server.sh` is a bare `gunicorn` call, so `exec`ing it yields the same process tree the image's default `CMD` produces | `docker inspect` (`ENTRYPOINT` null, `CMD ["/usr/bin/run-server.sh"]`) plus `cat` of the script |

Two consequences worth recording:

- **Exactly one container migrates each database.** `airflow-scheduler` deliberately has no
  `_AIRFLOW_DB_MIGRATE` and waits on `airflow-webserver`'s healthcheck with
  `condition: service_healthy` — not `service_started` — so two Airflow processes can never run
  `db migrate` against `af_workflow` concurrently.
- **`start_period` had to grow to 180s on both.** Migration now happens inside the container
  Docker is health-checking. At the old 60s the retries expire mid-migration and Docker reports
  `unhealthy` for a container that is bootstrapping correctly — the same false signal that made
  APISIX look like the broken service (INC-2026-09-10-04).

The stack is now eight services, all `restart: unless-stopped`, no `restart: "no"` anywhere:
`docker compose config -q` exits 0 and `config --services` lists `airflow-scheduler`,
`airflow-webserver`, `apisix`, `camel`, `etcd`, `kafka`, `schema-registry`, `superset`. No stale
`tpe-airflow-init` / `tpe-superset-init` containers exist on rmt1 to be orphaned by the change
(checked: `docker ps -a` for the `control-stack` project returns those eight and nothing else).

#### Then the per-application roles were abolished

Same day, on the operator's decision: both databases now connect as the shared general-purpose
`tpe_app` rather than `af_svc` / `ss_svc`. This is now
[CONSTITUTION.md Article 18](CONSTITUTION.md#article-18--one-general-purpose-application-role-per-database-engine),
which states the reasoning and — importantly — what is being accepted in exchange, because it
removes per-application database isolation. It belongs in this entry because the fault above is
the argument for it: a proliferation of per-app roles is exactly the condition that makes
`password authentication failed for user "X"` unreadable.

Ownership was transferred, not merely granted:

```sql
ALTER DATABASE af_workflow  OWNER TO tpe_app;   -- and ss_analytics
REASSIGN OWNED BY af_svc TO tpe_app;            -- inside each database
ALTER SCHEMA public OWNER TO tpe_app;           -- inside each database
```

That last line is load-bearing on Postgres 16, which no longer grants `CREATE` on schema
`public` to `PUBLIC`. Connecting as a non-owner without it gives `permission denied for schema
public` at the first `db migrate`. Both databases held **0 tables**, so `REASSIGN OWNED` moved
nothing and the transfer carried no risk.

**The password contains `%` and `&`, and that turned out to be the interesting part.** Both
services build SQLAlchemy URIs, where `%q` is an invalid percent-escape — interpolating the
password raw produces a *URI parse* error, which looks nothing like an authentication failure.
This log already contains six weeks of one credential error being misread; a second, subtler one
was not worth inviting. So no value is ever hand-encoded, and the environment holds the password
exactly as the vault does:

| Service | Mechanism | Why not the obvious thing |
|---|---|---|
| Superset | `quote_plus()` in `config/superset_config.py` | it already builds the URI in Python, so this is free |
| Airflow | `AIRFLOW__DATABASE__SQL_ALCHEMY_CONN_CMD` runs a `python3 -c` one-liner that encodes and assembles the URI at startup | Airflow accepts **only** a complete URI for this setting, and Compose cannot percent-encode. Its config layer resolves any `AIRFLOW__<SECTION>__<KEY>_CMD` by executing the command |

Verified against the live database, not by inspection:

```
airflow config get-value database sql_alchemy_conn
  → postgresql+psycopg2://tpe_app:%25q%26CDOTFt1Dxbtuc@100.64.0.3:5432/af_workflow
psycopg2 as tpe_app, from a container on rmt1:
  OK ('tpe_app', 'af_workflow',  has CREATE on public)
  OK ('tpe_app', 'ss_analytics', has CREATE on public)
Superset's own SQLAlchemy engine, driven by superset_config.py in apache/superset:3.1.3:
  CONNECTED: ('tpe_app', 'ss_analytics')
```

`%` and `&` were also confirmed to survive Compose's dotenv parser and rendering unmangled —
worth checking rather than assuming, since that is the layer a human pastes into.

`af_svc` and `ss_svc` still exist, own nothing, and have live passwords set earlier the same
day. Tracked as [V-13](CONSTITUTION.md#v-13); dropping them is the remedy.

#### Consequence to be aware of

Anything created in Superset before 2026-09-10 — dashboards, charts, saved queries, the admin
user — is in the old SQLite file, not in `ss_analytics`, and **will not appear** after this
change. The file is left in place in the `superset_data` volume rather than deleted, so it can
still be read if something turns out to have been in it.

#### Superset then refused the shared password for a reason no encoding could fix

With the roles converged, `superset db upgrade` failed on the next live deploy with

```
ValueError: invalid interpolation syntax in
'postgresql+psycopg2://tpe_app:%q…@100.64.0.3:5432/ss_analytics' at position 30
```

`config/superset_config.py` was passing the password through `quote_plus`, correctly. The URI in
the error is nevertheless *un*encoded, and that is the whole fault. `apache/superset:3.1.3`,
`superset/migrations/env.py` lines 45-46:

```python
decoded_uri = urllib.parse.unquote(DATABASE_URI)
config.set_main_option("sqlalchemy.url", decoded_uri)
```

Superset **undoes** the encoding and then hands the result to `configparser`, where `%` is
interpolation syntax. `tpe_app`'s password contains `%`.

**No value satisfies both consumers.** Alembic sees `unquote(URI)`; the runtime engine sees
`URI`. Any string that is configparser-safe after `unquote` is by construction the wrong
password for the runtime engine, and vice versa. Encoding harder, encoding less, and
double-encoding were all worked through on paper and all fail — this is not a tuning problem.

Rotating `vault_pg_app_password` was the obvious alternative and was **rejected on measurement**:
`\l` shows `tpe_app` also owns `authentik`, `fpbx_telecom` and `pydio`, and
`/opt/stacks/tpe-support/.env` references it. Rotating would have broken Authentik on tpe-px1
plus two sibling stacks simultaneously — an estate-wide outage to fix one container.

The fix keeps Article 18 intact: `tpe_app` is still the connecting role with the vault password
verbatim, but the password now travels in a **libpq connection service file** (plain key=value,
parsed by libpq, no interpolation and no percent-encoding at any layer). The URI carries only
`?service=…`, contains no `%`, and survives `unquote` + `configparser` byte-identical. Verified
in-image before the change: both the runtime engine and an engine rebuilt from the configparser
round-trip connect as `('tpe_app', 'ss_analytics')`.

#### Camel was never a configuration fault — the image is amd64-only

`camel.tpe` returned 502 for weeks. The route flags had already been corrected and were right.
What was actually happening, measured on rmt1 on 2026-09-10:

| Observation | Value |
|---|---|
| `camel version` under QEMU (prints a version string) | **15m38s** |
| `camel run` CPU | 1.1 cores sustained, 10+ minutes |
| `camel run` log output | **0 bytes** |
| Network throughput while "downloading dependencies" | ~22 bytes/s |
| jbang cache after 10 minutes | 12 KB |
| `RestartCount` / `OOMKilled` / `ExitCode` | 1 / false / 0 |

Not wedged, not out of memory, not misconfigured — just that slow. `apache/camel-jbang` publishes
a **single-arch amd64 manifest at every tag** (4.6.0, 4.8.0, 4.10.0, 4.12.0, 4.14.0; there is no
`latest`), checked against the Docker Hub manifest API. `platform: linux/amd64` was therefore
running an entire JVM under emulation on an aarch64 host, and no `start_period` can cover a
quarter of an hour.

The binfmt remedy in [INC-2026-09-10-09](#inc-2026-09-10-09) was real and is still correct; it
made emulation *possible*, which was mistaken for making it *workable*.

Camel JBang is pure Java — only the published image is architecture-bound. `tpe-control`'s
`camel/Dockerfile` now builds the same CLI on `eclipse-temurin:21-jdk` natively and pre-warms the
caches at build time. Native `jbang version`: **3.4s**, against 15m38s emulated. In the build
itself Camel reached `Vert.x HttpServer started on 0.0.0.0:8090` and started its route in 766ms;
in the deployed container, 968ms. `camel.tpe` now returns 200 and the container reports `healthy`.

Two things to know about that image. `pull_policy: build` is load-bearing — the tag exists in no
registry, so a `docker compose pull` aborts the deploy. And 121 MB of jbang/Maven cache is baked
in, but Camel's own `MavenDependencyDownloader` does not use it: `camel-rest-openapi` is absent
from the 54 cached Camel jars and is re-fetched (~7s) on every start, leaving a soft dependency on
Maven Central at boot. Minor, measured, not yet fixed.

#### Lesson

**An error message names a subject; it does not vouch for its existence.** `password
authentication failed for user "airflow"` was read for six weeks as "airflow's password is
wrong" when it meant "there is no airflow". The check that would have settled it — `\l` — cost
one command, and this log had already documented *why* the message was ambiguous.

**"Slow" and "broken" are not distinguishable from the outside, and the difference decides the
fix.** Camel produced zero log output, held a port closed, failed its healthcheck and burned CPU —
the exact signature of a hang. Two numbers separated them: 1.1 cores of real work, and 22 bytes/s
of network. Timing one trivial operation (`camel version` → 15m38s) identified the cause outright,
after weeks of reading the symptom as a configuration error.

**When encoding a value cannot work, stop encoding it.** Superset's `unquote` → `configparser`
path admits no correct URI, so three rounds of smarter escaping would all have failed. Taking the
credential out of the URI altogether — a mechanism libpq has always had — cost less than the
estate-wide password rotation that was the only other option.

**A setting that is read by nothing is worse than a setting that is wrong.** A wrong value gets a
loud failure and gets fixed. An ignored value leaves the service running on a default nobody
chose, passing its healthcheck, and being cited as evidence that the configuration works. When a
service is configured by environment variable, confirm the image actually reads that variable —
`grep` its own config — before believing the setting is in force. This is the same class of fault
as [INC-2026-09-10-04](#inc-2026-09-10-04): the failure mode that matters is the one that
presents as success.

---

## INC-2026-09-15-19

### Pydio uploads 403'd for two independent reasons, and its state volume was mounted where Cells never looks

- **Status:** **RESOLVED** — datasources repaired and verified; shared cert reissued with a SAN and
  nginx reloaded; state volume migrated and the compose mount corrected in `tpe-storage` (pushed to
  `main`). This supersedes the `files.tpe` 503 note in [INC-2026-09-10-17](#inc-2026-09-10-17).
- **Severity:** High — `files.tpe` could not accept a single upload, and a latent third fault would
  have destroyed all Cells state (users, workspaces, datasources) on the next container recreate.
- **Discovered:** 2026-09-15, diagnosing a persistent upload 403 after new S3 datasources were added.
- **Hosts:** tpe-px1-rmt1 (`tpe-pydio-cells` in the `storage-stack` project; host nginx).

Pydio Cells 4.4.17, `CELLS_WORKING_DIR=/var/cells`, `CELLS_NO_TLS=1`, `CELLS_EXTERNAL=https://files.tpe`.
Backing store is MySQL `cells` on tpe-dbx1 (`100.64.0.3:3306`); bulk files are Hetzner Object Storage
(`https://hel1.your-objectstorage.com`, region `hel1`). TLS terminates at host nginx on rmt1 with the
shared self-signed cert from [INC-2026-09-10-17](#inc-2026-09-10-17).

#### What was observed

An admin upload — into `personal`, a workspace the admin unambiguously owns — returned:

```
Upload failed: you are not allowed to upload here (403)
```

The gateway logged `path.not.writeable` and `Unknown datasource undefined`. ACLs, workspace roots and
clock were all checked and ruled out with evidence. There turned out to be **two** unrelated faults
stacked on top of each other, and fixing the first did not clear the symptom — which is why "harnessing
ssl" had fixed an identical-looking 403 on another deployment months earlier.

#### Fault 1 — the datasource write target was corrupted (server-side)

Each Cells sync datasource writes to **one** concrete bucket, named in `.ObjectsBucket` in
`/var/cells/pydio.json`. Reconfiguring a datasource through the UI in multi-bucket / gateway mode had
instead populated `.StorageConfiguration.bucketsRegexp` and stuffed a **space-joined list of every
visible bucket** into `.ObjectsBucket`. With no single valid write target:

- `cells admin file create-bench -d pydiods1` failed `Bucket name contains invalid characters`, and
- browser uploads returned 403 with `path.not.writeable` / `Unknown datasource undefined`.

Fixed by forcing each service back to exactly one bucket and deleting the conflicting `bucketsRegexp`,
across all five sync datasources (`cellsdata`, `personal`, `pydiods1`, `thumbnails`, `versions`) and
the three internal object stores (`docstore-binaries`, `thumbs_store`, `versions-store`). Because Cells
rewrites `pydio.json` on shutdown, the edit was done on the **stopped** container (`docker cp` out,
`jq` transform, `docker cp` back) — not on the live file. `create-bench` then wrote and cleaned up a
file in `tpe-ent-pydiods1-prod` successfully, confirming the server-side write path.

The exact transform, the bucket map, and the apply procedure are committed in `tpe-storage` at
`pydio/fix-datasources.jq` + `pydio/README.md`. The live `pydio.json` is **not** committed — it holds
the S3 credentials and the DB DSN. Backups were left on the box:
`/var/cells/pydio.json.bak-1789449072`, `…bak2-1789450199`.

#### Fault 2 — the shared cert had no `subjectAltName` (client-side; this is the "ssl" part)

With the write path healthy server-side, browser uploads **still** 403'd, and the gateway captured
nothing during the failing attempts — the requests were not arriving. The browser console showed
`net::ERR_CERT_AUTHORITY_INVALID` and a cert with **no `subjectAltName`**.

The shared cert (`/etc/ssl/tpe-internal/tpe-internal.crt`, `CN=tpe.internal`) had only a Common Name
and no SAN. Modern browsers **ignore CN entirely** for hostname matching and require a matching SAN, so
`files.tpe` matched the certificate on nothing. The page never became a trusted secure context, and the
upload XHR was refused client-side before it reached Cells — which is exactly why the server-side logs
were empty for the failing uploads, and why this looked like a permissions problem rather than a
transport one.

Fixed by **reissuing the shared cert, reusing the existing private key**, with a SAN covering the whole
`.tpe` estate:

```
subjectAltName = DNS:tpe.internal, DNS:*.tpe,
  DNS:admin.tpe, DNS:airflow.tpe, DNS:apisix.tpe, DNS:camel.tpe, DNS:files.tpe,
  DNS:fusionpbx.tpe, DNS:kafka.tpe, DNS:mail.tpe, DNS:matomo.tpe, DNS:mautic.tpe,
  DNS:metabase.tpe, DNS:netdata.tpe, DNS:superset.tpe, DNS:tpe-agent.tpe, DNS:traffic.tpe
```

```bash
openssl req -x509 -new -key /etc/ssl/tpe-internal/tpe-internal.key -sha256 -days 825 \
  -subj "/CN=tpe.internal" \
  -addext "subjectAltName=DNS:tpe.internal,DNS:*.tpe,DNS:admin.tpe,..." \
  -addext "basicConstraints=CA:FALSE" \
  -addext "keyUsage=digitalSignature,keyEncipherment" \
  -addext "extendedKeyUsage=serverAuth"
```

`DNS:*.tpe` already covers every single-label `.tpe` host; the explicit names are belt-and-suspenders
for clients that do not honour the wildcard. Since one shared cert fronts all nine `.tpe` vhosts
(INC-2026-09-10-17), this reissue fixes SAN matching for **every** `.tpe` site at once, not just
`files`. The old cert was backed up to `…/tpe-internal.crt.bak-1789450552`.

**Reloading nginx had a trap.** `nginx` is not on `sudo`'s `PATH` on rmt1; the first cert script aborted
with `nginx: command not found` and — because it was written to fail safe — reverted the cert rather than
leaving a half-applied change. The binary was located at `/usr/share/nginx/sbin/nginx` via
`readlink -f /proc/$(pgrep -o nginx)/exe`, after which the reissue was reinstalled and reloaded cleanly.
After this, uploads succeeded (operator-confirmed).

The cert is still **self-signed** (untrusted root). The SAN fix is what unblocked uploads; to stop the
browser warning entirely, the `CN=tpe.internal` cert must be added to the client trust store.

#### Fault 3 — the state volume was mounted where Cells never writes (latent, would have wiped everything)

`docker-compose.yml` mounted the named volume at `/root/.config/pydio/cells`, but the image runs with
`CELLS_WORKING_DIR=/var/cells` and does not use `~/.config/pydio/cells` at all. So `pydio.json`, the
datasources, workspaces, users and flat index were **all** living on the container's ephemeral writable
layer, and the named volume was confirmed **empty**. Any `docker compose up`-triggered recreate — a
routine Komodo redeploy — would have silently discarded everything just repaired above.

Fixed in two parts:

- **On the box, atomically:** stopped the container, migrated the live `/var/cells` contents into the
  (empty) `storage-stack_pydio-cells-state` volume, then recreated the container with the corrected
  mount so it came back up reading its state from the now-populated volume.
- **In the repo:** `docker-compose.yml` mount changed to `pydio-cells-state:/var/cells`, with a comment
  explaining the coupling to `CELLS_WORKING_DIR`, pushed to `tpe-storage` `main` so Komodo shows no drift.

#### Lesson

**Two faults with one symptom read as one stubborn fault.** The 403 survived the server-side repair
because a second, unrelated blocker (the cert) sat in front of it. The tell was the *empty* gateway log
during a failing upload: a real `path.not.writeable` is loud server-side, so silence meant the request
was dying in the browser. When a fix that should work doesn't, check whether the request is even arriving
before re-fixing the thing you already fixed.

**A certificate matches on its SAN, not its CN.** A `CN`-only self-signed cert authenticates *nothing* to
a current browser, and the failure surfaces as a downstream application error (a 403 from a request that
never left the client), not as an obvious TLS error. This is the "harnessing ssl" fix from the earlier
deployment, now written down.

**A volume mounted at the wrong path is invisible until a recreate.** The stack ran fine for weeks with
its entire state on the writable layer; the volume being empty was the only sign, and nothing surfaces
that until the day a redeploy erases the lot. When persistence matters, confirm the mount path is the one
the image actually writes to — here, that it equals `CELLS_WORKING_DIR`.

---

## INC-2026-09-24-20

### tpe-dbx1 filled its 295 GB data volume every ~9–10 days — 279 GB of it was unrecyclable Postgres WAL, because `archive_command` runs a glibc `wal-g` inside a musl (Alpine) Postgres

- **Status:** **RESOLVED — live host (2026-09-24) and repo (2026-09-25).** Space reclaimed, Postgres
  back online, and a **working WAL-G archiver + verified initial base backup** are now live on tpe-dbx1
  (see *Resolution* below). The real fix replaces the earlier `'/bin/true'` stopgap: WAL now ships to
  Hetzner S3 continuously and `wal-g backup-list` shows `base_0000000100000045000000C6`. **The Ansible
  templates were reconciled to this live config on 2026-09-25**, so the [INC-2026-09-10-07](#inc-2026-09-10-07)
  revert-on-deploy trap is closed: `compose.yml.j2` (Debian `postgres:16`, CA bundle mount,
  `archive_timeout=300`, `/opt/postgres/data` bind, IPv6 off, `walg-container.env` env_file) and the
  `walg` role (container env_file/socket `PGHOST`, `retain FULL 2` / MySQL `retain FULL 7`, binlog cron
  disabled) now match live; dead `walg.env.j2` removed; role order fixed (`walg`→`postgres`/`mysql`);
  `ALTER ROLE` reconcile task added; syntax-check passes. One intentional divergence — the template
  drops the live compose's hardcoded S3-IP `extra_hosts` pin, so the first deploy recreates Postgres
  once. Also on 2026-09-25 the DB data was **migrated back off the 300 GB Hetzner Cloud Volume onto the
  root disk** (`/opt/postgres/data` bind on `/dev/sda1`) now that WAL is bounded. Remaining OPEN:
  (1) commit + deploy the reconciled Ansible; (2) delete the OS-detached Hetzner Cloud Volume
  `scsi-0HC_Volume_106859612` in the console to stop billing; (3) MySQL binlog PITR path mismatch +
  `my.cnf` not loaded; (4) rotate the S3 key **and** MySQL root password that leaked in cleartext during
  diagnosis. (Retention was set to Tier-1 operational `retain FULL 2`/`FULL 7`, not the earlier
  indefinite-retention idea; statutory retention is Tier 2 and deferred.)
- **Severity:** **Critical** — recurrent full outage of every enterprise app backed by tpe-dbx1
  Postgres (Metabase, FreePBX/telecom, Superset analytics, the taskboard, Airflow, Roundcube mail,
  Pydio, Authentik-adjacent apps). No point-in-time recovery existed, and **no base backups existed
  either**, so a disk-full corruption would have been unrecoverable.
- **Discovered:** 2026-09-24, investigating why "enterprise applications go offline every ~9/10 days."
- **Hosts:** tpe-dbx1 (`postgres` container in `/opt/postgres/compose.yml`; `tpe-dbx1-walg-runner`).

#### What was observed

`docker ps -a` showed `postgres` in a `Restarting (1)` loop and `tpe-dbx1-walg-runner` `Exited (127)`.
`df -h` showed the dedicated data volume full:

```
/dev/sdb  295G  280G   11M 100% /mnt/tpe-dbx1-vol-01
```

Both MySQL and Postgres data live on this volume via the bind mounts in `/etc/fstab`. Postgres logs
were a tight crash loop — recovery would complete, then die on the next write:

```
LOG:  redo done at 45/A800EEA0
FATAL:  could not write to file "pg_wal/xlogtemp.29": No space left on device
LOG:  startup process (PID 29) exited with exit code 1
LOG:  database system is shut down
```

#### The premise was wrong: no application is consuming the storage

The instinct was to find the application filling the database and throttle it. **Measured on disk, every
database is trivially small; 279 GB of the 295 GB volume is Postgres WAL that will not recycle.**

| Object | On-disk |
|---|---|
| `postgres-data/pgdata/pg_wal` (17,816 × 16 MB segments) | **279 GB** |
| `postgres-data/pgdata/base` (all 12 databases combined) | 125 MB |
| `mysql-data` (all schemas + InnoDB system files) | 722 MB |

Live logical database sizes once Postgres was back up (largest first):

| Engine | Database | Size (GB, 2 dp) |
|---|---|---|
| Postgres | `mb_metabase` | 0.02 |
| Postgres | `fpbx_telecom` | 0.02 |
| Postgres | `ss_analytics` | 0.01 |
| Postgres | `vk_taskboard` | 0.01 |
| Postgres | `af_workflow` | 0.01 |
| Postgres | `rc_mailstore` | 0.01 |
| Postgres | `tpe_primary` | 0.01 |
| Postgres | `pydio` | 0.01 |
| Postgres | `authentik` (local copy; the live IdP uses its own PG — see README) | 0.01 |
| Postgres | `postgres` / `template0` / `template1` | 0.01 each |
| MySQL | `cells` (Pydio Cells backing store) | 0.41 |
| MySQL | `mkt_crm` | 0.02 |
| MySQL | everything else (`sys`, `web_stats`, `p202_track`, …) | 0.00 |

No single database exceeds **0.02 GB**. The application data footprint is under 1 GB across both
engines. The storage growth is **100% WAL retention**, not application data.

#### Root cause

Postgres runs (from `postmaster.opts`) with:

```
archive_mode=on   archive_command='wal-g wal-push %p'   archive_timeout=60
```

`archive_command` is executed **inside the `postgres:16-alpine` container**. `compose.yml` bind-mounts
the host binary in: `/usr/local/bin/wal-g:/usr/local/bin/wal-g:ro`. But that binary is
**dynamically linked against glibc**:

```
libc.so.6 => /lib/x86_64-linux-gnu/libc.so.6
/lib64/ld-linux-x86-64.so.2            ← required interpreter
```

and the Alpine image is **musl** — it has no glibc and no such loader:

```
$ ls /lib64/ld-linux-x86-64.so.2   →  No such file or directory
```

So the kernel cannot load the interpreter and the exec fails **before wal-g runs a single line**. Linux
reports the missing-interpreter case as *"not found"*, which is why it looks like a `$PATH` bug even
though the file is present:

```
sh: /usr/local/bin/wal-g: not found   →  exit 127
```

Postgres, by design, **will not recycle or remove a WAL segment until `archive_command` returns 0**.
Every call returned 127, so every segment was pinned. Result: **17,816 `.ready` files and exactly 1
`.done`** in `pg_wal/archive_status/`, holding WAL continuously from **2026-08-13 → 2026-09-23**.

Compounding it, `archive_timeout=60` forces a full 16 MB segment switch **every 60 s even on an idle
cluster**, so WAL accrued at **~7 GB/day** (285 GB over 40.5 days). Each time an operator manually
freed ~60–70 GB, the volume refilled in **≈9 days** — which *is* the reported outage cadence.

The **same glibc-in-Alpine mismatch** breaks `tpe-dbx1-walg-runner` (`base-backup.sh: wal-g: command
not found`, exit 127), so **no base backups exist either.** There was neither WAL archiving nor a base
backup — no recovery path at all — while the failure state was silently filling the disk.

This is the second, worse consequence of the WAL-G libc mismatch that had previously been noted only in
operator memory and **never written down here**; that undocumented gap is part of why it recurred.

#### Why it was not detected sooner

- The symptom (`No space left on device`, apps down) points at "storage," not at "the backup tool never
  runs." The exit code 127 reads as a `$PATH` typo, not a libc/loader mismatch.
- Nothing alerts on WAL depth, on `archive_command` failure, on `.ready`/`.done` skew, or on the
  `walg-runner` `Exited (127)` state. `docker ps` even reports `postgres` *healthy* between crashes.
- The recurring fix was manual space-clearing, which resets the clock without touching the cause — so
  the incident recurred every ~9–10 days instead of being diagnosed once.

#### What was done to recover (2026-09-24, on the live host)

Recovery used Postgres's own purpose-built tools — **no blind `rm` of WAL**:

1. `docker stop postgres` to end the crash loop.
2. `pg_controldata` (via a one-off `postgres:16-alpine` container on the volume) gave the minimum WAL
   needed for recovery: **`Latest checkpoint's REDO WAL file: 0000000100000045000000A5`**. No
   replication slots were pinning WAL (`pg_replslot` empty), so everything older than that file was
   provably safe to remove.
3. `pg_archivecleanup <pg_wal> 0000000100000045000000A5` — dry-run first (`-n`) showed 17,812 of 17,816
   removable; then executed. Stale `*.ready` status files cleared.
4. Volume went **100% → 1%** (280 GB → 913 MB used; `pg_wal` 279 GB → 66 MB).
5. Stopgap so WAL recycles instead of pinning: in `/opt/postgres/compose.yml`, `archive_command`
   `'wal-g wal-push %p'` → `'/bin/true'` and `archive_timeout` `60` → `300`. (`archive_mode` left `on`,
   so restoring real archiving is a `SIGHUP` config reload, no restart.) Backup taken:
   `compose.yml.bak.<ts>`.
6. `docker compose up -d postgres` → recovery completed, end-of-recovery checkpoint clean,
   `pg_isready` = *accepting connections*, `Up (healthy)`. WAL now stable at 6 segments / 80 MB.

`archive_command='/bin/true'` **silently discards WAL** (no PITR) — acceptable only because there was
no working archiving or base backup to lose. It is a bridge, not the fix.

#### Resolution — real WAL-G archiver live (2026-09-24)

The `'/bin/true'` stopgap was replaced with a working archiver. Getting there uncovered **four**
stacked failures, each masking the next — worth recording because only the first was known going in:

1. **glibc vs musl (known).** Swapped `image: postgres:16-alpine` → `postgres:16` (Debian/glibc) so the
   mounted `wal-g` can execute. *Not a version change* — same PG 16, same data volume.
2. **UID mismatch on recreate.** Alpine's `postgres` is UID 70; Debian's is UID 999. The data volume
   root (`/var/lib/postgresql/data`) was owned by 70 → entrypoint `mkdir` failed, container unhealthy.
   Fixed with `chown 999:999` on the volume root + `chown -R 999:999 …/pgdata` (contents were already
   999). Any Alpine→Debian Postgres move needs this.
3. **`PGHOST` clobbered the healthcheck.** Injecting the host `walg.env` put `PGHOST=100.64.0.3` (the
   Tailscale IP) into the container, so `pg_isready` and `backup-push` tried to reach the VPN IP from
   inside the container and hung. Fixed by giving the container its own env file
   `/etc/walg/walg-container.env` with `PGHOST=/var/run/postgresql` (local socket) and
   `PGDATABASE=tpe_primary` (else `backup-push` connects to a DB named after the user and fails
   `3D000`).
4. **No CA bundle — the real blocker.** The Debian `postgres:16` image ships **no**
   `/etc/ssl/certs/ca-certificates.crt`, so wal-g's Go TLS client could not verify Hetzner's S3
   certificate. Every upload completed the TCP+TLS handshake, then wal-g sent a TLS alert and closed,
   retrying with exponential backoff — presenting as a silent ~60 s **hang**, not an error. A packet
   capture (clean data flow, no retransmits, client-initiated FIN right after the server cert, backoff
   gaps 0.7→4.9 s) is what isolated it. Fixed by mounting the host bundle read-only:
   `/etc/ssl/certs/ca-certificates.crt:/etc/ssl/certs/ca-certificates.crt:ro`. (IPv6 was investigated and
   ruled out — the container has no IPv6 route, but wal-g fell back to IPv4 fine; the `sysctls` disabling
   IPv6 and the `extra_hosts` IPv4 pin are harmless belt-and-braces and can stay or go.)

After all four: `archive_command='wal-g wal-push %p'` restored, `archive_timeout=300`, container
healthy, `pg_stat_archiver.failed_count=0`, `.ready` backlog 0, `pg_wal` ~98 MB, disk 1%. Initial base
backup `base_0000000100000045000000C6` pushed and confirmed via `wal-g backup-list`. pgBouncer stayed
healthy throughout (app path uninterrupted apart from the few-second container recreates).

**Live compose config (now mirrored into Ansible as of 2026-09-25):** image `postgres:16`; `env_file`
list adds `/etc/walg/walg-container.env`; volume mount of the CA bundle; `archive_command`/`archive_timeout`
restored; `sysctls` IPv6-disable; `/opt/postgres/data` bind. The template deliberately omits the live
`extra_hosts` S3-IP pin (redundant once the CA bundle is mounted + IPv6 is off), so the first deploy
recreates Postgres once to drop it. The data-dir `chown 999:999` is a dedicated role task, not compose.

#### What now prevents recurrence

- **[RESOLVED 2026-09-25 — repo] The Ansible templates were reconciled to the live working config.**
  `compose.yml.j2` now ships Debian `postgres:16`, the CA bundle mount, `archive_timeout=300`, the
  `/opt/postgres/data` bind, IPv6 off, and the `walg-container.env` env_file; the `walg` role ships the
  container env_file/socket `PGHOST`, `retain FULL 2` / MySQL `retain FULL 7`, and the disabled binlog
  cron. Dead `walg.env.j2` removed, role order fixed (`walg`→`postgres`/`mysql`), `ALTER ROLE` reconcile
  task added, syntax-check passes. The [INC-2026-09-10-07](#inc-2026-09-10-07) revert-on-deploy trap is
  closed. (One intentional divergence: the template omits the live `extra_hosts` S3-IP pin, so the first
  deploy recreates Postgres once.) Not yet committed/deployed.
- **[OPEN — design] Give WAL-G a runtime it can execute in.** Pick one:
  (a) a **musl-static** `wal-g` build baked into the image; (b) run archiving from a **glibc sidecar**
  (the existing `ghcr.io/…/walg-postgres:16` image, which *does* run wal-g v3.0.3) invoked over a
  shared socket/volume rather than from inside the Alpine container; or (c) move Postgres to the
  **Debian `postgres:16`** image so the existing glibc binary just works. Then `archive_command` returns
  0, WAL drains automatically, and `base-backup.sh` succeeds — restoring both archiving and base
  backups. See the standing procedure below.
- **Standing procedure added:** *"tpe-dbx1 Postgres WAL / archiving health"* runbook (below), to be
  wired as a monitored check so this is caught by an alert, not by an outage.

#### Standing procedure — tpe-dbx1 Postgres WAL & archiving (long-term)

Run this the moment tpe-dbx1 apps go dark, or on a schedule as a health check:

1. **Is the volume filling?** `df -h /` (data moved to the root disk `/dev/sda1` on 2026-09-25; the old
   300 GB `/mnt/tpe-dbx1-vol-01` cloud volume is retired). Over ~70% investigate; at 100% expect the
   crash loop and `No space left on device`.
2. **Is it WAL?** `du -sh /opt/postgres/data/pgdata/pg_wal` vs `/opt/postgres/data/pgdata/base`. WAL ≫
   base ⇒ this incident class.
3. **Is archiving failing?** Count `…/pg_wal/archive_status/*.ready` vs `*.done`. A large `.ready`
   backlog with a near-zero `.done` count ⇒ `archive_command` is failing; confirm with
   `SELECT * FROM pg_stat_archiver;` (look at `failed_count` ≫ `archived_count`) once PG is up.
4. **Recover safely (never `rm` WAL blind):** stop PG → `pg_controldata` for the REDO WAL file → check
   `pg_replication_slots` for any slot pinning WAL → `pg_archivecleanup -n` (preview) then real run with
   the REDO file as the cutoff. Only then restart.
5. **Stop it refilling:** ensure `archive_command` actually exits 0. If the real archiver is broken and
   apps are down, `'/bin/true'` + a wider `archive_timeout` is the emergency bridge; treat restoring a
   working archiver + a verified base backup as a **P1 follow-up**, not optional.
6. **Guardrails to add:** alert on WAL directory size and on `pg_stat_archiver.failed_count`; alert on
   any container in `Exited`/`Restarting`; set `archive_library`/command health into the deploy's
   post-checks; and once a real archiver exists, cap risk with a monitored `max_slot_wal_keep_size` and
   a routine `base-backup` verification.

## INC-2026-10-05-21

### `.tpe` cert on tpe-px1 still had no `subjectAltName`, breaking every operator OIDC login server-side

- **Status:** **MITIGATED** — `custom_nginx` role patched in repo so a fresh cert generation always
  carries `subjectAltName=DNS:tpe.internal,DNS:*.tpe`, and a detector+delete step forces regeneration
  on hosts where the existing cert is still SAN-less. **Not yet applied to the live hosts**: the role
  re-run is pending operator approval because it rotates the shared cert on both tpe-px1 and
  tpe-px1-rmt1 (brief nginx reload; operator laptops that trust the old root must re-import the new
  one). Supersedes the host-only fix in [INC-2026-09-15-19](#inc-2026-09-15-19) by rolling the
  resolution into the role rather than imperative openssl on the box.
- **Severity:** High — made every operator a lame duck across woo.tpe / mediabank.tpe / helios.tpe /
  wp.tpe for the Authentik rollout. Users could complete Authentik authentication and were silently
  bounced back to each app's login form with no error on screen. Latent for weeks on tpe-px1 (the
  previous SAN fix only touched tpe-px1-rmt1).
- **Discovered:** 2026-10-05, rolling out operator OIDC login for the five Laravel/WordPress surfaces.
  Browsers had always accepted the cert (CN fallback + "not secure" warning), so the gap only
  surfaced when PHP cURL started talking to `https://authentik.tpe/application/o/token/` from inside
  each app container during the OIDC callback.
- **Hosts:** tpe-px1 (`/etc/ssl/tpe-internal/tpe-internal.crt`, served to all mesh clients hitting
  `authentik.tpe` and the control-plane vhosts); tpe-px1-rmt1 was repaired on 2026-09-15 but the role
  itself was never updated, so any `custom_nginx` re-run that regenerated the cert would reproduce the
  pre-SAN cert on either host.

#### What was observed

Every operator Authentik round-trip for `tpe-admin` landed the browser back on the Laravel login
screen with no visible error. Diagnostic logging in `tpe/authentik`'s `AuthController` captured:

```
[authentik] token_exchange_failed
err: cURL error 60: SSL: certificate subject name 'tpe.internal' does not match target hostname
     'authentik.tpe' (see https://curl.se/libcurl/c/libcurl-errors.html) for
     https://authentik.tpe/application/o/token/
```

User-visible symptom chain: callback → `errorResponse('token_exchange_failed')` → `redirect('/')` →
nginx `return 302 /login` → Breeze `guest`-middleware re-renders the login form. The Vue login
pages render only `form.errors.email`, so the Laravel session's `authentik` error flash was swallowed
on display.

`openssl x509 -ext subjectAltName` on the live cert returned **"No extensions in certificate"**, and
the subject was only `CN=tpe.internal` — exactly the shape [INC-2026-09-15-19](#inc-2026-09-15-19)
fixed on tpe-px1-rmt1 by reissuing the cert with a `*.tpe` SAN.

#### Why it was not caught sooner

The 2026-09-15 fix was applied imperatively on tpe-px1-rmt1 (`openssl req -x509 -addext …` run by
hand), and the ansible `custom_nginx` role was never updated to carry the SAN. tpe-px1 generated its
cert from the unmodified role, so it never had a SAN to begin with. Browser-only mesh clients kept
accepting it (CN fallback), which hid the gap until a server-side TLS consumer (PHP cURL) started
calling across the mesh for OIDC token exchange. The symptom index already recorded the browser-side
version of this failure for files.tpe, but no index entry for the server-side variant existed, so
the first diagnostic instinct went to session cookies / state mismatch rather than cert hostname
verification.

#### Fix

`ansible/roles/custom_nginx/tasks/main.yml`, two task additions and one existing task amended:

1. **Detect** the existing cert's SAN with `openssl x509 ... -ext subjectAltName`, non-fatal
   (`failed_when: false`), captured into `_internal_cert_san`.
2. **Delete** `tpe-internal.{crt,key}` iff the probe returned non-zero or the output lacks any `DNS:`
   token, notifying the Reload custom nginx handler. This clears the `creates:` guard on the next
   task on exactly the hosts that still have a pre-SAN cert.
3. **Generate** adds `-addext subjectAltName=DNS:tpe.internal,DNS:*.tpe` to the openssl invocation
   and attaches a `notify: Reload custom nginx`, so the newly-written files are picked up without a
   restart. `*.tpe` wildcard covers every `.tpe` hostname on the mesh (authentik, woo, mediabank,
   helios, wp, design, dns, komodo, netdata, tpe-agent, db, redis, …) with no enumeration drift.

Role file: `infrastructure/ansible/roles/custom_nginx/tasks/main.yml`. The role runs on tpe-px1,
tpe-px1-rmt1 and tpe-dbx1; the detect-and-delete step is a no-op on hosts that are already SAN-clean,
and `creates:` on the generate task leaves hosts with the new cert untouched on subsequent runs.

**Not applied:** operator approval pending because the rotation briefly reloads nginx on both hosts
and invalidates any laptop that trusted the old root CA. Instructions in `oidc_instructions.md §7`
still apply after the rotation — re-import the new `tpe-internal.crt` into the OS trust store /
Firefox / NSS.

#### Lesson

**An imperative host-level fix for a role-generated artefact is a latent recurrence.** The 2026-09-15
reissue was correct for the symptom at the time but did not touch the mechanism that produced the
bad cert in the first place, so the same cert came back as soon as the role regenerated it on another
host. Any imperative openssl / rm / cp / sed on a file the role owns needs a matching role patch in
the same incident, not a follow-up — otherwise the next deploy to a different host (or a cert
expiry) reproduces the fault with a different observable (browser warning in 09-15, cURL rejection
here) and reads as new.

**And: Laravel default error-flash UX hides OIDC failures.** The `AuthController` writes
`withErrors(['authentik' => $code])` and redirects to `/`, but no login template renders the
`authentik` flash key — so every error surface short-circuits to "login screen, no explanation".
Permanent fix in a follow-up: either surface the flash on the login pages, or redirect to a dedicated
`/auth/error?reason=…` page.

---

## INC-2026-10-07-22

### `wal-g-mysql` has not run since 2026-09-24 — the cron body uses bash `source` under `/bin/sh`, which is dash

- **Status:** **RESOLVED 2026-10-07** — role fix pushed (`ansible/roles/walg/tasks/main.yml`), live
  crontab on tpe-dbx1 rewritten to match, and catch-up base backup `stream_20261007T210803Z` landed
  in S3 (87.5 MB uncompressed → 38 MB brotli, 6 s, exit 0). `/var/log/walg-mysql-backup.log` now
  exists and is populated for the first time. See *Resolution* below. The ansible change is in the
  working tree and **not yet committed**; redeploying the role on top is a no-op convergence.
- **Severity:** **High** — MySQL went **13 days** (2026-09-24 → 2026-10-07) with no new base backup
  on tpe-dbx1 while the daily cron silently no-op'd. During that window the recovery-point objective
  for every MySQL schema (`cells` — Pydio Cells's catalog / workspaces / users / ACLs; `mkt_crm`;
  `web_stats`; `p202_track`; `sys`) was a dump from 2026-09-24. MySQL binlog PITR is still
  commented out ([INC-2026-09-24-20](#inc-2026-09-24-20) OPEN items), so there was no finer-grained
  recovery to fall back on either. Risk window is now closed; the binlog gap is separate.
- **Discovered:** 2026-10-07, during a routine health confirmation of tpe-dbx1 + WAL-G.
- **Latent since:** 2026-09-25, when the walg role was reconciled into Ansible (change-record row
  `2026-09-25 uncommitted`). The hand-run MySQL backups on 2026-09-24 are what the archive still
  shows.
- **Hosts:** tpe-dbx1.

#### Scope — what IS healthy

Recorded first because the fault presents inside an otherwise green host, which is the whole
reason it stayed hidden.

| Check | Result |
|---|---|
| `uptime` | 71 days, load 0.33 |
| `df -h /` (data moved to root disk on 2026-09-25, see INC-2026-09-24-20) | 22% used (16G/75G) |
| `postgres` container (Debian image, per the 2026-09-24 fix) | `Up 12 days (healthy)` |
| `mysql` container | `Up 12 days (healthy)` |
| `pg_stat_archiver` | `archived_count=3732`, `failed_count=1` (last fail `2026-09-24 23:56` — the original incident), `last_archived_wal=000000010000005400000040` at `2026-10-07 20:55` — minutes-fresh |
| `pg_wal` size | **81 MB** (well under the 2 GB alarm from the baseline) |
| `pg_wal/archive_status` | 2 `.done`, **0 `.ready`** — no backlog |
| `wal-g backup-list` (Postgres) | 8 base backups, 2026-09-30 → **2026-10-07 02:00**, delta chain intact; the weekly-full / daily-delta pattern the procedure specifies |

Postgres WAL-G is behaving exactly as [`docs/procedures/wal-g-backups.md`](docs/procedures/wal-g-backups.md)
describes. The entry below is only about the MySQL half.

#### What was observed

```
$ wal-g-mysql backup-list
backup_name              modified              wal_file_name            storage_name
stream_20260924T222103Z  2026-09-24T22:21:14Z  ZZZZZZZZZZZZZZZZZZZZZZZZ default
stream_20260924T230229Z  2026-09-24T23:02:36Z  ZZZZZZZZZZZZZZZZZZZZZZZZ default
```

Two entries, both from the 2026-09-24 recovery session, nothing since. `/var/log/walg-mysql-backup.log`
**does not exist** on tpe-dbx1 — the shell redirect `>> …log 2>&1` creates the file on first write,
so a missing log means the command was never written to even once. Meanwhile syslog shows the cron
*dispatching* every day at 04:00 and 05:00:

```
2026-10-07T04:00:01 tpe-dbx1 CRON[311720]: (root) CMD (set -a && source /etc/walg/walg-mysql.env
                                                        && set +a && wal-g-mysql backup-push
                                                        >> /var/log/walg-mysql-backup.log 2>&1)
```

CRON logged the dispatch; nothing produced output on disk.

#### Root cause

cron's default shell is **`/bin/sh`**, which on Debian is **dash**. The cron body uses
`source /etc/walg/walg-mysql.env` to load the env file. **`source` is a bash builtin; dash does not
have it**, and the POSIX equivalent is `.` (dot). Proved on the host:

```
$ /bin/sh -c 'source /etc/walg/walg-mysql.env'
/bin/sh: 1: source: not found
$ /bin/sh -c 'set -a && . /etc/walg/walg-mysql.env && set +a && echo "$WALG_S3_PREFIX"'
s3://tpe-ent-dbbackup-prod/mysql
```

`source` returns 127, `&&` short-circuits, `wal-g-mysql backup-push` **never runs**. The 127 goes
to cron's default stderr (root's local mail); `/var/mail/root` does not exist on this host, so
the stderr was discarded. The `>> /var/log/walg-mysql-backup.log 2>&1` redirect is attached only
to `wal-g-mysql backup-push`, not to the whole `&&` chain, so it never caught the `source` error
either.

The same construct is used for all three MySQL walg crons — `backup-push`, `delete retain FULL 7`,
`binlog-push` — in [`ansible/roles/walg/tasks/main.yml`](ansible/roles/walg/tasks/main.yml) at
lines 137, 149, 165. The *live* crontab matches the role, so this is a repo-source defect, not
host drift: redeploying the role as-is would reproduce the fault anywhere.

The Postgres crons are unaffected because they do not use `source` — they are simple
`docker exec postgres wal-g backup-push …` lines, which is why Postgres is green.

#### Why it was not detected sooner

Three independent reasons, each of which alone would have been enough:

- **The error went nowhere observable.** `source: not found` was dash's stderr, which cron mails
  to root. `/var/mail/root` is absent on tpe-dbx1 → silently discarded. Nothing in `/var/log/`,
  nothing in a monitored channel.
- **The redirect looks like it should catch everything, and does not.**
  `… && wal-g-mysql backup-push >> /var/log/walg-mysql-backup.log 2>&1` reads at a glance as
  redirecting the whole chain; it redirects only the final command. The absence of a log file is
  the *direct* evidence that command never executed, but "the log is missing" was not a signal
  anybody was watching for.
- **The procedure's own monitoring is not wired.** [`docs/procedures/wal-g-backups.md` §7](docs/procedures/wal-g-backups.md)
  mandates an alert "if the newest `wal-g backup-list` / `wal-g-mysql backup-list` entry is older
  than ~2 days." That alert does not exist yet. With Postgres passing, the whole walg
  subsystem reported green on the one external signal there is (`pg_stat_archiver`).

This has the same shape as the original [INC-2026-09-24-20](#inc-2026-09-24-20): a wal-g that
fails to execute looks indistinguishable from a wal-g that is working. There it was glibc-vs-musl
in the Alpine Postgres container; here it is bash-vs-dash in the host cron shell. The lesson from
that entry — *presence proves nothing; execution does* — generalises to the shell interpreter,
not just the libc.

#### Resolution (2026-10-07, 21:05–21:08 UTC)

Two fixes, applied in the order below so the live host and the repo converge rather than diverge.
Both go further than the one-character minimum discussed before measurement — they also change
the redirect idiom, for a reason that only became visible once the fault was traced end to end.

1. **Role patched** (`ansible/roles/walg/tasks/main.yml`, three cron tasks: `backup-push`,
   `delete retain FULL 7`, disabled `binlog-push`). Each `source` is now `.` — POSIX, dash-safe
   — **and** the whole `&&` chain is wrapped in `{ … ; } >> …log 2>&1` so a failure anywhere in
   the chain lands in the log. Under the previous form the redirect bound only to the last
   command, which is why dash's `source: not found` went to root's local mail (which doesn't
   exist) and left no on-disk trail. The `.` fix alone would re-enable the backup; the braces
   fix is what makes any future chain failure *loud* instead of silent, which is the lesson
   from the original 2026-09-24 incident applied one layer up. Alternative considered —
   `SHELL=/bin/bash` at the top of the crontab — rejected: it would make the specific crons
   work by widening the shell contract for every cron on the host, which is a worse trade.

2. **Live crontab rewritten in place** on tpe-dbx1, with the previous version preserved at
   `/root/crontab.bak-20261007T210547Z-pre-inc2026-10-07-22`. The three MySQL walg lines now
   read:

   ```
   0 4 * * * { set -a && . /etc/walg/walg-mysql.env && set +a && wal-g-mysql backup-push ; } >> /var/log/walg-mysql-backup.log 2>&1
   0 5 * * * { set -a && . /etc/walg/walg-mysql.env && set +a && wal-g-mysql delete retain FULL 7 --confirm ; } >> /var/log/walg-mysql-cleanup.log 2>&1
   #*/5 * * * * { … binlog-push … }   # intentionally commented out — INC-2026-09-24-20 OPEN items
   ```

   Both active bodies pass `/bin/sh -n` (dash parse-check).

3. **Catch-up `backup-push` run by hand** at 2026-10-07T21:08:03Z, 6 seconds to completion:

   ```
   INFO: 2026/10/07 21:08:09 FILE PATH: stream_20261007T210803Z/stream.br
   Backup sentinel: {"StartLocalTime":"2026-10-07T21:08:03.834Z","StopLocalTime":"...09.953Z",
                     "UncompressedSize":87507332,"CompressedSize":38061319,"Hostname":"tpe-dbx1",
                     "ServerVersion":"8.4.11", ...}
   ```

   `wal-g-mysql backup-list` now shows three entries:

   ```
   stream_20260924T222103Z  2026-09-24T22:21:14Z  (operator-run during the original incident)
   stream_20260924T230229Z  2026-09-24T23:02:36Z  (operator-run during the original incident)
   stream_20261007T210803Z  2026-10-07T21:08:09Z  (catch-up, this incident)
   ```

   `/var/log/walg-mysql-backup.log` exists and is populated for the first time. From here, the
   normal 04:00 UTC cron drives rotation and `retain FULL 7` prunes anything older than 7 days.

4. **Postgres half verified unaffected** throughout. `pg_stat_archiver.failed_count` stayed at 1
   (the historical 2026-09-24 23:56 entry); `last_archived_wal` kept advancing on the ~5-minute
   cadence (`archive_timeout=300`); eight base backups from 2026-09-30 → 2026-10-07 remain intact.

#### What now prevents recurrence

- **[RESOLVED — repo]** `source` is gone from the walg role. There are no other `source`
  invocations under `ansible/`; grep is clean. The role is now the authoritative, dash-safe
  definition — the live crontab reconciles cleanly, so [INC-2026-09-10-07](#inc-2026-09-10-07)'s
  revert-on-deploy trap stays closed.
- **[RESOLVED — repo]** The `{ … ; }` whole-chain redirect idiom means a future env-file rename,
  permission flip, or `wal-g-mysql` upgrade regression writes to `/var/log/walg-mysql-backup.log`
  rather than to a mail spool nobody reads. "The log file is missing" is now a sufficient signal
  for "the cron did not run," because the first `>>` writes to a file that did not exist.
- **[OPEN — monitoring]** [`docs/procedures/wal-g-backups.md` §7](docs/procedures/wal-g-backups.md)'s
  "alert if newest `wal-g-mysql backup-list` entry is older than ~2 days" is still not wired. That
  alert is what should have caught *this* incident on 2026-09-26, not thirteen days later. Carried
  as a follow-up — same shape as the Postgres WAL/`failed_count` alerts in the same procedure
  section.
- **[OPEN — process]** Not expanded in this entry: the `binlog-push` path mismatch and `my.cnf`
  not-loaded issue (both INC-2026-09-24-20 open items). Fixing them narrows RPO from "one day"
  to "five minutes" but is strictly additive to this resolution.

#### Triage commands (keep for the next time)

```
# Is wal-g-mysql actually running?
ls -la /var/log/walg-mysql-backup.log      # should exist and have today's date
grep walg-mysql /var/log/syslog | tail     # cron dispatches
wal-g-mysql --version                      # binary is runnable at all (sanity)
set -a && . /etc/walg/walg-mysql.env && set +a && wal-g-mysql backup-list   # newest entry < 2d old

# Does cron's shell understand the body?
grep '^SHELL' /etc/crontab                 # /bin/sh on Debian = dash
/bin/sh -n -c '<the exact cron body as a string>'   # parse-check only, no execution
```

#### Triage commands

```
# Is wal-g-mysql actually running?
ls -la /var/log/walg-mysql-backup.log      # should exist and have today's date
grep walg-mysql /var/log/syslog | tail     # cron dispatches
wal-g-mysql --version                      # binary is runnable at all (sanity)
set -a && . /etc/walg/walg-mysql.env && set +a && wal-g-mysql backup-list   # newest entry < 2d old

# Does cron's shell understand the body?
grep '^SHELL' /etc/crontab                 # /bin/sh on Debian = dash
/bin/sh -c '<the exact cron body as a string>'
```

#### Lesson

**`source` is not portable.** In a cron body, in any `/bin/sh` script, or anywhere the shell is
not pinned to bash, use `.`. The two are only interchangeable in bash; dash has one, not the
other, and dash is the default `/bin/sh` on every Debian/Ubuntu system this fleet runs on. Grep
for `source ` under `ansible/` before merging anything that writes a cron.

**A missing log file is a loud signal — if anyone is listening for it.** Cron's redirect idiom
creates the file on first write. "The log does not exist" means "the redirected command never
ran" — which is exactly what you want to know when a cron body silently falls over earlier in
the chain. Add that check to the walg procedure's §7 monitoring so a repeat of this does not
need thirteen days and a routine check-in to surface.

---

## INC-2026-10-09-23

### Komodo renders `ssl-stack` as down even though cert automation on tpe-px1 is healthy — orphaned Stack→Repo pointer compounded by a run-to-completion stack Komodo cannot represent

- **Status:** **MITIGATED** — diagnosed and documented; the dangling Komodo resource still exists in
  Core's Mongo but is harmless (it has no Periphery agent to act on it either way). Clearing it is a
  one-off Komodo-UI delete pending operator confirmation (see *Fix* below). No cert, nginx, or
  renewal behaviour on tpe-px1 is affected by that cleanup.
- **Severity:** **Low** — false-positive signal only. The actual TLS automation (containerised
  certbot run-to-completion, host systemd renew + monitor timers, nginx reload hook) is operating as
  designed and both live LE certs are current (`mugfulmuse.com` → 2027-01-06, 88 d; `headscale.thrillingpursuit.org`
  → 2027-01-03). Operator cost: the Komodo dashboard shows a persistent red tile for `ssl-stack`,
  which is easy to misread as a renewal outage (the whole point of the incident log is to catch
  that misread before someone starts rotating certs that do not need rotating).
- **Discovered:** 2026-10-09, operator noticed Komodo marking `/opt/stacks/tpe-ssl-stack` down and
  asked for a check.
- **Latent since:** unknown — pre-dates the earliest `komodo-core` log retained in this session
  (hourly WARN entries present at least across 2026-10-09 08:52 → 17:52 UTC, identical message
  every refresh cycle).
- **Hosts:** tpe-px1 (hosts the stack via Ansible; **does not** run Komodo Periphery);
  tpe-px1-rmt1 (hosts `komodo-core`, which is the thing emitting the warning).

#### Scope — what IS healthy on tpe-px1

Recorded first because the fault is **only** a Komodo reporting artefact, and conflating it with a
real cert outage would push an operator to force-rotate working certificates.

| Check | Result |
|---|---|
| `/opt/stacks/tpe-ssl-stack` git state | tag `v0.1.3`, matches `tpe_ssl_stack_ref: "v0.1.3"` pinned in `ansible/inventory/host_vars/tpe-px1.yml` |
| `systemctl list-timers tpe-ssl-*` | `tpe-ssl-renew.timer` active, next 2026-10-10 03:27 UTC (last ran 2026-10-09 04:04, exit 0); `tpe-ssl-monitor.timer` active, next 2026-10-10 06:38 UTC (last ran 2026-10-09 06:26, exit 0) |
| `journalctl -u tpe-ssl-renew.service` (latest) | `Certificate not yet due for renewal` for both certs, `renew — no cert rotated; nginx not reloaded`, service `Deactivated successfully` |
| `journalctl -u tpe-ssl-monitor.service` (latest) | `headscale.thrillingpursuit.org  86  OK  Jan  3 23:53:40 2027 GMT`; `mugfulmuse.com  88  OK  Jan  6 00:35:41 2027 GMT` |
| `openssl x509 -enddate` on each LE live cert | `headscale.thrillingpursuit.org` → `Jan  3 23:53:40 2027 GMT`; `mugfulmuse.com` → `Jan  6 00:35:41 2027 GMT` |
| `curl -I https://mugfulmuse.com/` (public, through Cloudflare) | `HTTP/2 503` with the maintenance body — the shutter from the 2026-10-07 commits, not a TLS fault; the TLS handshake itself completes against a Google Trust Services cert valid Sep 19 → Dec 18 2026 |
| `docker compose ps` inside `/opt/stacks/tpe-ssl-stack` | zero containers — **by design** (see Root cause below) |

#### What was observed

Komodo UI shows the `ssl-stack` resource perpetually "down". `docker logs komodo-core` on
tpe-px1-rmt1 produces one entry per hourly refresh cycle:

```
WARN core::resource::refresh: Failed to refresh Stack cache in refresh task
    | Stack: ssl-stack
    | did not find any Repo matching 6ac6ee35ba6e0b0498f5c381
```

The hex id is a Mongo `ObjectId` for a Komodo `Repo` resource that no longer exists in Core's
`komodo-mongo`. Every hourly refresh of the `ssl-stack` Stack resource hits that broken foreign
key, cannot resolve the stack's git backing, and leaves the dashboard tile in whatever "unknown"
state Komodo renders as red.

#### Root cause

Two layered reasons, in combination:

1. **Dangling Stack → Repo foreign key.** The `ssl-stack` Stack resource was created in Komodo
   Core at some point and configured to resolve its compose source from a Komodo `Repo` resource
   (id `6ac6ee35ba6e0b0498f5c381`). That Repo was subsequently deleted (operator action in Komodo
   UI, not recorded in a sync) without unlinking or removing the Stack that referenced it. Komodo
   Core has no referential integrity on `Stack.repo_id`, so the Stack survived with a now-invalid
   pointer, and `core::resource::refresh` warns once per hour and marks state unresolvable.

2. **The stack is run-to-completion — Komodo cannot represent it correctly even with the Repo
   restored.** The ssl-stack's `docker-compose.yml` has one service, `certbot`, declared with
   `profiles: ["tools"]` and `restart: "no"`. A plain `docker compose up` creates **zero**
   containers; the actual renewal is driven by host-side systemd units (`tpe-ssl-renew.timer`,
   `tpe-ssl-renew.service`) that run `docker compose run --rm certbot …` on their own schedule,
   writing to the shared `/etc/letsencrypt` bind and firing the deploy hook (`reload-nginx.sh`).
   Komodo's "stack is healthy = running-container-count > 0" heuristic therefore reports this
   stack as down **permanently**, by construction. The stack's own `komodo/stack.toml` in
   `Gitjames181/tpe-ssl-stack@v0.1.3` admits this inline:

   > The stack has one service, `certbot`, under a `tools` profile so a plain `docker compose up`
   > does nothing — Komodo should NOT issue `up` here. Instead point Komodo's "Deploy" action at
   > `pull` so image refreshes still happen through the UI.

   And flags that the adoption prerequisite is not yet met:

   > Not currently wired: tpe-px1 does not yet run Komodo Periphery (only Core). The immediate
   > deploy path is Ansible via `tpe-infrastructure/ansible/roles/tpe_ssl_stack`. When Periphery
   > lands on the control node, point Komodo at this file and the ansible role becomes a no-op
   > bootstrap for the systemd units.

Together: Komodo is trying to track a stack whose server (`tpe-px1`) has no Periphery agent to
report state from, pointing at a `Repo` id that was later deleted, for a stack whose expected
healthy state is zero containers. Any one of those three alone would show the stack as not green.
All three stacked produce a tile that cannot be made green by anything happening on the host.

#### Why it was not caught sooner

- The dashboard tile has (presumably) always been red since the Stack was adopted into Komodo —
  operators learned to ignore it because the certs kept renewing. INCIDENT_LOG.md was the right
  place to break that pattern, but no entry existed, so the symptom came up as "new" today.
- The `komodo-core` WARN is emitted once an hour at `WARN`-level into a container stdout log that
  is only read when someone goes looking. Komodo Core has no built-in alert channel for
  broken-foreign-key refresh failures.
- The role README (`roles/tpe_ssl_stack/README.md`) and the stack's own `komodo/stack.toml` both
  note the Komodo adoption gap, but neither says "if you *do* register this Stack early, Komodo
  will show it down forever." That footgun is now explicit here.

#### Fix

Two parts, in order. The first is the actual resolution; the second is the belt-and-braces that
keeps a future operator from repeating the diagnosis.

1. **Komodo-side cleanup (operator action, Komodo UI).** In Komodo Core → Resources → Stacks,
   delete the `ssl-stack` resource. The host-side ssl automation on tpe-px1 is driven by the
   `tpe_ssl_stack` Ansible role and by host systemd units — removing the Komodo resource has zero
   effect on cert issuance, renewal, or nginx reloads. The hourly WARN in `komodo-core` logs will
   stop with the next refresh cycle. **Do not** re-adopt the stack in Komodo until two
   preconditions are met: (a) Komodo Periphery is installed on tpe-px1 (HOST_ACCESS §1.B is for
   tpe-px1-rmt1 only; tpe-px1 adoption is a separate step), and (b) the Komodo stack adoption
   procedure for a run-to-completion stack is documented — most likely by pointing the Deploy
   action at `pull` only, as the stack's `komodo/stack.toml` instructs. Even then, expect the
   dashboard tile to need a "run-to-completion / zero containers = OK" convention; Komodo does
   not model that natively.
2. **Repo-side documentation (this file, applied).** This entry closes the gap in the symptom
   index. No code change in `tpe-infrastructure` is required for the stack itself — `host_vars`,
   the role tasks, and the inventory pin at `v0.1.3` are all consistent with what is on-host and
   working. The role README already says this stack is not Komodo-wired yet; the only thing it
   was missing was the explicit "Komodo will show it red if you ignore that" line, which the
   symptom-index entries above now carry.

#### Lesson

**Dashboard colour is not a reading of host state when the dashboard cannot observe the host.**
tpe-px1 has no Periphery; Komodo's status card for anything running there is a reflection of
Komodo's own metadata, not of the host. Trust the host-side signals (systemd timer state,
journal, `openssl x509 -enddate` on the live cert) for anything safety-critical. For TLS on this
fleet, the three queries that actually settle "is renewal working" are the ones in the *Scope*
table above.

**A run-to-completion stack does not fit Komodo's current health model.** `profiles: ["tools"]` +
`restart: "no"` + "work is scheduled by host systemd" is a legitimate pattern (certbot was
*designed* for this), but Komodo will mark the stack down forever. Either keep that stack
out of Komodo's resource list, or add a trivial long-lived sentinel container whose only job is
to report back the last successful renewal timestamp from `/etc/letsencrypt/renewal/*.conf`.
Picking one of those options is a prerequisite to adopting ssl-stack into Komodo properly.

**Komodo Core has no referential integrity on `Stack.repo_id`.** Deleting a Repo resource that a
Stack points at leaves a dangling foreign key, emits an hourly `WARN`, and renders the Stack
unresolvable in the UI. Treat Repo deletion in Komodo UI the way you would any `DROP TABLE` — grep
the dependent resources first. If you see `did not find any Repo matching <ObjectId>` in
`komodo-core` logs, it is this.

---

## INC-2026-10-09-24

### `admin.tpe` reported "down" with `net::ERR_FAILED` while the host serves 200 OK — stale Vikunja service worker, not a server fault

- **Status:** **OPEN (client-side fix)** — server is healthy; the fix is in
  the operator's browser (unregister the SW, hard reload). Logging this
  because `.tpe` SPAs with service workers (Vikunja, pydio-cells, Helios,
  likely future ones) will trip the same symptom pattern again.
- **Severity:** Low — one operator, one browser, no server regression. The
  cost is minutes of mis-diagnosed urgency on the operations side ("another
  outage"), which was the whole reason for this entry.
- **Discovered:** 2026-10-09, operator saw `net::ERR_FAILED` opening
  `https://admin.tpe/` in Chrome and reported "admin.tpe is down again".
- **Hosts:** tpe-px1-rmt1 (`100.64.0.2`) — nginx + `tpe-vikunja` container
  behind the `admin.tpe` vhost.

#### Scope — what IS healthy

The server probes recorded first so the next operator seeing the same
symptom does not go chasing a service that is already serving traffic.

| Check | Result |
|---|---|
| `tpe-vikunja` container | `Up 2 days` |
| `tpe-roundcube` container (shares the admin stack) | `Up 3 days` |
| `curl -skI --resolve admin.tpe:443:100.64.0.2 https://admin.tpe/` | `HTTP/1.1 200 OK`, `Content-Length: 3605`, Vikunja SPA shell |
| `curl .../sw.js` | returns the Workbox-based SW (StaleWhileRevalidate for assets, NetworkOnly for /api/v1/\*) |
| `admin.tpe` A record on Technitium (`dig @100.64.0.1`) | `100.64.0.2`, correct |
| nginx access log for `admin.tpe` (last 24 h) | **empty** — the operator's client IP (`100.64.0.5`) hasn't reached nginx today; last hits were a service-worker precache sweep on 2026-10-07 18:59 |
| nginx error log for `admin.tpe` | nothing today; three `connect() failed (111: Connection refused)` entries from 2026-09-23 18:36 UTC — a transient Vikunja outage that long since recovered |
| `tpe-internal` cert SAN includes `admin.tpe` | yes — `notAfter=Oct  5 21:12:16 2027 GMT` |

#### What was observed

The operator's browser (Chrome, client IP `100.64.0.5`) reports
`net::ERR_FAILED` on `https://admin.tpe/`. A simultaneous
`curl` through the same path from either tpe-px1 or tpe-px1-rmt1 returns
200 and the full Vikunja SPA bundle. The request **does not land in
`/var/log/nginx/access.log` on tpe-px1-rmt1** — the client never reached
nginx.

That absence is the decisive signal. nginx on tpe-px1-rmt1 logs every
inbound TLS connection to the four `.tpe` hosts it serves — a 404 or 503
would show up here as well as a success. "Not in access.log" means the
request died before leaving the browser or on its way across the mesh.

#### Root cause

**Stale Vikunja service worker in the operator's browser.** The 2026-10-07
access log line

```
"GET /sw.js HTTP/2.0" 200 ...  Referer: https://admin.tpe/sw.js
```

followed by a long tail of `/assets/*.css` and `/assets/*.js` 304 / 200
responses with `Referer: https://admin.tpe/sw.js` is Workbox's install
step — Vikunja's service worker (`workbox:core:7.4.0`,
`workbox.precaching.precacheAndRoute(self.__precacheManifest, {})`) fetched
and cached ~80 asset hashes. The precache manifest is pinned by content
hash (`revision: null` plus hash-in-filename, e.g.
`PasswordUpdate-B2j1XZ9m.js`).

Between 2026-10-07 and 2026-10-09 the operator's browser kept the
registration alive but did not re-navigate — the SW's cache was still the
2026-10-07 version. Returning on 2026-10-09, Chrome fired the SW's `fetch`
listener for the top-level navigation; the SW tried a cached response and
upstream fetch; one of the following paths raised a plain `Error` the SW
re-threw and Chrome surfaced as `net::ERR_FAILED`:

1. A precached asset hash no longer resolves (Vikunja upgraded or the
   container was recreated and the hash set changed).
2. The SW's own `fetch` to `self.location.origin` failed before any TLS
   because the client was briefly off-mesh (DNS fails inside the SW
   under certain fetch modes, where the browser would otherwise show
   `ERR_NAME_NOT_RESOLVED` outside the SW path).
3. A cached `Alt-Svc` header redirecting to HTTP/3 that nginx doesn't
   serve. Nginx on tpe-px1-rmt1 is HTTP/2 only; the `admin.conf` vhost
   has no `listen ... quic` and no `add_header Alt-Svc`. Confirmed by
   `grep -E 'quic|http3|Alt-Svc' /etc/nginx/conf.d/admin.conf
   /etc/nginx/nginx.conf` — nothing.

Any of the three bubbles the same thrown Error up to Chrome's net stack,
and that stack doesn't preserve the specific lower-level reason — it just
says `ERR_FAILED`. That is the entire mechanism this entry is really
about.

#### Why it was not caught sooner (fleet-wide)

- `.tpe` SPAs that register service workers (admin.tpe/Vikunja,
  files.tpe/pydio-cells, future Helios surfaces) all share this failure
  mode: the symptom is browser-reported, the server has nothing to log,
  and the on-call reflex is to probe the server — which answers 200 —
  leaving the operator stuck between a browser that says down and a
  server that says up.
- There was no symptom-index entry for the pattern until now, so the first
  diagnostic went to nginx and the backend, which were green across the
  board. The 15 minutes of initial confusion is what this entry is
  designed to prevent.

#### Fix (operator-side, repeatable)

In the browser reporting `ERR_FAILED`:

1. DevTools → **Application** → **Service Workers** → find the entry for
   `admin.tpe` and click **Unregister**. (Then also tick "Update on reload"
   so the next registration can't go stale the same way.)
2. DevTools → **Application** → **Storage** → **Clear site data** for
   `admin.tpe`.
3. Hard-reload (`Shift-Cmd-R` / `Ctrl-F5`).

If that does not resolve it:

4. `tailscale status` — confirm the client is `Running` and the three
   mesh peers are reachable. `.tpe` DNS only resolves via Technitium on
   `100.64.0.1`, which requires Headscale.
5. `chrome://net-internals/#dns` → **Clear host cache**.
6. `chrome://net-internals/#sockets` → **Flush socket pools**.
7. Try Firefox or an incognito window as a browser-level isolation
   check. Firefox has independent SW storage and will show the real
   underlying error (DNS, TLS, 503) if any.

If `curl -skI --resolve admin.tpe:443:100.64.0.2 https://admin.tpe/` on
the host also returns anything other than 200 — THAT is a real outage;
reopen the diagnosis from the server side.

#### Fleet-side fix (optional, not applied)

Vikunja's precache manifest uses `revision: null` with content-hashed
filenames, which is correct — but a precached asset deletion on upgrade
can still break the SW. The upstream workaround is Workbox's
`cleanupOutdatedCaches()` on activation, which Vikunja's SW already calls
(`workbox.core.clientsClaim()` is visible in the sw.js dump). The remaining
hole is the window between an admin.tpe redeploy and the operator's next
navigation. We accept that window; the fix above is a 10-second recovery.

If this recurs on multiple SPAs the right investment is nginx-level
cache-busting on `/sw.js` for every `.tpe` SPA vhost (`add_header
Cache-Control "no-cache"` and `Service-Worker-Allowed: /` on that one
location), so SW updates take effect on the next full reload rather than
depending on Workbox's internal update cadence.

#### Lesson

**"Browser says down, server says up" is a well-defined pattern on
service-worker SPAs — treat it as a client-cache issue first.** The one
server-side check that resolves it in ~5 seconds: look at
`/var/log/nginx/access.log` on the right host and grep the client IP. If
the client is not in the log, the request didn't leave the browser; stop
investigating the server. If it is in the log, the server is seeing the
request and the status code points at the real failure.

**ERR_FAILED is a wrapper, not a diagnosis.** Chrome surfaces it for
any thrown Error that bubbles out of a service-worker `fetch` handler,
any failed QUIC/H3 handshake it decided to attempt from a cached Alt-Svc,
any DoH mis-answer, and a handful of other low-level failures. The code
alone does not tell you what broke. Firefox's error text is more
specific — reach for it as a cross-check.

---

## INC-2026-11-02-25

### Operator laptop couldn't reach tpe-px1 because the CrowdSec/fail2ban reputation stack on tpe-px1 was dropping its MTN SA egress IP at the host firewall — misdiagnosed on the day as a Hetzner-Helsinki transit blackhole, corrected 2026-11-02 pm

- **Status:** **RESOLVED** on the day by switching egress (phone tether) — the new source IP
  was not on the reputation blocklist, so packets stopped being DROPped. **Root cause
  retracted and rewritten 2026-11-02:** the original "MTN SA ↔ Hetzner Helsinki transit
  blackhole" reading does not fit the symptom pattern once a host-side source-reputation DROP
  is on the table. The actual mechanism — CrowdSec `firewall-bouncer` DROPping `41.133.236.97`
  against the `crowdsec-blacklists-1` (CAPI community) ipset on tpe-px1 — was identified later
  the same day after the same source IP was found banned on tpe-px1-rmt1 by fail2ban's `sshd`
  jail (`bantime=86400`, still live when checked at ~15:30 UTC; unbanned same session). Two
  independent components in the same reputation stack banning the same source IP on the same
  day is source-reputation, not a transit fault. The IP has since aged off CrowdSec's CAPI
  feed on tpe-px1, which is why a current check does not reproduce the ban there. The
  previously-recommended durable guard — project memory `memory/mtn-sa-hetzner-blackhole.md` —
  is **stale** with the old reading; it needs rewriting or deleting.
- **Severity:** **Minor** — single operator workstation. Fleet-wide services were unaffected,
  tailnet peers stayed up, dbx1 and rmt1 kept serving. The real cost was ~20 minutes on an
  external-probe hunt + ICMP traceroute + firewall-rollout second-guessing before the actual
  mechanism was understood. With the correct reading, future recurrences take one SSH into
  the host over the VPN and one `fail2ban-client banned` / `cscli decisions list` /
  `iptables -S CROWDSEC_CHAIN` check.
- **Discovered:** 2026-11-02, operator reported `ssh root@89.167.82.220` timing out and
  `sudo tailscale up --login-server https://headscale.thrillingpursuit.org ...` unable to complete.
- **Hosts:** operator laptop (MacBook Air, egress `41.133.236.97` on MTN SA residential wifi)
  and tpe-px1 at `89.167.82.220` (Hetzner Online FI, AS24940). The server-side CrowdSec
  firewall-bouncer DROP rule (chain `CROWDSEC_CHAIN`, matching ipset `crowdsec-blacklists-1`,
  `deny_action: DROP` in `/etc/crowdsec/bouncers/crowdsec-firewall-bouncer.yaml`) was dropping
  all packets from the operator's source IP. tpe-px1-rmt1 (152.53.116.230, netcup DE) was
  separately banning the same source IP via fail2ban's `sshd` jail; that ban was still live
  this afternoon when the mechanism was confirmed, and was explicitly unbanned.

#### What was observed

From the laptop:

```
ssh: connect to host 89.167.82.220 port 22: Operation timed out
curl -m 8 https://headscale.thrillingpursuit.org/health → HTTP 000 after 8.0s
ping -c 4 89.167.82.220                                 → 100% packet loss
nc -vz 89.167.82.220 22 / 443 / 41641                   → all time out
```

From nine external probers via check-host.net (JP, SG, RS, IT, UA, US, KZ, PL, SE) **the same
host answered HTTPS 200 in 7–73 ms and TCP/22 completed instantly** — the server was globally
healthy.

ICMP traceroute from the laptop (ICMP, not UDP, to bypass UDP filters) made it deep into
Hetzner's Finnish backbone before going silent:

```
 9  juniper4.dc1.hel1.hetzner.com      184 ms
10  core31.hel1.hetzner.com            183 ms
11  core-spine-rdev2.cloud1.hel1.hetzner.com  182 ms
14  10939.your-cloud.host (95.216.129.179)    183 ms
15-20  * * *
```

So the packets reached Hetzner's cloud edge and then nothing — no response to ICMP echo at the
destination either.

#### The on-the-day premise was wrong — it was ruled out, then replaced by a worse one

Two premises were considered during the incident and both were wrong.

The first was that public SSH on tpe-px1 had been locked down per
`docs/TPE_External_Firewall_SOP.md:270` (which plans to delete SSH TCP 22 at the Hetzner
Cloud Firewall once VPN SSH is proven). This was ruled out correctly: the external probers
reached port 22 cleanly, so the firewall still permits SSH from the internet. Same probers
reached 443, so headscale is up globally. **The server's internet-facing posture is correct —
the laptop just cannot reach it.**

The second premise — written up in the original version of this entry — reasoned from there
to a path/return-path blackhole between MTN SA residential transit and Hetzner's Helsinki
cloud edge. That reasoning missed a possibility: a per-source DROP applied at the host itself
produces the same traceroute signature as an upstream drop at the hop immediately before. If
tpe-px1 silently drops every packet whose source matches a given IP, ICMP probes from the
laptop reach the host, get dropped, and the trace shows no response from hop 15 — which looks
identical to packets being discarded one hop earlier.

#### Root cause (corrected 2026-11-02 pm)

tpe-px1's CrowdSec `firewall-bouncer` iptables chain DROPs every packet whose source matches
ipset `crowdsec-blacklists-1`, the CAPI community blocklist:

```
-N CROWDSEC_CHAIN
-A CROWDSEC_CHAIN -m set --match-set crowdsec-blacklists-1 src -m comment --comment "CrowdSec: CAPI" -j DROP
-A CROWDSEC_CHAIN -m set --match-set crowdsec-blacklists-0 src -m comment --comment "CrowdSec: crowdsec" -j DROP
```

The operator's MTN SA egress IP `41.133.236.97` was on that feed at the time of the incident.
MTN SA residential NAT ranges rotate on and off the CAPI community feed as the community
reports abuse from shared addresses. The `DROP` action (rather than `REJECT`) explains every
symptom cleanly:

- `ping` 100% loss — ICMP dropped silently.
- `nc -vz 22 / 443 / 41641` all **time out** (not refused) — DROP produces no RST.
- ICMP traceroute dying at hop 14 inside Hetzner's cloud edge — packets reached the host, host
  DROPped silently, so no reply came back as `hop 15 = destination`; indistinguishable from an
  upstream drop at the previous hop.
- Nine external probers unaffected — their source IPs were not on the CAPI feed.

The ipset is refreshed from the CAPI feed on a timer; `41.133.236.97` has since aged off, which
is why a current check does not reproduce the ban on tpe-px1. **Not** a transit fault, **not**
a firewall-rollout fault, **not** fail2ban's `sshd` jail on tpe-px1 (that jail only touches
`:22` and uses REJECT, not DROP — and the current banlist does not contain `41.133.236.97`,
with `bantime=86400` ruling out "banned-then-aged-off within the window").

The parallel finding on tpe-px1-rmt1 the same day — the same source IP banned by **fail2ban's
`sshd` jail** (`bantime=86400`), still live and explicitly unbanned at ~15:30 UTC — is a
different component on a different host, driven by the same low-reputation source. That
parallelism is what forced the root-cause correction: a transit blackhole does not
simultaneously manifest as a reputation ban on an independent provider.

#### Why this was misdiagnosed as transit for ~20 minutes

The symptom pattern — ICMP loss + every TCP port timing out + external probers reaching the
host cleanly — is the same shape produced by a return-path blackhole and by a host-level DROP
against the source IP. The dispositive check between the two is "does the host's own
iptables/ipset drop this source?", and that check requires getting onto the host *through a
different path* (VPN) to inspect `iptables -S CROWDSEC_CHAIN` and the ipset contents.

During the incident, the operator was locked out of both public SSH and the headscale control
plane from the same source IP, so the host could not be inspected before the tether
workaround cleared the symptom. A tether changes the source IP; the new IP wasn't on the
CAPI feed, so the drop lifted. From the operator's seat this looks like "the network path
healed when I changed carriers," which is also the characteristic signature of a transit
fault. Only after the same source IP was found banned on rmt1 by a different component in
the same reputation stack did the pattern reveal itself as source-reputation-based rather
than path-based.

#### Resolution

What happened on the day — tether workaround:

1. External probe to confirm the server was globally healthy (check-host.net HTTP + TCP checks).
2. Tether the laptop to its phone (different carrier → different source IP → not on the CAPI
   feed → packets stopped being DROPped at tpe-px1).
3. Re-run the original one-liners, unchanged:

   ```
   ssh root@89.167.82.220 'docker exec headscale headscale preauthkeys create \
       --user default --reusable --expiration 24h'
   sudo tailscale up \
     --login-server https://headscale.thrillingpursuit.org \
     --accept-dns=false \
     --auth-key <preauthkey>
   ```

4. Verify end-to-end: `tailscale status` shows the laptop joined; `dig @100.64.0.1
   metabase.tpe +short` returns `100.64.0.2` via Technitium; `/etc/resolver/tpe` (already in
   place from the Sept setup) splits `.tpe` to Technitium so system resolvers follow; HTTPS to
   `headscale.tpe`, `handbook.tpe`, and `db.tpe` returns `302 / 200 / 200` from the expected
   tailnet peers.

What the resolution *should* be once the mechanism is understood (preferred procedure for
future recurrences):

1. Get onto tpe-px1 over the VPN from any already-enrolled operator device.
2. Confirm the ban: `iptables -S CROWDSEC_CHAIN` + `ipset list crowdsec-blacklists-1 |
   grep <operator-ip>`; `fail2ban-client banned` on both tpe-px1 and tpe-px1-rmt1.
3. Clear/allowlist as needed: `fail2ban-client unban <ip>` where applicable; CrowdSec
   allowlist for a persistent clear (`cscli allowlists ...`) rather than a one-shot decision,
   so an ipset refresh doesn't reinstate it.
4. Verify `:22`, `:443`, and ICMP return from the laptop. No tether required.

Step 1 depends on at least one other operator device being on the tailnet, which is why the
Cloudflare Tunnel open follow-up below is still worth doing — it decouples the control-plane
URL from the one Hetzner block that CrowdSec/fail2ban also protect.

The tailscale health check prints *"Some peers are advertising routes but --accept-routes is
false"* — this is cosmetic. tpe-px1 advertises `10.9.0.0/24` (its internal Docker net), but
every `.tpe` A record points at the host's **tailnet** IP, not its Docker IP, so clients never
need those routes. Leave `--accept-routes` off.

#### What now prevents recurrence

- **The project memory `mtn-sa-hetzner-blackhole.md` is stale** — it recommends "if egress is
  MTN SA, tether first, don't debug," which happens to work (because tethering bypasses the
  reputation ban) but attributes the cause to transit. Rewrite as a note that the reputation
  stack is the real mechanism and the one-step diagnosis is a VPN SSH + an
  `iptables`/`cscli`/`fail2ban-client` check — not a traceroute, and not "tether and move
  on." Alternatively delete it and author a new memory `tpe-fleet-source-rep-bans.md` that
  covers both hosts (CrowdSec CAPI drop on tpe-px1, fail2ban sshd ban on tpe-px1-rmt1).
- **Symptom-index entries** above now point to this incident's corrected reading.
- **A real durable fix** is both: (a) persistent CrowdSec/fail2ban allowlisting of known
  operator egress ranges — currently nothing allowlists MTN SA residential on either host, so
  this recurs the next time the operator's shared-NAT IP falls back into a community feed; and
  (b) a second ingress path to `headscale.thrillingpursuit.org` that does not depend on the
  Hetzner Helsinki block *or* on tpe-px1's local reputation stack catching the operator's IP —
  e.g. Cloudflare Tunnel fronting the headscale container, as previously scoped.

#### Open follow-ups

- **Allowlist operator egress ranges in CrowdSec and fail2ban on tpe-px1 and tpe-px1-rmt1.**
  Without a persistent allowlist, the next CAPI feed update including the operator's shared
  NAT IP reproduces this incident identically. Scope the allowlist narrowly (not the whole
  MTN /8) using current WHOIS of the actual prefix.
- **Deploy a Cloudflare Tunnel (or equivalent)** fronting the headscale container on tpe-px1
  so `headscale.thrillingpursuit.org` has a second control-plane URL that routes via a
  different AS than Hetzner Finland. A reputation-stack drop on tpe-px1 would then at minimum
  not take the control plane down too.
- When public SSH is eventually deleted at the Hetzner firewall per the External-Firewall SOP
  §4, the recovery path from this specific drop class gets strictly worse (no out-of-band SSH
  fallback). Pre-stage a long-lived reusable preauth key, stored securely, that an operator
  can type in from any new device without reaching the server. The current workflow of "SSH
  in to make a key" is incompatible with the SSH-closed end state.

## Known-failing, pre-existing, not yet investigated

Recorded so they are not rediagnosed as new faults. All pre-date the 2026-09-09 incident
and are unrelated to DNS.

- **Netdata unreachable** on `100.64.0.1:19999`. The port is bound per `ss`, ufw permits
  `100.64.0.0/10`, yet `http_code 000` is returned from tpe-px1 itself *and* from rmt1 — while
  loopback returns 200. Netdata's own `allow connections from` ACL remains the likeliest
  explanation and is still unconfirmed. Two things it is **not**: ufw (see
  INC-2026-09-10-03's corollary — ufw cannot see this traffic), and the bind address (it *is*
  listening on `100.64.0.1:19999`; a 000 from a bound port is an application-level refusal).
- ~~**`tpe-agent` container absent** on rmt1 … managed by Komodo via `stacks/control/compose.yml`~~
  — **superseded.** The container was absent because the *image* was absent while the build
  sentinel said otherwise, and it was never Komodo's to manage. Fully diagnosed as
  [INC-2026-09-10-11](#inc-2026-09-10-11); `stacks/control/` no longer exists.
- **`postgres` pg_hba template is dead config** — mounted at a path postgres never reads.
  The intended VPN-only database restriction is therefore **not enforced**. Fixing the
  mount path will break every existing client, so it needs planning rather than a patch.
- ~~**`files.tpe` returns 503.** `tpe-pydio-cells` (`storage-stack`) is `Up` with no healthcheck, so
  nginx is proxying to a container that runs but does not serve.~~ — **resolved 2026-09-15.** The
  service was not serving uploads for two stacked reasons (corrupted datasource write target + a
  CN-only cert with no SAN), and its state volume was mounted where Cells never writes. All three
  fixed and verified; see [INC-2026-09-15-19](#inc-2026-09-15-19).
- `hetzner_internal_ip` is set on the netcup box and is read by nothing.
- `scripts/netbird-bootstrap.sh` is dead code from the pre-Headscale era.
- ~~`docs/TPE_External_Firewall_SOP.md` §5.1 and §5.3 contain stale NetBird-era addresses~~ —
  **resolved 2026-09-10.** Rewritten as v2.0; the problem was larger than the addresses. Every
  port table described NetBird (51820, 8090, 10000, 3478, 33080, 49125–65535) and none mentioned
  Tailscale's 41641/udp or the 80/443 that tpe-px1 genuinely requires, so following the SOP would
  have left six useless ports open and closed the one that matters. See
  [INC-2026-09-10-15](#inc-2026-09-10-15).
- Deprecation warnings: `apt_repository` in the `tailscale` role.

---

## Not a fault — known benign churn

Things that report `changed` on every run and are **correct**. Do not "fix" these.

- **`common : Harden SSH configuration` on tpe-dbx1.** The role sets
  `AllowTcpForwarding yes`; `ansible/playbooks/tpe-dbx1.yml` then re-applies
  `AllowTcpForwarding no` in `post_tasks`. This is deliberate and documented at
  `ansible/README.md` — setting it during the role breaks Ansible's own sftp file
  transfer mid-play, so it is deferred until after all file copies complete. tpe-px1
  keeps it enabled for VS Code Remote SSH. Net effect: two tasks report changed on every
  dbx1 run, forever.
- **`ufw : Reset UFW to clean state`** — always changed, by design.
- **`komodo_periphery : Pull and start Komodo Periphery`** — `pull: always`.
- **`custom_nginx : Remove any conflicting default nginx configs`** — deletes
  `/etc/nginx/conf.d/tpe-px1.conf` immediately before the template rewrites it.
- **`common : Set timezone`** on tpe-px1 and rmt1 — `Etc/UTC` → `UTC`, cosmetic
  non-idempotence, pre-existing.
- **`common : Install base packages`** — installs `dnsutils`, added for the DNS work;
  will settle after one real run.

---

## Change record

| Date | Ref | Scope |
|---|---|---|
| 2026-09-09 | `d0e6782` | INC-2026-09-09-01, -02, -05: `dns_client` role, health-check DNS + node checks, `hosts.yml` SSH key, firewall SOP, README. 24 files, +1788/−116. |
| 2026-09-10 | **uncommitted** | INC-2026-09-10-03, -04a: `network_mode: host` on Periphery, `ports:` removed, healthcheck rewritten. |
| 2026-09-10 | **uncommitted** | INC-2026-09-10-09: `qemu-user-static` + `systemd-binfmt` in the `docker` role. |
| 2026-09-10 | **uncommitted** | INC-2026-09-10-04c/d, -06, -07: four `check_mode` fixes, nginx WebSocket restoration, `my.cnf` templating, widened ingress checks, this log. |
| 2026-09-15 | live host + `tpe-storage`@`main` | INC-2026-09-15-19: Cells datasource buckets repaired (`pydio/fix-datasources.jq`), shared cert reissued with SAN + nginx reloaded on rmt1, state volume migrated and compose mount corrected to `/var/cells`. Applied to the live host; compose + docs pushed to `tpe-storage`. |
| 2026-09-24 | live host only (`/opt/postgres/compose.yml`) | INC-2026-09-24-20: reclaimed 279 GB of pinned Postgres WAL via `pg_archivecleanup` (kept the REDO segment onward); volume 100%→1%; `archive_command 'wal-g wal-push %p'`→`'/bin/true'`, `archive_timeout 60`→`300` as a stopgap; Postgres back online healthy. **Superseded same day by the real fix (next row).** |
| 2026-09-24 | live host only (`/opt/postgres/compose.yml`, `/etc/walg/walg-container.env`) | INC-2026-09-24-20 *Resolution*: replaced the stopgap with a working WAL-G archiver — image `postgres:16` (Debian), `archive_command='wal-g wal-push %p'`, CA bundle mounted, `walg-container.env` (socket `PGHOST` + `PGDATABASE`), data volume `chown 999`. Continuous WAL shipping verified (`failed_count=0`); initial base backup `base_0000000100000045000000C6` confirmed in S3. Reconciled into Ansible the next day (next row). |
| 2026-09-25 | **uncommitted** (`ansible/roles/postgres/`, `ansible/roles/walg/`, `ansible/playbooks/tpe-dbx1.yml`) | INC-2026-09-24-20 follow-up: reconciled the Ansible templates to the live working config (Debian `postgres:16`, CA bundle mount, `archive_timeout=300`, `/opt/postgres/data` bind, IPv6 off, container env_file/socket `PGHOST`); set retention `retain FULL 2` (PG) / `FULL 7` (MySQL); removed dead `walg.env.j2`; fixed role order (`walg`→`postgres`/`mysql`); added `ALTER ROLE` password-reconcile task; disabled the MySQL binlog cron. Syntax-check passes. Also migrated DB data back off the 300 GB Hetzner Cloud Volume onto the root disk (`/opt/postgres/data` on `/dev/sda1`); cloud volume `scsi-0HC_Volume_106859612` OS-detached, pending console deletion. |
| 2026-10-05 | repo only (`ansible/roles/custom_nginx/tasks/main.yml`) | INC-2026-10-05-21: `custom_nginx` role now writes `subjectAltName=DNS:tpe.internal,DNS:*.tpe` on the internal self-signed cert and includes a detect+delete step that forces regeneration on hosts still carrying a pre-SAN cert (tpe-px1). Not yet applied to the live hosts — rotation reloads nginx on tpe-px1 and tpe-px1-rmt1 and invalidates operator-laptop trust of the old root, pending approval. |
| 2026-10-07 | live host + **uncommitted** (`ansible/roles/walg/tasks/main.yml`) | INC-2026-10-07-22: during a routine tpe-dbx1 health check, `wal-g-mysql backup-list` showed its newest base backup was 2026-09-24 — 13 days stale — while the daily crons at 04:00/05:00 UTC had been dispatching unmodified. Root cause: three cron bodies in the walg role used bash `source` under cron's `/bin/sh` (dash on Debian), which returned 127 before `wal-g-mysql` ever ran; the error went to root's non-existent local mail, and the `>> …log 2>&1` redirect only covered the final command in the `&&` chain. **Resolved same day:** role patched (`source` → `.`, whole-chain `{ … ; }` redirect so future failures surface in the log, not the mail spool); live crontab on tpe-dbx1 rewritten in place to match (previous version preserved at `/root/crontab.bak-20261007T210547Z-pre-inc2026-10-07-22`); catch-up base backup `stream_20261007T210803Z` landed in S3 at 21:08 UTC (87.5 MB → 38 MB brotli, 6 s). Both active cron bodies pass `/bin/sh -n`. Postgres half remained healthy throughout. Still OPEN: wiring the procedure §7 "newest backup > 2 d" alert; the binlog-push path mismatch and `my.cnf` not-loaded items (both inherited INC-2026-09-24-20). |
| 2026-10-09 | repo only (`INCIDENT_LOG.md`) | INC-2026-10-09-24: operator reported `admin.tpe` down with `net::ERR_FAILED` in Chrome; nginx + `tpe-vikunja` were in fact healthy (`curl -skI --resolve admin.tpe:443:100.64.0.2` returned 200 with the Vikunja SPA shell, access.log on tpe-px1-rmt1 showed no hits from the operator's IP today). Root cause is a stale Vikunja Workbox service worker holding a 2026-10-07 precache manifest; Chrome collapses any thrown-Error inside the SW `fetch` handler, any failed cached-Alt-Svc QUIC attempt, and some lower-level failures all into the same `ERR_FAILED` code, which is why the symptom reads as a server outage. Fix is operator-side: DevTools → Application → Service Workers → Unregister, Clear site data, hard-reload. No server change. Entry logged so the next "browser says down, server says up" report on any `.tpe` SPA with a service worker (admin.tpe, files.tpe, future Helios surfaces) is diagnosed from the client first — the single server-side check that confirms this in seconds is grepping the client IP out of `/var/log/nginx/access.log` on the serving host. |
| 2026-10-09 | repo only (`INCIDENT_LOG.md`) | INC-2026-10-09-23: Komodo UI reported `ssl-stack` as down; `komodo-core` logs an hourly `Failed to refresh Stack cache … did not find any Repo matching 6ac6ee35ba6e0b0498f5c381`. Verified host-side state is healthy — stack cloned at `v0.1.3` matches `tpe_ssl_stack_ref` in `host_vars/tpe-px1.yml`; `tpe-ssl-renew.timer`/`tpe-ssl-monitor.timer` active and ran today (04:04 / 06:26 UTC) with exit 0; both LE certs valid (`mugfulmuse.com` → 2027-01-06, `headscale.thrillingpursuit.org` → 2027-01-03). Root cause is two-layered: an orphaned `Stack → Repo` foreign key in Komodo Core's Mongo, compounded by the stack being run-to-completion (service `certbot` behind `profiles: ["tools"]` + `restart: "no"`) so Komodo's container-count heuristic sees zero containers by design. Fix is a Komodo-UI delete of the dangling `ssl-stack` resource — **pending operator action** — and this log entry, which closes the symptom-index gap so the red tile is not rediagnosed as a renewal outage. No role or `host_vars` change; the on-host stack is correct as deployed. |

| 2026-11-02 | `INCIDENT_LOG.md` | INC-2026-11-02-25: originally documented as "MTN SA ↔ Hetzner Helsinki egress blackhole." **Root cause retracted and rewritten the same afternoon** after the same operator source IP was found banned by fail2ban's `sshd` jail on tpe-px1-rmt1 (netcup DE, independent host, same reputation stack), which falsifies a transit explanation. Corrected mechanism: CrowdSec `firewall-bouncer`'s `DROP` rule on tpe-px1 against the `crowdsec-blacklists-1` CAPI community ipset, which included `41.133.236.97` at the time and has since aged off. No infra change on the day; the fail2ban ban on rmt1 was explicitly cleared. Symptom-index entries rewritten. Open follow-ups: persistent CrowdSec/fail2ban allowlist for operator egress ranges on both hosts; deploy a non-Hetzner-FI ingress for `headscale.thrillingpursuit.org`; pre-stage a long-lived preauth key before public SSH is deleted per the External-Firewall SOP. **Note:** project memory `mtn-sa-hetzner-blackhole.md` still carries the old reading and is now stale — rewrite or replace with a fleet-wide reputation-ban note. |

Anything marked **uncommitted** above is on disk but not in git history, and has **not** been
applied to a live host by a real playbook run — every run during that work was `--check`.
Confirm with `git status` before assuming a fix is deployed.
