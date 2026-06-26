package com.example.panel.ui;

import com.example.panel.MainApp;
import javafx.concurrent.Task;
import javafx.fxml.FXML;
import javafx.scene.control.Button;
import javafx.scene.control.TextArea;

import java.util.Map;

public class KomodoTabController {

    @FXML private Button   btnGetDeployment;
    @FXML private Button   btnDeployStack;
    @FXML private TextArea resultArea;

    @FXML
    private void onGetDeployment() {
        runAction("GetDeployment", Map.of());
    }

    @FXML
    private void onDeployStack() {
        runAction("DeployStack", Map.of());
    }

    private void runAction(String action, Map<String, Object> body) {
        setButtonsDisabled(true);
        resultArea.setText("Running " + action + "...");

        Task<String> task = new Task<>() {
            @Override
            protected String call() throws Exception {
                return MainApp.agentClient.executeKomodoAction(action, body);
            }
        };

        task.setOnSucceeded(e -> {
            resultArea.setText(task.getValue());
            setButtonsDisabled(false);
        });

        task.setOnFailed(e -> {
            Throwable ex = task.getException();
            resultArea.setText("Error: " + (ex != null ? ex.getMessage() : "unknown"));
            setButtonsDisabled(false);
        });

        Thread t = new Thread(task);
        t.setDaemon(true);
        t.start();
    }

    private void setButtonsDisabled(boolean disabled) {
        btnGetDeployment.setDisable(disabled);
        btnDeployStack.setDisable(disabled);
    }
}
