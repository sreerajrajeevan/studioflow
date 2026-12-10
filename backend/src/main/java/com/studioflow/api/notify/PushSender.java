package com.studioflow.api.notify;

import java.util.Map;

/** Sends one phone notification. */
public interface PushSender {

    enum Result {
        SENT,
        /** The token is no longer valid (app removed, token rotated): forget it. */
        TOKEN_GONE,
        FAILED
    }

    /** Whether notifications are configured at all on this server. */
    boolean enabled();

    Result send(String fcmToken, String title, String body, Map<String, String> data);
}
