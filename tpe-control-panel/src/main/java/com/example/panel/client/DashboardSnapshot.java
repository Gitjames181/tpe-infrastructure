package com.example.panel.client;

import com.example.panel.model.ContainerDto;

import java.util.List;
import java.util.Map;

/**
 * Aggregated result of a single polling cycle.
 * Either field may be null if that endpoint failed — the UI shows partial data rather than nothing.
 */
public record DashboardSnapshot(
    List<ContainerDto> containers,
    Map<String, Object> metrics
) {}
