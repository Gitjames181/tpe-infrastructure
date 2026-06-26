# tpe-agent

Spring Boot 3.3.5 API proxy running on `tpe-px1-rmt1:8082`. Built on-server by Ansible, containerised via Docker, managed by Komodo.

## What it does

Acts as an authenticated gateway between the JavaFX control panel and the backend services on the cluster. The control panel never speaks directly to Docker, Komodo, or Netdata — it goes through this agent.

```
Control Panel → tpe-agent:8082 → Docker Engine (unix socket)
                               → Komodo Core (VPN)
                               → Netdata (VPN)
```

## Authentication

Every request must include:
```
X-API-Key: <api-key>
```

The key is compared using `MessageDigest.isEqual` (constant-time, no timing side-channel). Requests without a valid key return `401`. The agent API key is set via `vault_agent_api_key` in the vault.

## Endpoints

| Path | Proxies to |
|------|-----------|
| `GET /docker/containers` | Docker Engine — list containers |
| `POST /docker/containers/{id}/start` | Docker Engine — start container |
| `POST /docker/containers/{id}/stop` | Docker Engine — stop container |
| `GET /komodo/**` | Komodo Core REST API |
| `GET /netdata/**` | Netdata API |
| `GET /actuator/health` | Spring Boot health (no auth required) |

## Build

```bash
cd tpe-agent
mvn clean package -DskipTests
# → target/tpe-agent-1.0.0.jar
```

## Docker

```bash
docker build -t tpe-agent:1.0.0 .
```

The Ansible `tpe_agent` role handles this automatically on tpe-px1-rmt1. The container is then managed by Komodo via `stacks/control/compose.yml`.

## Configuration

`src/main/resources/application.properties` — defaults only. Override via environment variables in the Komodo control stack `.env`:

| Property | Env override | Description |
|----------|--------------|-------------|
| `agent.api-key` | `AGENT_API_KEY` | API key for authentication |
| `komodo.base-url` | `KOMODO_BASE_URL` | Komodo Core URL (VPN address) |
| `komodo.api-key` | `KOMODO_API_KEY` | Komodo API key |
| `komodo.api-secret` | `KOMODO_API_SECRET` | Komodo API secret |
| `netdata.base-url` | `NETDATA_BASE_URL` | Netdata parent node URL (VPN) |
| `netdata.token` | `NETDATA_TOKEN` | Netdata auth token |
| `server.port` | `SERVER_PORT` | Default 8080; container maps to 8082 |

## Project Structure

```
tpe-agent/
├── Dockerfile
├── pom.xml
└── src/main/java/com/example/agent/
    ├── AgentApplication.java       # Spring Boot entry point
    ├── config/
    │   ├── AppProperties.java      # Typed config binding
    │   ├── DockerConfig.java       # Docker client bean
    │   └── SecurityConfig.java     # Filter chain — API key gate
    ├── docker/
    │   ├── DockerController.java   # /docker/** endpoints
    │   ├── DockerService.java      # Docker java client wrapper
    │   └── ContainerDto.java
    ├── komodo/
    │   ├── KomodoClient.java       # HTTP client for Komodo
    │   └── KomodoController.java   # /komodo/** passthrough
    ├── netdata/
    │   ├── NetdataClient.java      # HTTP client for Netdata
    │   └── NetdataController.java  # /netdata/** passthrough
    └── security/
        └── ApiKeyAuthFilter.java   # X-API-Key header validation
```
