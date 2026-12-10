package com.studioflow.api.auth;

/** Checks a Firebase ID token from the app's Google sign-in. */
public interface GoogleTokenVerifier {

    /**
     * @return the verified account
     * @throws com.studioflow.api.common.ApiException 401 if the token is
     *     invalid, expired, for another project or has no verified email;
     *     503 if Google sign-in isn't configured on this server
     */
    GoogleIdentity verify(String idToken);
}
