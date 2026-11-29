package com.studioflow.api;

import static org.assertj.core.api.Assertions.assertThat;

import com.fasterxml.jackson.databind.JsonNode;
import java.time.Year;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.Callable;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import org.junit.jupiter.api.Test;

class BillingIntegrationTest extends IntegrationTestBase {

    private static String year() {
        return String.valueOf(Year.now(ZoneOffset.UTC).getValue());
    }

    @Test
    void billsGetSequentialServerInvoiceNumbersAndAreIdempotent() throws Exception {
        Session s = registerStudio("Billing Studio");
        seedCatalogAndTeam(s);

        JsonNode first = postJson("/api/v1/bills", s.token(), bill("draft-a", 30000, 2, 60000), 201);
        assertThat(first.get("invoiceNumber").asText()).isEqualTo("INV-" + year() + "-000001");
        assertThat(first.get("totalMinor").asLong()).isEqualTo(60000);
        assertThat(first.get("paymentStatus").asText()).isEqualTo("PENDING");

        JsonNode second = postJson("/api/v1/bills", s.token(), bill("draft-b", 30000, 1, 30000), 201);
        assertThat(second.get("invoiceNumber").asText()).isEqualTo("INV-" + year() + "-000002");

        // A retry of the same bill returns the original, not a new number.
        JsonNode retry = postJson("/api/v1/bills", s.token(), bill("draft-a", 30000, 2, 60000), 200);
        assertThat(retry.get("invoiceNumber").asText()).isEqualTo(first.get("invoiceNumber").asText());
    }

    @Test
    void totalsArePinnedToTheMoneyEngine() throws Exception {
        Session s = registerStudio("Strict Studio");
        seedCatalogAndTeam(s);
        // App claims 50000 for 2 x 300.00 — refused.
        postJson("/api/v1/bills", s.token(), bill("draft-x", 30000, 2, 50000), 422);
        // Payments above the total — refused.
        var overpaid = new java.util.LinkedHashMap<>(bill("draft-y", 30000, 1, 30000));
        overpaid.put("payments", List.of(Map.of(
                "id", "p", "method", "CASH", "amountMinor", 40000, "status", "CONFIRMED_MANUAL")));
        postJson("/api/v1/bills", s.token(), overpaid, 422);
        // The app may not claim provider verification.
        var verified = new java.util.LinkedHashMap<>(bill("draft-z", 30000, 1, 30000));
        verified.put("payments", List.of(Map.of(
                "id", "p", "method", "UPI", "amountMinor", 30000, "status", "VERIFIED_PROVIDER")));
        postJson("/api/v1/bills", s.token(), verified, 422);
    }

    @Test
    void paymentsAreConfirmedAndOnlyOwnersVoid() throws Exception {
        Session s = registerStudio("Confirm Studio");
        seedCatalogAndTeam(s);
        postJson("/api/v1/bills", s.token(), bill("draft-c", 30000, 1, 30000), 201);
        String staff = postJson("/api/v1/auth/staff-session", s.token(),
                Map.of("employeeId", "emp_1", "pin", "1234"), 200).get("accessToken").asText();

        JsonNode confirmed = postJson("/api/v1/bills/draft-c/payments/draft-c-p1/confirm", staff, null, 200);
        assertThat(confirmed.get("paymentStatus").asText()).isEqualTo("CONFIRMED_MANUAL");
        assertThat(confirmed.get("payments").get(0).get("confirmedBy").asText()).startsWith("Staff: ");

        postJson("/api/v1/bills/draft-c/void", staff, Map.of("reason", "mistake"), 403);
        JsonNode voided = postJson("/api/v1/bills/draft-c/void", s.token(), Map.of("reason", "Wrong customer"), 200);
        assertThat(voided.get("status").asText()).isEqualTo("VOIDED");
        assertThat(voided.get("voidReason").asText()).isEqualTo("Wrong customer");
    }

    @Test
    void concurrentBillsNeverShareOrSkipANumber() throws Exception {
        Session s = registerStudio("Busy Studio");
        seedCatalogAndTeam(s);
        ExecutorService pool = Executors.newFixedThreadPool(8);
        try {
            List<Future<String>> results = new ArrayList<>();
            for (int i = 0; i < 20; i++) {
                final String id = "draft-par-" + i;
                Callable<String> task = () -> postJson("/api/v1/bills", s.token(),
                        bill(id, 30000, 1, 30000), 201).get("invoiceNumber").asText();
                results.add(pool.submit(task));
            }
            Set<String> numbers = new HashSet<>();
            for (Future<String> f : results) {
                numbers.add(f.get());
            }
            assertThat(numbers).hasSize(20);
            for (int i = 1; i <= 20; i++) {
                assertThat(numbers).contains(String.format("INV-%s-%06d", year(), i));
            }
        } finally {
            pool.shutdownNow();
        }
    }

    @Test
    void studiosCannotSeeEachOthersData() throws Exception {
        Session a = registerStudio("Studio A");
        Session b = registerStudio("Studio B");
        seedCatalogAndTeam(a);
        seedCatalogAndTeam(b);
        postJson("/api/v1/bills", a.token(), bill("shared-id", 30000, 1, 30000), 201);

        // Same client id in B is B's own bill, with B's own numbering.
        JsonNode bBill = postJson("/api/v1/bills", b.token(), bill("shared-id", 30000, 3, 90000), 201);
        assertThat(bBill.get("totalMinor").asLong()).isEqualTo(90000);
        assertThat(bBill.get("invoiceNumber").asText()).endsWith("-000001");

        JsonNode aBill = getJson("/api/v1/bills/shared-id", a.token(), 200);
        assertThat(aBill.get("totalMinor").asLong()).isEqualTo(30000);

        JsonNode bSync = getJson("/api/v1/sync/changes?since=0", b.token(), 200);
        for (JsonNode bill : bSync.get("bills")) {
            assertThat(bill.get("totalMinor").asLong()).isEqualTo(90000);
        }
        assertThat(bSync.get("studio").get("name").asText()).isEqualTo("Studio B");
    }
}
