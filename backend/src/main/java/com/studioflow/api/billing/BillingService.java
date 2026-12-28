package com.studioflow.api.billing;

import com.fasterxml.jackson.core.JsonProcessingException;
import com.fasterxml.jackson.core.type.TypeReference;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.studioflow.api.billing.BillDtos.BillDto;
import com.studioflow.api.billing.BillDtos.CreateBill;
import com.studioflow.api.billing.BillDtos.Line;
import com.studioflow.api.billing.BillDtos.Payment;
import com.studioflow.api.common.ApiException;
import com.studioflow.api.common.CurrentUser;
import com.studioflow.api.common.MoneyEngine;
import com.studioflow.api.common.StudioWriteLock;
import com.studioflow.api.notify.CustomAmountNotifier;
import com.studioflow.api.studio.Studio;
import com.studioflow.api.studio.StudioRepository;
import java.time.Instant;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.UUID;
import org.springframework.context.ApplicationEventPublisher;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

@Service
public class BillingService {

    public record CreateResult(BillDto bill, boolean created) {
    }

    private static final TypeReference<List<Line>> LINES = new TypeReference<>() {
    };
    private static final TypeReference<List<Payment>> PAYMENTS = new TypeReference<>() {
    };
    private static final TypeReference<Map<String, Object>> MAP = new TypeReference<>() {
    };

    private final BillRepository bills;
    private final StudioRepository studios;
    private final StudioWriteLock lock;
    private final JdbcTemplate jdbc;
    private final ObjectMapper json;
    private final ApplicationEventPublisher events;

    public BillingService(BillRepository bills, StudioRepository studios, StudioWriteLock lock,
                          JdbcTemplate jdbc, ObjectMapper json, ApplicationEventPublisher events) {
        this.bills = bills;
        this.studios = studios;
        this.lock = lock;
        this.jdbc = jdbc;
        this.json = json;
        this.events = events;
    }

    /**
     * Commits a bill and assigns its official invoice number. Idempotent on
     * the client's bill id: re-sending the same bill (a retry after a lost
     * response, or an outbox replay) returns the original — never a second
     * bill or a second number.
     */
    @Transactional
    public CreateResult create(CreateBill request) {
        CurrentUser user = CurrentUser.get();
        UUID studioId = user.studioId();
        lock.lock(studioId);
        var existing = bills.findByStudioIdAndClientId(studioId, request.id());
        if (existing.isPresent()) {
            return new CreateResult(toDto(existing.get()), false);
        }

        MoneyEngine.Totals totals = MoneyEngine.calculate(
                request.lines().stream()
                        .map(l -> new MoneyEngine.Line(l.priceMinor(), l.quantity()))
                        .toList(),
                request.discountPercent(), request.flatDiscountMinor(), request.taxBasisPoints());
        if (totals.totalMinor() != request.totalMinor()) {
            throw ApiException.unprocessable(
                    "Bill total does not match: expected " + totals.totalMinor()
                            + " but the app sent " + request.totalMinor());
        }
        List<Payment> payments = request.payments() == null ? List.of() : request.payments();
        Set<String> paymentIds = new HashSet<>();
        long paid = 0;
        for (Payment p : payments) {
            if (!paymentIds.add(p.id())) {
                throw ApiException.unprocessable("Duplicate payment id " + p.id());
            }
            if ("VERIFIED_PROVIDER".equals(p.status())) {
                throw ApiException.unprocessable(
                        "Only a payment provider can mark a payment as verified");
            }
            paid += p.amountMinor();
        }
        if (paid > totals.totalMinor()) {
            throw ApiException.unprocessable("Payments exceed the bill total");
        }

        Studio studio = studios.findById(studioId).orElseThrow(() -> ApiException.notFound("Studio"));
        Instant now = Instant.now();
        Bill bill = new Bill();
        bill.id = UUID.randomUUID();
        bill.studioId = studioId;
        bill.clientId = request.id();
        bill.invoiceNumber = nextInvoiceNumber(studioId, studio.invoicePrefix, now);
        bill.currency = request.currency() == null ? "INR" : request.currency();
        bill.customerName = trimOrEmpty(request.customerName());
        bill.customerPhone = trimOrEmpty(request.customerPhone());
        bill.customerNotes = trimOrEmpty(request.customerNotes());
        bill.billingEmployeeClientId = request.billingEmployeeId();
        bill.billingEmployeeName = request.billingEmployeeName();
        bill.studioSnapshotJson = write(request.studioSnapshot() == null
                ? Map.of("businessName", studio.name)
                : request.studioSnapshot());
        bill.linesJson = write(request.lines());
        bill.paymentsJson = write(payments);
        bill.subtotalMinor = totals.subtotalMinor();
        bill.discountPercent = request.discountPercent();
        bill.flatDiscountMinor = request.flatDiscountMinor();
        bill.discountMinor = totals.discountMinor();
        bill.taxBasisPoints = request.taxBasisPoints();
        bill.taxMinor = totals.taxMinor();
        bill.totalMinor = totals.totalMinor();
        bill.paymentStatus = paymentStatus(payments, totals.totalMinor());
        bill.createdAt = request.createdAt() == null || request.createdAt().isAfter(now)
                ? now : request.createdAt();
        bill.finalizedAt = now;
        bills.save(bill);
        // Owner heads-up for typed custom amounts (special prices).
        // Published only on first creation — the idempotent replay
        // above returns early — so the owner is told exactly once,
        // when the bill first reaches the server (offline bills sync
        // later and notify then). Delivery is after-commit and
        // fire-and-forget; it can never block or fail the bill.
        var customLines = request.lines().stream()
                .filter(l -> l.serviceId() != null && l.serviceId().startsWith("custom:"))
                .map(l -> new CustomAmountNotifier.CustomLine(
                        l.serviceName(), l.priceMinor() * l.quantity(),
                        l.customReason()))
                .toList();
        if (!customLines.isEmpty()) {
            events.publishEvent(new CustomAmountNotifier.CustomAmountBilled(
                    studioId, bill.clientId, bill.invoiceNumber,
                    bill.billingEmployeeName, customLines, bill.totalMinor,
                    bill.currency, request.originDeviceId()));
        }
        return new CreateResult(toDto(bill), true);
    }

    @Transactional
    public BillDto voidBill(String clientId, String reason) {
        CurrentUser user = CurrentUser.get();
        lock.lock(user.studioId());
        Bill bill = find(user.studioId(), clientId);
        if ("VOIDED".equals(bill.status)) {
            return toDto(bill);
        }
        bill.status = "VOIDED";
        bill.voidedAt = Instant.now();
        bill.voidReason = reason.trim();
        bill.voidedBy = user.actorLabel();
        return toDto(bill);
    }

    @Transactional
    public BillDto confirmPayment(String clientId, String paymentId) {
        CurrentUser user = CurrentUser.get();
        lock.lock(user.studioId());
        Bill bill = find(user.studioId(), clientId);
        if ("VOIDED".equals(bill.status)) {
            throw ApiException.conflict("This bill is voided");
        }
        List<Payment> payments = new ArrayList<>(read(bill.paymentsJson, PAYMENTS));
        boolean found = false;
        for (int i = 0; i < payments.size(); i++) {
            Payment p = payments.get(i);
            if (p.id().equals(paymentId)) {
                found = true;
                if ("PENDING".equals(p.status())) {
                    payments.set(i, new Payment(p.id(), p.method(), p.amountMinor(), "CONFIRMED_MANUAL",
                            user.actorLabel(), Instant.now(), p.createdAt()));
                }
            }
        }
        if (!found) {
            throw ApiException.notFound("Payment");
        }
        bill.paymentsJson = write(payments);
        bill.paymentStatus = paymentStatus(payments, bill.totalMinor);
        return toDto(bill);
    }

    @Transactional(readOnly = true)
    public BillDto get(String clientId) {
        return toDto(find(CurrentUser.get().studioId(), clientId));
    }

    private Bill find(UUID studioId, String clientId) {
        return bills.findByStudioIdAndClientId(studioId, clientId)
                .orElseThrow(() -> ApiException.notFound("Bill"));
    }

    /** Gap-free per studio, prefix and year: PREFIX-2026-000042. */
    private String nextInvoiceNumber(UUID studioId, String prefix, Instant now) {
        int year = now.atZone(ZoneOffset.UTC).getYear();
        Integer value = jdbc.queryForObject("""
                INSERT INTO invoice_counters (studio_id, prefix, year, last_value)
                VALUES (?, ?, ?, 1)
                ON CONFLICT (studio_id, prefix, year)
                DO UPDATE SET last_value = invoice_counters.last_value + 1
                RETURNING last_value""", Integer.class, studioId, prefix, year);
        return String.format("%s-%d-%06d", prefix, year, value);
    }

    static String paymentStatus(List<Payment> payments, long total) {
        long confirmed = 0;
        boolean anyPending = false;
        for (Payment p : payments) {
            if ("PENDING".equals(p.status())) {
                anyPending = true;
            } else {
                confirmed += p.amountMinor();
            }
        }
        if (total == 0) {
            return "CONFIRMED_MANUAL";
        }
        return !anyPending && confirmed >= total ? "CONFIRMED_MANUAL" : "PENDING";
    }

    /** Public for the sync endpoint (same mapping as every bill response). */
    public BillDto toDtoForSync(Bill b) {
        return toDto(b);
    }

    BillDto toDto(Bill b) {
        return new BillDto(b.clientId, b.invoiceNumber, b.currency, b.customerName, b.customerPhone,
                b.customerNotes, b.billingEmployeeClientId, b.billingEmployeeName,
                read(b.studioSnapshotJson, MAP), read(b.linesJson, LINES), read(b.paymentsJson, PAYMENTS),
                b.subtotalMinor, b.discountPercent, b.flatDiscountMinor, b.discountMinor,
                b.taxBasisPoints, b.taxMinor, b.totalMinor, b.status, b.paymentStatus, b.createdAt,
                b.finalizedAt, b.voidedAt, b.voidReason, b.voidedBy, b.changeSeq);
    }

    private String write(Object value) {
        try {
            return json.writeValueAsString(value);
        } catch (JsonProcessingException e) {
            throw new IllegalStateException(e);
        }
    }

    private <T> T read(String value, TypeReference<T> type) {
        try {
            return json.readValue(value == null ? "null" : value, type);
        } catch (JsonProcessingException e) {
            throw new IllegalStateException(e);
        }
    }

    private static String trimOrEmpty(String value) {
        return value == null ? "" : value.trim();
    }
}
