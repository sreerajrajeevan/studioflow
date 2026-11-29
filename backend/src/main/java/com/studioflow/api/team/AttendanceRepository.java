package com.studioflow.api.team;

import java.time.LocalDate;
import java.util.List;
import java.util.Optional;
import java.util.UUID;
import org.springframework.data.domain.Pageable;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Query;

public interface AttendanceRepository extends JpaRepository<AttendanceRecord, UUID> {

    List<AttendanceRecord> findByStudioIdAndDateKey(UUID studioId, LocalDate dateKey);

    Optional<AttendanceRecord> findByStudioIdAndEmployeeClientIdAndDateKey(
            UUID studioId, String employeeClientId, LocalDate dateKey);

    @Query("select a from AttendanceRecord a where a.studioId = ?1 and a.changeSeq > ?2 order by a.changeSeq")
    List<AttendanceRecord> changedSince(UUID studioId, long since, Pageable page);
}
