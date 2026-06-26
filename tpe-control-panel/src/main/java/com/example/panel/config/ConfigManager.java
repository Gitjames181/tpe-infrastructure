package com.example.panel.config;

import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.attribute.PosixFilePermissions;
import java.util.Properties;

/**
 * Loads and saves ~/.config/control-panel/config.properties.
 * The file is written with 0600 permissions so only the owning user can read the API key.
 */
public class ConfigManager {

    private static final Path CONFIG_DIR = Path.of(
        System.getProperty("user.home"), ".config", "control-panel");
    private static final Path CONFIG_FILE = CONFIG_DIR.resolve("config.properties");

    public Properties load() throws IOException {
        Properties props = new Properties();
        if (Files.exists(CONFIG_FILE)) {
            try (InputStream in = Files.newInputStream(CONFIG_FILE)) {
                props.load(in);
            }
        }
        return props;
    }

    public void save(Properties props) throws IOException {
        Files.createDirectories(CONFIG_DIR);
        try (OutputStream out = Files.newOutputStream(CONFIG_FILE)) {
            props.store(out, "TPE Control Panel configuration");
        }
        Files.setPosixFilePermissions(
            CONFIG_FILE,
            PosixFilePermissions.fromString("rw-------"));
    }
}
