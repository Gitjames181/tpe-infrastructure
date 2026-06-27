package com.example.panel.ui;

import com.example.panel.MainApp;
import com.example.panel.client.DashboardSnapshot;
import javafx.concurrent.ScheduledService;
import javafx.concurrent.Task;
import javafx.fxml.FXML;
import javafx.fxml.Initializable;
import javafx.scene.layout.BorderPane;
import javafx.scene.layout.VBox;
import javafx.util.Duration;

import java.net.URL;
import java.time.LocalTime;
import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.List;
import java.util.ResourceBundle;

public class MainController implements Initializable {

    @FXML private BorderPane rootPane;
    @FXML private VBox       statusBarContainer;

    @FXML private DockerTabController  dockerTabController;
    @FXML private MetricsTabController metricsTabController;

    private StatusBar statusBar;
    private ScheduledService<DashboardSnapshot> poller;

    @Override
    public void initialize(URL location, ResourceBundle resources) {
        statusBar = new StatusBar();
        statusBarContainer.getChildren().add(statusBar);

        poller = new ScheduledService<>() {
            @Override
            protected Task<DashboardSnapshot> createTask() {
                return new Task<>() {
                    @Override
                    protected DashboardSnapshot call() {
                        return MainApp.agentClient.fetchSnapshot();
                    }
                };
            }
        };

        poller.setPeriod(Duration.seconds(5));
        poller.setRestartOnFailure(true);

        poller.setOnSucceeded(e -> {
            DashboardSnapshot snap = poller.getValue();
            if (dockerTabController  != null) dockerTabController.update(snap);
            if (metricsTabController != null) metricsTabController.update(snap);

            List<String> errors = new ArrayList<>();
            if (snap.containerError() != null) errors.add("containers: " + snap.containerError());
            if (snap.metricsError()   != null) errors.add("metrics: "    + snap.metricsError());

            String timestamp = "Updated " + LocalTime.now().truncatedTo(ChronoUnit.SECONDS);
            if (errors.isEmpty()) {
                statusBar.setConnected(timestamp);
            } else {
                statusBar.setError(timestamp + " — " + String.join("; ", errors));
            }
        });

        poller.setOnFailed(e -> {
            Throwable ex = poller.getException();
            statusBar.setError(ex != null ? ex.getMessage() : "Poll failed");
        });

        poller.start();

        if (dockerTabController != null) {
            dockerTabController.setRefreshCallback(() -> poller.restart());
        }
    }

    @FXML
    private void openSettings() {
        new SettingsDialog(rootPane.getScene().getWindow())
            .showAndWait()
            .ifPresent(props -> {
                MainApp.agentClient = MainApp.agentClient.withCredentials(
                    props.getProperty("agent.url"),
                    props.getProperty("agent.api-key"));
                try {
                    MainApp.configManager.save(props);
                } catch (Exception ex) {
                    statusBar.setError("Save failed: " + ex.getMessage());
                }
            });
    }
}
