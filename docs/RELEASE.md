# Releasing StudioFlow for Android

The Firebase rollout candidate is `1.4.1+6`, package `com.studioflow.app`.
The device checks and staged installation steps are in [ROLLOUT.md](ROLLOUT.md).

## Signing and configuration

Keep the existing upload key. Changing it prevents direct APK updates of the
installed app. It must never be committed. Local builds may use the ignored
`flutter_app/android/key.properties`; GitHub builds use these existing secrets:

| Secret | Purpose |
| --- | --- |
| STUDIOFLOW_KEYSTORE_BASE64 | Existing upload keystore |
| STUDIOFLOW_KEYSTORE_PASSWORD | Keystore password |
| STUDIOFLOW_KEY_ALIAS | Signing alias |
| STUDIOFLOW_KEY_PASSWORD | Alias password |
| FIREBASE_API_KEY | Firebase Android app API key |
| FIREBASE_APP_ID | Firebase Android app ID |
| FIREBASE_SENDER_ID | Firebase messaging sender ID |
| FIREBASE_PROJECT_ID | Target Firebase project |

The optional GOOGLE_WEB_CLIENT_ID repository variable overrides the Android
Google account picker's existing web-client ID. Register the upload certificate
fingerprints in the same Firebase project's Android app. Enable Google sign-in
and deploy the reviewed Firestore rules and indexes before studio use.

Flutter CI refuses incomplete cloud/signing configuration on main and the
rollout branch. It explicitly selects Firebase instead of a leftover legacy
API variable, keeps WhatsApp disabled and verifies the arm64 APK certificate
matches the previously distributed 1.4.0 package. It never upgrades billing,
deploys functions or sends messages.

The studioflow-release artifact contains signed per-CPU APKs, a Play-format
AAB, and rollout-manifest.json recording the commit and certificate. Use the
arm64 APK for compatible phones/tablets. Increment the build number for each
new distributed release.

## Existing installs and backups

Back up to a .sfbackup file and save it off the device before updating. Install
as an update without uninstalling or clearing data. The old
`com.dpoise.studioflow` package is a separate app; move its data using the
existing backup/restore route after confirming that build supports export.

## Google Play, if used later

Start with Internal testing. Check Play App Signing's app certificate as well
as the upload certificate for Google sign-in. Complete the store listing,
privacy policy and Data safety declarations for the actual release behavior.
Firebase cloud builds transmit account and studio records; do not use the old
offline-only declaration that no data leaves the device.

The legacy Spring backend remains in backend/ for installations explicitly
configured to use it. Its deployment instructions are not the Firebase rollout
procedure.
