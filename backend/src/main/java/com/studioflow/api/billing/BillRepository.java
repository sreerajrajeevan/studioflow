package com.studioflow.api.billing;

import java.time.Instant;
import java.util.List;
import java.util.Optional;
import java.util.UUID;
import org.springframework.data.domain.Pageable;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Query;

public interface BillRepository extends JpaRepository<Bill, UUID> {

    Optional<Bill> findByStudioIdAndClientId(UUID studioId, String clientId);

    @Query("""
            select b from Bill b
            where b.studioId = ?1 and b.createdAt >= ?2 and b.createdAt < ?3
              and (?4 = '' or lower(b.customerName) like ?4 or lower(b.invoiceNumber) like ?4)
            order by b.createdAt desc""")
    List<Bill> search(UUID studioId, Instant from, Instant to, String likeQuery, Pageable page);

    @Query("select b from Bill b where b.studioId = ?1 and b.changeSeq > ?2 order by b.changeSeq")
    List<Bill> changedSince(UUID studioId, long since, Pageable page);
}
