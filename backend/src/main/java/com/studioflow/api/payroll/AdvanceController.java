package com.studioflow.api.payroll;

import com.studioflow.api.common.ApiException;
import com.studioflow.api.common.CurrentUser;
import com.studioflow.api.common.StudioWriteLock;
import com.studioflow.api.notify.AdvanceNotifier;
import com.studioflow.api.studio.StudioRepository;
import com.studioflow.api.team.Employee;
import com.studioflow.api.team.EmployeeRepository;
import jakarta.validation.Valid;
import jakarta.validation.constraints.Min;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Pattern;
import jakarta.validation.constraints.Size;
import java.time.Instant;
import java.time.LocalDate;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.UUID;
import org.springframework.context.ApplicationEventPublisher;
import org.springframework.http.HttpStatus;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

/**
 * Salary advances. The device that creates an entry chooses its id, so a
 * retried upload is idempotent. Rules:
 * <ul>
 *   <li>Amounts, people and reversal links never change once stored.</li>
 *   <li>A request moves PENDING → APPROVED or DECLINED exactly once, and
 *       only the owner decides. Repeating the same outcome is a no-op.</li>
 *   <li>Staff may only create their own entries: PENDING, or APPROVED when
 *       the studio lets staff take advances within their limit
 *       ({@code profile.advancePolicy.approval = "automatic"}).</li>
 *   <li>Only the owner reverses, only a given advance, and only once.</li>
 *   <li>Staff see only their own advances.</li>
 * </ul>
 */
@RestController
@RequestMapping("/api/v1/advances")
public class AdvanceController {

    public static final String PENDING = "PENDING";
    public static final String APPROVED = "APPROVED";
    public static final String DECLINED = "DECLINED";

    public record AdvanceDto(
            String id,
            String employeeId,
            long amountMinor,
            LocalDate date,
            Instant recordedAt,
            String method,
            String notes,
            String recordedBy,
            String reversalOfId,
            String status,
            String decidedBy,
            Instant decidedAt,
            String decisionNote,
            Long changeSeq) {
        public static AdvanceDto of(SalaryAdvance a) {
            return new AdvanceDto(a.clientId, a.employeeClientId, a.amountMinor, a.businessDate,
                    a.recordedAt, a.method, a.notes, a.recordedBy, a.reversalOfClientId, a.status,
                    a.decidedBy, a.decidedAt, a.decisionNote, a.changeSeq);
        }
    }

    public record AdvanceUpsert(
            @NotBlank @Size(max = 80) String employeeId,
            @NotNull @Min(1) Long amountMinor,
            @NotNull LocalDate date,
            Instant recordedAt,
            @NotBlank @Pattern(regexp = "CASH|UPI|OTHER") String method,
            @Size(max = 500) String notes,
            @Size(max = 120) String recordedBy,
            @Size(max = 80) String reversalOfId,
            @NotBlank @Pattern(regexp = "PENDING|APPROVED|DECLINED") String status,
            @Size(max = 120) String decidedBy,
            Instant decidedAt,
            @Size(max = 500) String decisionNote,
            /** STAFF when a staff member made it (from "My pay"), else OWNER. */
            @Pattern(regexp = "STAFF|OWNER") String source,
            /** The device it was made on — it isn't notified about itself. */
            @Size(max = 120) String originDeviceId) {
    }

    private final SalaryAdvanceRepository advances;
    private final EmployeeRepository employees;
    private final StudioRepository studios;
    private final StudioWriteLock lock;
    private final ApplicationEventPublisher events;

    public AdvanceController(SalaryAdvanceRepository advances, EmployeeRepository employees,
                             StudioRepository studios, StudioWriteLock lock,
                             ApplicationEventPublisher events) {
        this.advances = advances;
        this.employees = employees;
        this.studios = studios;
        this.lock = lock;
        this.events = events;
    }

    /** Pending requests (owner: everyone's; staff: their own). */
    @GetMapping
    @Transactional(readOnly = true)
    public List<AdvanceDto> list(@RequestParam(required = false) String status,
                                 @RequestParam(required = false) String employeeId) {
        CurrentUser user = CurrentUser.get();
        String who = user.isOwner() ? employeeId : user.employeeId();
        List<SalaryAdvance> rows = who != null
                ? advances.findByStudioIdAndEmployeeClientIdOrderByRecordedAtDesc(user.studioId(), who)
                : advances.findByStudioIdAndStatusOrderByRecordedAtAsc(
                        user.studioId(), status == null ? PENDING : status);
        return rows.stream()
                .filter(a -> status == null || status.equals(a.status))
                .map(AdvanceDto::of)
                .toList();
    }

    @PutMapping("/{id}")
    @Transactional
    public AdvanceDto upsert(@PathVariable String id, @Valid @RequestBody AdvanceUpsert body) {
        CurrentUser user = CurrentUser.get();
        UUID studioId = user.studioId();
        lock.lock(studioId);
        if (!user.isOwner() && !body.employeeId().equals(user.employeeId())) {
            throw new ApiException(HttpStatus.FORBIDDEN, "You can only ask for your own advance.");
        }
        Employee employee = employees.findByStudioIdAndClientId(studioId, body.employeeId())
                .orElseThrow(() -> ApiException.notFound("Team member"));

        SalaryAdvance existing = advances.findByStudioIdAndClientId(studioId, id).orElse(null);
        if (existing == null) {
            SalaryAdvance saved = advances.save(create(user, id, body));
            boolean byStaff = !user.isOwner() || "STAFF".equals(body.source());
            if (byStaff && saved.reversalOfClientId == null && !DECLINED.equals(saved.status)) {
                // The owner's phones hear about it once it is committed.
                events.publishEvent(new AdvanceNotifier.StaffAdvance(studioId, saved.clientId, employee.name,
                        saved.amountMinor, currencyOf(studioId), PENDING.equals(saved.status),
                        saved.notes, body.originDeviceId()));
            }
            return AdvanceDto.of(saved);
        }
        if (!existing.employeeClientId.equals(body.employeeId())
                || existing.amountMinor != body.amountMinor()
                || !Objects.equals(existing.reversalOfClientId, body.reversalOfId())) {
            throw ApiException.conflict("An advance cannot be changed. Reverse it instead.");
        }
        if (existing.status.equals(body.status())) {
            return AdvanceDto.of(existing); // a retried upload
        }
        if (!PENDING.equals(existing.status)) {
            throw ApiException.conflict(APPROVED.equals(existing.status)
                    ? "This request was already approved."
                    : "This request was already declined.");
        }
        if (!user.isOwner()) {
            throw new ApiException(HttpStatus.FORBIDDEN, "Only the owner can approve or decline.");
        }
        if (PENDING.equals(body.status())) {
            return AdvanceDto.of(existing);
        }
        existing.status = body.status();
        existing.decidedBy = blankTo(body.decidedBy(), user.actorLabel());
        existing.decidedAt = body.decidedAt() != null ? body.decidedAt() : Instant.now();
        existing.decisionNote = blankTo(body.decisionNote(), null);
        if (APPROVED.equals(body.status())) {
            // How it was given, and the month it is deducted in, are set
            // when the money is handed over.
            existing.method = body.method();
            existing.businessDate = body.date();
        }
        return AdvanceDto.of(advances.save(existing));
    }

    private SalaryAdvance create(CurrentUser user, String id, AdvanceUpsert body) {
        if (body.reversalOfId() != null) {
            if (!user.isOwner()) {
                throw new ApiException(HttpStatus.FORBIDDEN, "Only the owner can reverse an advance.");
            }
            SalaryAdvance original = advances.findByStudioIdAndClientId(user.studioId(), body.reversalOfId())
                    .orElseThrow(() -> ApiException.notFound("Advance"));
            if (original.reversalOfClientId != null || !APPROVED.equals(original.status)
                    || !original.employeeClientId.equals(body.employeeId())
                    || original.amountMinor != body.amountMinor()
                    || !APPROVED.equals(body.status())) {
                throw ApiException.unprocessable("Only a given advance can be reversed, in full.");
            }
            if (advances.findByStudioIdAndReversalOfClientId(user.studioId(), body.reversalOfId()).isPresent()) {
                throw ApiException.conflict("This advance is already reversed.");
            }
        } else if (!user.isOwner()) {
            boolean ok = PENDING.equals(body.status())
                    || (APPROVED.equals(body.status()) && staffMayTakeDirectly(user.studioId()));
            if (!ok) {
                throw new ApiException(HttpStatus.FORBIDDEN,
                        "Your advance has to be approved by the owner.");
            }
        }
        SalaryAdvance a = new SalaryAdvance();
        a.id = UUID.randomUUID();
        a.studioId = user.studioId();
        a.clientId = id;
        a.employeeClientId = body.employeeId();
        a.amountMinor = body.amountMinor();
        a.businessDate = body.date();
        a.recordedAt = body.recordedAt() != null ? body.recordedAt() : Instant.now();
        a.method = body.method();
        a.notes = blankTo(body.notes(), null);
        a.recordedBy = blankTo(body.recordedBy(), user.actorLabel());
        a.reversalOfClientId = body.reversalOfId();
        a.status = body.status();
        if (!PENDING.equals(body.status())) {
            a.decidedBy = blankTo(body.decidedBy(), user.actorLabel());
            a.decidedAt = body.decidedAt() != null ? body.decidedAt() : a.recordedAt;
            a.decisionNote = blankTo(body.decisionNote(), null);
        }
        return a;
    }

    private String currencyOf(UUID studioId) {
        return studios.findById(studioId)
                .map(s -> s.profile == null ? null : s.profile.get("currencyCode"))
                .filter(String.class::isInstance)
                .map(String.class::cast)
                .orElse("INR");
    }

    /** The studio lets staff take advances within their limit. */
    private boolean staffMayTakeDirectly(UUID studioId) {
        return studios.findById(studioId)
                .map(s -> s.profile == null ? null : s.profile.get("advancePolicy"))
                .filter(Map.class::isInstance)
                .map(p -> "automatic".equals(((Map<?, ?>) p).get("approval")))
                .orElse(false);
    }

    private static String blankTo(String value, String fallback) {
        return value == null || value.isBlank() ? fallback : value.trim();
    }
}
