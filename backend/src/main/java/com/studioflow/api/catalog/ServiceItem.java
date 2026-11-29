package com.studioflow.api.catalog;

import jakarta.persistence.Column;
import jakarta.persistence.Entity;
import jakarta.persistence.Id;
import jakarta.persistence.Table;
import java.time.Instant;
import java.util.UUID;

@Entity
@Table(name = "services")
public class ServiceItem {

    @Id
    public UUID id;

    @Column(name = "studio_id")
    public UUID studioId;

    @Column(name = "client_id")
    public String clientId;

    @Column(name = "category_client_id")
    public String categoryClientId;

    public String name;

    @Column(name = "price_minor")
    public long priceMinor;

    @Column(name = "duration_minutes")
    public int durationMinutes;

    public String description;

    @Column(name = "sort_order")
    public int sortOrder;

    public boolean active = true;

    @Column(name = "updated_at", insertable = false, updatable = false)
    public Instant updatedAt;

    @Column(name = "change_seq", insertable = false, updatable = false)
    public Long changeSeq;
}
