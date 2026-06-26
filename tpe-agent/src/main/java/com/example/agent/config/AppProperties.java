package com.example.agent.config;

import org.springframework.boot.context.properties.ConfigurationProperties;
import org.springframework.boot.context.properties.bind.Name;

@ConfigurationProperties
public record AppProperties(
    Agent agent,
    Komodo komodo,
    Netdata netdata
) {
    public record Agent(@Name("api-key") String apiKey) {}
    public record Komodo(
        @Name("base-url") String baseUrl,
        @Name("api-key") String apiKey,
        @Name("api-secret") String apiSecret
    ) {}
    public record Netdata(
        @Name("base-url") String baseUrl,
        String token
    ) {}
}
