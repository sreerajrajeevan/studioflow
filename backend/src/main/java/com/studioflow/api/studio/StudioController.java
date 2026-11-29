package com.studioflow.api.studio;

import com.studioflow.api.common.ApiException;
import com.studioflow.api.common.CurrentUser;
import com.studioflow.api.common.StudioWriteLock;
import jakarta.validation.Valid;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Pattern;
import jakarta.validation.constraints.Size;
import java.util.HashMap;
import java.util.Map;
import java.util.UUID;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

@RestController
@RequestMapping("/api/v1/studio")
public class StudioController {

    public record StudioDto(UUID id, String name, String invoicePrefix, Map<String, Object> profile) {
        public static StudioDto of(Studio s) {
            return new StudioDto(s.id, s.name, s.invoicePrefix, s.profile);
        }
    }

    public record UpdateStudio(
            @NotBlank @Size(max = 120) String name,
            @Pattern(regexp = "^[A-Za-z0-9]{1,8}$", message = "1-8 letters or digits") String invoicePrefix,
            Map<String, Object> profile) {
    }

    private final StudioRepository studios;
    private final StudioWriteLock lock;

    public StudioController(StudioRepository studios, StudioWriteLock lock) {
        this.studios = studios;
        this.lock = lock;
    }

    /** Everyone in the studio may read its profile (branding, terms). */
    @GetMapping
    public StudioDto get() {
        return StudioDto.of(load(CurrentUser.get().studioId()));
    }

    @PutMapping
    @PreAuthorize("hasRole('OWNER')")
    @Transactional
    public StudioDto update(@Valid @RequestBody UpdateStudio body) {
        UUID studioId = CurrentUser.get().studioId();
        lock.lock(studioId);
        Studio studio = load(studioId);
        studio.name = body.name().trim();
        if (body.invoicePrefix() != null) {
            studio.invoicePrefix = body.invoicePrefix();
        }
        if (body.profile() != null) {
            studio.profile = new HashMap<>(body.profile());
        }
        return StudioDto.of(studios.save(studio));
    }

    private Studio load(UUID id) {
        return studios.findById(id).orElseThrow(() -> ApiException.notFound("Studio"));
    }
}
