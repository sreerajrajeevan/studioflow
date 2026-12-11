package com.studioflow.api.admin;

import com.studioflow.api.common.ApiException;
import org.springframework.http.HttpStatus;

/** 423: the platform admin locked this studio. */
public class StudioLockedException extends ApiException {

    public static final String CODE = "STUDIO_LOCKED";

    private final String contact;

    public StudioLockedException(String reason, String contact) {
        super(HttpStatus.LOCKED, reason == null || reason.isBlank()
                ? "This studio is locked. Contact admin to continue using the app."
                : reason);
        this.contact = contact;
    }

    public String contact() {
        return contact;
    }
}
