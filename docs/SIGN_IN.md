# Sign-in: owner, team and the counter

StudioFlow signs people in with **Google**. There are no passwords to
remember and no PINs to set.

| Who | Where | How they get in |
|---|---|---|
| Owner | Their phone | **Continue with Google** (Settings → Cloud account, or "Open my studio" on a new phone). The first time, this puts the studio online and makes them its owner. |
| Team member | Their own phone | The owner taps the phone icon next to them in **Team** and sends the code (`K7QM-3XPA`). They install the app, tap **Join my studio's team**, enter the code and pick their Google account. After that it is just Google. |
| Anyone | The counter phone/tablet | The owner signs it in and turns on **Counter mode** (Settings → Cloud account). It opens on the counter screen: **Start billing** for anyone; owner screens need the owner to tap their crown card and confirm with their own Google account. |

A team member's phone shows their own work only: billing, history,
attendance and **My pay** (their earnings and advances). It never shows
other people's pay, prices, the team or settings, and the server enforces
the same. The owner can **Remove access** in the same sheet; the phone is
signed out at its next sync. Making someone inactive in Team signs them out
too. A new code for the same person moves them to their new phone (the old
one is signed out).

Codes are 8 characters, work once and expire after 7 days. Only a hash is
stored on the server; wrong guesses are rate-limited.

The old PIN lock still works for studios that never go online.

## Setting it up (once)

### 1. Firebase: turn on Google sign-in
Firebase console → project → **Authentication** → Sign-in method →
**Google** → Enable → Save.

### 2. A signing key for the app (Google checks it)
Google sign-in only works when the app is always signed with the **same**
key. Create one on your computer (keep the file and passwords safe; the
same key is used for Play Store uploads):

```bash
keytool -genkeypair -v -keystore studioflow-upload.jks -alias upload \
  -keyalg RSA -keysize 2048 -validity 10000
base64 -w0 studioflow-upload.jks > studioflow-upload.b64   # macOS: base64 -i studioflow-upload.jks -o studioflow-upload.b64
```

Add these **repository secrets** (GitHub → Settings → Secrets and
variables → Actions):

| Secret | Value |
|---|---|
| `STUDIOFLOW_KEYSTORE_BASE64` | contents of `studioflow-upload.b64` |
| `STUDIOFLOW_KEYSTORE_PASSWORD` | the keystore password |
| `STUDIOFLOW_KEY_ALIAS` | `upload` |
| `STUDIOFLOW_KEY_PASSWORD` | the key password (often the same) |

The next CI run prints `Signing key SHA1: …` and `SHA256: …` in the
"Prepare release signing" step. Add both in Firebase → Project settings →
Your apps → StudioFlow Android → **Add fingerprint**.

Install the **release** APK (`studioflow-release-builds` artifact); debug
APKs are signed with a throwaway key and can't use Google sign-in.

### 3. The server
The backend must be online (see BACKEND.md), with:

| Setting | Value |
|---|---|
| `STUDIOFLOW_FIREBASE_PROJECT_ID` | the Firebase project id (default `studio-flow-ba1ca`) |

Then set the repository **variable** `STUDIOFLOW_API_URL` (Settings →
Secrets and variables → Actions → Variables) to the server address, e.g.
`https://studioflow-api.example.com`. Builds then show the welcome screen
with "Open my studio" and "Join my studio's team".

## API
| Method | Path | Who |
|---|---|---|
| POST | `/api/v1/auth/google` `{idToken}` | anyone; 404 = no studio linked yet |
| POST | `/api/v1/auth/google/register` `{idToken, studioName, ownerName?, profile?}` | creates a studio, caller becomes owner |
| POST | `/api/v1/auth/join` `{idToken, code}` | team member links their Google account |
| POST | `/api/v1/employees/{id}/invite` | owner → `{code, expiresAt}` |
| DELETE | `/api/v1/employees/{id}/access` | owner |
| GET | `/api/v1/team/access` | owner |

The ID token is a Firebase Authentication token; the server checks its
signature against Google's keys, the issuer and audience (the project id),
expiry, and that the email is verified.
