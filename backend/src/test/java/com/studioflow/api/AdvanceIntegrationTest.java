package com.studioflow.api;

import static org.assertj.core.api.Assertions.assertThat;

import com.fasterxml.jackson.databind.JsonNode;
import java.util.LinkedHashMap;
import java.util.Map;
import org.junit.jupiter.api.Test;

class AdvanceIntegrationTest extends IntegrationTestBase {

    static Map<String, Object> advance(String employeeId, long amount, String status) {
        Map<String, Object> body = new LinkedHashMap<>();
        body.put("employeeId", employeeId);
        body.put("amountMinor", amount);
        body.put("date", "2026-12-10");
        body.put("recordedAt", "2026-12-10T06:30:00Z");
        body.put("method", "CASH");
        body.put("notes", "Bus fare");
        body.put("recordedBy", "Staff: Arun Kumar");
        body.put("status", status);
        return body;
    }

    String staffToken(Session owner) throws Exception {
        return postJson("/api/v1/auth/staff-session", owner.token(),
                Map.of("employeeId", "emp_1", "pin", "1234"), 200).get("accessToken").asText();
    }

    @Test
    void staffRequestReachesTheOwnerWhoApprovesItOnce() throws Exception {
        Session owner = registerStudio("Advance Studio");
        seedCatalogAndTeam(owner);
        String staff = staffToken(owner);

        // Staff ask for an advance; it waits for the owner.
        JsonNode created = putJson("/api/v1/advances/adv_1", staff, advance("emp_1", 50000, "PENDING"), 200);
        assertThat(created.get("status").asText()).isEqualTo("PENDING");
        assertThat(created.get("recordedBy").asText()).isEqualTo("Staff: Arun Kumar");
        // A retried upload is a no-op.
        putJson("/api/v1/advances/adv_1", staff, advance("emp_1", 50000, "PENDING"), 200);

        JsonNode waiting = getJson("/api/v1/advances?status=PENDING", owner.token(), 200);
        assertThat(waiting).hasSize(1);
        assertThat(waiting.get(0).get("amountMinor").asLong()).isEqualTo(50000);

        // Staff can't approve their own request.
        putJson("/api/v1/advances/adv_1", staff, advance("emp_1", 50000, "APPROVED"), 403);

        Map<String, Object> approve = advance("emp_1", 50000, "APPROVED");
        approve.put("method", "UPI");
        approve.put("decidedBy", "Owner");
        JsonNode approved = putJson("/api/v1/advances/adv_1", owner.token(), approve, 200);
        assertThat(approved.get("status").asText()).isEqualTo("APPROVED");
        assertThat(approved.get("method").asText()).isEqualTo("UPI");
        assertThat(approved.get("decidedBy").asText()).isEqualTo("Owner");
        assertThat(approved.get("decidedAt").isNull()).isFalse();

        // Same outcome again (another device): no-op. A different one: refused.
        putJson("/api/v1/advances/adv_1", owner.token(), approve, 200);
        putJson("/api/v1/advances/adv_1", owner.token(), advance("emp_1", 50000, "DECLINED"), 409);
        // Amounts never change.
        putJson("/api/v1/advances/adv_1", owner.token(), advance("emp_1", 90000, "APPROVED"), 409);

        assertThat(getJson("/api/v1/advances?status=PENDING", owner.token(), 200)).isEmpty();
    }

    @Test
    void staffCannotActForOthersOrTakeWithoutTheStudioAllowingIt() throws Exception {
        Session owner = registerStudio("Rules Studio");
        seedCatalogAndTeam(owner);
        putJson("/api/v1/employees/emp_2", owner.token(), Map.of("name", "Meera"), 200);
        String staff = staffToken(owner);

        putJson("/api/v1/advances/adv_x", staff, advance("emp_2", 10000, "PENDING"), 403);
        // Taking straight away needs the studio's "automatic" rule.
        putJson("/api/v1/advances/adv_auto", staff, advance("emp_1", 10000, "APPROVED"), 403);
        putJson("/api/v1/studio", owner.token(), Map.of(
                "name", "Rules Studio",
                "profile", Map.of("advancePolicy", Map.of("approval", "automatic"))), 200);
        JsonNode taken = putJson("/api/v1/advances/adv_auto", staff, advance("emp_1", 10000, "APPROVED"), 200);
        assertThat(taken.get("status").asText()).isEqualTo("APPROVED");

        // Reversals: owner only, a given advance only, once.
        Map<String, Object> reversal = advance("emp_1", 10000, "APPROVED");
        reversal.put("reversalOfId", "adv_auto");
        putJson("/api/v1/advances/adv_rev_adv_auto", staff, reversal, 403);
        putJson("/api/v1/advances/adv_rev_adv_auto", owner.token(), reversal, 200);
        putJson("/api/v1/advances/adv_rev2", owner.token(), reversal, 409);

        // Staff only ever see their own advances.
        putJson("/api/v1/advances/adv_m", owner.token(), advance("emp_2", 20000, "APPROVED"), 200);
        JsonNode mine = getJson("/api/v1/advances?employeeId=emp_2", staff, 200);
        for (JsonNode a : mine) {
            assertThat(a.get("employeeId").asText()).isEqualTo("emp_1");
        }
        JsonNode staffSync = getJson("/api/v1/sync/changes?since=0", staff, 200);
        assertThat(staffSync.get("advances")).isNotEmpty();
        for (JsonNode a : staffSync.get("advances")) {
            assertThat(a.get("employeeId").asText()).isEqualTo("emp_1");
        }
        JsonNode ownerSync = getJson("/api/v1/sync/changes?since=0", owner.token(), 200);
        assertThat(ownerSync.get("advances")).hasSize(3);
    }

    @Test
    void aDecisionSyncsToTheStudiosOtherDevices() throws Exception {
        Session owner = registerStudio("Sync Advance Studio");
        seedCatalogAndTeam(owner);
        String staff = staffToken(owner);
        putJson("/api/v1/advances/adv_s", staff, advance("emp_1", 30000, "PENDING"), 200);
        long cursor = getJson("/api/v1/sync/changes?since=0", staff, 200).get("cursor").asLong();

        Map<String, Object> decline = advance("emp_1", 30000, "DECLINED");
        decline.put("decisionNote", "Already took one this week");
        putJson("/api/v1/advances/adv_s", owner.token(), decline, 200);

        JsonNode next = getJson("/api/v1/sync/changes?since=" + cursor, staff, 200);
        assertThat(next.get("advances")).hasSize(1);
        JsonNode a = next.get("advances").get(0);
        assertThat(a.get("status").asText()).isEqualTo("DECLINED");
        assertThat(a.get("decisionNote").asText()).isEqualTo("Already took one this week");
    }
}
