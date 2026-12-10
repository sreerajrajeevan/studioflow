package com.studioflow.api.team;

import com.studioflow.api.common.ApiException;
import com.studioflow.api.common.CurrentUser;
import com.studioflow.api.common.StudioWriteLock;
import jakarta.validation.Valid;
import jakarta.validation.constraints.Min;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Pattern;
import jakarta.validation.constraints.Size;
import java.time.LocalDate;
import java.util.List;
import java.util.UUID;
import org.springframework.http.HttpStatus;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.DeleteMapping;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.ResponseStatus;
import org.springframework.web.bind.annotation.RestController;

@RestController
@RequestMapping("/api/v1/employees")
public class EmployeeController {

    /**
     * Staff see names and roles only; phone and salary are owner-only and
     * are simply absent (null fields are not serialized) for staff —
     * except their OWN record, which "My pay" needs to work out earnings.
     */
    public record EmployeeDto(
            String id, String name, String role, String phone, String salaryType,
            Long salaryMinor, boolean active, LocalDate joiningDate, Boolean hasPin, Long changeSeq) {

        public static EmployeeDto of(Employee e, boolean owner) {
            return new EmployeeDto(e.clientId, e.name, e.role,
                    owner ? e.phone : null,
                    owner ? e.salaryType : null,
                    owner ? e.salaryMinor : null,
                    e.active, owner ? e.joiningDate : null,
                    owner ? e.pinHash != null : null,
                    e.changeSeq);
        }
    }

    public record EmployeeUpsert(
            @NotBlank @Size(max = 80) String name,
            @Size(max = 60) String role,
            @Size(max = 30) String phone,
            @Pattern(regexp = "MONTHLY|DAILY") String salaryType,
            @Min(0) Long salaryMinor,
            Boolean active,
            LocalDate joiningDate) {
    }

    public record PinRequest(@NotBlank @Pattern(regexp = "^\\d{4,6}$", message = "4-6 digits") String pin) {
    }

    private final EmployeeRepository employees;
    private final StudioWriteLock lock;
    private final PasswordEncoder passwords;

    public EmployeeController(EmployeeRepository employees, StudioWriteLock lock,
                              PasswordEncoder passwords) {
        this.employees = employees;
        this.lock = lock;
        this.passwords = passwords;
    }

    @GetMapping
    public List<EmployeeDto> list() {
        CurrentUser user = CurrentUser.get();
        return employees.findByStudioIdOrderByNameAsc(user.studioId()).stream()
                .filter(e -> user.isOwner() || e.active)
                .map(e -> EmployeeDto.of(e, user.isOwner() || e.clientId.equals(user.employeeId())))
                .toList();
    }

    @PutMapping("/{id}")
    @PreAuthorize("hasRole('OWNER')")
    @Transactional
    public EmployeeDto upsert(@PathVariable String id, @Valid @RequestBody EmployeeUpsert body) {
        UUID studioId = CurrentUser.get().studioId();
        validateClientId(id);
        lock.lock(studioId);
        Employee e = employees.findByStudioIdAndClientId(studioId, id).orElseGet(() -> {
            Employee created = new Employee();
            created.id = UUID.randomUUID();
            created.studioId = studioId;
            created.clientId = id;
            return created;
        });
        e.name = body.name().trim();
        e.role = body.role() == null ? "" : body.role().trim();
        e.phone = body.phone() == null ? "" : body.phone().trim();
        if (body.salaryType() != null) {
            e.salaryType = body.salaryType();
        }
        if (body.salaryMinor() != null) {
            e.salaryMinor = body.salaryMinor();
        }
        if (body.active() != null) {
            e.active = body.active();
        }
        e.joiningDate = body.joiningDate();
        return EmployeeDto.of(employees.save(e), true);
    }

    @PutMapping("/{id}/pin")
    @PreAuthorize("hasRole('OWNER')")
    @ResponseStatus(HttpStatus.NO_CONTENT)
    @Transactional
    public void setPin(@PathVariable String id, @Valid @RequestBody PinRequest body) {
        UUID studioId = CurrentUser.get().studioId();
        lock.lock(studioId);
        Employee e = employees.findByStudioIdAndClientId(studioId, id)
                .orElseThrow(() -> ApiException.notFound("Team member"));
        e.pinHash = passwords.encode(body.pin());
        e.pinFailedAttempts = 0;
        e.pinLockedUntil = null;
    }

    @DeleteMapping("/{id}/pin")
    @PreAuthorize("hasRole('OWNER')")
    @ResponseStatus(HttpStatus.NO_CONTENT)
    @Transactional
    public void clearPin(@PathVariable String id) {
        UUID studioId = CurrentUser.get().studioId();
        lock.lock(studioId);
        Employee e = employees.findByStudioIdAndClientId(studioId, id)
                .orElseThrow(() -> ApiException.notFound("Team member"));
        e.pinHash = null;
    }

    static void validateClientId(String id) {
        if (id == null || !id.matches("^[A-Za-z0-9_.:\\-]{1,80}$")) {
            throw ApiException.badRequest("Invalid id");
        }
    }
}
