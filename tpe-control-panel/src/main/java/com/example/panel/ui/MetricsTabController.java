package com.example.panel.ui;

import com.example.panel.client.DashboardSnapshot;
import javafx.fxml.FXML;
import javafx.fxml.Initializable;
import javafx.scene.control.Label;
import javafx.scene.layout.GridPane;

import java.net.URL;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.ResourceBundle;
import java.util.concurrent.atomic.AtomicInteger;

public class MetricsTabController implements Initializable {

    @FXML private GridPane metricsGrid;

    @Override
    public void initialize(URL location, ResourceBundle resources) {
        metricsGrid.getChildren().clear();
    }

    /** Called from MainController.onSucceeded — runs on the FX thread. */
    public void update(DashboardSnapshot snap) {
        if (snap == null || snap.metrics() == null) return;
        metricsGrid.getChildren().clear();

        AtomicInteger row = new AtomicInteger(0);
        flatten("", snap.metrics()).forEach((key, val) -> {
            int r = row.getAndIncrement();
            Label keyLabel = new Label(key);
            keyLabel.setStyle("-fx-font-weight: bold;");
            metricsGrid.add(keyLabel, 0, r);
            metricsGrid.add(new Label(String.valueOf(val)), 1, r);
        });
    }

    @SuppressWarnings("unchecked")
    private LinkedHashMap<String, Object> flatten(String prefix, Map<String, Object> map) {
        var result = new LinkedHashMap<String, Object>();
        map.forEach((k, v) -> {
            String fqk = prefix.isEmpty() ? k : prefix + "." + k;
            if (v instanceof Map) {
                result.putAll(flatten(fqk, (Map<String, Object>) v));
            } else {
                result.put(fqk, v);
            }
        });
        return result;
    }
}
