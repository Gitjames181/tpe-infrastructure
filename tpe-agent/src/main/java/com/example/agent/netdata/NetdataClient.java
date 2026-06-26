package com.example.agent.netdata;

import com.example.agent.config.AppProperties;
import org.springframework.stereotype.Component;
import org.springframework.web.client.RestClient;

@Component
public class NetdataClient {

    private final RestClient restClient;

    public NetdataClient(AppProperties props) {
        AppProperties.Netdata cfg = props.netdata();
        this.restClient = RestClient.builder()
            .baseUrl(cfg.baseUrl())
            .defaultHeader("Authorization", "Bearer " + cfg.token())
            .build();
    }

    /**
     * Fetches /api/v3/data with the given query string (e.g. "contexts=system.cpu&after=-60").
     */
    public String fetchMetrics(String queryParams) {
        String uri = "/api/v3/data" + (queryParams != null && !queryParams.isBlank()
            ? "?" + queryParams : "");
        return restClient.get()
            .uri(uri)
            .retrieve()
            .body(String.class);
    }
}
