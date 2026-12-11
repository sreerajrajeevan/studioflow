package com.studioflow.api.admin;

import com.studioflow.api.common.CurrentUser;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import org.springframework.context.annotation.Configuration;
import org.springframework.security.core.context.SecurityContextHolder;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.web.servlet.HandlerInterceptor;
import org.springframework.web.servlet.config.annotation.InterceptorRegistry;
import org.springframework.web.servlet.config.annotation.WebMvcConfigurer;

/**
 * Every signed-in API call from a locked studio gets 423, so an app that
 * missed the lock still can't bill, sync or change anything. Device status
 * (which tells the app it is locked), sign-in/out and the admin console
 * are exempt.
 */
@Configuration
public class StudioLockInterceptor implements HandlerInterceptor, WebMvcConfigurer {

    private final StudioLocks locks;

    public StudioLockInterceptor(StudioLocks locks) {
        this.locks = locks;
    }

    @Override
    public void addInterceptors(InterceptorRegistry registry) {
        registry.addInterceptor(this)
                .addPathPatterns("/api/v1/**")
                .excludePathPatterns("/api/v1/device/status", "/api/v1/auth/**", "/api/v1/admin/**");
    }

    @Override
    public boolean preHandle(HttpServletRequest request, HttpServletResponse response, Object handler) {
        var auth = SecurityContextHolder.getContext().getAuthentication();
        if (auth == null || !(auth.getPrincipal() instanceof Jwt)) return true;
        CurrentUser user = CurrentUser.get();
        if (!user.isSuperAdmin()) locks.ensureOpen(user.studioId());
        return true;
    }
}
