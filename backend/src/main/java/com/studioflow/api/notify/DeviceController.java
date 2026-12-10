package com.studioflow.api.notify;

import com.studioflow.api.common.ApiException;
import com.studioflow.api.common.CurrentUser;
import jakarta.validation.Valid;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Pattern;
import jakarta.validation.constraints.Size;
import java.time.Instant;
import java.util.UUID;
import org.springframework.http.HttpStatus;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.DeleteMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.ResponseStatus;
import org.springframework.web.bind.annotation.RestController;

/**
 * The owner's phones that get notifications. Registering is idempotent
 * on the device id; a token moving to another device or studio leaves
 * its old registration.
 */
@RestController
@RequestMapping("/api/v1/devices")
public class DeviceController {

    public record DeviceRegistration(
            @NotBlank @Size(max = 4096) String fcmToken,
            @Pattern(regexp = "android|ios|web") String platform,
            Boolean notifyAdvances) {
    }

    public record DeviceDto(String deviceId, String platform, boolean notifyAdvances, boolean pushConfigured) {
    }

    private final PushDeviceRepository devices;
    private final PushSender sender;

    public DeviceController(PushDeviceRepository devices, PushSender sender) {
        this.devices = devices;
        this.sender = sender;
    }

    @PutMapping("/{deviceId}")
    @Transactional
    public DeviceDto register(@PathVariable String deviceId, @Valid @RequestBody DeviceRegistration body) {
        CurrentUser user = requireOwner();
        if (deviceId.length() > 120) throw ApiException.unprocessable("Device id is too long.");
        devices.deleteTokenElsewhere(body.fcmToken(), user.studioId(), deviceId);
        PushDevice d = devices.findByStudioIdAndDeviceId(user.studioId(), deviceId).orElseGet(() -> {
            PushDevice n = new PushDevice();
            n.id = UUID.randomUUID();
            n.studioId = user.studioId();
            n.deviceId = deviceId;
            return n;
        });
        d.fcmToken = body.fcmToken();
        d.platform = body.platform() == null ? "android" : body.platform();
        d.notifyAdvances = body.notifyAdvances() == null || body.notifyAdvances();
        d.registeredBy = user.actorLabel();
        d.updatedAt = Instant.now();
        devices.save(d);
        return new DeviceDto(d.deviceId, d.platform, d.notifyAdvances, sender.enabled());
    }

    @DeleteMapping("/{deviceId}")
    @ResponseStatus(HttpStatus.NO_CONTENT)
    @Transactional
    public void unregister(@PathVariable String deviceId) {
        CurrentUser user = requireOwner();
        devices.findByStudioIdAndDeviceId(user.studioId(), deviceId).ifPresent(devices::delete);
    }

    private static CurrentUser requireOwner() {
        CurrentUser user = CurrentUser.get();
        if (!user.isOwner()) {
            throw new ApiException(HttpStatus.FORBIDDEN, "Only the owner's phones get notifications.");
        }
        return user;
    }
}
