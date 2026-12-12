package com.studioflow.api.notify;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.google.auth.oauth2.GoogleCredentials;
import java.io.ByteArrayInputStream;
import java.nio.charset.StandardCharsets;
import java.util.Base64;
import java.util.List;
import java.util.Map;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.http.HttpStatusCode;
import org.springframework.http.MediaType;
import org.springframework.stereotype.Component;
import org.springframework.web.client.RestClient;
import org.springframework.web.client.RestClientResponseException;

/**
 * Firebase Cloud Messaging (HTTP v1). Configured with the project's
 * service-account key in {@code studioflow.push.fcm-credentials} (raw
 * JSON or base64), or, on Google Cloud, with the server's own identity
 * ({@code studioflow.push.use-default-credentials=true}). Without either,
 * {@link #enabled()} is false and nothing is sent.
 */
@Component
public class FcmPushSender implements PushSender {

    private static final Logger log = LoggerFactory.getLogger(FcmPushSender.class);
    private static final String SCOPE = "https://www.googleapis.com/auth/firebase.messaging";

    private final GoogleCredentials credentials;
    private final String projectId;
    private final RestClient http;

    public FcmPushSender(@Value("${studioflow.push.fcm-credentials:}") String raw,
                         @Value("${studioflow.push.use-default-credentials:false}") boolean useDefault,
                         @Value("${studioflow.firebase.project-id:}") String firebaseProject,
                         ObjectMapper json) {
        GoogleCredentials creds = null;
        String project = null;
        if (raw != null && !raw.isBlank()) {
            try {
                String text = raw.trim().startsWith("{")
                        ? raw.trim()
                        : new String(Base64.getDecoder().decode(raw.trim()), StandardCharsets.UTF_8);
                JsonNode node = json.readTree(text);
                project = node.path("project_id").asText(null);
                creds = GoogleCredentials
                        .fromStream(new ByteArrayInputStream(text.getBytes(StandardCharsets.UTF_8)))
                        .createScoped(List.of(SCOPE));
            } catch (Exception e) {
                // A broken key must not stop the API: notifications stay off.
                log.error("Push notifications disabled: STUDIOFLOW_FCM_CREDENTIALS is not a valid "
                        + "service-account key ({})", e.getMessage());
                creds = null;
            }
        }
        if (creds == null && useDefault && firebaseProject != null && !firebaseProject.isBlank()) {
            // On Google Cloud (Cloud Run in the Firebase project) the
            // server's own identity can send: no key file to manage.
            try {
                creds = GoogleCredentials.getApplicationDefault().createScoped(List.of(SCOPE));
                project = firebaseProject.trim();
            } catch (Exception e) {
                log.error("Push notifications disabled: no Google default credentials ({})",
                        e.getMessage());
                creds = null;
            }
        }
        this.credentials = project == null ? null : creds;
        this.projectId = project;
        this.http = RestClient.create("https://fcm.googleapis.com");
        if (enabled()) {
            log.info("Push notifications enabled for Firebase project {}", projectId);
        }
    }

    @Override
    public boolean enabled() {
        return credentials != null;
    }

    @Override
    public Result send(String fcmToken, String title, String body, Map<String, String> data) {
        if (!enabled()) return Result.FAILED;
        try {
            credentials.refreshIfExpired();
            String accessToken = credentials.getAccessToken().getTokenValue();
            Map<String, Object> message = Map.of("message", Map.of(
                    "token", fcmToken,
                    "notification", Map.of("title", title, "body", body),
                    "data", data,
                    "android", Map.of(
                            "priority", "HIGH",
                            "notification", Map.of("click_action", "FLUTTER_NOTIFICATION_CLICK"))));
            http.post()
                    .uri("/v1/projects/{project}/messages:send", projectId)
                    .header("Authorization", "Bearer " + accessToken)
                    .contentType(MediaType.APPLICATION_JSON)
                    .body(message)
                    .retrieve()
                    .toBodilessEntity();
            return Result.SENT;
        } catch (RestClientResponseException e) {
            HttpStatusCode status = e.getStatusCode();
            String bodyText = e.getResponseBodyAsString();
            if (status.value() == 404 || bodyText.contains("UNREGISTERED")
                    || (status.value() == 400 && bodyText.contains("registration token"))) {
                return Result.TOKEN_GONE;
            }
            log.warn("Push failed: HTTP {} {}", status.value(), bodyText);
            return Result.FAILED;
        } catch (Exception e) {
            log.warn("Push failed: {}", e.getMessage());
            return Result.FAILED;
        }
    }
}
