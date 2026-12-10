package com.studioflow.api.notify;

import java.math.BigDecimal;
import java.text.NumberFormat;
import java.util.Currency;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.UUID;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.stereotype.Component;
import org.springframework.transaction.PlatformTransactionManager;
import org.springframework.transaction.TransactionDefinition;
import org.springframework.transaction.event.TransactionPhase;
import org.springframework.transaction.event.TransactionalEventListener;
import org.springframework.transaction.support.TransactionTemplate;

/**
 * Tells the owner's phones when a staff member takes an advance (studio
 * trusts staff: no approval) or asks for one (approval on). Sent only
 * after the advance is committed, never to the phone it came from, and
 * a failed send never affects the advance itself.
 */
@Component
public class AdvanceNotifier {

    /** Published by the advances API when a staff member creates an advance. */
    public record StaffAdvance(
            UUID studioId,
            String advanceId,
            String employeeName,
            long amountMinor,
            String currencyCode,
            boolean needsApproval,
            String notes,
            String originDeviceId) {
    }

    private static final Logger log = LoggerFactory.getLogger(AdvanceNotifier.class);

    private final PushDeviceRepository devices;
    private final PushSender sender;
    private final TransactionTemplate newTx;

    public AdvanceNotifier(PushDeviceRepository devices, PushSender sender, PlatformTransactionManager tx) {
        this.devices = devices;
        this.sender = sender;
        this.newTx = new TransactionTemplate(tx);
        this.newTx.setPropagationBehavior(TransactionDefinition.PROPAGATION_REQUIRES_NEW);
    }

    /** The notification text, e.g. "Arun Kumar asked for ₹500 · Rent". */
    public static String[] text(StaffAdvance e) {
        String amount = money(e.amountMinor(), e.currencyCode());
        String reason = e.notes() == null || e.notes().isBlank() ? "" : " · " + e.notes().trim();
        return e.needsApproval()
                ? new String[] {"Advance request", e.employeeName() + " asked for " + amount + reason}
                : new String[] {"Advance taken", e.employeeName() + " took " + amount + reason};
    }

    static String money(long minor, String code) {
        NumberFormat f = NumberFormat.getCurrencyInstance(Locale.forLanguageTag("en-IN"));
        try {
            f.setCurrency(Currency.getInstance(code == null || code.isBlank() ? "INR" : code));
        } catch (IllegalArgumentException ignored) {
            f.setCurrency(Currency.getInstance("INR"));
        }
        if (minor % 100 == 0) f.setMaximumFractionDigits(0);
        return f.format(BigDecimal.valueOf(minor, 2));
    }

    @TransactionalEventListener(phase = TransactionPhase.AFTER_COMMIT)
    public void onStaffAdvance(StaffAdvance e) {
        try {
            if (!sender.enabled()) return;
            List<PushDevice> targets = newTx.execute(s ->
                    devices.findByStudioIdAndNotifyAdvancesTrue(e.studioId()));
            if (targets == null) return;
            String[] t = text(e);
            Map<String, String> data = Map.of(
                    "type", e.needsApproval() ? "advance_request" : "advance_taken",
                    "advanceId", e.advanceId());
            for (PushDevice d : targets) {
                if (d.deviceId.equals(e.originDeviceId())) continue;
                PushSender.Result r = sender.send(d.fcmToken, t[0], t[1], data);
                if (r == PushSender.Result.TOKEN_GONE) {
                    newTx.executeWithoutResult(s -> devices.deleteByToken(d.fcmToken));
                }
            }
        } catch (Exception ex) {
            log.warn("Advance notification not sent: {}", ex.getMessage());
        }
    }
}
