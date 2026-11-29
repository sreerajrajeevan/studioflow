package com.studioflow.api.studio;

import java.util.List;
import java.util.UUID;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Query;

public interface StudioRepository extends JpaRepository<Studio, UUID> {

    @Query("select s from Studio s where s.id = ?1 and s.changeSeq > ?2")
    List<Studio> changedSince(UUID id, long since);
}
