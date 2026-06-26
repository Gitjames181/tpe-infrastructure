package com.example.panel;

import atlantafx.base.theme.PrimerDark;
import com.example.panel.client.AgentClient;
import com.example.panel.config.ConfigManager;
import javafx.application.Application;
import javafx.fxml.FXMLLoader;
import javafx.scene.Scene;
import javafx.stage.Stage;

import java.util.Properties;

public class MainApp extends Application {

    // Shared singletons — accessible by controllers via static reference
    public static AgentClient agentClient;
    public static ConfigManager configManager;

    @Override
    public void start(Stage primaryStage) throws Exception {
        configManager = new ConfigManager();
        Properties cfg = configManager.load();

        String agentUrl = cfg.getProperty("agent.url", "http://localhost:8082");
        String apiKey   = cfg.getProperty("agent.api-key", "");
        agentClient = new AgentClient(agentUrl, apiKey);

        Application.setUserAgentStylesheet(new PrimerDark().getUserAgentStylesheet());

        FXMLLoader loader = new FXMLLoader(
            getClass().getResource("/com/example/panel/main.fxml"));
        Scene scene = new Scene(loader.load(), 1100, 700);
        primaryStage.setTitle("TPE Control Panel");
        primaryStage.setScene(scene);
        primaryStage.show();
    }

    public static void main(String[] args) {
        launch(args);
    }
}
