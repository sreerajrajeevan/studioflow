package com.studioflow.api.notify;

import jakarta.persistence.Column;
import jakarta.persistence.Entity;
import jakarta.persistence.Id;
import jakarta.persistence.Table;
import java.time.Instant;
import java.util.UUID;

/** A phone that receives the owner's notifications (V3__push_devices.sql). */
@Entity
@Table(name = "push_devices")
public class PushDevice {

    @Id
    public UUID id;

    @Column(name = "studio_id")
    public UUID studioId;

    @Column(name = "device_id")
    public String deviceId;

    @Column(name = "fcm_token")
    public String fcmToken;

    public String platform;

    @Column(name = "notify_advances")
    public boolean notifyAdvances;

    @Column(name = "registered_by")
    public String registeredBy;

    @Column(name = "updated_at")
    public Instant updatedAt;
}
