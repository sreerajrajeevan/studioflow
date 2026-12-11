package com.studioflow.api.auth;

import com.studioflow.api.auth.AuthDtos.SessionUser;
import com.studioflow.api.auth.AuthDtos.TokenResponse;
import com.studioflow.api.config.AppProperties;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.security.SecureRandom;
import java.time.Duration;
import java.time.Instant;
import java.util.Base64;
import java.util.HexFormat;
import java.util.UUID;
import org.springframework.security.oauth2.jose.jws.MacAlgorithm;
import org.springframework.security.oauth2.jwt.JwsHeader;
import org.springframework.security.oauth2.jwt.JwtClaimsSet;
import org.springframework.security.oauth2.jwt.JwtEncoder;
import org.springframework.security.oauth2.jwt.JwtEncoderParameters;
import org.springframework.stereotype.Service;

/** Issues access tokens (short JWTs) and refresh tokens (opaque, hashed at rest). */
@Service
public class TokenService {

    private static final SecureRandom RANDOM = new SecureRandom();

    private final JwtEncoder encoder;
    private final RefreshTokenRepository refreshTokens;
    private final Duration accessTtl;
    private final Duration staffTtl;
    private final Duration refreshTtl;

    public TokenService(JwtEncoder encoder, RefreshTokenRepository refreshTokens,
                        AppProperties properties) {
        this.encoder = encoder;
        this.refreshTokens = refreshTokens;
        AppProperties.Jwt jwt = properties.jwt();
        this.accessTtl = orDefault(jwt.accessTokenTtl(), Duration.ofMinutes(15));
        this.staffTtl = orDefault(jwt.staffTokenTtl(), Duration.ofHours(12));
        this.refreshTtl = orDefault(jwt.refreshTokenTtl(), Duration.ofDays(60));
    }

    /** Owner session: access token + a new refresh token. */
    public TokenResponse ownerSession(UserAccount user, String studioName) {
        String access = encode(user.id.toString(), user.studioId, "OWNER", user.name, null, accessTtl);
        String refresh = newRefreshToken(user.id);
        return new TokenResponse(access, refresh, accessTtl.toSeconds(), "Bearer",
                new SessionUser(user.id.toString(), user.name, "OWNER", user.studioId, studioName, null));
    }

    /** The platform admin's token: no studio, no refresh (sign in again with Google). */
    public String superAdminToken(String email, Duration ttl) {
        return encode("admin:" + email, com.studioflow.api.common.CurrentUser.NO_STUDIO,
                "SUPER_ADMIN", email, null, ttl);
    }

    /** The right session for a signed-in account (owner or team member). */
    public TokenResponse session(UserAccount user, String studioName) {
        if (!user.isStaff()) {
            return ownerSession(user, studioName);
        }
        String access = encode(user.id.toString(), user.studioId, "STAFF", user.name,
                user.employeeClientId, accessTtl);
        String refresh = newRefreshToken(user.id);
        return new TokenResponse(access, refresh, accessTtl.toSeconds(), "Bearer",
                new SessionUser(user.id.toString(), user.name, "STAFF", user.studioId, studioName,
                        user.employeeClientId));
    }

    /** Staff session on a studio device, unlocked with the staff PIN. No refresh token. */
    public TokenResponse staffSession(UUID studioId, String studioName, String employeeClientId,
                                      String employeeName) {
        String subject = "staff:" + employeeClientId;
        String access = encode(subject, studioId, "STAFF", employeeName, employeeClientId, staffTtl);
        return new TokenResponse(access, null, staffTtl.toSeconds(), "Bearer",
                new SessionUser(subject, employeeName, "STAFF", studioId, studioName, employeeClientId));
    }

    private String encode(String subject, UUID studioId, String role, String name,
                          String employeeId, Duration ttl) {
        Instant now = Instant.now();
        JwtClaimsSet.Builder claims = JwtClaimsSet.builder()
                .issuer("studioflow")
                .subject(subject)
                .issuedAt(now)
                .expiresAt(now.plus(ttl))
                .claim("studio", studioId.toString())
                .claim("role", role)
                .claim("name", name == null ? "" : name);
        if (employeeId != null) {
            claims.claim("employee", employeeId);
        }
        JwsHeader header = JwsHeader.with(MacAlgorithm.HS256).build();
        return encoder.encode(JwtEncoderParameters.from(header, claims.build())).getTokenValue();
    }

    private String newRefreshToken(UUID userId) {
        byte[] bytes = new byte[32];
        RANDOM.nextBytes(bytes);
        String raw = Base64.getUrlEncoder().withoutPadding().encodeToString(bytes);
        RefreshToken token = new RefreshToken();
        token.id = UUID.randomUUID();
        token.userId = userId;
        token.tokenHash = hash(raw);
        token.expiresAt = Instant.now().plus(refreshTtl);
        refreshTokens.save(token);
        return raw;
    }

    static String hash(String raw) {
        try {
            byte[] digest = MessageDigest.getInstance("SHA-256")
                    .digest(raw.getBytes(StandardCharsets.UTF_8));
            return HexFormat.of().formatHex(digest);
        } catch (NoSuchAlgorithmException e) {
            throw new IllegalStateException(e);
        }
    }

    private static Duration orDefault(Duration value, Duration fallback) {
        return value == null ? fallback : value;
    }
}
