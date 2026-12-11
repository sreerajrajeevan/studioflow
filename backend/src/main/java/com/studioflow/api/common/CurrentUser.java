package com.studioflow.api.common;

import java.util.UUID;
import org.springframework.http.HttpStatus;
import org.springframework.security.core.Authentication;
import org.springframework.security.core.context.SecurityContextHolder;
import org.springframework.security.oauth2.jwt.Jwt;

/**
 * The authenticated principal. The studio id ALWAYS comes from the signed
 * token — never from a request — which is what isolates studios.
 */
public record CurrentUser(UUID studioId, String subject, Role role, String employeeId, String name) {

    public enum Role { OWNER, STAFF, SUPER_ADMIN }

    /** The platform admin's token carries this (no real studio). */
    public static final UUID NO_STUDIO = new UUID(0, 0);

    public boolean isSuperAdmin() {
        return role == Role.SUPER_ADMIN;
    }

    public static CurrentUser get() {
        Authentication auth = SecurityContextHolder.getContext().getAuthentication();
        if (auth == null || !(auth.getPrincipal() instanceof Jwt jwt)) {
            throw new ApiException(HttpStatus.UNAUTHORIZED, "Not signed in");
        }
        return new CurrentUser(
                UUID.fromString(jwt.getClaimAsString("studio")),
                jwt.getSubject(),
                Role.valueOf(jwt.getClaimAsString("role")),
                jwt.getClaimAsString("employee"),
                jwt.getClaimAsString("name"));
    }

    public boolean isOwner() {
        return role == Role.OWNER;
    }

    /** A short human label for audit fields ("Owner: Asha", "Staff: Ravi"). */
    public String actorLabel() {
        String who = name == null || name.isBlank() ? subject : name;
        return (isOwner() ? "Owner: " : "Staff: ") + who;
    }
}
