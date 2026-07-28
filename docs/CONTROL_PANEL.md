# TPE Control Panel — User Guide

Two standalone Maven projects that together give you a desktop operator interface for the TPE stack.

```
tpe-agent/           ← Spring Boot proxy running on the server (Docker container)
tpe-control-panel/   ← JavaFX 21 desktop GUI running on your local machine
```

Neither project has any dependency on the rest of this repo and can be copied out and used independently.

---

## Prerequisites

| Requirement | Where needed |
|---|---|
| Java 21 JDK | Both projects (build + run) |
| Maven 3.9+ | Both projects (build) |
| Docker | Server only (to run the agent) |
| NetBird VPN connected | Desktop GUI (to reach the agent) |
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

After Komodo deploys the control stack, the agent starts automatically on **port 8082**.

After the Komodo UI is available, create a real API keypair and update the vault:

```bash
SOPS_AGE_KEY_FILE=~/.age/tpe.key sops ansible/vars/vault.yml
# update vault_komodo_api_key and vault_komodo_api_secret

cd ansible
ansible-playbook playbooks/tpe-px1-rmt1.yml
# re-deploys the .env — then in Komodo, restart the tpe-agent service
```

---

## Part 2 — Manual deployment (skip if using Ansible)

The agent runs on **tpe-px1-rmt1** alongside the rest of the control stack.

### 1.1 Build the fat jar and Docker image

```bash
cd tpe-agent
mvn clean package -DskipTests
docker build -t tpe-agent:1.0.0 .
```

### 1.2 Push the image to the server

```bash
docker save tpe-agent:1.0.0 | ssh james@100.126.51.211 'docker load'
```

Or build directly on the server if you have the repo cloned there.

### 1.3 Configure secrets

Add these variables to `stacks/control/.env` (or the Ansible vault at `ansible/vars/vault.yml`):

```env
AGENT_API_KEY=<generate a strong random key, e.g. openssl rand -hex 32>
KOMODO_BASE_URL=http://100.66.201.11:9120
KOMODO_API_KEY=<your Komodo API key>
KOMODO_API_SECRET=<your Komodo API secret>
NETDATA_BASE_URL=http://100.66.201.11:19999
NETDATA_TOKEN=<your Netdata bearer token>
```

### 1.4 Start the agent

The agent service is already defined in `stacks/control/compose.yml`. Start it alongside the rest of the control stack:

```bash
# On tpe-px1-rmt1, from the stacks/control directory
docker compose up -d tpe-agent

# Verify it is healthy
docker compose ps tpe-agent
curl http://localhost:8082/actuator/health
# Expected: {"status":"UP"}
```

The agent binds to **port 8082** on the VPN interface (`${HOST_IP}`). Port 8080 is taken by Airflow.

### 1.5 Test authentication from the server

```bash
# Should return 403
curl -i http://localhost:8082/api/docker/containers

# Should return JSON array of containers
curl -H "X-API-Key: <your AGENT_API_KEY>" http://localhost:8082/api/docker/containers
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
| Agent URL | `http://100.126.51.211:8082` (tpe-px1-rmt1 VPN IP) |
| API Key | the `AGENT_API_KEY` value you set in step 1.3 |

Click **Save**. The Docker tab should populate within 5 seconds and the status bar circle turns green.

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

```bash
cd tpe-agent
mvn clean package -DskipTests
docker build -t tpe-agent:1.0.0 .
docker save tpe-agent:1.0.0 | ssh james@100.126.51.211 'docker load'

# On tpe-px1-rmt1
docker compose up -d --force-recreate tpe-agent
```

---

## Part 5 — Verification sweep

Run this from any machine that can reach the agent (VPN connected):

```bash
AGENT_URL=http://100.126.51.211:8082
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
| `komodo.base-url` | `http://100.66.201.11:9120` | Komodo Core base URL |
| `komodo.api-key` | `changeme` | Komodo API key |
| `komodo.api-secret` | `changeme` | Komodo API secret |
| `netdata.base-url` | `http://100.66.201.11:19999` | Netdata parent node |
| `netdata.token` | `changeme` | Netdata bearer token |

In production all values are injected via `SPRING_APPLICATION_JSON` in the compose service — never edit `application.properties` in production.

### Control panel (`~/.config/control-panel/config.properties`)

| Property | Description |
|---|---|
| `agent.url` | Full base URL of the running agent |
| `agent.api-key` | Matches `agent.api-key` on the server |

This file is created automatically on first Settings save with `0600` permissions.

---

## Troubleshooting

**GUI shows red status bar / "Connection refused"**
- Confirm the agent container is running: `docker compose ps tpe-agent`
- Confirm you are connected to the NetBird VPN
- Check the Agent URL in Settings matches the VPN IP and port 8082

**`/api/docker/containers` returns an empty array `[]`**
- The agent can reach the Docker socket but the host has no containers. Run `docker ps -a` on the server to confirm.

**Docker socket permission denied in agent logs**
- The container user (GID 999) must match the `docker` group GID on the host. Check with `getent group docker` on the server. If it differs, add `group_add: [<actual_gid>]` to the tpe-agent compose service.

**`mvn javafx:run` fails with "JavaFX runtime components are missing"**
- Ensure you are using a full JDK 21, not a JRE. The javafx-maven-plugin downloads the correct platform classifiers automatically.

**`jpackage` not found**
- It ships with JDK 14+. Confirm with `jpackage --version`. On Ubuntu you may need `sudo apt install openjdk-21-jdk`.
