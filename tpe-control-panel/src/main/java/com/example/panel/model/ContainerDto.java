package com.example.panel.model;

import com.fasterxml.jackson.annotation.JsonIgnoreProperties;

import java.util.List;

@JsonIgnoreProperties(ignoreUnknown = true)
public record ContainerDto(
    String id,
    List<String> names,
    String image,
    String status,
    String state
) {}
