# AI security change validation — 2026-11-28

This is source validation, not a live deployment certificate. The rental has not been
enrolled, locked down or tested from this authoring workspace.

| Check | Result |
|---|---|
| Stack unit/integration checks | 31 passed, including 6 real-nginx tests against a simulated model backend |
| Infrastructure tests | 14 passed: ACL allowed/denied paths, IPv6/multiple workers, listener auditing, actual OpenSSH effective-policy parsing, input validation and inventory safety |
| Docker Compose configuration | Validated with the example environment |
| Shell and Python checks | Passed |
| Ansible syntax | Passed with ansible-core 2.19.15 and declared collections available |
| Actual Ansible preflight assertions | Valid private configuration accepted; public ordinary-run endpoint rejected |
| Git whitespace checks | Passed |
| Headscale 0.23.0 CLI compatibility | Commands and schema checked against the pinned upstream source/binary; `configtest` does **not** validate ACL semantics |
| Container images/startup | Not verified: no usable Docker daemon; rootless Docker lacks `newuidmap` |
| Kernel nftables rules/packet enforcement | Not verified locally: Netlink sockets are blocked; deployment validates rules with `nft --check` before applying |
| Live Headscale policy, GPU, SSH tunnel, public mappings, TLS, reboot and WebUI persistence | Pending on the authorized TPE controller/rmt1 |

The Headscale rollout verifies controller health and compares the loaded policy with the
intended policy; failure restores the prior configuration. Source tests cannot replace
denied-peer packet tests. The public-port helper checks a reachable positive control
before and after probing only the rental's explicitly assigned mappings.

Run [the rollout and acceptance procedure](tpe-ai-worker-runbook.md) with verified host
identities and the existing SOPS/SSH credentials. Preserve its private inventory before
closing public access. Record actual results before marking live gates complete.
