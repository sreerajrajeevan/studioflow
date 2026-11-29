package com.studioflow.api.catalog;

import java.util.List;
import java.util.Optional;
import java.util.UUID;
import org.springframework.data.domain.Pageable;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Query;

public interface ServiceItemRepository extends JpaRepository<ServiceItem, UUID> {

    Optional<ServiceItem> findByStudioIdAndClientId(UUID studioId, String clientId);

    List<ServiceItem> findByStudioIdOrderBySortOrderAscNameAsc(UUID studioId);

    @Query("select s from ServiceItem s where s.studioId = ?1 and s.changeSeq > ?2 order by s.changeSeq")
    List<ServiceItem> changedSince(UUID studioId, long since, Pageable page);
}
