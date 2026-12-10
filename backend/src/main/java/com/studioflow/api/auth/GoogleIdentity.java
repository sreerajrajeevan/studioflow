package com.studioflow.api.auth;

/** A verified Google account, as stated by a Firebase ID token. */
public record GoogleIdentity(String uid, String email, String name) {
}
