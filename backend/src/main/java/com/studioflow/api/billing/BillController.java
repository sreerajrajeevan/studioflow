package com.studioflow.api.billing;

import com.studioflow.api.billing.BillDtos.BillDto;
import com.studioflow.api.billing.BillDtos.CreateBill;
import com.studioflow.api.billing.BillDtos.VoidRequest;
import com.studioflow.api.common.CurrentUser;
import jakarta.validation.Valid;
import java.time.Instant;
import java.time.LocalDate;
import java.time.ZoneOffset;
import java.util.List;
import org.springframework.data.domain.PageRequest;
import org.springframework.format.annotation.DateTimeFormat;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

@RestController
@RequestMapping("/api/v1/bills")
public class BillController {

    private final BillingService billing;
    private final BillRepository bills;

    public BillController(BillingService billing, BillRepository bills) {
        this.billing = billing;
        this.bills = bills;
    }

    /** 201 for a new bill, 200 when the same bill id was already committed. */
    @PostMapping
    public ResponseEntity<BillDto> create(@Valid @RequestBody CreateBill request) {
        BillingService.CreateResult result = billing.create(request);
        return ResponseEntity.status(result.created() ? HttpStatus.CREATED : HttpStatus.OK)
                .body(result.bill());
    }

    @GetMapping
    @Transactional(readOnly = true)
    public List<BillDto> search(
            @RequestParam(required = false) @DateTimeFormat(iso = DateTimeFormat.ISO.DATE) LocalDate from,
            @RequestParam(required = false) @DateTimeFormat(iso = DateTimeFormat.ISO.DATE) LocalDate to,
            @RequestParam(required = false, defaultValue = "") String q,
            @RequestParam(required = false, defaultValue = "200") int limit) {
        Instant start = from == null ? Instant.EPOCH : from.atStartOfDay().toInstant(ZoneOffset.UTC);
        Instant end = to == null
                ? Instant.now().plusSeconds(86_400)
                : to.plusDays(1).atStartOfDay().toInstant(ZoneOffset.UTC);
        String like = q.isBlank() ? "" : "%" + q.trim().toLowerCase() + "%";
        return bills.search(CurrentUser.get().studioId(), start, end, like,
                        PageRequest.of(0, Math.max(1, Math.min(limit, 1000))))
                .stream().map(billing::toDto).toList();
    }

    @GetMapping("/{id}")
    public BillDto get(@PathVariable String id) {
        return billing.get(id);
    }

    @PostMapping("/{id}/void")
    @PreAuthorize("hasRole('OWNER')")
    public BillDto voidBill(@PathVariable String id, @Valid @RequestBody VoidRequest request) {
        return billing.voidBill(id, request.reason());
    }

    @PostMapping("/{id}/payments/{paymentId}/confirm")
    public BillDto confirmPayment(@PathVariable String id, @PathVariable String paymentId) {
        return billing.confirmPayment(id, paymentId);
    }
}
