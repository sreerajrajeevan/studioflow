package com.studioflow.api.billing;

import jakarta.persistence.Column;
import jakarta.persistence.Entity;
import jakarta.persistence.Id;
import jakarta.persistence.Table;
import java.time.Instant;
import java.util.UUID;
import org.hibernate.annotations.JdbcTypeCode;
import org.hibernate.type.SqlTypes;

/**
 * A finalized bill. Lines, payments and the studio snapshot are frozen
 * JSON documents — later catalog or studio edits never rewrite a bill.
 */
@Entity
@Table(name = "bills")
public class Bill {

    @Id
    public UUID id;

    @Column(name = "studio_id")
    public UUID studioId;

    @Column(name = "client_id")
    public String clientId;

    @Column(name = "invoice_number")
    public String invoiceNumber;

    public String currency = "INR";

    @Column(name = "customer_name")
    public String customerName = "";

    @Column(name = "customer_phone")
    public String customerPhone = "";

    @Column(name = "customer_notes")
    public String customerNotes = "";

    @Column(name = "billing_employee_client_id")
    public String billingEmployeeClientId;

    @Column(name = "billing_employee_name")
    public String billingEmployeeName;

    @JdbcTypeCode(SqlTypes.JSON)
    @Column(name = "studio_snapshot", columnDefinition = "jsonb")
    public String studioSnapshotJson = "{}";

    @JdbcTypeCode(SqlTypes.JSON)
    @Column(name = "lines", columnDefinition = "jsonb")
    public String linesJson;

    @JdbcTypeCode(SqlTypes.JSON)
    @Column(name = "payments", columnDefinition = "jsonb")
    public String paymentsJson = "[]";

    @Column(name = "subtotal_minor")
    public long subtotalMinor;

    @Column(name = "discount_percent")
    public int discountPercent;

    @Column(name = "flat_discount_minor")
    public long flatDiscountMinor;

    @Column(name = "discount_minor")
    public long discountMinor;

    @Column(name = "tax_basis_points")
    public int taxBasisPoints;

    @Column(name = "tax_minor")
    public long taxMinor;

    @Column(name = "total_minor")
    public long totalMinor;

    public String status = "FINALIZED";

    @Column(name = "payment_status")
    public String paymentStatus = "PENDING";

    @Column(name = "created_at")
    public Instant createdAt;

    @Column(name = "finalized_at")
    public Instant finalizedAt;

    @Column(name = "voided_at")
    public Instant voidedAt;

    @Column(name = "void_reason")
    public String voidReason;

    @Column(name = "voided_by")
    public String voidedBy;

    @Column(name = "updated_at", insertable = false, updatable = false)
    public Instant updatedAt;

    @Column(name = "change_seq", insertable = false, updatable = false)
    public Long changeSeq;
}
