package com.studioflow.api;

import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.put;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import java.util.Map;
import java.util.UUID;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.AutoConfigureMockMvc;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.http.MediaType;
import org.springframework.test.context.ActiveProfiles;
import org.springframework.test.context.DynamicPropertyRegistry;
import org.springframework.test.context.DynamicPropertySource;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.MvcResult;
import org.springframework.test.web.servlet.request.MockHttpServletRequestBuilder;
import org.testcontainers.containers.PostgreSQLContainer;

/**
 * Integration tests run the whole API against a real PostgreSQL (the
 * production database engine) in Docker. One container for the whole run.
 */
@SpringBootTest
@AutoConfigureMockMvc
@ActiveProfiles("test")
abstract class IntegrationTestBase {

    static final PostgreSQLContainer<?> POSTGRES = new PostgreSQLContainer<>("postgres:16-alpine");

    static {
        POSTGRES.start();
    }

    @DynamicPropertySource
    static void datasource(DynamicPropertyRegistry registry) {
        registry.add("spring.datasource.url", POSTGRES::getJdbcUrl);
        registry.add("spring.datasource.username", POSTGRES::getUsername);
        registry.add("spring.datasource.password", POSTGRES::getPassword);
    }

    @Autowired
    MockMvc mvc;

    @Autowired
    ObjectMapper json;

    /** A freshly registered studio with its owner token. */
    record Session(String token, String refreshToken, String studioId) {
    }

    Session registerStudio(String name) throws Exception {
        String email = "owner-" + UUID.randomUUID() + "@example.com";
        JsonNode body = call(post("/api/v1/auth/register"), null, Map.of(
                "studioName", name,
                "ownerName", "Owner of " + name,
                "email", email,
                "password", "correct-horse-battery"), 201);
        return new Session(body.get("accessToken").asText(), body.get("refreshToken").asText(),
                body.get("user").get("studioId").asText());
    }

    JsonNode call(MockHttpServletRequestBuilder request, String token, Object body, int expectedStatus)
            throws Exception {
        if (token != null) {
            request.header("Authorization", "Bearer " + token);
        }
        if (body != null) {
            request.contentType(MediaType.APPLICATION_JSON).content(json.writeValueAsBytes(body));
        }
        MvcResult result = mvc.perform(request).andReturn();
        int status = result.getResponse().getStatus();
        String content = result.getResponse().getContentAsString();
        if (status != expectedStatus) {
            throw new AssertionError("Expected HTTP " + expectedStatus + " but got " + status + ": " + content);
        }
        return content.isEmpty() ? json.nullNode() : json.readTree(content);
    }

    JsonNode getJson(String url, String token, int expected) throws Exception {
        return call(get(url), token, null, expected);
    }

    JsonNode putJson(String url, String token, Object body, int expected) throws Exception {
        return call(put(url), token, body, expected);
    }

    JsonNode postJson(String url, String token, Object body, int expected) throws Exception {
        return call(post(url), token, body, expected);
    }

    /** Category + one service (300.00) + one employee with PIN 1234. */
    void seedCatalogAndTeam(Session s) throws Exception {
        putJson("/api/v1/catalog/categories/hair", s.token(), Map.of("name", "Hair"), 200);
        putJson("/api/v1/catalog/services/svc_haircut", s.token(), Map.of(
                "categoryId", "hair", "name", "Haircut", "priceMinor", 30000, "durationMinutes", 30), 200);
        putJson("/api/v1/employees/emp_1", s.token(), Map.of(
                "name", "Arun Kumar", "role", "Stylist", "phone", "9876543210",
                "salaryType", "MONTHLY", "salaryMinor", 2800000), 200);
        call(put("/api/v1/employees/emp_1/pin"), s.token(), Map.of("pin", "1234"), 204);
    }

    static Map<String, Object> bill(String id, long price, int quantity, long total) {
        Map<String, Object> bill = new java.util.LinkedHashMap<>();
        bill.put("id", id);
        bill.put("customerName", "Asha");
        bill.put("customerPhone", "9876543210");
        bill.put("billingEmployeeId", "emp_1");
        bill.put("billingEmployeeName", "Arun Kumar");
        bill.put("lines", java.util.List.of(Map.of(
                "serviceId", "svc_haircut", "serviceName", "Haircut",
                "priceMinor", price, "quantity", quantity)));
        bill.put("discountPercent", 0);
        bill.put("flatDiscountMinor", 0);
        bill.put("taxBasisPoints", 0);
        bill.put("payments", java.util.List.of(Map.of(
                "id", id + "-p1", "method", "UPI", "amountMinor", total, "status", "PENDING")));
        bill.put("totalMinor", total);
        return bill;
    }
}
