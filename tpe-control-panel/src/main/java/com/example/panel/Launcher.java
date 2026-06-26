package com.example.panel;

/**
 * Separate entry point that does not extend Application.
 * This avoids the "JavaFX runtime components are missing" error when the
 * fat-jar manifest points to a class that the JVM can inspect before the
 * JavaFX module is initialized.
 */
public class Launcher {
    public static void main(String[] args) {
        MainApp.main(args);
    }
}
