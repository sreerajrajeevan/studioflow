package com.studioflow.api.billing;

import jakarta.validation.Valid;
import jakarta.validation.constraints.Max;
import jakarta.validation.constraints.Min;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotEmpty;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Pattern;
import jakarta.validation.constraints.Size;
import java.time.Instant;
import java.util.List;
import java.util.Map;

public final class BillDtos {

    private BillDtos() {
    }

    public record Line(
            @NotBlank @Size(max = 120) String serviceId,
            @NotBlank @Size(max = 80) String serviceName,
            @Min(0) long priceMinor,
            @Min(1) @Max(999) int quantity,
            Integer durationMinutes,
            String employeeId,
            String employeeName,
            @Size(max = 200) String customReason) {
    }

    public record Payment(
            @NotBlank @Size(max = 120) String id,
            @NotBlank @Pattern(regexp = "UPI|CASH|CARD") String method,
            @Min(1) long amountMinor,
            @NotBlank @Pattern(regexp = "PENDING|CONFIRMED_MANUAL|VERIFIED_PROVIDER") String status,
            String confirmedBy,
            Instant confirmedAt,
            Instant createdAt) {
    }

    /** What the app uploads when a bill is finalized (online or later from its outbox). */
    public record CreateBill(
            @NotBlank @Size(max = 120) String id,
            @Size(max = 120) String customerName,
            @Size(max = 30) String customerPhone,
            @Size(max = 500) String customerNotes,
            String billingEmployeeId,
            String billingEmployeeName,
            @NotEmpty @Size(max = 200) List<@Valid Line> lines,
            @Min(0) @Max(100) int discountPercent,
            @Min(0) long flatDiscountMinor,
            @Min(0) @Max(10000) int taxBasisPoints,
            List<@Valid Payment> payments,
            @NotNull Long totalMinor,
            @Pattern(regexp = "^[A-Z]{3}$") String currency,
            Instant createdAt,
            Map<String, Object> studioSnapshot,
            @Size(max = 120) String originDeviceId) {
    }

    public record VoidRequest(@NotBlank @Size(max = 300) String reason) {
    }

    public record BillDto(
            String id,
            String invoiceNumber,
            String currency,
            String customerName,
            String customerPhone,
            String customerNotes,
            String billingEmployeeId,
            String billingEmployeeName,
            Map<String, Object> studioSnapshot,
            List<Line> lines,
            List<Payment> payments,
            long subtotalMinor,
            int discountPercent,
            long flatDiscountMinor,
            long discountMinor,
            int taxBasisPoints,
            long taxMinor,
            long totalMinor,
            String status,
            String paymentStatus,
            Instant createdAt,
            Instant finalizedAt,
            Instant voidedAt,
            String voidReason,
            String voidedBy,
            Long changeSeq) {
    }
}
