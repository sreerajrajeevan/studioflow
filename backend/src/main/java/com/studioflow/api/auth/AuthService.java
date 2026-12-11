package com.studioflow.api.auth;

import com.studioflow.api.auth.AuthDtos.LoginRequest;
import com.studioflow.api.auth.AuthDtos.RegisterRequest;
import com.studioflow.api.auth.AuthDtos.StaffSessionRequest;
import com.studioflow.api.auth.AuthDtos.TokenResponse;
import com.studioflow.api.common.ApiException;
import com.studioflow.api.common.CurrentUser;
import com.studioflow.api.config.AppProperties;
import com.studioflow.api.studio.Studio;
import com.studioflow.api.studio.StudioRepository;
import com.studioflow.api.team.Employee;
import com.studioflow.api.team.EmployeeRepository;
import java.time.Duration;
import java.time.Instant;
import java.util.HashMap;
import java.util.UUID;
import org.springframework.http.HttpStatus;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

@Service
public class AuthService {

    /** Compared against when the email is unknown, so timing doesn't reveal accounts. */
    private final String dummyHash;

    private final UserAccountRepository users;
    private final StudioRepository studios;
    private final EmployeeRepository employees;
    private final RefreshTokenRepository refreshTokens;
    private final TokenService tokens;
    private final PasswordEncoder passwords;
    private final LoginRateLimiter rateLimiter;
    private final int pinMaxAttempts;
    private final Duration pinLockout;
    private final com.studioflow.api.admin.StudioLocks locks;

    public AuthService(UserAccountRepository users, StudioRepository studios,
                       EmployeeRepository employees, RefreshTokenRepository refreshTokens,
                       TokenService tokens, PasswordEncoder passwords,
                       LoginRateLimiter rateLimiter, AppProperties properties,
                       com.studioflow.api.admin.StudioLocks locks) {
        this.locks = locks;
        this.users = users;
        this.studios = studios;
        this.employees = employees;
        this.refreshTokens = refreshTokens;
        this.tokens = tokens;
        this.passwords = passwords;
        this.rateLimiter = rateLimiter;
        this.dummyHash = passwords.encode("not-a-real-password");
        AppProperties.StaffPin pin = properties.staffPin();
        this.pinMaxAttempts = pin == null ? 5 : pin.maxAttempts();
        this.pinLockout = pin == null ? Duration.ofMinutes(5) : pin.lockout();
    }

    /** Creates a studio and its owner account in one step. */
    @Transactional
    public TokenResponse register(RegisterRequest request) {
        String email = request.email().trim();
        if (users.findByEmail(email).isPresent()) {
            throw ApiException.conflict("An account with this email already exists.");
        }
        Studio studio = new Studio();
        studio.id = UUID.randomUUID();
        studio.name = request.studioName().trim();
        studio.profile = request.profile() == null ? new HashMap<>() : new HashMap<>(request.profile());
        studios.save(studio);

        UserAccount owner = new UserAccount();
        owner.id = UUID.randomUUID();
        owner.studioId = studio.id;
        owner.email = email;
        owner.name = request.ownerName().trim();
        owner.passwordHash = passwords.encode(request.password());
        owner.lastLoginAt = Instant.now();
        users.save(owner);
        return tokens.ownerSession(owner, studio.name);
    }

    @Transactional
    public TokenResponse login(LoginRequest request) {
        String email = request.email().trim();
        rateLimiter.checkAllowed(email);
        UserAccount user = users.findByEmail(email).orElse(null);
        // Google-only accounts have no password; compare against a dummy so
        // timing looks the same.
        String hash = user == null || user.passwordHash == null ? dummyHash : user.passwordHash;
        boolean ok = passwords.matches(request.password(), hash) && user != null && user.passwordHash != null;
        if (user == null || !ok) {
            rateLimiter.recordFailure(email);
            throw new ApiException(HttpStatus.UNAUTHORIZED, "Email or password is incorrect.");
        }
        rateLimiter.recordSuccess(email);
        user.lastLoginAt = Instant.now();
        locks.ensureOpen(user.studioId);
        return tokens.ownerSession(user, studioName(user.studioId));
    }

    /**
     * Rotates a refresh token. Presenting an already-used (revoked) token is
     * treated as theft: every session of that account is revoked.
     */
    @Transactional(noRollbackFor = ApiException.class)
    public TokenResponse refresh(String rawToken) {
        RefreshToken stored = refreshTokens.findByTokenHash(TokenService.hash(rawToken))
                .orElseThrow(() -> new ApiException(HttpStatus.UNAUTHORIZED, "Session expired. Sign in again."));
        Instant now = Instant.now();
        if (stored.revokedAt != null) {
            refreshTokens.revokeAllForUser(stored.userId, now);
            throw new ApiException(HttpStatus.UNAUTHORIZED, "Session expired. Sign in again.");
        }
        if (stored.expiresAt.isBefore(now)) {
            throw new ApiException(HttpStatus.UNAUTHORIZED, "Session expired. Sign in again.");
        }
        UserAccount user = users.findById(stored.userId)
                .orElseThrow(() -> new ApiException(HttpStatus.UNAUTHORIZED, "Session expired. Sign in again."));
        // A locked studio is refused BEFORE the token is used up, so the
        // device resumes normally once the admin unlocks it.
        locks.ensureOpen(user.studioId);
        stored.revokedAt = now;
        if (user.isStaff() && employees.findByStudioIdAndClientId(user.studioId, user.employeeClientId)
                .filter(e -> e.active).isEmpty()) {
            // Removed from the team: their phone is signed out.
            refreshTokens.revokeAllForUser(user.id, now);
            throw new ApiException(HttpStatus.UNAUTHORIZED,
                    "You're no longer on this studio's team. Ask the owner for a new invite.");
        }
        return tokens.session(user, studioName(user.studioId));
    }

    @Transactional
    public void logout(String rawToken) {
        refreshTokens.findByTokenHash(TokenService.hash(rawToken))
                .ifPresent(t -> t.revokedAt = Instant.now());
    }

    /**
     * Unlocks the counter for a team member. Called from a device that is
     * already signed in to the studio, so the PIN only has to identify a
     * person within that studio. Repeated wrong PINs lock that person out.
     */
    @Transactional(noRollbackFor = ApiException.class)
    public TokenResponse staffSession(StaffSessionRequest request) {
        CurrentUser device = CurrentUser.get();
        Employee employee = employees.findByStudioIdAndClientId(device.studioId(), request.employeeId())
                .filter(e -> e.active)
                .orElseThrow(() -> ApiException.notFound("Team member"));
        Instant now = Instant.now();
        if (employee.pinLockedUntil != null && employee.pinLockedUntil.isAfter(now)) {
            throw new ApiException(HttpStatus.TOO_MANY_REQUESTS,
                    "Too many wrong PINs. Try again in a few minutes.");
        }
        if (employee.pinHash == null) {
            throw ApiException.conflict("No PIN is set for this team member. Ask the owner to set one.");
        }
        if (!passwords.matches(request.pin(), employee.pinHash)) {
            employee.pinFailedAttempts++;
            if (employee.pinFailedAttempts >= pinMaxAttempts) {
                employee.pinLockedUntil = now.plus(pinLockout);
                employee.pinFailedAttempts = 0;
            }
            throw new ApiException(HttpStatus.UNAUTHORIZED, "Wrong PIN.");
        }
        employee.pinFailedAttempts = 0;
        employee.pinLockedUntil = null;
        locks.ensureOpen(device.studioId());
        return tokens.staffSession(device.studioId(), studioName(device.studioId()),
                employee.clientId, employee.name);
    }

    private String studioName(UUID studioId) {
        return studios.findById(studioId).map(s -> s.name).orElse("");
    }
}
