FROM eclipse-temurin:21-jre-jammy AS runtime

WORKDIR /app

COPY target/tpe-agent-1.0.0.jar app.jar

ARG DOCKER_GID=987
RUN groupadd -g ${DOCKER_GID} docker-socket 2>/dev/null || true \
 && useradd -u 1001 -g docker-socket -s /bin/false agent \
 && chown agent:docker-socket /app/app.jar

USER agent

EXPOSE 8080

ENTRYPOINT ["java", "-jar", "app.jar"]
