package com.studioflow.api.payroll;

import jakarta.persistence.Column;
import jakarta.persistence.Entity;
import jakarta.persistence.Id;
import jakarta.persistence.Table;
import java.time.Instant;
import java.time.LocalDate;
import java.util.UUID;

/** One salary advance ledger entry (see V2__salary_advances.sql). */
@Entity
@Table(name = "salary_advances")
public class SalaryAdvance {

    @Id
    public UUID id;

    @Column(name = "studio_id")
    public UUID studioId;

    @Column(name = "client_id")
    public String clientId;

    @Column(name = "employee_client_id")
    public String employeeClientId;

    @Column(name = "amount_minor")
    public long amountMinor;

    @Column(name = "business_date")
    public LocalDate businessDate;

    @Column(name = "recorded_at")
    public Instant recordedAt;

    public String method;

    public String notes;

    @Column(name = "recorded_by")
    public String recordedBy;

    @Column(name = "reversal_of_client_id")
    public String reversalOfClientId;

    public String status;

    @Column(name = "decided_by")
    public String decidedBy;

    @Column(name = "decided_at")
    public Instant decidedAt;

    @Column(name = "decision_note")
    public String decisionNote;

    @Column(name = "updated_at", insertable = false, updatable = false)
    public Instant updatedAt;

    @Column(name = "change_seq", insertable = false, updatable = false)
    public Long changeSeq;
}
