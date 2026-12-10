package com.studioflow.api.auth;

import java.security.SecureRandom;
import java.util.Locale;

/**
 * Join codes: 8 characters from an alphabet without look-alikes (no 0/O,
 * 1/I/L), shown as two groups ("K7QM-3XPA"). About 40 bits of entropy,
 * single use, and valid for a week, with failed tries rate-limited.
 */
public final class InviteCodes {

    static final String ALPHABET = "ABCDEFGHJKMNPQRSTUVWXYZ23456789";
    private static final SecureRandom RANDOM = new SecureRandom();

    private InviteCodes() {
    }

    /** A new code, formatted for people ("K7QM-3XPA"). */
    public static String generate() {
        StringBuilder b = new StringBuilder(9);
        for (int i = 0; i < 8; i++) {
            if (i == 4) b.append('-');
            b.append(ALPHABET.charAt(RANDOM.nextInt(ALPHABET.length())));
        }
        return b.toString();
    }

    /** What is hashed and compared: upper case, letters and digits only. */
    public static String normalize(String raw) {
        return raw == null ? "" : raw.toUpperCase(Locale.ROOT).replaceAll("[^A-Z0-9]", "");
    }
}
