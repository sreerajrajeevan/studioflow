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
 * Google sign-in, studio creation, and team members joining with an
 * invite code. The Google token check is replaced by a fake that accepts
 * tokens of the form "google:uid:email".
 */
class GoogleAuthIntegrationTest extends IntegrationTestBase {

    @MockitoBean
    GoogleTokenVerifier verifier;

    @BeforeEach
    void fakeGoogle() {
        when(verifier.verify(anyString())).thenAnswer(call -> {
            String token = call.getArgument(0);
            String[] parts = token.split(":");
            if (parts.length != 3 || !parts[0].equals("google")) {
                throw new ApiException(HttpStatus.UNAUTHORIZED, "Google sign-in expired or isn't valid.");
            }
            return new GoogleIdentity(parts[1], parts[2], "Google " + parts[1]);
        });
    }

    static String unique() {
        return UUID.randomUUID().toString().substring(0, 8);
    }

    static String google(String uid, String email) {
        return "google:" + uid + ":" + email;
    }

    Session googleStudio(String uid, String email) throws Exception {
        JsonNode body = postJson("/api/v1/auth/google/register", null, Map.of(
                "idToken", google(uid, email), "studioName", "Glow " + uid, "ownerName", "Asha"), 201);
        return new Session(body.get("accessToken").asText(), body.get("refreshToken").asText(),
                body.get("user").get("studioId").asText());
    }

    String invite(Session owner, String employeeId) throws Exception {
        return postJson("/api/v1/employees/" + employeeId + "/invite", owner.token(), null, 200)
                .get("code").asText();
    }

    @Test
    void anOwnerCreatesAStudioWithGoogleAndSignsInAgain() throws Exception {
        String uid = "o-" + unique();
        String email = uid + "@gmail.com";
        String token = google(uid, email);

        // No account yet: the app offers to create a studio.
        postJson("/api/v1/auth/google", null, Map.of("idToken", token), 404);

        Session owner = googleStudio(uid, email);
        getJson("/api/v1/studio", owner.token(), 200);

        JsonNode again = postJson("/api/v1/auth/google", null, Map.of("idToken", token), 200);
        assertThat(again.get("user").get("role").asText()).isEqualTo("OWNER");
        assertThat(again.get("user").get("studioId").asText()).isEqualTo(owner.studioId());
        assertThat(again.get("refreshToken").asText()).isNotBlank();

        // One studio per Google account.
        postJson("/api/v1/auth/google/register", null, Map.of(
                "idToken", token, "studioName", "Second"), 409);
        // A bad token never gets in.
        postJson("/api/v1/auth/google", null, Map.of("idToken", "forged"), 401);
    }

    @Test
    void anEmailOwnerIsLinkedOnTheirFirstGoogleSignIn() throws Exception {
        String known = "legacy-" + unique() + "@example.com";
        JsonNode registered = postJson("/api/v1/auth/register", null, Map.of(
                "studioName", "Legacy", "ownerName", "Leena",
                "email", known, "password", "correct-horse-battery"), 201);
        String studioId = registered.get("user").get("studioId").asText();

        JsonNode viaGoogle = postJson("/api/v1/auth/google", null,
                Map.of("idToken", google("g-" + unique(), known)), 200);
        assertThat(viaGoogle.get("user").get("studioId").asText()).isEqualTo(studioId);
        assertThat(viaGoogle.get("user").get("role").asText()).isEqualTo("OWNER");
    }

    @Test
    void aStylistJoinsWithTheCodeAndThenJustSignsIn() throws Exception {
        Session owner = googleStudio("o-" + unique(), "owner-" + unique() + "@gmail.com");
        seedCatalogAndTeam(owner);
        String ravi = google("s-" + unique(), "ravi-" + unique() + "@gmail.com");

        // Not linked yet.
        postJson("/api/v1/auth/google", null, Map.of("idToken", ravi), 404);
        postJson("/api/v1/auth/join", null, Map.of("idToken", ravi, "code", "ABCD-EFGH"), 400);

        String code = invite(owner, "emp_1");
        assertThat(code).matches("[A-Z2-9]{4}-[A-Z2-9]{4}");
        // Typed loosely: lower case, no dash.
        JsonNode joined = postJson("/api/v1/auth/join", null,
                Map.of("idToken", ravi, "code", code.toLowerCase().replace("-", "")), 200);
        assertThat(joined.get("user").get("role").asText()).isEqualTo("STAFF");
        assertThat(joined.get("user").get("employeeId").asText()).isEqualTo("emp_1");
        assertThat(joined.get("user").get("name").asText()).isEqualTo("Arun Kumar");
        String staffToken = joined.get("accessToken").asText();

        // The code works once.
        String someoneElse = google("x-" + unique(), "x-" + unique() + "@gmail.com");
        postJson("/api/v1/auth/join", null, Map.of("idToken", someoneElse, "code", code), 400);

        // Afterwards: plain Google sign-in, refresh works, staff rights only.
        JsonNode signIn = postJson("/api/v1/auth/google", null, Map.of("idToken", ravi), 200);
        assertThat(signIn.get("user").get("role").asText()).isEqualTo("STAFF");
        postJson("/api/v1/auth/refresh", null,
                Map.of("refreshToken", signIn.get("refreshToken").asText()), 200);
        // They see their own pay details ("My pay"), not anyone else's.
        putJson("/api/v1/employees/emp_2", owner.token(), Map.of(
                "name", "Vijay", "role", "Stylist", "salaryType", "MONTHLY", "salaryMinor", 2000000), 200);
        JsonNode team = getJson("/api/v1/employees", staffToken, 200);
        for (JsonNode e : team) {
            if (e.get("id").asText().equals("emp_1")) {
                assertThat(e.get("salaryMinor").asLong()).isEqualTo(2800000);
            } else {
                assertThat(e.has("salaryMinor")).isFalse();
            }
        }
        putJson("/api/v1/catalog/categories/nails", staffToken, Map.of("name", "Nails"), 403);
        postJson("/api/v1/employees/emp_1/invite", staffToken, null, 403);

        // The owner sees who has signed in.
        JsonNode access = getJson("/api/v1/team/access", owner.token(), 200);
        assertThat(access).hasSize(1);
        assertThat(access.get(0).get("employeeId").asText()).isEqualTo("emp_1");
        assertThat(access.get(0).get("email").asText()).startsWith("ravi-");
    }

    @Test
    void removingAccessOrDeactivatingSignsTheStylistOut() throws Exception {
        Session owner = googleStudio("o-" + unique(), "owner-" + unique() + "@gmail.com");
        seedCatalogAndTeam(owner);
        String ravi = google("s-" + unique(), "ravi-" + unique() + "@gmail.com");
        JsonNode joined = postJson("/api/v1/auth/join", null,
                Map.of("idToken", ravi, "code", invite(owner, "emp_1")), 200);
        String refresh = joined.get("refreshToken").asText();

        call(delete("/api/v1/employees/emp_1/access"), owner.token(), null, 204);
        postJson("/api/v1/auth/refresh", null, Map.of("refreshToken", refresh), 401);
        postJson("/api/v1/auth/google", null, Map.of("idToken", ravi), 404);
        assertThat(getJson("/api/v1/team/access", owner.token(), 200)).isEmpty();

        // Re-invited, then made inactive in the team: signed out again.
        JsonNode rejoined = postJson("/api/v1/auth/join", null,
                Map.of("idToken", ravi, "code", invite(owner, "emp_1")), 200);
        putJson("/api/v1/employees/emp_1", owner.token(), Map.of(
                "name", "Arun Kumar", "role", "Stylist", "active", false), 200);
        postJson("/api/v1/auth/refresh", null,
                Map.of("refreshToken", rejoined.get("refreshToken").asText()), 401);
        postJson("/api/v1/auth/google", null, Map.of("idToken", ravi), 403);
    }

    @Test
    void aNewInviteMovesTheStylistToTheirNewPhoneAccount() throws Exception {
        Session owner = googleStudio("o-" + unique(), "owner-" + unique() + "@gmail.com");
        seedCatalogAndTeam(owner);
        String oldAccount = google("s-" + unique(), "old-" + unique() + "@gmail.com");
        String newAccount = google("s-" + unique(), "new-" + unique() + "@gmail.com");
        JsonNode first = postJson("/api/v1/auth/join", null,
                Map.of("idToken", oldAccount, "code", invite(owner, "emp_1")), 200);
        postJson("/api/v1/auth/join", null,
                Map.of("idToken", newAccount, "code", invite(owner, "emp_1")), 200);

        postJson("/api/v1/auth/refresh", null,
                Map.of("refreshToken", first.get("refreshToken").asText()), 401);
        postJson("/api/v1/auth/google", null, Map.of("idToken", oldAccount), 404);
        postJson("/api/v1/auth/google", null, Map.of("idToken", newAccount), 200);
    }

    @Test
    void anOwnersGoogleAccountCannotJoinAnotherStudio() throws Exception {
        String ownerUid = "o-" + unique();
        String ownerEmail = ownerUid + "@gmail.com";
        googleStudio(ownerUid, ownerEmail);
        Session other = googleStudio("o-" + unique(), "other-" + unique() + "@gmail.com");
        seedCatalogAndTeam(other);
        postJson("/api/v1/auth/join", null, Map.of(
                "idToken", google(ownerUid, ownerEmail), "code", invite(other, "emp_1")), 409);
    }
}
