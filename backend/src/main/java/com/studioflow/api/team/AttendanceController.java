package com.studioflow.api.team;

import com.studioflow.api.common.ApiException;
import com.studioflow.api.common.CurrentUser;
import com.studioflow.api.common.StudioWriteLock;
import jakarta.validation.Valid;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Pattern;
import java.time.LocalDate;
import java.util.List;
import java.util.UUID;
import org.springframework.format.annotation.DateTimeFormat;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

/** Daily attendance. Owners and staff may mark; the latest mark wins. */
@RestController
@RequestMapping("/api/v1/attendance")
public class AttendanceController {

    public record AttendanceDto(String employeeId, LocalDate date, String status, String markedBy,
                                Long changeSeq) {
        public static AttendanceDto of(AttendanceRecord a) {
            return new AttendanceDto(a.employeeClientId, a.dateKey, a.status, a.markedBy, a.changeSeq);
        }
    }

    public record MarkRequest(
            @NotBlank @Pattern(regexp = "PRESENT|ABSENT|HALF_DAY|LEAVE") String status) {
    }

    private final AttendanceRepository attendance;
    private final EmployeeRepository employees;
    private final StudioWriteLock lock;

    public AttendanceController(AttendanceRepository attendance, EmployeeRepository employees,
                                StudioWriteLock lock) {
        this.attendance = attendance;
        this.employees = employees;
        this.lock = lock;
    }

    @GetMapping
    public List<AttendanceDto> forDate(
            @RequestParam @DateTimeFormat(iso = DateTimeFormat.ISO.DATE) LocalDate date) {
        return attendance.findByStudioIdAndDateKey(CurrentUser.get().studioId(), date).stream()
                .map(AttendanceDto::of)
                .toList();
    }

    @PutMapping("/{date}/{employeeId}")
    @Transactional
    public AttendanceDto mark(
            @PathVariable @DateTimeFormat(iso = DateTimeFormat.ISO.DATE) LocalDate date,
            @PathVariable String employeeId,
            @Valid @RequestBody MarkRequest body) {
        CurrentUser user = CurrentUser.get();
        lock.lock(user.studioId());
        employees.findByStudioIdAndClientId(user.studioId(), employeeId)
                .orElseThrow(() -> ApiException.notFound("Team member"));
        AttendanceRecord record = attendance
                .findByStudioIdAndEmployeeClientIdAndDateKey(user.studioId(), employeeId, date)
                .orElseGet(() -> {
                    AttendanceRecord created = new AttendanceRecord();
                    created.id = UUID.randomUUID();
                    created.studioId = user.studioId();
                    created.employeeClientId = employeeId;
                    created.dateKey = date;
                    return created;
                });
        record.status = body.status();
        record.markedBy = user.actorLabel();
        return AttendanceDto.of(attendance.save(record));
    }
}
