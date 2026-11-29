package com.studioflow.api.auth;

import com.studioflow.api.common.ApiException;
import com.studioflow.api.config.AppProperties;
import java.time.Clock;
import java.time.Instant;
import java.util.ArrayDeque;
import java.util.Deque;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.http.HttpStatus;
import org.springframework.stereotype.Component;

/**
 * Slows down password guessing: at most N failed sign-ins per account per
 * window. In-memory (per instance) — enough for a single-instance
 * deployment; move to Redis when the API is scaled out.
 */
@Component
public class LoginRateLimiter {

    private final Map<String, Deque<Instant>> failures = new ConcurrentHashMap<>();
    private final AppProperties.Login config;
    private final Clock clock;

    @Autowired
    public LoginRateLimiter(AppProperties properties) {
        this(properties, Clock.systemUTC());
    }

    LoginRateLimiter(AppProperties properties, Clock clock) {
        this.config = properties.login() == null
                ? new AppProperties.Login(10, java.time.Duration.ofMinutes(5))
                : properties.login();
        this.clock = clock;
    }

    public void checkAllowed(String key) {
        Deque<Instant> recent = prune(key);
        if (recent != null && recent.size() >= config.maxAttempts()) {
            throw new ApiException(HttpStatus.TOO_MANY_REQUESTS,
                    "Too many failed sign-ins. Try again in a few minutes.");
        }
    }

    public void recordFailure(String key) {
        failures.computeIfAbsent(normalize(key), k -> new ArrayDeque<>()).addLast(clock.instant());
    }

    public void recordSuccess(String key) {
        failures.remove(normalize(key));
    }

    private Deque<Instant> prune(String key) {
        Deque<Instant> recent = failures.get(normalize(key));
        if (recent == null) {
            return null;
        }
        Instant cutoff = clock.instant().minus(config.window());
        synchronized (recent) {
            while (!recent.isEmpty() && recent.peekFirst().isBefore(cutoff)) {
                recent.pollFirst();
            }
        }
        return recent;
    }

    private static String normalize(String key) {
        return key == null ? "" : key.trim().toLowerCase();
    }
}
