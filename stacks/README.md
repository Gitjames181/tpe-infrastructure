# Stacks

**This directory no longer holds any stack definitions.** It is kept only to explain where
they went, and will be removed once that is common knowledge.

## Where the control stack lives

`git@github.com:Gitjames181/tpe-control.git` — the single source of truth for Kafka,
Schema Registry, APISIX, etcd, Airflow, Superset and Camel, plus their `.tpe` nginx
vhosts. Komodo Periphery clones it to `/opt/stacks/tpe-control` on `tpe-px1-rmt1` and
reconciles from git; the Komodo Resource Sync manifest is `komodo/control-stack.toml` in
that repo.

To change the stack: edit there, push, confirm the diff in Komodo. No SSH, no Ansible.

## Why `control/` was deleted

This directory used to contain `compose.yml`, `.env.j2` and `config/apisix.yml`, which
`playbooks/tpe-px1-rmt1.yml` wrote to `/opt/stacks/control/`. It was a **second,
divergent definition of the same stack**, and by 2026-09-10 it was the dead one:

- Unchanged since its initial commit on 2026-07-28, while `tpe-control` had 12 commits of
  fixes — every fault an audit found here had already been fixed there.
- The live Compose project is `control-stack` (its volumes are `control-stack_*`).
  No `control_*` volume ever existed, so nothing had ever run from this copy.
- It had drifted into being undeployable anyway: `bitnami/etcd:3.5` (delisted from Docker
  Hub), an invalid Kafka `CLUSTER_ID`, no `superset-init`, no `platform: linux/amd64` on
  camel, a `config/apisix.yml` mount pointing at a file the playbook never copied, and a
  **second Authentik** sharing the live one's database on `db.tpe:6432`.
- Its `127.0.0.1:` bindings no longer matched the running stack's `100.64.0.2:`, which is
  what made the nginx upstreams in `custom_nginx` wrong too.

Meanwhile Ansible kept faithfully rewriting it on every run. See `INCIDENT_LOG.md`
INC-2026-09-10-07.

## What Ansible still owns on that host

Not stacks — the platform beneath them: OS baseline, Docker, ufw, the `tpe-nginx` package
plus `/etc/nginx/conf.d/00-tpe-control.conf` (which `include`s tpe-control's vhosts) and
the systemd path unit that reloads nginx when they change, `.tpe` DNS records in
Technitium, and Komodo Periphery itself.

One exception, deliberately: **`tpe-agent`** is built and run entirely by
`roles/tpe_agent` from `../tpe-agent/`, with its own `/opt/tpe-agent/compose.yml`. It is
control-plane tooling for the tech stack rather than an application, so it does not belong
in a GitOps application stack. It listens on `127.0.0.1:8083` behind the `tpe-agent.tpe`
vhost — it was on 8082 until `tpe-mautic` took that port and the vhost started quietly
serving the Mautic dashboard instead.
