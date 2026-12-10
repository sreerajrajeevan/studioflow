package com.studioflow.api.auth;

import com.studioflow.api.common.ApiException;
import com.studioflow.api.common.CurrentUser;
import com.studioflow.api.team.Employee;
import com.studioflow.api.team.EmployeeRepository;
import java.time.Duration;
import java.time.Instant;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import org.springframework.http.HttpStatus;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.DeleteMapping;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.ResponseStatus;
import org.springframework.web.bind.annotation.RestController;

/**
 * Owner-only: who on the team can sign in on their own phone, invite
 * codes, and removing someone's access.
 */
@RestController
@PreAuthorize("hasRole('OWNER')")
public class TeamAccessController {

    static final Duration INVITE_TTL = Duration.ofDays(7);

    public record InviteDto(String employeeId, String code, Instant expiresAt) {
    }

    /** A team member's sign-in state. Absent fields mean "none". */
    public record AccessDto(String employeeId, String email, Instant lastSignIn, Instant inviteExpiresAt) {
    }

    private final EmployeeRepository employees;
    private final UserAccountRepository users;
    private final StaffInviteRepository invites;
    private final RefreshTokenRepository refreshTokens;

    public TeamAccessController(EmployeeRepository employees, UserAccountRepository users,
                                StaffInviteRepository invites, RefreshTokenRepository refreshTokens) {
        this.employees = employees;
        this.users = users;
        this.invites = invites;
        this.refreshTokens = refreshTokens;
    }

    /** A fresh one-time code for this team member (any older open code stops working). */
    @PostMapping("/api/v1/employees/{id}/invite")
    @Transactional
    public InviteDto invite(@PathVariable String id) {
        CurrentUser owner = CurrentUser.get();
        Employee employee = employees.findByStudioIdAndClientId(owner.studioId(), id)
                .filter(e -> e.active)
                .orElseThrow(() -> ApiException.notFound("Active team member"));
        invites.deleteOpen(owner.studioId(), employee.clientId);
        String code = InviteCodes.generate();
        StaffInvite invite = new StaffInvite();
        invite.id = UUID.randomUUID();
        invite.studioId = owner.studioId();
        invite.employeeClientId = employee.clientId;
        invite.codeHash = TokenService.hash(InviteCodes.normalize(code));
        invite.expiresAt = Instant.now().plus(INVITE_TTL);
        invites.save(invite);
        return new InviteDto(employee.clientId, code, invite.expiresAt);
    }

    /** Signs this team member out everywhere and cancels their open invite. */
    @DeleteMapping("/api/v1/employees/{id}/access")
    @ResponseStatus(HttpStatus.NO_CONTENT)
    @Transactional
    public void revoke(@PathVariable String id) {
        CurrentUser owner = CurrentUser.get();
        invites.deleteOpen(owner.studioId(), id);
        users.findByStudioIdAndEmployeeClientId(owner.studioId(), id)
                .filter(UserAccount::isStaff)
                .ifPresent(u -> {
                    refreshTokens.revokeAllForUser(u.id, Instant.now());
                    users.delete(u);
                });
    }

    @GetMapping("/api/v1/team/access")
    @Transactional(readOnly = true)
    public List<AccessDto> access() {
        CurrentUser owner = CurrentUser.get();
        Instant now = Instant.now();
        Map<String, Instant> open = new HashMap<>();
        for (StaffInvite i : invites.findByStudioIdAndUsedAtIsNull(owner.studioId())) {
            if (i.expiresAt.isAfter(now)) open.merge(i.employeeClientId, i.expiresAt, (a, b) -> a.isAfter(b) ? a : b);
        }
        Map<String, UserAccount> members = new HashMap<>();
        for (UserAccount u : users.findByStudioIdAndRole(owner.studioId(), "STAFF")) {
            members.put(u.employeeClientId, u);
        }
        return employees.findByStudioIdOrderByNameAsc(owner.studioId()).stream()
                .filter(e -> members.containsKey(e.clientId) || open.containsKey(e.clientId))
                .map(e -> {
                    UserAccount u = members.get(e.clientId);
                    return new AccessDto(e.clientId,
                            u == null ? null : u.email,
                            u == null ? null : u.lastLoginAt,
                            open.get(e.clientId));
                })
                .toList();
    }
}
