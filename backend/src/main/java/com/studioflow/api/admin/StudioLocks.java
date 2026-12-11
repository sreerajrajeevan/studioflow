package com.studioflow.api.admin;

import com.studioflow.api.config.AppProperties;
import com.studioflow.api.studio.Studio;
import com.studioflow.api.studio.StudioRepository;
import java.util.UUID;
import org.springframework.stereotype.Component;

/** Refuses a locked studio. Used by sign-in, refresh and every API call. */
@Component
public class StudioLocks {

    private final StudioRepository studios;
    private final AppProperties.Admin admin;

    public StudioLocks(StudioRepository studios, AppProperties properties) {
        this.studios = studios;
        this.admin = properties.admin() == null
                ? new AppProperties.Admin(null, null, null) : properties.admin();
    }

    public void ensureOpen(UUID studioId) {
        if (studioId == null) return;
        Studio studio = studios.findById(studioId).orElse(null);
        if (studio != null && studio.isLocked()) {
            throw new StudioLockedException(studio.lockReason, admin.contactOrDefault());
        }
    }

    public AppProperties.Admin admin() {
        return admin;
    }
}
