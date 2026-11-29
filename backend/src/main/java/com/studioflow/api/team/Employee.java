package com.studioflow.api.team;

import jakarta.persistence.Column;
import jakarta.persistence.Entity;
import jakarta.persistence.Id;
import jakarta.persistence.Table;
import java.time.Instant;
import java.time.LocalDate;
import java.util.UUID;

@Entity
@Table(name = "employees")
public class Employee {

    @Id
    public UUID id;

    @Column(name = "studio_id")
    public UUID studioId;

    @Column(name = "client_id")
    public String clientId;

    public String name;
    public String role = "";
    public String phone = "";

    @Column(name = "salary_type")
    public String salaryType = "MONTHLY";

    @Column(name = "salary_minor")
    public long salaryMinor;

    public boolean active = true;

    @Column(name = "joining_date")
    public LocalDate joiningDate;

    @Column(name = "pin_hash")
    public String pinHash;

    @Column(name = "pin_failed_attempts")
    public int pinFailedAttempts;

    @Column(name = "pin_locked_until")
    public Instant pinLockedUntil;

    @Column(name = "updated_at", insertable = false, updatable = false)
    public Instant updatedAt;

    @Column(name = "change_seq", insertable = false, updatable = false)
    public Long changeSeq;
}
