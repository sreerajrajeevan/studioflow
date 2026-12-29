package com.studioflow.api.notify;

import java.util.List;
import java.util.Map;
import java.util.UUID;
import java.util.stream.Collectors;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.stereotype.Component;
import org.springframework.transaction.PlatformTransactionManager;
import org.springframework.transaction.TransactionDefinition;
import org.springframework.transaction.event.TransactionPhase;
import org.springframework.transaction.event.TransactionalEventListener;
import org.springframework.transaction.support.TransactionTemplate;

/**
 * Tells the owner's phones when a bill containing a custom amount line
 * (a typed special price, service id {@code custom:…}) is finalized.
 * Published by the billing API only when the bill is first created —
 * idempotent re-uploads of the same bill return the original and never
 * re-notify — so a bill finalized offline notifies when it syncs, and
 * exactly once. Sent only after the bill is committed, never to the
 * phone it was billed on, and a failed send never affects the bill.
 */
@Component
public class CustomAmountNotifier {

    /**
     * One custom line on the bill: its label, line total (price × qty)
     * and the owner-facing reason, when the stylist gave one.
     */
    public record CustomLine(String label, long amountMinor, String reason) {
    }

    /** Published by the billing API when a new bill has custom lines. */
    public record CustomAmountBilled(
            UUID studioId,
            String billId,
            String invoiceNumber,
            String billingEmployeeName,
            List<CustomLine> lines,
            long totalMinor,
            String currencyCode,
            String originDeviceId) {
    }

    private static final Logger log = LoggerFactory.getLogger(CustomAmountNotifier.class);

    private final PushDeviceRepository devices;
    private final PushSender sender;
    private final TransactionTemplate newTx;

    public CustomAmountNotifier(PushDeviceRepository devices, PushSender sender,
            PlatformTransactionManager tx) {
        this.devices = devices;
        this.sender = sender;
        this.newTx = new TransactionTemplate(tx);
        this.newTx.setPropagationBehavior(TransactionDefinition.PROPAGATION_REQUIRES_NEW);
    }

    /**
     * The notification text, e.g. title "Custom amount billed", body
     * "Arun Kumar billed Custom · Special price ₹200 · Bill
     * INV-2026-000042 · Total ₹500".
     */
    public static String[] text(CustomAmountBilled e) {
        String who = e.billingEmployeeName() == null || e.billingEmployeeName().isBlank()
                ? "Someone"
                : e.billingEmployeeName().trim();
        String lines = e.lines().stream()
                .map(l -> l.label() + " " + AdvanceNotifier.money(l.amountMinor(), e.currencyCode())
                        + (l.reason() == null || l.reason().isBlank()
                                ? ""
                                : " (reason: " + l.reason().trim() + ")"))
                .collect(Collectors.joining(", "));
        String body = who + " billed " + lines
                + " · Bill " + e.invoiceNumber()
                + " · Total " + AdvanceNotifier.money(e.totalMinor(), e.currencyCode());
        return new String[] {"Custom amount billed", body};
    }

    @TransactionalEventListener(phase = TransactionPhase.AFTER_COMMIT)
    public void onCustomAmountBilled(CustomAmountBilled e) {
        try {
            if (!sender.enabled()) return;
            List<PushDevice> targets = newTx.execute(s ->
                    devices.findByStudioIdAndNotifyAdvancesTrue(e.studioId()));
            if (targets == null) return;
            String[] t = text(e);
            Map<String, String> data = Map.of(
                    "type", "custom_amount",
                    "billId", e.billId());
            for (PushDevice d : targets) {
                if (d.deviceId.equals(e.originDeviceId())) continue;
                PushSender.Result r = sender.send(d.fcmToken, t[0], t[1], data);
                if (r == PushSender.Result.TOKEN_GONE) {
                    newTx.executeWithoutResult(s -> devices.deleteByToken(d.fcmToken));
                }
            }
        } catch (Exception ex) {
            log.warn("Custom amount notification not sent: {}", ex.getMessage());
        }
    }
}
