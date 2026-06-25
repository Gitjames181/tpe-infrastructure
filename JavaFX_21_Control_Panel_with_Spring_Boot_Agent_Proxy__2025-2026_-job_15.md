•  org.openjfx:javafx-maven-plugin
java.net.http.HttpClient Task ScheduledService
•
OncePerRequestFilter
X-API-Key
|         | X-Api-Key    | X-Api-Secret | /read|/write|/ |
| ------- | ------------ | ------------ | -------------- |
| execute | /api/v3/data |              |                |
/var/run/docker.sock
| •   |     |     | .deb |
| --- | --- | --- | ---- |
0600
java.net.http.HttpClient
sendAsync CompletableFuture<HttpResponse<T>>
RestClient
| javafx.concurrent.Task | Service   | ScheduledService |     |
| ---------------------- | --------- | ---------------- | --- |
|                        | succeeded | failed           |     |
/api/**
WebSecurityConfigurerAdapter SecurityFilterChain
| addFilterBefore(...) |     | X-API-Key |     |
| -------------------- | --- | --------- | --- |
unix:///var/run/docker.sock
.deb
com.zenjava

org.openjfx
<properties>
<maven.compiler.release>21</maven.compiler.release>
<javafx.version>21.0.5</javafx.version>
<project.build.sourceEncoding>UTF-8</project.build.sourceEncoding>
</properties>
<dependencies>
<dependency>
<groupId>org.openjfx</groupId>
<artifactId>javafx-controls</artifactId>
<version>${javafx.version}</version>
</dependency>
<dependency>
<groupId>org.openjfx</groupId>
<artifactId>javafx-fxml</artifactId>
<version>${javafx.version}</version>
</dependency>
<!-- dark theme -->
<dependency>
<groupId>io.github.mkpaz</groupId>
<artifactId>atlantafx-base</artifactId>
<version>2.1.0</version>
</dependency>
<!-- JSON: Jackson (no Spring needed) -->
<dependency>
<groupId>com.fasterxml.jackson.core</groupId>
<artifactId>jackson-databind</artifactId>
<version>2.18.2</version>
</dependency>
</dependencies>
javafx-controls javafx-base javafx-graphics
javafx-fxml <classifier>
<classifier> linux win mac mac-aarch64

<plugin>
<groupId>org.openjfx</groupId>
<artifactId>javafx-maven-plugin</artifactId>
<version>0.0.8</version>
<configuration>
<mainClass>com.example.panel/com.example.panel.Launcher</mainClass>
</configuration>
</plugin>
|            | mvn javafx:run |              |     | --module-path | --add-modules |
| ---------- | -------------- | ------------ | --- | ------------- | ------------- |
| -classpath |                | javafx:jlink |     |               |               |
Error: JavaFX runtime
components are missing NoClassDefFoundError: javafx/application/Application
Application Application
|     | main() | Application.launch(App.class, args) |     |     |     |
| --- | ------ | ----------------------------------- | --- | --- | --- |
--add-modules
javafx.controls,javafx.fxml
| javafx.concurrent |     | Task Service | ScheduledService |     |     |
| ----------------- | --- | ------------ | ---------------- | --- | --- |
value onSucceeded

| public class | AgentClient             | {   |     |                         |     |
| ------------ | ----------------------- | --- | --- | ----------------------- | --- |
| private      | final HttpClient http = |     |     | HttpClient.newBuilder() |     |
.version(HttpClient.Version.HTTP_2)
.connectTimeout(Duration.ofSeconds(5))
.build();
| private | final ObjectMapper mapper = |     |     | new ObjectMapper(); |     |
| ------- | --------------------------- | --- | --- | ------------------- | --- |
| private | final String baseUrl;       |     |     |                     |     |
| private | final String apiKey;        |     |     |                     |     |
| public  | AgentClient(String baseUrl, |     |     | String apiKey)      | {   |
this.baseUrl = baseUrl;
this.apiKey = apiKey;
}
public List<ContainerDto> listContainers() throws IOException, InterruptedException
| HttpRequest req = |                           | HttpRequest.newBuilder() |     |                            |     |
| ----------------- | ------------------------- | ------------------------ | --- | -------------------------- | --- |
|                   | .uri(URI.create(baseUrl + |                          |     | "/api/docker/containers")) |     |
.header("X-API-Key", apiKey)
|     | .header("Accept", |     | "application/json") |     |     |
| --- | ----------------- | --- | ------------------- | --- | --- |
.GET().build();
HttpResponse<String> resp = http.send(req, HttpResponse.BodyHandlers.ofString
| if  | (resp.statusCode() |                     | != 200) |                       |     |
| --- | ------------------ | ------------------- | ------- | --------------------- | --- |
|     | throw new          | IOException("HTTP " |         | + resp.statusCode()); |     |
return mapper.readValue(resp.body(), new TypeReference<>() {});
}
}
Task
| Task<List<ContainerDto>> task = |     |     | new | Task<>() { |     |
| ------------------------------- | --- | --- | --- | ---------- | --- |
@Override protected List<ContainerDto> call() throws Exception {
| return client.listContainers(); |     |     |     | // background thread |     |
| ------------------------------- | --- | --- | --- | -------------------- | --- |
}
};
task.setOnSucceeded(e -> tableView.getItems().setAll(task.getValue())); // FX thread
| task.setOnFailed(e -> |                   | showError(task.getException())); |     |     |     |
| --------------------- | ----------------- | -------------------------------- | --- | --- | --- |
| Thread t =            | new Thread(task); |                                  |     |     |     |
t.setDaemon(true); // so it won't keep the JVM alive after window close
t.start();

HttpClient.send
sendAsync
sendAsync().thenApply(...)
Platform.runLater sendAsync
CompletableFuture.allOf HttpClient
X-API-Key
~/.config/
control-panel/config.properties
Path dir = Path.of(System.getProperty("user.home"), ".config", "control-panel");
Files.createDirectories(dir);
Path cfg = dir.resolve("config.properties");
// ... write properties ...
Files.setPosixFilePermissions(cfg, PosixFilePermissions.fromString("rw-------")); // 0600
•
•
0600
•
pom.xml

<parent>
<groupId>org.springframework.boot</groupId>
<artifactId>spring-boot-starter-parent</artifactId>
<version>3.5.15</version>
</parent>
<dependencies>
<dependency>
<groupId>org.springframework.boot</groupId>
<artifactId>spring-boot-starter-web</artifactId>
</dependency>
<dependency>
<groupId>org.springframework.boot</groupId>
<artifactId>spring-boot-starter-security</artifactId>
</dependency>
<dependency>
<groupId>com.github.docker-java</groupId>
<artifactId>docker-java-core</artifactId>
<version>3.5.3</version>
</dependency>
<dependency>
<groupId>com.github.docker-java</groupId>
<artifactId>docker-java-transport-zerodep</artifactId>
<version>3.5.3</version>
</dependency>
</dependencies>
@RestController
•
DockerService
•
KomodoClient RestClient
•
NetdataClient
GET /api/docker/containers POST /api/komodo/execute/
{action} GET /api/netdata/metrics

| core.config.toml |                           | port = 9120 | POST | /auth       | /   |
| ---------------- | ------------------------- | ----------- | ---- | ----------- | --- |
| user /read       | /write                    | /execute    |      | POST /read/ |     |
| GetDeployment    | POST /execute/DeployStack |             |      |             |     |
X-Api-Key X-Api-Secret
Authorization
| komodo_client |     | KomodoClient.new(url, key, secret) |     |     |     |
| ------------- | --- | ---------------------------------- | --- | --- | --- |
POST https://komodo.example.com/execute/DeployStack
X-Api-Key: <key>
X-Api-Secret: <secret>
Content-Type: application/json
{ "stack": "my-stack" }
GET
| /api/v3/data |     |     |     | /api/v1/data | /   |
| ------------ | --- | --- | --- | ------------ | --- |
api/v1/charts /api/v3/
bearer_protection Authorization: Bearer <token>
Authorization: Bearer

| public | class   | ApiKeyAuthFilter |                     |                 | extends |     | OncePerRequestFilter | {   |     |
| ------ | ------- | ---------------- | ------------------- | --------------- | ------- | --- | -------------------- | --- | --- |
|        | private | static           | final               | String HEADER = |         |     | "X-API-Key";         |     |     |
|        | private | final            | String expectedKey; |                 |         |     |                      |     |     |
public ApiKeyAuthFilter(String expectedKey) { this.expectedKey = expectedKey;
@Override
protected void doFilterInternal(HttpServletRequest req, HttpServletResponse res
|     |     |     |     |     |     | FilterChain chain) |     | throws ServletException, | IOException |
| --- | --- | --- | --- | --- | --- | ------------------ | --- | ------------------------ | ----------- |
String key = req.getHeader(HEADER);
|     | if  | (key != | null | &&  | MessageDigest.isEqual( |     |     |     |     |
| --- | --- | ------- | ---- | --- | ---------------------- | --- | --- | --- | --- |
                key.getBytes(StandardCharsets.UTF_8),
                expectedKey.getBytes(StandardCharsets.UTF_8))) {
|     |     | var auth = |     | new | UsernamePasswordAuthenticationToken( |     |     |     |     |
| --- | --- | ---------- | --- | --- | ------------------------------------ | --- | --- | --- | --- |
"api-client", null, List.of(new SimpleGrantedAuthority("ROLE_CLIENT"
SecurityContextHolder.getContext().setAuthentication(auth);
}
        chain.doFilter(req, res);
}
}
@Configuration
@EnableWebSecurity
| public | class                      | SecurityConfig |     |     | {       |     |                |     |     |
| ------ | -------------------------- | -------------- | --- | --- | ------- | --- | -------------- | --- | --- |
|        | @Value("${agent.api-key}") |                |     |     | private |     | String apiKey; |     |     |
@Bean
SecurityFilterChain filterChain(HttpSecurity http) throws Exception {
        http.csrf(AbstractHttpConfigurer::disable)
.sessionManagement(s -> s.sessionCreationPolicy(SessionCreationPolicy.STATELESS
.authorizeHttpRequests(a -> a
.requestMatchers("/actuator/health").permitAll()
.anyRequest().authenticated())
|     |     | .addFilterBefore(new |     |     |     | ApiKeyAuthFilter(apiKey), |     |     |     |
| --- | --- | -------------------- | --- | --- | --- | ------------------------- | --- | --- | --- |
UsernamePasswordAuthenticationFilter.class);
return http.build();
}
}
UsernamePasswordAuthenticationFilter
MessageDigest.isEqual
AnonymousAuthenticationFilter

zerodep
DockerClientConfig config = DefaultDockerClientConfig.createDefaultConfigBuilder()
.withDockerHost("unix:///var/run/docker.sock")
.build();
DockerHttpClient httpClient = new ZerodepDockerHttpClient.Builder()
.dockerHost(config.getDockerHost())
.sslConfig(config.getSSLConfig())
.maxConnections(100)
.connectionTimeout(Duration.ofSeconds(30))
.responseTimeout(Duration.ofSeconds(45))
.build();
DockerClient docker = DockerClientImpl.getInstance(config, httpClient);
List<Container> containers = docker.listContainersCmd().withShowAll(true).exec();
zerodep
unix:// localhost:2375 Connect to unix://
localhost:2375 ... Connection refused
HTTPCLIENT-2348
zerodep
unix://
services:
agent:
image: my/control-panel-agent:latest
ports: ["8080:8080"]
environment:
- AGENT_API_KEY=${AGENT_API_KEY}
volumes:
- /var/run/docker.sock:/var/run/docker.sock
/var/run/docker.sock

•
BorderPane
TabPane
•
io.github.mkpaz:atlantafx-base:2.1.0
Application.setUserAgentStylesheet(new
PrimerDark().getUserAgentStylesheet());
@media (prefers-color-scheme:
dark)
•
|     |     | Circle | Label |     |     |
| --- | --- | ------ | ----- | --- | --- |
circle.setFill(Color.web("#2ea043"))
•
•
| ScheduledService<T> |        |                                | Service |     |     |
| ------------------- | ------ | ------------------------------ | ------- | --- | --- |
|                     | period | setPeriod(Duration.seconds(5)) |         |     |     |
•
| Timeline |     | KeyFrame |     |     |     |
| -------- | --- | -------- | --- | --- | --- |
ScheduledService<DashboardSnapshot> poller = new ScheduledService<>() {
| @Override | protected    | Task<DashboardSnapshot> |     | createTask() | {   |
| --------- | ------------ | ----------------------- | --- | ------------ | --- |
| return    | new Task<>() | {                       |     |              |     |
@Override protected DashboardSnapshot call() throws Exception {
return client.fetchSnapshot();
}
};
}
};
poller.setPeriod(Duration.seconds(5));
poller.setRestartOnFailure(true);
poller.setOnSucceeded(e -> updateDashboard(poller.getValue()));
poller.start();
| jdk.incubator.jpackage |          | jdk.jpackage |          |     |      |
| ---------------------- | -------- | ------------ | -------- | --- | ---- |
|                        |          | .deb         | .rpm     |     |      |
|                        | fakeroot |              | dpkg-deb |     | .deb |

•
.deb
•
javafx:jlink
--runtime-
image
•
jpackage \
--type deb \
--name ControlPanel \
--input target/dist \
--main-jar control-panel-1.0.jar \
--main-class com.example.panel.Launcher \
--java-options "--enable-native-access=javafx.graphics" \
--linux-shortcut \
--dest target/installer
--main-class
app-image --type app-image
--type deb --
enable-native-access=javafx.graphics javafx.media javafx.web

| javafx-maven-plugin | mvn javafx:run |     | Launcher |
| ------------------- | -------------- | --- | -------- |
Application
java.net.http.HttpClient
| Task ScheduledService |     |     |     |
| --------------------- | --- | --- | --- |
SecurityFilterChain
ApiKeyAuthFilter X-API-Key
zerodep
| POST /read|/write|/execute |     | X-Api-Key | X-Api- |
| -------------------------- | --- | --------- | ------ |
Secret GET /api/v3/data
| --type deb |     | --main-class |     |
| ---------- | --- | ------------ | --- |
--enable-native-access
0600 ~/.config/
ScheduledService
--release 23
HeaderBar
spring.threads.virtual.enabled=true

•
javafx-maven-plugin
•
unix:// localhost:2375
zerodep
unix://
•
•
/read/{REQUEST_NAME}
•
•
.deb
•
