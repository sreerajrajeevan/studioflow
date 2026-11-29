package com.studioflow.api.auth;

import jakarta.persistence.Column;
import jakarta.persistence.Entity;
import jakarta.persistence.Id;
import jakarta.persistence.Table;
import java.time.Instant;
import java.util.UUID;

/** A person who signs in with email + password (studio owners). */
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

    @Column(name = "created_at", insertable = false, updatable = false)
    public Instant createdAt;

    @Column(name = "last_login_at")
    public Instant lastLoginAt;
}
