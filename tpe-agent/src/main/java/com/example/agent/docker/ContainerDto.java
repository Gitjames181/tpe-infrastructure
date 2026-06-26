package com.example.agent.docker;

import java.util.List;

public record ContainerDto(
    String id,
    List<String> names,
    String image,
    String status,
    String state
) {}
