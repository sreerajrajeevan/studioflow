package com.studioflow.api.config;

import java.time.Duration;
import org.springframework.boot.context.properties.ConfigurationProperties;

@ConfigurationProperties(prefix = "studioflow")
public record AppProperties(Jwt jwt, Login login, StaffPin staffPin, Firebase firebase) {

    public record Jwt(
            String secret,
            Duration accessTokenTtl,
            Duration staffTokenTtl,
            Duration refreshTokenTtl) {
    }

    public record Login(int maxAttempts, Duration window) {
    }

    public record StaffPin(int maxAttempts, Duration lockout) {
    }

    /** Firebase project whose Google sign-ins this server accepts. */
    public record Firebase(String projectId) {
    }
}
