package com.studioflow.api.catalog;

import com.studioflow.api.common.ApiException;
import com.studioflow.api.common.CurrentUser;
import com.studioflow.api.common.MoneyEngine;
import com.studioflow.api.common.StudioWriteLock;
import jakarta.validation.Valid;
import jakarta.validation.constraints.Max;
import jakarta.validation.constraints.Min;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Size;
import java.util.List;
import java.util.UUID;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

/** Categories and services. Everyone reads; only owners change prices. */
@RestController
@RequestMapping("/api/v1/catalog")
public class CatalogController {

    public record CategoryDto(String id, String name, int sortOrder, boolean active, Long changeSeq) {
        public static CategoryDto of(ServiceCategory c) {
            return new CategoryDto(c.clientId, c.name, c.sortOrder, c.active, c.changeSeq);
        }
    }

    public record ServiceDto(String id, String categoryId, String name, long priceMinor,
                             int durationMinutes, String description, int sortOrder, boolean active,
                             Long changeSeq) {
        public static ServiceDto of(ServiceItem s) {
            return new ServiceDto(s.clientId, s.categoryClientId, s.name, s.priceMinor,
                    s.durationMinutes, s.description, s.sortOrder, s.active, s.changeSeq);
        }
    }

    public record CatalogDto(List<CategoryDto> categories, List<ServiceDto> services) {
    }

    public record CategoryUpsert(@NotBlank @Size(max = 60) String name, Integer sortOrder, Boolean active) {
    }

    public record ServiceUpsert(
            @NotBlank String categoryId,
            @NotBlank @Size(max = 80) String name,
            @NotNull @Min(0) @Max(MoneyEngine.MAX_PRICE) Long priceMinor,
            @Min(0) @Max(1440) Integer durationMinutes,
            @Size(max = 500) String description,
            Integer sortOrder,
            Boolean active) {
    }

    private final ServiceCategoryRepository categories;
    private final ServiceItemRepository services;
    private final StudioWriteLock lock;

    public CatalogController(ServiceCategoryRepository categories, ServiceItemRepository services,
                             StudioWriteLock lock) {
        this.categories = categories;
        this.services = services;
        this.lock = lock;
    }

    @GetMapping
    public CatalogDto get() {
        UUID studioId = CurrentUser.get().studioId();
        return new CatalogDto(
                categories.findByStudioIdOrderBySortOrderAscNameAsc(studioId).stream()
                        .map(CategoryDto::of).toList(),
                services.findByStudioIdOrderBySortOrderAscNameAsc(studioId).stream()
                        .map(ServiceDto::of).toList());
    }

    @PutMapping("/categories/{id}")
    @PreAuthorize("hasRole('OWNER')")
    @Transactional
    public CategoryDto upsertCategory(@PathVariable String id, @Valid @RequestBody CategoryUpsert body) {
        UUID studioId = CurrentUser.get().studioId();
        validateClientId(id);
        lock.lock(studioId);
        ServiceCategory c = categories.findByStudioIdAndClientId(studioId, id).orElseGet(() -> {
            ServiceCategory created = new ServiceCategory();
            created.id = UUID.randomUUID();
            created.studioId = studioId;
            created.clientId = id;
            return created;
        });
        c.name = body.name().trim();
        if (body.sortOrder() != null) {
            c.sortOrder = body.sortOrder();
        }
        if (body.active() != null) {
            c.active = body.active();
        }
        return CategoryDto.of(categories.save(c));
    }

    @PutMapping("/services/{id}")
    @PreAuthorize("hasRole('OWNER')")
    @Transactional
    public ServiceDto upsertService(@PathVariable String id, @Valid @RequestBody ServiceUpsert body) {
        UUID studioId = CurrentUser.get().studioId();
        validateClientId(id);
        lock.lock(studioId);
        categories.findByStudioIdAndClientId(studioId, body.categoryId())
                .orElseThrow(() -> ApiException.unprocessable("Unknown category " + body.categoryId()));
        ServiceItem s = services.findByStudioIdAndClientId(studioId, id).orElseGet(() -> {
            ServiceItem created = new ServiceItem();
            created.id = UUID.randomUUID();
            created.studioId = studioId;
            created.clientId = id;
            return created;
        });
        s.categoryClientId = body.categoryId();
        s.name = body.name().trim();
        s.priceMinor = body.priceMinor();
        s.durationMinutes = body.durationMinutes() == null ? 0 : body.durationMinutes();
        s.description = body.description();
        if (body.sortOrder() != null) {
            s.sortOrder = body.sortOrder();
        }
        if (body.active() != null) {
            s.active = body.active();
        }
        return ServiceDto.of(services.save(s));
    }

    static void validateClientId(String id) {
        if (id == null || !id.matches("^[A-Za-z0-9_.:\\-]{1,120}$")) {
            throw ApiException.badRequest("Invalid id");
        }
    }
}
