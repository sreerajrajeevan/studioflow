# Build
FROM maven:3.9-eclipse-temurin-21 AS build
WORKDIR /src
COPY pom.xml .
RUN mvn -B -q dependency:go-offline
COPY src ./src
RUN mvn -B -q -DskipTests package

# Run (non-root, small JRE image)
FROM eclipse-temurin:21-jre
RUN useradd --system --uid 10001 studioflow
WORKDIR /app
COPY --from=build /src/target/studioflow-api-*.jar app.jar
USER studioflow
EXPOSE 8080
# Health: GET /actuator/health/liveness and /actuator/health/readiness
ENTRYPOINT ["java", "-XX:MaxRAMPercentage=75", "-jar", "/app/app.jar"]
