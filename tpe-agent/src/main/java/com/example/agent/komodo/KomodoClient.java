package com.example.agent.komodo;

import com.example.agent.config.AppProperties;
import org.springframework.stereotype.Component;
import org.springframework.web.client.RestClient;

import java.util.Map;

@Component
public class KomodoClient {

    private final RestClient restClient;

    public KomodoClient(AppProperties props) {
        AppProperties.Komodo cfg = props.komodo();
        this.restClient = RestClient.builder()
            .baseUrl(cfg.baseUrl())
            .defaultHeader("X-Api-Key", cfg.apiKey())
            .defaultHeader("X-Api-Secret", cfg.apiSecret())
            .defaultHeader("Content-Type", "application/json")
            .build();
    }

    /**
     * Calls POST {baseUrl}/execute/{action} forwarding the supplied body to Komodo.
     */
    public String execute(String action, Map<String, Object> body) {
        return restClient.post()
            .uri("/execute/{action}", action)
            .body(body)
            .retrieve()
            .body(String.class);
    }

    /**
     * Calls POST {baseUrl}/read/{requestName} for read-only Komodo queries.
     */
    public String read(String requestName, Map<String, Object> body) {
        return restClient.post()
            .uri("/read/{requestName}", requestName)
            .body(body)
            .retrieve()
            .body(String.class);
    }
}
