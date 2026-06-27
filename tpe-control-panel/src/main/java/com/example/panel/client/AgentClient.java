package com.example.panel.client;

import com.example.panel.model.ContainerDto;
import com.fasterxml.jackson.core.type.TypeReference;
import com.fasterxml.jackson.databind.ObjectMapper;

import java.io.IOException;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.time.Duration;
import java.util.List;
import java.util.Map;

public class AgentClient {

    private final HttpClient http;
    private final ObjectMapper mapper;
    private final String baseUrl;
    private final String apiKey;

    public AgentClient(String baseUrl, String apiKey) {
        this.baseUrl = baseUrl.endsWith("/") ? baseUrl.substring(0, baseUrl.length() - 1) : baseUrl;
        this.apiKey  = apiKey;
        this.mapper  = new ObjectMapper();
        this.http = HttpClient.newBuilder()
            .version(HttpClient.Version.HTTP_2)
            .connectTimeout(Duration.ofSeconds(5))
            .build();
    }

    public List<ContainerDto> listContainers() throws IOException, InterruptedException {
        HttpResponse<String> resp = http.send(
            base("/api/docker/containers").GET().build(),
            HttpResponse.BodyHandlers.ofString());
        checkStatus(resp);
        return mapper.readValue(resp.body(), new TypeReference<>() {});
    }

    public String executeKomodoAction(String action, Map<String, Object> body)
            throws IOException, InterruptedException {
        String json = mapper.writeValueAsString(body);
        HttpResponse<String> resp = http.send(
            base("/api/komodo/execute/" + action)
                .header("Content-Type", "application/json")
                .POST(HttpRequest.BodyPublishers.ofString(json))
                .build(),
            HttpResponse.BodyHandlers.ofString());
        checkStatus(resp);
        return resp.body();
    }

    @SuppressWarnings("unchecked")
    public Map<String, Object> fetchMetrics() throws IOException, InterruptedException {
        HttpResponse<String> resp = http.send(
            base("/api/netdata/metrics").GET().build(),
            HttpResponse.BodyHandlers.ofString());
        checkStatus(resp);
        return mapper.readValue(resp.body(), new TypeReference<>() {});
    }

    /**
     * Fetches containers and metrics in one call for the ScheduledService poller.
     * Partial failures return a snapshot with the error field set so the UI can surface the reason.
     */
    public DashboardSnapshot fetchSnapshot() {
        List<ContainerDto> containers = null; String containerError = null;
        Map<String, Object> metrics   = null; String metricsError   = null;
        try { containers = listContainers(); } catch (Exception e) { containerError = e.getMessage(); }
        try { metrics    = fetchMetrics();   } catch (Exception e) { metricsError   = e.getMessage(); }
        return new DashboardSnapshot(containers, metrics, containerError, metricsError);
    }

    /**
     * Returns a new AgentClient with updated credentials (called after settings save).
     */
    public AgentClient withCredentials(String newUrl, String newApiKey) {
        return new AgentClient(newUrl, newApiKey);
    }

    private HttpRequest.Builder base(String path) {
        return HttpRequest.newBuilder()
            .uri(URI.create(baseUrl + path))
            .header("X-API-Key", apiKey)
            .header("Accept", "application/json")
            .timeout(Duration.ofSeconds(10));
    }

    private void checkStatus(HttpResponse<String> resp) throws IOException {
        if (resp.statusCode() < 200 || resp.statusCode() >= 300) {
            throw new IOException("HTTP " + resp.statusCode() + ": " + resp.body());
        }
    }
}
