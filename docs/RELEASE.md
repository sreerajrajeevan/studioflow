# Releasing StudioFlow (Android)

## App identity

- Application ID: `com.studioflow.app` (was `com.dpoise.studioflow` —
  a different app as far as Android and Play are concerned).
- Version: `version:` in `flutter_app/pubspec.yaml` (`1.2.0+3` = name
  1.2.0, build 3). Bump the build number for every Play upload.

## 1. Create the upload key (once)

```
keytool -genkey -v -keystore studioflow-upload.jks -keyalg RSA \
  -keysize 4096 -validity 10000 -alias studioflow
```

Keep the `.jks` and its passwords in a password manager. Losing the
upload key means asking Google to reset it; leaking it lets someone sign
updates as you. It is git-ignored and must never be committed.

## 2. Sign builds

**Locally** — create `flutter_app/android/key.properties` (git-ignored):

```
storeFile=/absolute/path/to/studioflow-upload.jks
storePassword=…
keyAlias=studioflow
keyPassword=…
```

then `flutter build appbundle --release`.

**On GitHub Actions** — add repository secrets (Settings → Secrets and
variables → Actions):

| Secret | Value |
|---|---|
| `STUDIOFLOW_KEYSTORE_BASE64` | `base64 -w0 studioflow-upload.jks` |
| `STUDIOFLOW_KEYSTORE_PASSWORD` | store password |
| `STUDIOFLOW_KEY_ALIAS` | `studioflow` |
| `STUDIOFLOW_KEY_PASSWORD` | key password |

Every CI run then uploads a signed `app-release.aab` (for Play) and
per-CPU APKs for direct installs (`app-arm64-v8a-release.apk` fits most
phones) as the `studioflow-release` artifact. Without the secrets the release build is debug-signed and
only good for testing.

> Why this matters: APKs signed with CI's throwaway debug key cannot be
> installed as an update over each other. A fixed upload key is what
> makes updates keep the studio's data.

## 3. Play Console

1. Create the app, upload `app-release.aab` to Internal testing first.
2. Let Play App Signing manage the app signing key (default).
3. Data safety form: all data is stored on the device; nothing is
   collected or shared until the cloud backend is enabled.

## Moving data from the old app (com.dpoise.studioflow)

Old builds have no export, and were signed with throwaway keys, so the
new app cannot read the old app's storage. From this release on, data
moves with **Settings → Data → Back up now** (share the `.sfbackup`
file) and **Restore** on the new device/app. The app also keeps a daily
automatic backup on the device (7 days).

## Pointing the app at your server

Build with `--dart-define=STUDIOFLOW_API_URL=https://api.yourdomain.com`
so Settings → Cloud account is pre-filled (owners can still type another
address). Deploying the server: `docs/BACKEND.md`.
