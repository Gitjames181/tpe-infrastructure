package com.example.agent.docker;

import com.github.dockerjava.api.DockerClient;
import com.github.dockerjava.api.model.Container;
import org.springframework.stereotype.Service;

import java.util.Arrays;
import java.util.List;

@Service
public class DockerService {

    private final DockerClient docker;

    public DockerService(DockerClient docker) {
        this.docker = docker;
    }

    public List<ContainerDto> listContainers() {
        List<Container> containers = docker.listContainersCmd()
            .withShowAll(true)
            .exec();

        return containers.stream()
            .map(c -> new ContainerDto(
                c.getId(),
                c.getNames() != null ? Arrays.asList(c.getNames()) : List.of(),
                c.getImage(),
                c.getStatus(),
                c.getState()))
            .toList();
    }
}
