# TPE Control Panel — User Guide

Two standalone Maven projects that together give you a desktop operator interface for the TPE stack.

```
tpe-agent/           ← Spring Boot proxy running on the server (Docker container)
tpe-control-panel/   ← JavaFX 21 desktop GUI running on your local machine
```

Neither project has any dependency on the rest of this repo and can be copied out and used independently.

> ## Status: future project, deliberately half-built
>
> The agent is intended to **manage stacks** — a control surface for the tech stack itself. That
> is why it is *not* part of the control stack (`Gitjames181/tpe-control`) and never should be:
> a tool that operates on stacks cannot be one of the things it operates on.
>
> What actually exists today is the Spring Boot skeleton plus Docker/Komodo/Netdata proxy
> endpoints, exposing `/actuator/health` and `/api/docker/*`. Stack management is not built. Read
> the half-finished state as planned, not broken.
>
> ### Corrections — this document was written against a decommissioned setup
>
> | This document said | Actually |
> |---|---|
> | NetBird VPN, `100.126.51.211`, `100.66.201.11` | Headscale/Tailscale; tpe-px1-rmt1 is **`100.64.0.2`**, tpe-px1 is **`100.64.0.1`** |
> | port **8082** | port **8083** — `tpe-mautic` took 8082 (see below) |
> | binds the VPN interface via `${HOST_IP}` | binds **`127.0.0.1:8083`**; nginx fronts it at `tpe-agent.tpe` |
> | defined in `stacks/control/compose.yml`, started by Komodo | defined in `roles/tpe_agent/templates/compose.yml.j2`, deployed by **Ansible** to `/opt/tpe-agent` |
>
> **Why the port moved.** The vhost proxied `127.0.0.1:8082` for six weeks after `tpe-mautic`
> took that port, so `https://tpe-agent.tpe/` answered with the Mautic dashboard — a 302, which
> the code-only health check counted as a pass for a container that did not exist at all. The
> port now comes from `tpe_agent_host_port` in `roles/tpe_agent/defaults/main.yml`; the vhost
> reads it from there. Do not hardcode it in a third place.

---

## Prerequisites

| Requirement | Where needed |
|---|---|
| Java 21 JDK | Both projects (build + run) |
| Maven 3.9+ | Both projects (build) |
| Docker | Server only (to run the agent) |
| Tailscale connected to the TPE tailnet | Desktop GUI (to reach the agent) |
| `fakeroot` + `dpkg-deb` | Desktop only (to build the `.deb`) |

---

## Part 1 — Ansible-automated deployment (recommended)

The agent is fully integrated into the Ansible build. `make deploy` builds the Docker image on the server and the control stack starts it automatically via Komodo. You do not need to manually push any image.

### 1.0 Pre-flight: add vault secrets

Before running `make deploy` on a fresh server wipe, add the agent secrets to the SOPS vault:

```bash
cd ansible
SOPS_AGE_KEY_FILE=~/.age/tpe.key sops vars/vault.yml
```

Add these 4 keys:

```yaml
vault_agent_api_key: "<output of: openssl rand -hex 32>"
vault_komodo_api_key: "placeholder"     # real value added after Komodo UI is up
vault_komodo_api_secret: "placeholder"  # real value added after Komodo UI is up
vault_netdata_token: ""                 # Netdata on VPN requires no token by default
```

Also install the required Ansible collections if not already present:

```bash
ansible-galaxy collection install -r ansible/requirements.yml
```

Then run the full deployment:

```bash
make deploy
```

The `tpe_agent` Ansible role (runs as part of `tpe-px1-rmt1.yml`) will:
1. Install JDK 21 + Maven on the server
2. Copy the `tpe-agent/` source tree
3. Run `mvn clean package -DskipTests`
4. Build the `tpe-agent:1.0.0` Docker image
5. Render `/opt/tpe-agent/compose.yml` and `/opt/tpe-agent/.env`, and bring the container up

The role owns the whole lifecycle — Komodo is not involved. The agent listens on
**`127.0.0.1:8083`** and is reached at `https://tpe-agent.tpe`.

The build is guarded by a hash sentinel at `/opt/tpe-agent/.build_hash` so repeat runs are cheap.
That sentinel used to be the only guard, and it failed open in the worst direction: the file was
present from a July build while the `tpe-agent` image had since been pruned, so every subsequent
run skipped the build and the container could never start. The role now also runs
`docker image inspect` and rebuilds if the image is genuinely absent. If you ever need to force a
rebuild by hand, delete the sentinel:

```bash
ssh root@100.64.0.2 'rm -f /opt/tpe-agent/.build_hash'
```

After the Komodo UI is available, create a real API keypair and update the vault:

```bash
SOPS_AGE_KEY_FILE=~/.age/tpe.key sops ansible/vars/vault.yml
# update vault_komodo_api_key and vault_komodo_api_secret

cd ansible
ansible-playbook playbooks/tpe-px1-rmt1.yml --tags tpe_agent
# re-renders /opt/tpe-agent/.env and recreates the container
```

---

## Part 2 — Manual deployment (skip if using Ansible)

The agent runs on **tpe-px1-rmt1** (`100.64.0.2`). It is *not* part of the control stack — see the
status note at the top.

### 1.1 Build the fat jar and Docker image

```bash
cd tpe-agent
mvn clean package -DskipTests
docker build -t tpe-agent:1.0.0 .
```

### 1.2 Push the image to the server

```bash
docker save tpe-agent:1.0.0 | ssh root@100.64.0.2 'docker load'
```

Or build directly on the server if you have the repo cloned there. The image exists in no
registry, which is why `roles/tpe_agent` sets `pull: never` — a pull would fail and take the
container with it.

### 1.3 Configure secrets

Ansible renders `/opt/tpe-agent/.env` from the SOPS vault
(`roles/tpe_agent/templates/env.j2`). To do it by hand, write that file directly:

```env
AGENT_API_KEY=<generate a strong random key, e.g. openssl rand -hex 32>
KOMODO_BASE_URL=http://100.64.0.1:9120
KOMODO_API_KEY=<your Komodo API key>
KOMODO_API_SECRET=<your Komodo API secret>
NETDATA_BASE_URL=http://100.64.0.1:19999
NETDATA_TOKEN=<your Netdata bearer token>
```

These are VPN IPs rather than `komodo.tpe` / `netdata.tpe` on purpose: Docker's embedded resolver
forwards to the host's `/etc/resolv.conf`, and that file is exactly what the 2026-09-09 lockout
broke. An IP keeps the agent working while DNS is being repaired.

### 1.4 Start the agent

```bash
# On tpe-px1-rmt1
cd /opt/tpe-agent
docker compose up -d

# Verify it is healthy
docker compose ps
curl http://127.0.0.1:8083/actuator/health
# Expected: {"status":"UP"}
```

The agent binds **`127.0.0.1:8083`** — loopback only, with nginx fronting it at `tpe-agent.tpe`.
That is the tier-1 pattern in `CONSTITUTION.md` Article 5, and on this host it is the only
boundary that works: ufw cannot filter tailnet traffic to published container ports, so a
`100.64.0.2:` publish would be reachable by every tailnet device with no way to restrict it.

Port 8080 is Airflow's. Port 8082 was the agent's until `tpe-mautic` took it; 8083 was verified
free on 2026-09-10. The authoritative value is `tpe_agent_host_port` in
`roles/tpe_agent/defaults/main.yml`.

### 1.5 Test authentication from the server

```bash
# Should return 403
curl -i http://127.0.0.1:8083/api/docker/containers

# Should return JSON array of containers
curl -H "X-API-Key: <your AGENT_API_KEY>" http://127.0.0.1:8083/api/docker/containers
```

---

## Part 2 — Build and run the desktop GUI

### 2.1 Development run (fastest, no install needed)

```bash
cd tpe-control-panel
mvn javafx:run
```

On first launch the window opens with default settings pointing to `http://localhost:8082`. Open **File → Settings** and set:

| Field | Value |
|---|---|
| Agent URL | `http://127.0.0.1:8083` via an SSH tunnel — see below |
| API Key | the `AGENT_API_KEY` value you set in step 1.3 |

Click **Save**. The Docker tab should populate within 5 seconds and the status bar circle turns green.

> **Reaching the agent from a workstation — open item.**
>
> The agent binds loopback on the server, so there is no direct VPN address to point the GUI at.
> Two routes, neither yet finished:
>
> 1. **SSH tunnel** — works today, no changes needed:
>    ```bash
>    ssh -i ~/.ssh/id_ed25519_tpe -N -L 8083:127.0.0.1:8083 root@100.64.0.2
>    ```
>    Then set the Agent URL to `http://127.0.0.1:8083`.
>
> 2. **`https://tpe-agent.tpe`** — resolves and proxies correctly over the tailnet, but the
>    internal certificate is self-signed `CN=tpe.internal`, so the GUI's HTTP client will reject
>    it until that cert is in a trust store the JVM uses. Fixing this properly means giving the
>    `.tpe` estate a small internal CA (which would also solve the cert expiring 2027-07-28 with
>    nothing renewing it). Until then, use the tunnel.
>
> The old instruction — pointing the GUI straight at a VPN IP and port — cannot work with a
> loopback bind, and the address it named (`100.126.51.211`) was a NetBird address that has not
> existed since the Headscale migration.

Settings are saved to `~/.config/control-panel/config.properties` with `0600` permissions (owner read/write only).

### 2.2 Build the fat jar

```bash
cd tpe-control-panel
mvn clean package -DskipTests
# Produces: target/tpe-control-panel-1.0.0.jar (≈11 MB)
```

### 2.3 Run the fat jar directly

```bash
java -jar tpe-control-panel/target/tpe-control-panel-1.0.0.jar
```

### 2.4 Package as a `.deb` installer (Linux)

Requires `jpackage` (bundled with JDK 14+) and `fakeroot` + `dpkg-deb`:

```bash
cd tpe-control-panel
mvn clean package -DskipTests

mkdir -p target/dist
cp target/tpe-control-panel-1.0.0.jar target/dist/

jpackage \
  --type deb \
  --name "TPE-Control-Panel" \
  --app-version "1.0.0" \
  --vendor "TPE" \
  --input target/dist \
  --main-jar tpe-control-panel-1.0.0.jar \
  --main-class com.example.panel.Launcher \
  --java-options "--enable-native-access=javafx.graphics" \
  --linux-shortcut \
  --dest target/installer
```

Install:

```bash
sudo dpkg -i target/installer/tpe-control-panel_1.0.0-1_amd64.deb
```

The app then appears in your application launcher.

---

## Part 3 — What each tab does

### Docker tab
Lists every container on the host (running and stopped) with ID, name, image, status, and state. Data is refreshed automatically every 5 seconds. Click **Refresh** to force an immediate poll.

### Komodo tab
Sends actions to the Komodo orchestrator via the agent proxy. Buttons:

| Button | Komodo endpoint |
|---|---|
| GetDeployment | `POST /execute/GetDeployment` |
| DeployStack | `POST /execute/DeployStack` |

The raw JSON response is shown in the text area. Both buttons are disabled while a request is in flight.

### Metrics tab
Displays the latest data from Netdata `/api/v3/data` (contexts: `system.cpu`, window: last 60 s). The nested JSON is flattened into key → value rows.

---

## Part 4 — Updating the agent

After any code change:

The supported path is Ansible — it builds on the server and recreates the container:

```bash
cd ansible
ansible-playbook playbooks/tpe-px1-rmt1.yml --tags tpe_agent
```

By hand, if you prefer building locally:

```bash
cd tpe-agent
mvn clean package -DskipTests
docker build -t tpe-agent:1.0.0 .
docker save tpe-agent:1.0.0 | ssh root@100.64.0.2 'docker load'

# On tpe-px1-rmt1
cd /opt/tpe-agent && docker compose up -d --force-recreate
```

If you build by hand, also refresh the sentinel or Ansible's next run will rebuild on top of
you — `roles/tpe_agent` hashes the source tree into `/opt/tpe-agent/.build_hash`.

---

## Part 5 — Verification sweep

Run this **on tpe-px1-rmt1**, or from a workstation with the SSH tunnel from §2.1 open. There is
no VPN address to hit directly — the agent binds loopback.

```bash
AGENT_URL=http://127.0.0.1:8083
API_KEY=<your AGENT_API_KEY>

# 1. Health (no auth required)
curl "$AGENT_URL/actuator/health"
# Expected: {"status":"UP"}

# 2. Reject unauthenticated
curl -i "$AGENT_URL/api/docker/containers"
# Expected: HTTP 403

# 3. List containers
curl -H "X-API-Key: $API_KEY" "$AGENT_URL/api/docker/containers"
# Expected: JSON array

# 4. Komodo action
curl -X POST \
  -H "X-API-Key: $API_KEY" \
  -H "Content-Type: application/json" \
  -d '{}' \
  "$AGENT_URL/api/komodo/execute/GetDeployment"
# Expected: Komodo JSON response

# 5. Netdata metrics
curl -H "X-API-Key: $API_KEY" \
  "$AGENT_URL/api/netdata/metrics?contexts=system.cpu&after=-60"
# Expected: Netdata JSON data structure
```

---

## Part 6 — Configuration reference

### Agent (`tpe-agent/src/main/resources/application.properties`)

| Property | Default | Description |
|---|---|---|
| `agent.api-key` | `changeme` | Key the GUI sends as `X-API-Key` |
| `komodo.base-url` | `http://100.64.0.1:9120` | Komodo Core base URL |
| `komodo.api-key` | `changeme` | Komodo API key |
| `komodo.api-secret` | `changeme` | Komodo API secret |
| `netdata.base-url` | `http://100.64.0.1:19999` | Netdata parent node |
| `netdata.token` | `changeme` | Netdata bearer token |

The two base URLs shipped as `100.66.201.11`, a NetBird address that has not existed since the
Headscale migration. They are only build-time defaults — the deployed values come from
`/opt/tpe-agent/.env` — but a wrong default is what someone debugging reads first, so they have
been corrected.

Note also that `netdata.base-url` points at the control plane's Netdata, not rmt1's, even though
rmt1 is the Netdata *parent*. Both answer; `100.64.0.1` is the one Ansible renders.

In production all values come from `/opt/tpe-agent/.env` via the compose `env_file` — never edit
`application.properties` in production.

### Control panel (`~/.config/control-panel/config.properties`)

| Property | Description |
|---|---|
| `agent.url` | Full base URL of the running agent |
| `agent.api-key` | Matches `agent.api-key` on the server |

This file is created automatically on first Settings save with `0600` permissions.

---

## Troubleshooting

**GUI shows red status bar / "Connection refused"**
- Confirm the agent container is running: `ssh root@100.64.0.2 'cd /opt/tpe-agent && docker compose ps'`
- Confirm the image actually exists — `docker images tpe-agent`. An absent image with a present
  `/opt/tpe-agent/.build_hash` is how this failed silently for six weeks.
- Confirm the SSH tunnel from §2.1 is up, and that the Agent URL is `http://127.0.0.1:8083`.
  A VPN IP will not work: the agent binds loopback.
- Confirm Tailscale is connected (`tailscale status`) — it is Headscale/Tailscale, not NetBird.

**`https://tpe-agent.tpe/` returns someone else's application**
- That is the 8082/Mautic collision. Check what owns the port on the host
  (`ss -ltnp | grep 8083`) and that the vhost's `proxy_pass` matches
  `tpe_agent_host_port`. Assert on the response body, not the status code — Mautic's 302 looked
  like a pass to every code-only check.

**`/api/docker/containers` returns an empty array `[]`**
- The agent can reach the Docker socket but the host has no containers. Run `docker ps -a` on the server to confirm.

**Docker socket permission denied in agent logs**
- The container user (GID 999) must match the `docker` group GID on the host. Check with `getent group docker` on the server. If it differs, add `group_add: [<actual_gid>]` to the tpe-agent compose service.

**`mvn javafx:run` fails with "JavaFX runtime components are missing"**
- Ensure you are using a full JDK 21, not a JRE. The javafx-maven-plugin downloads the correct platform classifiers automatically.

**`jpackage` not found**
- It ships with JDK 14+. Confirm with `jpackage --version`. On Ubuntu you may need `sudo apt install openjdk-21-jdk`.
