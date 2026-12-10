package com.studioflow.api.notify;

import java.util.List;
import java.util.Optional;
import java.util.UUID;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Modifying;
import org.springframework.data.jpa.repository.Query;

public interface PushDeviceRepository extends JpaRepository<PushDevice, UUID> {

    Optional<PushDevice> findByStudioIdAndDeviceId(UUID studioId, String deviceId);

    List<PushDevice> findByStudioIdAndNotifyAdvancesTrue(UUID studioId);

    @Modifying
    @Query("delete from PushDevice d where d.fcmToken = ?1")
    int deleteByToken(String fcmToken);

    @Modifying
    @Query("delete from PushDevice d where d.fcmToken = ?1 and not (d.studioId = ?2 and d.deviceId = ?3)")
    int deleteTokenElsewhere(String fcmToken, UUID studioId, String deviceId);
}
