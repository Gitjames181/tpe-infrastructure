FROM eclipse-temurin:21-jre-jammy AS runtime

WORKDIR /app

COPY target/tpe-agent-1.0.0.jar app.jar

# GID 999 matches the docker group on most Debian/Ubuntu hosts so the
# unix socket mount is accessible without running as root.
RUN groupadd -g 999 docker-socket 2>/dev/null || true \
 && useradd -u 1001 -g docker-socket -s /bin/false agent \
 && chown agent:docker-socket /app/app.jar

USER agent

EXPOSE 8080

ENTRYPOINT ["java", "-jar", "app.jar"]
