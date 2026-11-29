package com.studioflow.api;

import static org.assertj.core.api.Assertions.assertThat;

import com.fasterxml.jackson.databind.JsonNode;
import java.util.Map;
import org.junit.jupiter.api.Test;

class StudioIntegrationTest extends IntegrationTestBase {

    @Test
    void ownerUpdatesTheStudioProfile() throws Exception {
        Session s = registerStudio("Profile Studio");
        JsonNode updated = putJson("/api/v1/studio", s.token(), Map.of(
                "name", "Profile Studio & Spa",
                "invoicePrefix", "PSS",
                "profile", Map.of("currencyCode", "INR", "staffTerm", "Stylist")), 200);
        assertThat(updated.get("invoicePrefix").asText()).isEqualTo("PSS");
        assertThat(updated.get("profile").get("staffTerm").asText()).isEqualTo("Stylist");

        putJson("/api/v1/studio", s.token(), Map.of("name", "X", "invoicePrefix", "bad prefix!"), 400);
        putJson("/api/v1/studio", s.token(), Map.of("name", ""), 400);
    }

    @Test
    void servicesNeedAnExistingCategory() throws Exception {
        Session s = registerStudio("Catalog Studio");
        putJson("/api/v1/catalog/services/svc_x", s.token(), Map.of(
                "categoryId", "missing", "name", "Thing", "priceMinor", 100), 422);
        putJson("/api/v1/catalog/categories/nails", s.token(), Map.of("name", "Nails"), 200);
        putJson("/api/v1/catalog/services/svc_x", s.token(), Map.of(
                "categoryId", "nails", "name", "Gel", "priceMinor", 120000), 200);
        JsonNode catalog = getJson("/api/v1/catalog", s.token(), 200);
        assertThat(catalog.get("services").get(0).get("priceMinor").asLong()).isEqualTo(120000);
        putJson("/api/v1/catalog/services/svc_y", s.token(), Map.of(
                "categoryId", "nails", "name", "Too much", "priceMinor", 100000001L), 400);
    }
}
