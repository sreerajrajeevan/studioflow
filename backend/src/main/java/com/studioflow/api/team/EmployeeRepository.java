package com.studioflow.api.team;

import java.util.List;
import java.util.Optional;
import java.util.UUID;
import org.springframework.data.domain.Pageable;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Query;

public interface EmployeeRepository extends JpaRepository<Employee, UUID> {

    Optional<Employee> findByStudioIdAndClientId(UUID studioId, String clientId);

    List<Employee> findByStudioIdOrderByNameAsc(UUID studioId);

    @Query("select e from Employee e where e.studioId = ?1 and e.changeSeq > ?2 order by e.changeSeq")
    List<Employee> changedSince(UUID studioId, long since, Pageable page);

    long countByStudioIdAndActiveTrue(UUID studioId);
}
