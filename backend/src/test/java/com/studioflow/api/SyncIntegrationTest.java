package com.studioflow.api;

import static org.assertj.core.api.Assertions.assertThat;

import com.fasterxml.jackson.databind.JsonNode;
import java.util.HashSet;
import java.util.Map;
import java.util.Set;
import org.junit.jupiter.api.Test;

class SyncIntegrationTest extends IntegrationTestBase {

    @Test
    void changesSinceACursorAreCompleteAndIncremental() throws Exception {
        Session s = registerStudio("Sync Studio");
        seedCatalogAndTeam(s);
        putJson("/api/v1/attendance/2026-11-29/emp_1", s.token(), Map.of("status", "PRESENT"), 200);
        postJson("/api/v1/bills", s.token(), bill("draft-s1", 30000, 1, 30000), 201);

        JsonNode all = getJson("/api/v1/sync/changes?since=0", s.token(), 200);
        assertThat(all.get("hasMore").asBoolean()).isFalse();
        assertThat(all.get("studio").get("name").asText()).isEqualTo("Sync Studio");
        assertThat(all.get("categories")).hasSize(1);
        assertThat(all.get("services")).hasSize(1);
        assertThat(all.get("employees")).hasSize(1);
        assertThat(all.get("attendance")).hasSize(1);
        assertThat(all.get("bills")).hasSize(1);
        long cursor = all.get("cursor").asLong();
        assertThat(cursor).isPositive();

        // Nothing new: empty, same cursor.
        JsonNode none = getJson("/api/v1/sync/changes?since=" + cursor, s.token(), 200);
        assertThat(none.get("services")).isEmpty();
        assertThat(none.get("bills")).isEmpty();
        assertThat(none.has("studio")).isFalse();
        assertThat(none.get("cursor").asLong()).isEqualTo(cursor);

        // A price change arrives on its own.
        putJson("/api/v1/catalog/services/svc_haircut", s.token(), Map.of(
                "categoryId", "hair", "name", "Haircut", "priceMinor", 35000), 200);
        JsonNode next = getJson("/api/v1/sync/changes?since=" + cursor, s.token(), 200);
        assertThat(next.get("services")).hasSize(1);
        assertThat(next.get("services").get(0).get("priceMinor").asLong()).isEqualTo(35000);
        assertThat(next.get("bills")).isEmpty();
        assertThat(next.get("cursor").asLong()).isGreaterThan(cursor);
    }

    @Test
    void pagingReturnsEveryRowExactlyOnce() throws Exception {
        Session s = registerStudio("Paging Studio");
        putJson("/api/v1/catalog/categories/hair", s.token(), Map.of("name", "Hair"), 200);
        for (int i = 0; i < 12; i++) {
            putJson("/api/v1/catalog/services/svc_" + i, s.token(), Map.of(
                    "categoryId", "hair", "name", "Service " + i, "priceMinor", 1000 + i), 200);
        }
        Set<String> seen = new HashSet<>();
        long cursor = 0;
        int calls = 0;
        boolean more = true;
        while (more && calls < 20) {
            JsonNode page = getJson("/api/v1/sync/changes?limit=5&since=" + cursor, s.token(), 200);
            for (JsonNode svc : page.get("services")) {
                assertThat(seen.add(svc.get("id").asText())).as("duplicate " + svc).isTrue();
            }
            cursor = page.get("cursor").asLong();
            more = page.get("hasMore").asBoolean();
            calls++;
        }
        assertThat(seen).hasSize(12);
    }
}
