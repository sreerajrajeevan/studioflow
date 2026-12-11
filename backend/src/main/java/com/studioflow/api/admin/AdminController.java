package com.studioflow.api.admin;

import com.studioflow.api.auth.UserAccount;
import com.studioflow.api.auth.UserAccountRepository;
import com.studioflow.api.common.ApiException;
import com.studioflow.api.studio.Studio;
import com.studioflow.api.studio.StudioRepository;
import com.studioflow.api.team.EmployeeRepository;
import jakarta.validation.constraints.Size;
import java.time.Instant;
import java.util.Comparator;
import java.util.List;
import java.util.UUID;
import org.springframework.data.domain.Sort;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.validation.annotation.Validated;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RestController;

/** The platform admin's console: every studio, with lock and unlock. */
@RestController
@Validated
@PreAuthorize("hasRole('SUPER_ADMIN')")
public class AdminController {

    public record StudioSummary(UUID id, String name, String ownerName, String ownerEmail,
                                long activeTeam, Instant createdAt, Instant lastSignIn,
                                boolean locked, String lockReason, Instant lockedAt) {
    }

    public record LockRequest(@Size(max = 300) String reason) {
    }

    private final StudioRepository studios;
    private final UserAccountRepository users;
    private final EmployeeRepository employees;

    public AdminController(StudioRepository studios, UserAccountRepository users,
                           EmployeeRepository employees) {
        this.studios = studios;
        this.users = users;
        this.employees = employees;
    }

    @GetMapping("/api/v1/admin/studios")
    @Transactional(readOnly = true)
    public List<StudioSummary> studios() {
        return studios.findAll(Sort.by(Sort.Direction.DESC, "createdAt")).stream()
                .map(this::summary)
                .toList();
    }

    @PostMapping("/api/v1/admin/studios/{id}/lock")
    @Transactional
    public StudioSummary lock(@PathVariable UUID id, @RequestBody(required = false) LockRequest request) {
        Studio studio = find(id);
        studio.lockedAt = Instant.now();
        String reason = request == null || request.reason() == null ? "" : request.reason().trim();
        studio.lockReason = reason.isEmpty() ? null : reason;
        studios.save(studio);
        return summary(studio);
    }

    @PostMapping("/api/v1/admin/studios/{id}/unlock")
    @Transactional
    public StudioSummary unlock(@PathVariable UUID id) {
        Studio studio = find(id);
        studio.lockedAt = null;
        studio.lockReason = null;
        studios.save(studio);
        return summary(studio);
    }

    private Studio find(UUID id) {
        return studios.findById(id).orElseThrow(() -> ApiException.notFound("Studio"));
    }

    private StudioSummary summary(Studio s) {
        List<UserAccount> owners = users.findByStudioIdAndRole(s.id, "OWNER");
        UserAccount owner = owners.isEmpty() ? null : owners.get(0);
        Instant lastSignIn = users.findByStudioId(s.id).stream()
                .map(u -> u.lastLoginAt)
                .filter(t -> t != null)
                .max(Comparator.naturalOrder())
                .orElse(null);
        return new StudioSummary(s.id, s.name,
                owner == null ? null : owner.name,
                owner == null ? null : owner.email,
                employees.countByStudioIdAndActiveTrue(s.id),
                s.createdAt, lastSignIn, s.isLocked(), s.lockReason, s.lockedAt);
    }
}
