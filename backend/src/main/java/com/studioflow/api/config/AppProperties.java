package com.studioflow.api.config;

import java.time.Duration;
import org.springframework.boot.context.properties.ConfigurationProperties;

@ConfigurationProperties(prefix = "studioflow")
public record AppProperties(Jwt jwt, Login login, StaffPin staffPin, Firebase firebase, Admin admin) {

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

    /**
     * The platform admin(s): Google emails (comma-separated) with control
     * over every studio, how locked studios reach them, and how long a
     * device may stay offline before it must check in.
     */
    public record Admin(String superAdminEmails, String contact, Integer maxOfflineHours) {

        public boolean isSuperAdmin(String email) {
            if (email == null || superAdminEmails == null) return false;
            for (String e : superAdminEmails.split(",")) {
                if (!e.isBlank() && e.trim().equalsIgnoreCase(email.trim())) return true;
            }
            return false;
        }

        public int offlineHours() {
            return maxOfflineHours == null || maxOfflineHours < 1 ? 24 : maxOfflineHours;
        }

        public String contactOrDefault() {
            return contact == null ? "" : contact.trim();
        }
    }
}
