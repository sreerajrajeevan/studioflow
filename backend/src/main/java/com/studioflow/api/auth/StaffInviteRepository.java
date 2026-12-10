package com.studioflow.api.auth;

import java.util.List;
import java.util.Optional;
import java.util.UUID;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Modifying;
import org.springframework.data.jpa.repository.Query;

public interface StaffInviteRepository extends JpaRepository<StaffInvite, UUID> {

    Optional<StaffInvite> findByCodeHash(String codeHash);

    List<StaffInvite> findByStudioIdAndUsedAtIsNull(UUID studioId);

    @Modifying
    @Query("delete from StaffInvite i where i.studioId = ?1 and i.employeeClientId = ?2 and i.usedAt is null")
    int deleteOpen(UUID studioId, String employeeClientId);
}
