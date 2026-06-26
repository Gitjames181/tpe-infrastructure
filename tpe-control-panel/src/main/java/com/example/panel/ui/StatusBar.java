package com.example.panel.ui;

import javafx.geometry.Insets;
import javafx.scene.control.Label;
import javafx.scene.layout.HBox;
import javafx.scene.paint.Color;
import javafx.scene.shape.Circle;

/**
 * Status indicator shown at the bottom of the main window.
 * Green = connected, Red = error, Grey = idle.
 */
public class StatusBar extends HBox {

    private final Circle indicator = new Circle(6);
    private final Label  label     = new Label("Idle");

    public StatusBar() {
        super(8);
        setPadding(new Insets(4, 10, 4, 10));
        getChildren().addAll(indicator, label);
        setIdle();
    }

    public void setConnected(String message) {
        indicator.setFill(Color.web("#2ea043"));
        label.setText(message);
    }

    public void setError(String message) {
        indicator.setFill(Color.web("#f85149"));
        label.setText(message);
    }

    public void setIdle() {
        indicator.setFill(Color.web("#6e7681"));
        label.setText("Idle");
    }
}
