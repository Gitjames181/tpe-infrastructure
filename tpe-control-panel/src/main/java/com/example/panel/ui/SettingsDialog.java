package com.example.panel.ui;

import com.example.panel.MainApp;
import javafx.geometry.Insets;
import javafx.scene.control.*;
import javafx.scene.layout.GridPane;
import javafx.stage.Window;

import java.util.Properties;

public class SettingsDialog extends Dialog<Properties> {

    public SettingsDialog(Window owner) {
        initOwner(owner);
        setTitle("Settings");
        setHeaderText("Configure Agent Connection");

        TextField urlField    = new TextField();
        TextField apiKeyField = new TextField();

        try {
            Properties current = MainApp.configManager.load();
            urlField.setText(current.getProperty("agent.url", "http://localhost:8082"));
            apiKeyField.setText(current.getProperty("agent.api-key", ""));
        } catch (Exception ignored) {}

        GridPane grid = new GridPane();
        grid.setHgap(10);
        grid.setVgap(10);
        grid.setPadding(new Insets(20, 150, 10, 10));
        grid.add(new Label("Agent URL:"), 0, 0);
        grid.add(urlField,                1, 0);
        grid.add(new Label("API Key:"),   0, 1);
        grid.add(apiKeyField,             1, 1);
        getDialogPane().setContent(grid);

        ButtonType saveButton = new ButtonType("Save", ButtonBar.ButtonData.OK_DONE);
        getDialogPane().getButtonTypes().addAll(saveButton, ButtonType.CANCEL);

        setResultConverter(btn -> {
            if (btn == saveButton) {
                Properties p = new Properties();
                p.setProperty("agent.url",     urlField.getText().strip());
                p.setProperty("agent.api-key", apiKeyField.getText().strip());
                return p;
            }
            return null;
        });
    }
}
