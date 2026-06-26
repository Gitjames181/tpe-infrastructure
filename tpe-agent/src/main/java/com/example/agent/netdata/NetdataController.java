package com.example.agent.netdata;

import org.springframework.web.bind.annotation.*;

@RestController
@RequestMapping("/api/netdata")
public class NetdataController {

    private final NetdataClient netdataClient;

    public NetdataController(NetdataClient netdataClient) {
        this.netdataClient = netdataClient;
    }

    /**
     * GET /api/netdata/metrics?contexts=system.cpu&after=-60
     * Query parameters are forwarded directly to Netdata /api/v3/data.
     */
    @GetMapping("/metrics")
    public String metrics(
            @RequestParam(required = false, defaultValue = "system.cpu") String contexts,
            @RequestParam(required = false, defaultValue = "-60") String after) {
        return netdataClient.fetchMetrics("contexts=" + contexts + "&after=" + after);
    }
}
