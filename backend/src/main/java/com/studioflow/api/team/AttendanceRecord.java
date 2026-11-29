package com.studioflow.api.team;

import jakarta.persistence.Column;
import jakarta.persistence.Entity;
import jakarta.persistence.Id;
import jakarta.persistence.Table;
import java.time.Instant;
import java.time.LocalDate;
import java.util.UUID;

@Entity
@Table(name = "attendance")
public class AttendanceRecord {

    @Id
    public UUID id;

    @Column(name = "studio_id")
    public UUID studioId;

    @Column(name = "employee_client_id")
    public String employeeClientId;

    @Column(name = "date_key")
    public LocalDate dateKey;

    public String status;

    @Column(name = "marked_by")
    public String markedBy;

    @Column(name = "updated_at", insertable = false, updatable = false)
    public Instant updatedAt;

    @Column(name = "change_seq", insertable = false, updatable = false)
    public Long changeSeq;
}
