# Owner notifications

When a bill containing a **custom amount** line (a typed special price
added at the counter instead of a catalog service) is finalized, the
owner's phone shows **Custom amount billed**: "Arun Kumar billed
Custom · Special price ₹200 · Bill INV-2026-000042 · Total ₹500". Tap
it to open History and audit the bill. The message is sent exactly
once per bill: a bill finalized offline sends it when the bill syncs,
and re-uploads never repeat it. The phone the bill was made on isn't
told about its own bill.

When a staff member takes or asks for a salary advance in **My pay**,
the owner's phone shows a notification:

| Studio rule (Advances → "Ask me to approve each advance") | Notification |
|---|---|
| **On** | **Advance request**: "Arun Kumar asked for ₹500 · Rent". Tap it to open Advances and approve or decline. |
| **Off** (the owner trusts staff) | **Advance taken**: "Arun Kumar took ₹500 · Rent". Tap it to see the ledger; reverse it there if needed. |

Delivery:
- Notifications come through Firebase Cloud Messaging and arrive within
  seconds, even when the app is closed.
- Only phones where the owner turned on **Notify me on this phone** get
  them (Advances → rules card). The counter tablet doesn't, and the
  phone where the request was made isn't told about its own request.
- Inside the app, requests still show on the dashboard and as a badge
  on More → Advances, with or without phone notifications.

Requirements:
- The studio's cloud server (the backend) must be running.
- The owner must be signed in to it on their phone.

## One-time setup (about 10 minutes, free)

### 1. Create the Firebase project
1. Go to https://console.firebase.google.com and create a project (for
   example "studioflow"). Analytics is not needed.
2. **Add app → Android**:
   - Package name: `com.studioflow.app`.
   - Register the app. Skip the "add SDK" steps: the app is already
     set up.
3. Download **google-services.json** (shown after registering, or
   from Project settings → General → Your apps). You don't add the file
   to the project. Copy these four values from it:

   | In google-services.json | Build setting |
   |---|---|
   | `client[0].api_key[0].current_key` | `FIREBASE_API_KEY` |
   | `client[0].client_info.mobilesdk_app_id` (`1:…:android:…`) | `FIREBASE_APP_ID` |
   | `project_info.project_number` | `FIREBASE_SENDER_ID` |
   | `project_info.project_id` | `FIREBASE_PROJECT_ID` |

### 2. Give the values to the app build
- **GitHub builds:** add the four as repository secrets (Settings →
  Secrets and variables → Actions) with the names above. CI builds then
  have notifications on.
- **Local builds:** put them in `flutter_app/firebase.json` (git-ignored):
  ```json
  {"FIREBASE_API_KEY": "...", "FIREBASE_APP_ID": "...",
   "FIREBASE_SENDER_ID": "...", "FIREBASE_PROJECT_ID": "..."}
  ```
  Then build with `flutter build apk --dart-define-from-file=firebase.json`.

These four values identify the app to Firebase. They are not passwords.

### 3. Let the server send notifications
1. In Firebase: **Project settings → Service accounts → Generate new
   private key**. This downloads a JSON file, and it **is** a secret.
2. On the server, set `STUDIOFLOW_FCM_CREDENTIALS` to that file's
   contents (or its base64) and restart. The log says
   `Push notifications enabled for Firebase project …`.
3. Never commit this file.

### 4. Turn it on (on the owner's phone)
1. Install the new build.
2. Sign in to the cloud account (Settings → Cloud).
3. Open **More → Advances** and switch on **Notify me on this phone**.
4. Allow notifications when Android asks.

## Notes
- Without the four build values the app is built without phone
  notifications; the switch explains this. Without the server key,
  nothing is sent. Everything else works either way.
- Signing out of the cloud on a phone stops its notifications.
- If a phone's app is removed, Firebase reports its token as gone and
  the server forgets it.
- Android only for now. iOS needs an Apple developer account and APNs
  key.
