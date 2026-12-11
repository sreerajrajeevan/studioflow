package com.studioflow.api.admin;

import com.studioflow.api.auth.UserAccountRepository;
import com.studioflow.api.common.CurrentUser;
import com.studioflow.api.studio.Studio;
import com.studioflow.api.studio.StudioRepository;
import com.studioflow.api.team.EmployeeRepository;
import java.time.Instant;
import java.util.UUID;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RestController;

/**
 * The app's check-in. Every device asks this regularly; only a successful
 * answer lets it keep working offline (up to maxOfflineHours), and the
 * answer carries any lock, so switching data on just long enough to reset
 * a timer also delivers the lock.
 */
@RestController
public class DeviceStatusController {

    /**
     * @param access OK, or REMOVED for a team member who no longer has access
     */
    public record DeviceStatus(Instant serverTime, boolean locked, String message, String contact,
                               int maxOfflineHours, String studioName, String access) {
    }

    private final StudioRepository studios;
    private final UserAccountRepository users;
    private final EmployeeRepository employees;
    private final StudioLocks locks;

    public DeviceStatusController(StudioRepository studios, UserAccountRepository users,
                                  EmployeeRepository employees, StudioLocks locks) {
        this.studios = studios;
        this.users = users;
        this.employees = employees;
        this.locks = locks;
    }

    @GetMapping("/api/v1/device/status")
    @Transactional(readOnly = true)
    public DeviceStatus status() {
        CurrentUser user = CurrentUser.get();
        var admin = locks.admin();
        Studio studio = studios.findById(user.studioId()).orElse(null);
        boolean locked = studio != null && studio.isLocked();
        String message = locked
                ? (studio.lockReason == null || studio.lockReason.isBlank()
                        ? "This studio is locked. Contact admin to continue using the app."
                        : studio.lockReason)
                : null;
        return new DeviceStatus(Instant.now(), locked, message, admin.contactOrDefault(),
                admin.offlineHours(), studio == null ? "" : studio.name, access(user));
    }

    /** A team member's own phone loses access the moment the owner removes them. */
    private String access(CurrentUser user) {
        if (user.role() != CurrentUser.Role.STAFF || user.subject() == null) return "OK";
        UUID id;
        try {
            id = UUID.fromString(user.subject());
        } catch (IllegalArgumentException e) {
            return "OK"; // a PIN session on a studio device, not a personal account
        }
        boolean member = users.findById(id)
                .filter(u -> u.isStaff() && user.studioId().equals(u.studioId))
                .flatMap(u -> employees.findByStudioIdAndClientId(u.studioId, u.employeeClientId))
                .filter(e -> e.active)
                .isPresent();
        return member ? "OK" : "REMOVED";
    }
}
