package com.studioflow.api;

import static org.assertj.core.api.Assertions.assertThat;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.Mockito.when;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.delete;

import com.fasterxml.jackson.databind.JsonNode;
import com.studioflow.api.auth.GoogleIdentity;
import com.studioflow.api.auth.GoogleTokenVerifier;
import com.studioflow.api.common.ApiException;
import java.util.Map;
import java.util.UUID;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.http.HttpStatus;
import org.springframework.test.context.bean.override.mockito.MockitoBean;

/**
 * The platform admin (super admin emails in application-test.yml) locks
 * and unlocks studios; a locked studio can't sign in, refresh or call the
 * API, and the device check-in reports the lock and the offline limit.
 */
class StudioLockIntegrationTest extends IntegrationTestBase {

    @MockitoBean
    GoogleTokenVerifier verifier;

    @BeforeEach
    void fakeGoogle() {
        when(verifier.verify(anyString())).thenAnswer(call -> {
            String[] parts = ((String) call.getArgument(0)).split(":");
            if (parts.length != 3 || !parts[0].equals("google")) {
                throw new ApiException(HttpStatus.UNAUTHORIZED, "bad token");
            }
            return new GoogleIdentity(parts[1], parts[2], parts[1]);
        });
    }

    static String unique() {
        return UUID.randomUUID().toString().substring(0, 8);
    }

    String adminToken() throws Exception {
        return postJson("/api/v1/auth/admin", null,
                Map.of("idToken", "google:boss:BOSS@studioflow.test"), 200).get("accessToken").asText();
    }

    record Owner(Session session, String email, String password) {
    }

    Owner emailOwner(String name) throws Exception {
        String email = "owner-" + unique() + "@example.com";
        String password = "correct-horse-battery";
        JsonNode body = postJson("/api/v1/auth/register", null, Map.of(
                "studioName", name, "ownerName", "Asha", "email", email, "password", password), 201);
        return new Owner(new Session(body.get("accessToken").asText(), body.get("refreshToken").asText(),
                body.get("user").get("studioId").asText()), email, password);
    }

    @Test
    void onlySuperAdminsGetTheConsole() throws Exception {
        postJson("/api/v1/auth/admin", null,
                Map.of("idToken", "google:x:someone@gmail.com"), 403);
        postJson("/api/v1/auth/admin", null,
                Map.of("idToken", "google:s:second@studioflow.test"), 200);

        Owner owner = emailOwner("Console Studio " + unique());
        getJson("/api/v1/admin/studios", owner.session().token(), 403);

        JsonNode studios = getJson("/api/v1/admin/studios", adminToken(), 200);
        JsonNode mine = null;
        for (JsonNode s : studios) {
            if (s.get("id").asText().equals(owner.session().studioId())) mine = s;
        }
        assertThat(mine).isNotNull();
        assertThat(mine.get("ownerEmail").asText()).isEqualTo(owner.email());
        assertThat(mine.get("locked").asBoolean()).isFalse();
    }

    @Test
    void aLockedStudioStopsEverywhereUntilUnlocked() throws Exception {
        Owner owner = emailOwner("Lock Studio " + unique());
        String token = owner.session().token();
        String admin = adminToken();

        JsonNode open = getJson("/api/v1/device/status", token, 200);
        assertThat(open.get("locked").asBoolean()).isFalse();
        assertThat(open.get("maxOfflineHours").asInt()).isEqualTo(24);
        assertThat(open.get("serverTime").asText()).isNotBlank();

        JsonNode locked = postJson("/api/v1/admin/studios/" + owner.session().studioId() + "/lock", admin,
                Map.of("reason", "Subscription unpaid. Contact admin to continue using the app."), 200);
        assertThat(locked.get("locked").asBoolean()).isTrue();

        // Every API call is refused with the lock code and the admin contact...
        JsonNode refused = getJson("/api/v1/studio", token, 423);
        assertThat(refused.get("code").asText()).isEqualTo("STUDIO_LOCKED");
        assertThat(refused.get("contact").asText()).isEqualTo("+91 90000 00000");
        assertThat(refused.get("detail").asText()).startsWith("Subscription unpaid");
        // ...sign-in and refresh too...
        postJson("/api/v1/auth/login", null,
                Map.of("email", owner.email(), "password", owner.password()), 423);
        postJson("/api/v1/auth/refresh", null,
                Map.of("refreshToken", owner.session().refreshToken()), 423);
        // ...but the check-in still answers, so the app can show why.
        JsonNode status = getJson("/api/v1/device/status", token, 200);
        assertThat(status.get("locked").asBoolean()).isTrue();
        assertThat(status.get("message").asText()).startsWith("Subscription unpaid");
        assertThat(status.get("contact").asText()).isEqualTo("+91 90000 00000");

        postJson("/api/v1/admin/studios/" + owner.session().studioId() + "/unlock", admin, null, 200);
        getJson("/api/v1/studio", token, 200);
        assertThat(getJson("/api/v1/device/status", token, 200).get("locked").asBoolean()).isFalse();
        // The refresh token wasn't burnt by the refused attempt.
        postJson("/api/v1/auth/refresh", null,
                Map.of("refreshToken", owner.session().refreshToken()), 200);
    }

    @Test
    void aLockedStudiosTeamCantSignInOrJoin() throws Exception {
        JsonNode reg = postJson("/api/v1/auth/google/register", null, Map.of(
                "idToken", "google:o-" + unique() + ":o-" + unique() + "@gmail.com",
                "studioName", "Team Lock"), 201);
        Session owner = new Session(reg.get("accessToken").asText(), reg.get("refreshToken").asText(),
                reg.get("user").get("studioId").asText());
        seedCatalogAndTeam(owner);
        String ravi = "google:s-" + unique() + ":ravi-" + unique() + "@gmail.com";
        postJson("/api/v1/auth/join", null, Map.of("idToken", ravi,
                "code", postJson("/api/v1/employees/emp_1/invite", owner.token(), null, 200)
                        .get("code").asText()), 200);
        putJson("/api/v1/employees/emp_2", owner.token(),
                Map.of("name", "Vijay", "role", "Stylist"), 200);
        String nextCode = postJson("/api/v1/employees/emp_2/invite", owner.token(), null, 200)
                .get("code").asText();

        postJson("/api/v1/admin/studios/" + owner.studioId() + "/lock", adminToken(), null, 200);

        JsonNode refused = postJson("/api/v1/auth/google", null, Map.of("idToken", ravi), 423);
        assertThat(refused.get("detail").asText())
                .isEqualTo("This studio is locked. Contact admin to continue using the app.");
        postJson("/api/v1/auth/join", null, Map.of(
                "idToken", "google:n-" + unique() + ":n-" + unique() + "@gmail.com", "code", nextCode), 423);
    }

    @Test
    void theCheckInTellsARemovedStylistsPhoneAtOnce() throws Exception {
        JsonNode reg = postJson("/api/v1/auth/google/register", null, Map.of(
                "idToken", "google:o-" + unique() + ":o-" + unique() + "@gmail.com",
                "studioName", "Removal"), 201);
        Session owner = new Session(reg.get("accessToken").asText(), reg.get("refreshToken").asText(),
                reg.get("user").get("studioId").asText());
        seedCatalogAndTeam(owner);
        String ravi = "google:s-" + unique() + ":ravi-" + unique() + "@gmail.com";
        JsonNode joined = postJson("/api/v1/auth/join", null, Map.of("idToken", ravi,
                "code", postJson("/api/v1/employees/emp_1/invite", owner.token(), null, 200)
                        .get("code").asText()), 200);
        String staffToken = joined.get("accessToken").asText();
        assertThat(getJson("/api/v1/device/status", staffToken, 200).get("access").asText())
                .isEqualTo("OK");

        call(delete("/api/v1/employees/emp_1/access"), owner.token(), null, 204);
        // Their access token hasn't expired yet, but the check-in already knows.
        assertThat(getJson("/api/v1/device/status", staffToken, 200).get("access").asText())
                .isEqualTo("REMOVED");
    }
}
