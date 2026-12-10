package com.studioflow.api.auth;

import com.studioflow.api.common.ApiException;
import com.studioflow.api.config.AppProperties;
import java.util.List;
import org.springframework.http.HttpStatus;
import org.springframework.security.oauth2.core.DelegatingOAuth2TokenValidator;
import org.springframework.security.oauth2.core.OAuth2TokenValidator;
import org.springframework.security.oauth2.core.OAuth2TokenValidatorResult;
import org.springframework.security.oauth2.jose.jws.SignatureAlgorithm;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.security.oauth2.jwt.JwtClaimValidator;
import org.springframework.security.oauth2.jwt.JwtException;
import org.springframework.security.oauth2.jwt.JwtValidators;
import org.springframework.security.oauth2.jwt.NimbusJwtDecoder;
import org.springframework.stereotype.Component;

/**
 * Verifies Firebase Authentication ID tokens: RS256, signed by Google's
 * published keys, issued for this server's Firebase project, unexpired,
 * and carrying a verified email.
 * See https://firebase.google.com/docs/auth/admin/verify-id-tokens
 */
@Component
public class FirebaseTokenVerifier implements GoogleTokenVerifier {

    static final String JWKS =
            "https://www.googleapis.com/service_accounts/v1/jwk/securetoken@system.gserviceaccount.com";

    private final String projectId;
    private volatile NimbusJwtDecoder decoder;

    public FirebaseTokenVerifier(AppProperties properties) {
        AppProperties.Firebase firebase = properties.firebase();
        this.projectId = firebase == null || firebase.projectId() == null
                ? "" : firebase.projectId().trim();
    }

    @Override
    public GoogleIdentity verify(String idToken) {
        if (projectId.isEmpty()) {
            throw new ApiException(HttpStatus.SERVICE_UNAVAILABLE,
                    "Google sign-in isn't set up on this server.");
        }
        Jwt jwt;
        try {
            jwt = decoder().decode(idToken);
        } catch (JwtException e) {
            throw new ApiException(HttpStatus.UNAUTHORIZED,
                    "Google sign-in expired or isn't valid. Try again.");
        }
        Boolean verified = jwt.getClaimAsBoolean("email_verified");
        String email = jwt.getClaimAsString("email");
        if (email == null || email.isBlank() || !Boolean.TRUE.equals(verified)) {
            throw new ApiException(HttpStatus.UNAUTHORIZED,
                    "This Google account has no verified email.");
        }
        String name = jwt.getClaimAsString("name");
        return new GoogleIdentity(jwt.getSubject(), email.trim(), name == null ? "" : name.trim());
    }

    private NimbusJwtDecoder decoder() {
        NimbusJwtDecoder d = decoder;
        if (d == null) {
            synchronized (this) {
                if (decoder == null) {
                    NimbusJwtDecoder built = NimbusJwtDecoder.withJwkSetUri(JWKS)
                            .jwsAlgorithm(SignatureAlgorithm.RS256)
                            .build();
                    built.setJwtValidator(validator(projectId));
                    decoder = built;
                }
                d = decoder;
            }
        }
        return d;
    }

    static OAuth2TokenValidator<Jwt> validator(String projectId) {
        OAuth2TokenValidator<Jwt> audience = new JwtClaimValidator<List<String>>(
                "aud", aud -> aud != null && aud.contains(projectId));
        OAuth2TokenValidator<Jwt> subject = jwt -> jwt.getSubject() != null && !jwt.getSubject().isBlank()
                ? OAuth2TokenValidatorResult.success()
                : OAuth2TokenValidatorResult.failure(
                        new org.springframework.security.oauth2.core.OAuth2Error("invalid_token"));
        return new DelegatingOAuth2TokenValidator<>(
                JwtValidators.createDefaultWithIssuer("https://securetoken.google.com/" + projectId),
                audience,
                subject);
    }
}
