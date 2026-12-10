package com.studioflow.api.auth;

import jakarta.persistence.Column;
import jakarta.persistence.Entity;
import jakarta.persistence.Id;
import jakarta.persistence.Table;
import java.time.Instant;
import java.util.UUID;

/**
 * A person who signs in: the studio owner (Google, or email + password),
 * or a team member who joined with an invite (Google, role STAFF).
 */
@Entity
@Table(name = "users")
public class UserAccount {

    @Id
    public UUID id;

    @Column(name = "studio_id")
    public UUID studioId;

    public String email;

    @Column(name = "password_hash")
    public String passwordHash;

    public String name;

    public String role = "OWNER";

    /** Firebase user id of the linked Google account, if any. */
    @Column(name = "google_uid")
    public String googleUid;

    /** For STAFF: the team record (app id) this person is. */
    @Column(name = "employee_client_id")
    public String employeeClientId;

    public boolean isStaff() {
        return "STAFF".equals(role);
    }

    @Column(name = "created_at", insertable = false, updatable = false)
    public Instant createdAt;

    @Column(name = "last_login_at")
    public Instant lastLoginAt;
}
