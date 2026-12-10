package com.studioflow.api.payroll;

import java.util.List;
import java.util.Optional;
import java.util.UUID;
import org.springframework.data.domain.Pageable;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Query;

public interface SalaryAdvanceRepository extends JpaRepository<SalaryAdvance, UUID> {

    Optional<SalaryAdvance> findByStudioIdAndClientId(UUID studioId, String clientId);

    Optional<SalaryAdvance> findByStudioIdAndReversalOfClientId(UUID studioId, String reversalOfClientId);

    List<SalaryAdvance> findByStudioIdAndStatusOrderByRecordedAtAsc(UUID studioId, String status);

    List<SalaryAdvance> findByStudioIdAndEmployeeClientIdOrderByRecordedAtDesc(
            UUID studioId, String employeeClientId);

    @Query("select a from SalaryAdvance a where a.studioId = ?1 and a.changeSeq > ?2 order by a.changeSeq")
    List<SalaryAdvance> changedSince(UUID studioId, long since, Pageable page);
}
