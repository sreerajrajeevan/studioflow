package com.studioflow.api.auth;

import com.studioflow.api.auth.AuthDtos.TokenResponse;
import com.studioflow.api.common.ApiException;
import com.studioflow.api.studio.Studio;
import com.studioflow.api.studio.StudioRepository;
import com.studioflow.api.team.Employee;
import com.studioflow.api.team.EmployeeRepository;
import java.time.Instant;
import java.util.HashMap;
import java.util.Map;
import java.util.Optional;
import java.util.UUID;
import org.springframework.http.HttpStatus;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

/**
 * Google sign-in: owners create or open their studio; team members join
 * their studio once with an invite code and then just sign in.
 */
@Service
public class GoogleAuthService {

    private final GoogleTokenVerifier verifier;
    private final UserAccountRepository users;
    private final StudioRepository studios;
    private final EmployeeRepository employees;
    private final StaffInviteRepository invites;
    private final RefreshTokenRepository refreshTokens;
    private final TokenService tokens;
    private final LoginRateLimiter rateLimiter;
    private final com.studioflow.api.admin.StudioLocks locks;

    public GoogleAuthService(GoogleTokenVerifier verifier, UserAccountRepository users,
                             StudioRepository studios, EmployeeRepository employees,
                             StaffInviteRepository invites, RefreshTokenRepository refreshTokens,
                             TokenService tokens, LoginRateLimiter rateLimiter,
                             com.studioflow.api.admin.StudioLocks locks) {
        this.locks = locks;
        this.verifier = verifier;
        this.users = users;
        this.studios = studios;
        this.employees = employees;
        this.invites = invites;
        this.refreshTokens = refreshTokens;
        this.tokens = tokens;
        this.rateLimiter = rateLimiter;
    }

    /**
     * Signs in an account already linked to this Google account. An owner
     * who registered with email + password is linked on first Google sign-in
     * (same verified email). 404 when there is no account yet: the app then
     * offers "Create a studio" or "Join with a code".
     */
    @Transactional
    public TokenResponse signIn(String idToken) {
        GoogleIdentity who = verifier.verify(idToken);
        UserAccount user = users.findByGoogleUid(who.uid())
                .or(() -> users.findByEmail(who.email())
                        .filter(u -> !u.isStaff() && u.googleUid == null))
                .orElseThrow(() -> new ApiException(HttpStatus.NOT_FOUND,
                        "No studio is linked to " + who.email() + " yet."));
        locks.ensureOpen(user.studioId);
        if (user.isStaff() && !activeEmployee(user.studioId, user.employeeClientId)) {
            throw new ApiException(HttpStatus.FORBIDDEN,
                    "You're no longer on this studio's team. Ask the owner for a new invite.");
        }
        user.googleUid = who.uid();
        user.lastLoginAt = Instant.now();
        return tokens.session(user, studioName(user.studioId));
    }

    /** Creates a studio owned by this Google account. */
    @Transactional
    public TokenResponse register(String idToken, String studioName, String ownerName,
                                  Map<String, Object> profile) {
        GoogleIdentity who = verifier.verify(idToken);
        if (users.findByGoogleUid(who.uid()).isPresent() || users.findByEmail(who.email()).isPresent()) {
            throw ApiException.conflict(who.email() + " already has a studio. Sign in instead.");
        }
        Studio studio = new Studio();
        studio.id = UUID.randomUUID();
        studio.name = studioName.trim();
        studio.profile = profile == null ? new HashMap<>() : new HashMap<>(profile);
        studios.save(studio);

        UserAccount owner = new UserAccount();
        owner.id = UUID.randomUUID();
        owner.studioId = studio.id;
        owner.email = who.email();
        owner.name = ownerName == null || ownerName.isBlank()
                ? (who.name().isBlank() ? "Owner" : who.name())
                : ownerName.trim();
        owner.googleUid = who.uid();
        owner.lastLoginAt = Instant.now();
        users.save(owner);
        return tokens.ownerSession(owner, studio.name);
    }

    /**
     * Links a Google account to a team member with the owner's invite code.
     * The code works once. Re-joining (new phone, or a new invite for the
     * same person) replaces their previous link.
     */
    @Transactional(noRollbackFor = ApiException.class)
    public TokenResponse join(String idToken, String rawCode) {
        GoogleIdentity who = verifier.verify(idToken);
        String key = "join:" + who.uid();
        rateLimiter.checkAllowed(key);
        Instant now = Instant.now();
        StaffInvite invite = invites.findByCodeHash(TokenService.hash(InviteCodes.normalize(rawCode)))
                .filter(i -> i.usedAt == null && i.expiresAt.isAfter(now))
                .orElse(null);
        if (invite == null) {
            rateLimiter.recordFailure(key);
            throw ApiException.badRequest(
                    "That code isn't valid or has expired. Ask the owner for a new one.");
        }
        locks.ensureOpen(invite.studioId);
        Employee employee = employees.findByStudioIdAndClientId(invite.studioId, invite.employeeClientId)
                .filter(e -> e.active)
                .orElseThrow(() -> ApiException.badRequest(
                        "That team member is no longer active. Ask the owner."));

        Optional<UserAccount> existing = users.findByGoogleUid(who.uid());
        if (existing.isPresent()) {
            UserAccount u = existing.get();
            if (!u.isStaff()) {
                throw ApiException.conflict(who.email()
                        + " owns a studio, so it can't join as a team member. Use another Google account.");
            }
            if (!u.studioId.equals(invite.studioId)) {
                throw ApiException.conflict(who.email()
                        + " is already on another studio's team. Use another Google account.");
            }
        } else if (users.findByEmail(who.email()).isPresent()) {
            throw ApiException.conflict(who.email()
                    + " is already used by another account. Use another Google account.");
        }

        // Whoever had this team record before (an old phone or account) is signed out.
        users.findByStudioIdAndEmployeeClientId(invite.studioId, employee.clientId)
                .filter(previous -> existing.map(u -> !u.id.equals(previous.id)).orElse(true))
                .ifPresent(previous -> {
                    refreshTokens.revokeAllForUser(previous.id, now);
                    users.delete(previous);
                    users.flush();
                });

        UserAccount member = existing.orElseGet(() -> {
            UserAccount u = new UserAccount();
            u.id = UUID.randomUUID();
            u.studioId = invite.studioId;
            u.role = "STAFF";
            u.googleUid = who.uid();
            return u;
        });
        member.email = who.email();
        member.name = employee.name;
        member.employeeClientId = employee.clientId;
        member.lastLoginAt = now;
        users.save(member);

        invite.usedAt = now;
        rateLimiter.recordSuccess(key);
        return tokens.session(member, studioName(invite.studioId));
    }

    /** The platform admin's console session (12 hours, no refresh). */
    public record AdminSession(String accessToken, long expiresInSeconds, String email) {
    }

    public AdminSession adminSignIn(String idToken) {
        GoogleIdentity who = verifier.verify(idToken);
        if (!locks.admin().isSuperAdmin(who.email())) {
            throw new ApiException(HttpStatus.FORBIDDEN, who.email() + " isn't an admin.");
        }
        java.time.Duration ttl = java.time.Duration.ofHours(12);
        return new AdminSession(tokens.superAdminToken(who.email(), ttl), ttl.toSeconds(), who.email());
    }

    private boolean activeEmployee(UUID studioId, String clientId) {
        return clientId != null && employees.findByStudioIdAndClientId(studioId, clientId)
                .filter(e -> e.active).isPresent();
    }

    private String studioName(UUID studioId) {
        return studios.findById(studioId).map(s -> s.name).orElse("");
    }
}
