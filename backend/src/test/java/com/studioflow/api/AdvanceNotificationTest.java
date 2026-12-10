package com.studioflow.api;

import static org.assertj.core.api.Assertions.assertThat;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyMap;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.clearInvocations;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.times;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.delete;

import com.studioflow.api.notify.AdvanceNotifier;
import com.studioflow.api.notify.PushDeviceRepository;
import com.studioflow.api.notify.PushSender;
import java.util.Map;
import java.util.UUID;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.test.context.bean.override.mockito.MockitoBean;

/** The owner's phone hears when staff take or ask for an advance. */
class AdvanceNotificationTest extends IntegrationTestBase {

    @MockitoBean
    PushSender sender;

    @Autowired
    PushDeviceRepository devices;

    @BeforeEach
    void pushConfigured() {
        when(sender.enabled()).thenReturn(true);
        when(sender.send(anyString(), anyString(), anyString(), anyMap()))
                .thenReturn(PushSender.Result.SENT);
    }

    OwnerPhone studioWithOwnerPhone(String name) throws Exception {
        Session owner = registerStudio(name);
        seedCatalogAndTeam(owner);
        String token = "tok-" + UUID.randomUUID();
        putJson("/api/v1/devices/owner-phone", owner.token(),
                Map.of("fcmToken", token, "platform", "android"), 200);
        // The counter tablet is signed in too, but doesn't want notifications.
        putJson("/api/v1/devices/counter-tablet", owner.token(),
                Map.of("fcmToken", "tablet-" + token, "notifyAdvances", false), 200);
        return new OwnerPhone(owner.token(), token);
    }

    record OwnerPhone(String token, String phoneToken) {
    }

    String staffToken(String ownerToken) throws Exception {
        return postJson("/api/v1/auth/staff-session", ownerToken,
                Map.of("employeeId", "emp_1", "pin", "1234"), 200).get("accessToken").asText();
    }

    Map<String, Object> advance(long amount, String status, String source, String device) {
        Map<String, Object> body = AdvanceIntegrationTest.advance("emp_1", amount, status);
        if (source != null) body.put("source", source);
        if (device != null) body.put("originDeviceId", device);
        return body;
    }

    @Test
    void aRequestAsksTheOwnerAndATakenAdvanceTellsThem() throws Exception {
        OwnerPhone s = studioWithOwnerPhone("Push Studio");
        String staff = staffToken(s.token());

        putJson("/api/v1/advances/adv_p1", staff, advance(50000, "PENDING", "STAFF", "counter-tablet"), 200);
        verify(sender).send(eq(s.phoneToken()), eq("Advance request"),
                eq("Arun Kumar asked for ₹500 · Bus fare"),
                eq(Map.of("type", "advance_request", "advanceId", "adv_p1")));
        verify(sender, never()).send(eq("tablet-" + s.phoneToken()), any(), any(), any());

        // A retried upload of the same request doesn't notify again.
        clearInvocations(sender);
        putJson("/api/v1/advances/adv_p1", staff, advance(50000, "PENDING", "STAFF", "counter-tablet"), 200);
        verify(sender, never()).send(anyString(), anyString(), anyString(), anyMap());

        // No approval needed: the owner is told it was taken.
        putJson("/api/v1/studio", s.token(), Map.of("name", "Push Studio",
                "profile", Map.of("advancePolicy", Map.of("approval", "automatic"))), 200);
        putJson("/api/v1/advances/adv_t1", staff, advance(20000, "APPROVED", "STAFF", "counter-tablet"), 200);
        verify(sender).send(eq(s.phoneToken()), eq("Advance taken"),
                eq("Arun Kumar took ₹200 · Bus fare"),
                eq(Map.of("type", "advance_taken", "advanceId", "adv_t1")));
    }

    @Test
    void theOwnersOwnEntriesAndTheOriginPhoneAreNotNotified() throws Exception {
        OwnerPhone s = studioWithOwnerPhone("Quiet Studio");
        // The owner gives an advance: nothing to tell them.
        putJson("/api/v1/advances/adv_o1", s.token(), advance(10000, "APPROVED", "OWNER", "owner-phone"), 200);
        // A staff request made on the owner's own phone isn't echoed back to it.
        putJson("/api/v1/advances/adv_o2", s.token(), advance(10000, "PENDING", "STAFF", "owner-phone"), 200);
        verify(sender, never()).send(anyString(), anyString(), anyString(), anyMap());
    }

    @Test
    void aDeadTokenIsForgotten() throws Exception {
        OwnerPhone s = studioWithOwnerPhone("Stale Studio");
        when(sender.send(eq(s.phoneToken()), anyString(), anyString(), anyMap()))
                .thenReturn(PushSender.Result.TOKEN_GONE);
        String staff = staffToken(s.token());
        putJson("/api/v1/advances/adv_d1", staff, advance(10000, "PENDING", "STAFF", "counter-tablet"), 200);
        putJson("/api/v1/advances/adv_d2", staff, advance(10000, "PENDING", "STAFF", "counter-tablet"), 200);
        verify(sender, times(1)).send(eq(s.phoneToken()), anyString(), anyString(), anyMap());
        assertThat(devices.findAll()).noneMatch(d -> d.fcmToken.equals(s.phoneToken()));
    }

    @Test
    void onlyTheOwnerRegistersPhones() throws Exception {
        OwnerPhone s = studioWithOwnerPhone("Device Studio");
        String staff = staffToken(s.token());
        putJson("/api/v1/devices/staff-phone", staff, Map.of("fcmToken", "x"), 403);
        call(delete("/api/v1/devices/owner-phone"), s.token(), null, 204);
        putJson("/api/v1/advances/adv_x", staff, advance(10000, "PENDING", "STAFF", "counter-tablet"), 200);
        verify(sender, never()).send(eq(s.phoneToken()), anyString(), anyString(), anyMap());
    }

    @Test
    void moneyIsWrittenTheWayTheStudioWritesIt() {
        assertThat(AdvanceNotifier.text(new AdvanceNotifier.StaffAdvance(
                UUID.randomUUID(), "a", "Meera", 125050, "INR", true, null, null))[1])
                .isEqualTo("Meera asked for ₹1,250.50");
    }
}
