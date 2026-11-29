package com.studioflow.api.catalog;

import java.util.List;
import java.util.Optional;
import java.util.UUID;
import org.springframework.data.domain.Pageable;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Query;

public interface ServiceCategoryRepository extends JpaRepository<ServiceCategory, UUID> {

    Optional<ServiceCategory> findByStudioIdAndClientId(UUID studioId, String clientId);

    List<ServiceCategory> findByStudioIdOrderBySortOrderAscNameAsc(UUID studioId);

    @Query("select c from ServiceCategory c where c.studioId = ?1 and c.changeSeq > ?2 order by c.changeSeq")
    List<ServiceCategory> changedSince(UUID studioId, long since, Pageable page);
}
