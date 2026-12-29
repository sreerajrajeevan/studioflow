package com.studioflow.api;

import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyMap;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.clearInvocations;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

import com.studioflow.api.notify.PushSender;
import java.time.Year;
import java.time.ZoneOffset;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.test.context.bean.override.mockito.MockitoBean;

/**
 * The owner's phone hears when a bill with a custom amount line (a
 * typed special price) is finalized — exactly once, however often the
 * bill is re-uploaded.
 */
class CustomAmountNotificationTest extends IntegrationTestBase {

    @MockitoBean
    PushSender sender;

    @BeforeEach
    void pushConfigured() {
        when(sender.enabled()).thenReturn(true);
        when(sender.send(anyString(), anyString(), anyString(), anyMap()))
                .thenReturn(PushSender.Result.SENT);
    }

    record OwnerPhone(String token, String phoneToken) {
    }

    OwnerPhone studioWithOwnerPhone(String name) throws Exception {
        Session owner = registerStudio(name);
        seedCatalogAndTeam(owner);
        String token = "tok-" + UUID.randomUUID();
        putJson("/api/v1/devices/owner-phone", owner.token(),
                Map.of("fcmToken", token, "platform", "android"), 200);
        putJson("/api/v1/devices/counter-tablet", owner.token(),
                Map.of("fcmToken", "tablet-" + token, "notifyAdvances", false), 200);
        return new OwnerPhone(owner.token(), token);
    }

    /** Haircut ₹300 + custom "Special price" ₹200 = ₹500, from the counter. */
    Map<String, Object> customBill(String id) {
        Map<String, Object> bill = new LinkedHashMap<>();
        bill.put("id", id);
        bill.put("customerName", "Asha");
        bill.put("billingEmployeeId", "emp_1");
        bill.put("billingEmployeeName", "Arun Kumar");
        bill.put("lines", List.of(
                Map.of("serviceId", "svc_haircut", "serviceName", "Haircut",
                        "priceMinor", 30000, "quantity", 1),
                Map.of("serviceId", "custom:1a2b3c4d",
                        "serviceName", "Custom · Special price",
                        "priceMinor", 20000, "quantity", 1,
                        "customReason", "its my relative")));
        bill.put("discountPercent", 0);
        bill.put("flatDiscountMinor", 0);
        bill.put("taxBasisPoints", 0);
        bill.put("payments", List.of());
        bill.put("totalMinor", 50000);
        bill.put("originDeviceId", "counter-tablet");
        return bill;
    }

    @Test
    void ownerIsToldOnceWhenACustomAmountBillFinalizes() throws Exception {
        OwnerPhone s = studioWithOwnerPhone("Custom Studio");
        String year = String.valueOf(Year.now(ZoneOffset.UTC).getValue());

        postJson("/api/v1/bills", s.token(), customBill("draft-custom-1"), 201);
        verify(sender).send(eq(s.phoneToken()), eq("Custom amount billed"),
                eq("Arun Kumar billed Custom · Special price ₹200"
                        + " (reason: its my relative) · Bill INV-"
                        + year + "-000001 · Total ₹500"),
                eq(Map.of("type", "custom_amount", "billId", "draft-custom-1")));
        verify(sender, never()).send(eq("tablet-" + s.phoneToken()), any(), any(), any());

        // Idempotent re-upload (offline outbox replay): no second message.
        clearInvocations(sender);
        postJson("/api/v1/bills", s.token(), customBill("draft-custom-1"), 200);
        verify(sender, never()).send(anyString(), anyString(), anyString(), anyMap());
    }

    @Test
    void normalBillsAndTheBillingPhoneAreNotNotified() throws Exception {
        OwnerPhone s = studioWithOwnerPhone("Quiet Custom Studio");

        // No custom line: silence.
        postJson("/api/v1/bills", s.token(), bill("draft-normal", 30000, 1, 30000), 201);
        verify(sender, never()).send(anyString(), anyString(), anyString(), anyMap());

        // Custom bill made on the owner's own phone isn't echoed back.
        Map<String, Object> own = customBill("draft-custom-own");
        own.put("originDeviceId", "owner-phone");
        postJson("/api/v1/bills", s.token(), own, 201);
        verify(sender, never()).send(anyString(), anyString(), anyString(), anyMap());

        // Blank reason still notifies, just without the reason text.
        String year = String.valueOf(Year.now(ZoneOffset.UTC).getValue());
        Map<String, Object> blank = customBill("draft-custom-blank");
        blank.put("lines", List.of(
                Map.of("serviceId", "custom:00000001", "serviceName", "Custom",
                        "priceMinor", 20000, "quantity", 1)));
        blank.put("totalMinor", 20000);
        postJson("/api/v1/bills", s.token(), blank, 201);
        verify(sender).send(eq(s.phoneToken()), eq("Custom amount billed"),
                eq("Arun Kumar billed Custom ₹200 · Bill INV-" + year
                        + "-000003 · Total ₹200"),
                eq(Map.of("type", "custom_amount", "billId", "draft-custom-blank")));
    }
}
