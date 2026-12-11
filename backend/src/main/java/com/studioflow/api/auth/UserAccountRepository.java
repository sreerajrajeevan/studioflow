package com.studioflow.api.auth;

import java.util.List;
import java.util.Optional;
import java.util.UUID;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Query;

public interface UserAccountRepository extends JpaRepository<UserAccount, UUID> {

    @Query("select u from UserAccount u where lower(u.email) = lower(?1)")
    Optional<UserAccount> findByEmail(String email);

    Optional<UserAccount> findByGoogleUid(String googleUid);

    Optional<UserAccount> findByStudioIdAndEmployeeClientId(UUID studioId, String employeeClientId);

    List<UserAccount> findByStudioIdAndRole(UUID studioId, String role);

    List<UserAccount> findByStudioId(UUID studioId);
}
