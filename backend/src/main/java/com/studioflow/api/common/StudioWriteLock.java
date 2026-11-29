package com.studioflow.api.common;

import java.util.UUID;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Component;
import org.springframework.transaction.annotation.Propagation;
import org.springframework.transaction.annotation.Transactional;

/**
 * Serializes writes within ONE studio (different studios never wait on
 * each other). Held until the surrounding transaction ends, so change_seq
 * values for a studio are assigned in commit order — the guarantee the
 * sync cursor relies on — and invoice numbers are gap-free per studio.
 */
@Component
public class StudioWriteLock {

    private final JdbcTemplate jdbc;

    public StudioWriteLock(JdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    @Transactional(propagation = Propagation.MANDATORY)
    public void lock(UUID studioId) {
        // Select a constant so the driver never has to read the void result.
        jdbc.query(
                "SELECT 1 FROM (SELECT pg_advisory_xact_lock(hashtextextended(?, 0))) AS l",
                rs -> { },
                studioId.toString());
    }
}
