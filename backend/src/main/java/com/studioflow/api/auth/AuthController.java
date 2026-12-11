package com.studioflow.api.auth;

import com.studioflow.api.auth.AuthDtos.GoogleRegisterRequest;
import com.studioflow.api.auth.AuthDtos.GoogleSignInRequest;
import com.studioflow.api.auth.AuthDtos.JoinRequest;
import com.studioflow.api.auth.AuthDtos.LoginRequest;
import com.studioflow.api.auth.AuthDtos.RefreshRequest;
import com.studioflow.api.auth.AuthDtos.RegisterRequest;
import com.studioflow.api.auth.AuthDtos.StaffSessionRequest;
import com.studioflow.api.auth.AuthDtos.TokenResponse;
import jakarta.validation.Valid;
import org.springframework.http.HttpStatus;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.ResponseStatus;
import org.springframework.web.bind.annotation.RestController;

@RestController
@RequestMapping("/api/v1/auth")
public class AuthController {

    private final AuthService auth;
    private final GoogleAuthService google;

    public AuthController(AuthService auth, GoogleAuthService google) {
        this.auth = auth;
        this.google = google;
    }

    /** Signs in with Google (owner or team member). 404 = no account yet. */
    @PostMapping("/google")
    public TokenResponse google(@Valid @RequestBody GoogleSignInRequest request) {
        return google.signIn(request.idToken());
    }

    /** Creates a studio owned by the Google account. */
    @PostMapping("/google/register")
    @ResponseStatus(HttpStatus.CREATED)
    public TokenResponse googleRegister(@Valid @RequestBody GoogleRegisterRequest request) {
        return google.register(request.idToken(), request.studioName(), request.ownerName(),
                request.profile());
    }

    /** The platform admin signs in to the console. */
    @PostMapping("/admin")
    public GoogleAuthService.AdminSession admin(@Valid @RequestBody GoogleSignInRequest request) {
        return google.adminSignIn(request.idToken());
    }

    /** A team member links their Google account with the owner's invite code. */
    @PostMapping("/join")
    public TokenResponse join(@Valid @RequestBody JoinRequest request) {
        return google.join(request.idToken(), request.code());
    }

    @PostMapping("/register")
    @ResponseStatus(HttpStatus.CREATED)
    public TokenResponse register(@Valid @RequestBody RegisterRequest request) {
        return auth.register(request);
    }

    @PostMapping("/login")
    public TokenResponse login(@Valid @RequestBody LoginRequest request) {
        return auth.login(request);
    }

    @PostMapping("/refresh")
    public TokenResponse refresh(@Valid @RequestBody RefreshRequest request) {
        return auth.refresh(request.refreshToken());
    }

    @PostMapping("/logout")
    @ResponseStatus(HttpStatus.NO_CONTENT)
    public void logout(@Valid @RequestBody RefreshRequest request) {
        auth.logout(request.refreshToken());
    }

    /** Requires a signed-in studio device (owner token). */
    @PostMapping("/staff-session")
    public TokenResponse staffSession(@Valid @RequestBody StaffSessionRequest request) {
        return auth.staffSession(request);
    }
}
