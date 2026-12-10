package com.studioflow.api.sync;

import com.studioflow.api.billing.BillDtos.BillDto;
import com.studioflow.api.billing.BillRepository;
import com.studioflow.api.billing.BillingService;
import com.studioflow.api.catalog.CatalogController.CategoryDto;
import com.studioflow.api.catalog.CatalogController.ServiceDto;
import com.studioflow.api.catalog.ServiceCategoryRepository;
import com.studioflow.api.catalog.ServiceItemRepository;
import com.studioflow.api.common.CurrentUser;
import com.studioflow.api.payroll.AdvanceController.AdvanceDto;
import com.studioflow.api.payroll.SalaryAdvanceRepository;
import com.studioflow.api.studio.StudioController.StudioDto;
import com.studioflow.api.studio.StudioRepository;
import com.studioflow.api.team.AttendanceController.AttendanceDto;
import com.studioflow.api.team.AttendanceRepository;
import com.studioflow.api.team.EmployeeController.EmployeeDto;
import com.studioflow.api.team.EmployeeRepository;
import java.util.ArrayList;
import java.util.List;
import java.util.UUID;
import java.util.function.ToLongFunction;
import org.springframework.data.domain.PageRequest;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

/**
 * Pull side of sync: everything in the caller's studio that changed after
 * a cursor. The app stores the returned cursor and asks again with it;
 * {@code hasMore} means "call again right away".
 *
 * <p>Correctness: change_seq is stamped while the studio write lock is
 * held, so within a studio it increases in commit order — a row can never
 * appear later with a smaller number than a cursor already handed out.
 */
@RestController
@RequestMapping("/api/v1/sync")
public class SyncController {

    public record Changes(
            long cursor,
            boolean hasMore,
            StudioDto studio,
            List<CategoryDto> categories,
            List<ServiceDto> services,
            List<EmployeeDto> employees,
            List<AttendanceDto> attendance,
            List<BillDto> bills,
            List<AdvanceDto> advances) {
    }

    private final StudioRepository studios;
    private final ServiceCategoryRepository categories;
    private final ServiceItemRepository services;
    private final EmployeeRepository employees;
    private final AttendanceRepository attendance;
    private final BillRepository bills;
    private final BillingService billing;
    private final SalaryAdvanceRepository advances;

    public SyncController(StudioRepository studios, ServiceCategoryRepository categories,
                          ServiceItemRepository services, EmployeeRepository employees,
                          AttendanceRepository attendance, BillRepository bills,
                          BillingService billing, SalaryAdvanceRepository advances) {
        this.studios = studios;
        this.categories = categories;
        this.services = services;
        this.employees = employees;
        this.attendance = attendance;
        this.bills = bills;
        this.billing = billing;
        this.advances = advances;
    }

    @GetMapping("/changes")
    @Transactional(readOnly = true)
    public Changes changes(@RequestParam(defaultValue = "0") long since,
                           @RequestParam(defaultValue = "500") int limit) {
        CurrentUser user = CurrentUser.get();
        UUID studioId = user.studioId();
        int page = Math.max(1, Math.min(limit, 1000));
        PageRequest first = PageRequest.of(0, page);

        var studioRows = studios.changedSince(studioId, since);
        var categoryRows = categories.changedSince(studioId, since, first);
        var serviceRows = services.changedSince(studioId, since, first);
        var employeeRows = employees.changedSince(studioId, since, first);
        var attendanceRows = attendance.changedSince(studioId, since, first);
        var billRows = bills.changedSince(studioId, since, first);
        var advanceRows = advances.changedSince(studioId, since, first);

        // If any list was cut at the page size, only rows up to the smallest
        // "last seq" among the cut lists are complete; trim everything to it.
        long cap = Long.MAX_VALUE;
        boolean hasMore = false;
        cap = capOf(categoryRows, page, c -> c.changeSeq, cap);
        cap = capOf(serviceRows, page, s -> s.changeSeq, cap);
        cap = capOf(employeeRows, page, e -> e.changeSeq, cap);
        cap = capOf(attendanceRows, page, a -> a.changeSeq, cap);
        cap = capOf(billRows, page, b -> b.changeSeq, cap);
        cap = capOf(advanceRows, page, a -> a.changeSeq, cap);
        if (cap != Long.MAX_VALUE) {
            hasMore = true;
        }
        final long limitSeq = cap;

        long cursor = since;
        List<CategoryDto> cats = new ArrayList<>();
        for (var c : categoryRows) {
            if (c.changeSeq <= limitSeq) {
                cats.add(CategoryDto.of(c));
                cursor = Math.max(cursor, c.changeSeq);
            }
        }
        List<ServiceDto> svcs = new ArrayList<>();
        for (var s : serviceRows) {
            if (s.changeSeq <= limitSeq) {
                svcs.add(ServiceDto.of(s));
                cursor = Math.max(cursor, s.changeSeq);
            }
        }
        List<EmployeeDto> emps = new ArrayList<>();
        for (var e : employeeRows) {
            if (e.changeSeq <= limitSeq) {
                emps.add(EmployeeDto.of(e, user.isOwner() || e.clientId.equals(user.employeeId())));
                cursor = Math.max(cursor, e.changeSeq);
            }
        }
        List<AttendanceDto> att = new ArrayList<>();
        for (var a : attendanceRows) {
            if (a.changeSeq <= limitSeq) {
                att.add(AttendanceDto.of(a));
                cursor = Math.max(cursor, a.changeSeq);
            }
        }
        List<BillDto> bls = new ArrayList<>();
        for (var b : billRows) {
            if (b.changeSeq <= limitSeq) {
                bls.add(billing.toDtoForSync(b));
                cursor = Math.max(cursor, b.changeSeq);
            }
        }
        List<AdvanceDto> adv = new ArrayList<>();
        for (var a : advanceRows) {
            if (a.changeSeq <= limitSeq) {
                // Staff see only their own advances; the cursor still
                // moves past everyone's.
                if (user.isOwner() || a.employeeClientId.equals(user.employeeId())) {
                    adv.add(AdvanceDto.of(a));
                }
                cursor = Math.max(cursor, a.changeSeq);
            }
        }
        StudioDto studio = null;
        for (var s : studioRows) {
            if (s.changeSeq <= limitSeq) {
                studio = StudioDto.of(s);
                cursor = Math.max(cursor, s.changeSeq);
            }
        }
        return new Changes(cursor, hasMore, studio, cats, svcs, emps, att, bls, adv);
    }

    private static <T> long capOf(List<T> rows, int page, ToLongFunction<T> seq, long cap) {
        if (rows.size() < page || rows.isEmpty()) {
            return cap;
        }
        return Math.min(cap, seq.applyAsLong(rows.get(rows.size() - 1)));
    }
}
