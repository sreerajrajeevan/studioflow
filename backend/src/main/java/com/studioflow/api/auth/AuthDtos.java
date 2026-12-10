package com.studioflow.api.auth;

import jakarta.validation.constraints.Email;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Pattern;
import jakarta.validation.constraints.Size;
import java.util.Map;
import java.util.UUID;

public final class AuthDtos {

    private AuthDtos() {
    }

    public record RegisterRequest(
            @NotBlank @Size(max = 120) String studioName,
            @NotBlank @Size(max = 80) String ownerName,
            @NotBlank @Email @Size(max = 200) String email,
            @NotBlank @Size(min = 8, max = 128) String password,
            Map<String, Object> profile) {
    }

    public record LoginRequest(@NotBlank String email, @NotBlank String password) {
    }

    public record RefreshRequest(@NotBlank String refreshToken) {
    }

    public record StaffSessionRequest(
            @NotBlank String employeeId,
            @NotBlank @Pattern(regexp = "^\\d{4,6}$", message = "4-6 digits") String pin) {
    }

    public record GoogleSignInRequest(@NotBlank @Size(max = 8192) String idToken) {
    }

    public record GoogleRegisterRequest(
            @NotBlank @Size(max = 8192) String idToken,
            @NotBlank @Size(max = 120) String studioName,
            @Size(max = 80) String ownerName,
            Map<String, Object> profile) {
    }

    public record JoinRequest(
            @NotBlank @Size(max = 8192) String idToken,
            @NotBlank @Size(max = 20) String code) {
    }

    public record SessionUser(
            String id,
            String name,
            String role,
            UUID studioId,
            String studioName,
            String employeeId) {
    }

    public record TokenResponse(
            String accessToken,
            String refreshToken,
            long expiresInSeconds,
            String tokenType,
            SessionUser user) {
    }
}
