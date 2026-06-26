# tpe-control-panel

JavaFX 21 desktop GUI for operating the TPE infrastructure from your laptop. Connects to `tpe-agent` over the internet (or VPN) — no direct access to servers required.

## Build

Requires JDK 21.

```bash
cd tpe-control-panel
mvn clean package
# → target/tpe-control-panel-1.0.0.jar  (fat jar, all deps bundled)
```

## Run

```bash
java -jar target/tpe-control-panel-1.0.0.jar
```

The `Launcher` class is the entry point (wraps `MainApp` to avoid JavaFX module issues on some JVMs).

## First-Time Setup

1. Click the gear icon (Settings) in the top-right corner
2. Enter:
   - **Agent URL**: `http://<tpe-px1-rmt1-public-ip>:8082`
   - **API Key**: value of `vault_agent_api_key` from the vault
3. Click Save — settings persist to `~/.tpe-control-panel/config.json`

## Features

- **Docker tab** — list containers, start/stop with one click, real-time status polling (5s)
- **Komodo tab** — view Komodo deployments and trigger reconcile
- **Metrics tab** — live Netdata charts streamed from tpe-px1-rmt1 (parent node)
- **Status bar** — agent connectivity indicator, last poll timestamp

For full usage documentation see [`CONTROL_PANEL.md`](../CONTROL_PANEL.md) at the repo root.

## Project Structure

```
tpe-control-panel/
├── pom.xml
└── src/main/java/com/example/panel/
    ├── Launcher.java                   # Entry point (avoids JavaFX module clash)
    ├── MainApp.java                    # Application + primary stage setup
    ├── client/
    │   ├── AgentClient.java            # HTTP client for tpe-agent API
    │   └── DashboardSnapshot.java      # Polling result DTO
    ├── config/
    │   └── ConfigManager.java          # ~/.tpe-control-panel/config.json r/w
    ├── model/
    │   └── ContainerDto.java
    └── ui/
        ├── MainController.java         # Root controller, tab host
        ├── DockerTabController.java    # Container list + actions
        ├── KomodoTabController.java    # Komodo deployments view
        ├── MetricsTabController.java   # Netdata charts
        ├── SettingsDialog.java         # Agent URL + API key dialog
        └── StatusBar.java              # Connection status indicator
```
