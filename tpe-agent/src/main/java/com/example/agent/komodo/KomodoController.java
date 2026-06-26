package com.example.agent.komodo;

import org.springframework.web.bind.annotation.*;

import java.util.Map;

@RestController
@RequestMapping("/api/komodo")
public class KomodoController {

    private final KomodoClient komodoClient;

    public KomodoController(KomodoClient komodoClient) {
        this.komodoClient = komodoClient;
    }

    @PostMapping("/execute/{action}")
    public String execute(@PathVariable String action,
                          @RequestBody(required = false) Map<String, Object> body) {
        return komodoClient.execute(action, body != null ? body : Map.of());
    }

    @PostMapping("/read/{requestName}")
    public String read(@PathVariable String requestName,
                       @RequestBody(required = false) Map<String, Object> body) {
        return komodoClient.read(requestName, body != null ? body : Map.of());
    }
}
