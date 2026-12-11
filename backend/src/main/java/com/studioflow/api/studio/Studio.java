package com.studioflow.api.studio;

import jakarta.persistence.Column;
import jakarta.persistence.Entity;
import jakarta.persistence.Id;
import jakarta.persistence.Table;
import java.time.Instant;
import java.util.HashMap;
import java.util.Map;
import java.util.UUID;
import org.hibernate.annotations.JdbcTypeCode;
import org.hibernate.type.SqlTypes;

/**
 * A studio (tenant). Branding and preferences travel as one JSON profile —
 * the same document the app keeps locally (name, colours, currency, tax,
 * terminology…), so new app settings need no server migration.
 */
@Entity
@Table(name = "studios")
public class Studio {

    @Id
    public UUID id;

    public String name;

    @Column(name = "invoice_prefix")
    public String invoicePrefix = "INV";

    @JdbcTypeCode(SqlTypes.JSON)
    @Column(columnDefinition = "jsonb")
    public Map<String, Object> profile = new HashMap<>();

    @Column(name = "created_at", insertable = false, updatable = false)
    public Instant createdAt;

    @Column(name = "updated_at", insertable = false, updatable = false)
    public Instant updatedAt;

    @Column(name = "change_seq", insertable = false, updatable = false)
    public Long changeSeq;

    /** Set by the platform admin: the studio's devices stop working. */
    @Column(name = "locked_at")
    public Instant lockedAt;

    @Column(name = "lock_reason")
    public String lockReason;

    public boolean isLocked() {
        return lockedAt != null;
    }
}
