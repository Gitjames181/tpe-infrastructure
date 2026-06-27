package com.example.panel.client;

import com.example.panel.model.ContainerDto;

import java.util.List;
import java.util.Map;

/**
 * Aggregated result of a single polling cycle.
 * Either data field may be null if that endpoint failed; the corresponding error field holds the reason.
 */
public record DashboardSnapshot(
    List<ContainerDto> containers,
    Map<String, Object> metrics,
    String containerError,
    String metricsError
) {}
