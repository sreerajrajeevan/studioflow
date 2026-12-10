package com.studioflow.api;

import static org.assertj.core.api.Assertions.assertThat;

import com.fasterxml.jackson.databind.JsonNode;
import java.util.Map;
import java.util.UUID;
import org.junit.jupiter.api.Test;

class AuthIntegrationTest extends IntegrationTestBase {

    @Test
    void registerLoginRefreshAndTheftDetection() throws Exception {
        String email = "asha-" + UUID.randomUUID() + "@example.com";
        JsonNode registered = postJson("/api/v1/auth/register", null, Map.of(
                "studioName", "Glow Studio", "ownerName", "Asha",
                "email", email, "password", "correct-horse-battery"), 201);
        assertThat(registered.get("user").get("role").asText()).isEqualTo("OWNER");
        assertThat(registered.get("user").get("studioName").asText()).isEqualTo("Glow Studio");

        // Same email again is refused (case-insensitive).
        postJson("/api/v1/auth/register", null, Map.of(
                "studioName", "Other", "ownerName", "X",
                "email", email.toUpperCase(), "password", "correct-horse-battery"), 409);

        postJson("/api/v1/auth/login", null, Map.of("email", email, "password", "wrong-password"), 401);
        JsonNode login = postJson("/api/v1/auth/login", null,
                Map.of("email", email, "password", "correct-horse-battery"), 200);
        String refresh1 = login.get("refreshToken").asText();

        JsonNode rotated = postJson("/api/v1/auth/refresh", null, Map.of("refreshToken", refresh1), 200);
        String refresh2 = rotated.get("refreshToken").asText();
        assertThat(refresh2).isNotEqualTo(refresh1);
        getJson("/api/v1/studio", rotated.get("accessToken").asText(), 200);

        // Re-using the old token = theft: every session for the account ends.
        postJson("/api/v1/auth/refresh", null, Map.of("refreshToken", refresh1), 401);
        postJson("/api/v1/auth/refresh", null, Map.of("refreshToken", refresh2), 401);
    }

    @Test
    void repeatedWrongPasswordsAreThrottled() throws Exception {
        Session s = registerStudio("Throttle Studio");
        String email = "nobody-" + UUID.randomUUID() + "@example.com";
        for (int i = 0; i < 10; i++) {
            postJson("/api/v1/auth/login", null, Map.of("email", email, "password", "nope-nope"), 401);
        }
        postJson("/api/v1/auth/login", null, Map.of("email", email, "password", "nope-nope"), 429);
        assertThat(s.token()).isNotBlank();
    }

    @Test
    void requestsWithoutATokenAreRejected() throws Exception {
        getJson("/api/v1/studio", null, 401);
        getJson("/api/v1/studio", "not-a-jwt", 401);
        getJson("/actuator/health", null, 200);
    }

    @Test
    void staffUnlockWithPinAndRoleLimits() throws Exception {
        Session owner = registerStudio("Pin Studio");
        seedCatalogAndTeam(owner);

        postJson("/api/v1/auth/staff-session", owner.token(),
                Map.of("employeeId", "emp_1", "pin", "9999"), 401);
        JsonNode staff = postJson("/api/v1/auth/staff-session", owner.token(),
                Map.of("employeeId", "emp_1", "pin", "1234"), 200);
        assertThat(staff.get("user").get("role").asText()).isEqualTo("STAFF");
        assertThat(staff.has("refreshToken")).isFalse();
        String staffToken = staff.get("accessToken").asText();

        // Staff see the rest of the team without phone or salary; their own
        // record keeps its pay details (for "My pay").
        putJson("/api/v1/employees/emp_2", owner.token(), Map.of(
                "name", "Vijay Menon", "role", "Stylist", "phone", "9000000000",
                "salaryType", "MONTHLY", "salaryMinor", 2000000), 200);
        JsonNode team = getJson("/api/v1/employees", staffToken, 200);
        for (JsonNode e : team) {
            boolean self = e.get("id").asText().equals("emp_1");
            assertThat(e.has("salaryMinor")).isEqualTo(self);
            assertThat(e.has("phone")).isEqualTo(self);
        }
        JsonNode ownerTeam = getJson("/api/v1/employees", owner.token(), 200);
        assertThat(ownerTeam.get(0).get("salaryMinor").asLong()).isEqualTo(2800000);

        // Staff can bill and mark attendance, but not change prices, settings or team.
        putJson("/api/v1/attendance/2026-11-29/emp_1", staffToken, Map.of("status", "PRESENT"), 200);
        putJson("/api/v1/catalog/services/svc_haircut", staffToken, Map.of(
                "categoryId", "hair", "name", "Haircut", "priceMinor", 1), 403);
        putJson("/api/v1/studio", staffToken, Map.of("name", "Hacked"), 403);
        putJson("/api/v1/employees/emp_3", staffToken, Map.of("name", "Ghost"), 403);
    }

    @Test
    void wrongPinsLockTheTeamMemberOut() throws Exception {
        Session owner = registerStudio("Lockout Studio");
        seedCatalogAndTeam(owner);
        for (int i = 0; i < 5; i++) {
            postJson("/api/v1/auth/staff-session", owner.token(),
                    Map.of("employeeId", "emp_1", "pin", "0000"), 401);
        }
        // Even the right PIN is refused while locked.
        postJson("/api/v1/auth/staff-session", owner.token(),
                Map.of("employeeId", "emp_1", "pin", "1234"), 429);
    }
}
