# StudioFlow 1.4.1 studio rollout candidate

This release combines the current main branch's simple home, four tabs and
custom billing amounts with Firebase owner/team syncing. The Android package
remains `com.studioflow.app`, version `1.4.1+6`.

## Included and disabled

- Billing, attendance, services, employee access, advances and the existing
  local payroll/reporting features remain available.
- Owners publish their studio to Firebase. A fresh team phone joins by the
  owner's invite code and downloads that studio's profile and catalog.
- WhatsApp is disabled by default in this build. Its settings, customer
  choices and receipt status are hidden; bill sync does not attach messaging
  permission. The existing messaging backend code is retained for later
  activation. No Meta number, paid Firebase plan or customer messages are
  provisioned by building this candidate.
- Payroll runs remain local and are included in device backups.
- The Spark Firebase path does not provide the legacy server's platform
  admin lock or owner push notifications. Staff access can still be revoked
  by the studio owner. Do not advertise the legacy-only features for this build.

## Build evidence

The Flutter CI workflow runs code generation, analysis, Python release
configuration checks and all Flutter tests before producing APK/AAB files.
The Firestore and WhatsApp workflows test rules and backend behavior using
isolated emulator data, never a customer's studio.

On main and `codex/studio-rollout`, missing Firebase or signing settings fail
the build. The rollout endpoint is explicitly `firestore://default`, even if
the repository still has an old Render URL. The arm64 APK is checked against
the signing certificate of the previously distributed 1.4.0 build.

The `studioflow-release` artifact contains the AAB, per-ABI APKs and
`rollout-manifest.json` with the exact commit, version, signing fingerprint
and disabled WhatsApp state. The manifest marks device acceptance pending;
CI success is not a real-device acceptance result.

## Before installing in a working studio

1. Back up the existing installation using Settings > Data > Back up now.
   Save the .sfbackup file off the device. Keep the current APK.
2. Confirm the target phone/tablet is running `com.studioflow.app`.
   The earlier `com.dpoise.studioflow` is a separate Android app.
3. Install the arm64 release APK as an update. Do not uninstall, clear data
   or reset studio setup to work around an installation/sign-in error.
4. On the owner's phone, open the existing studio with its original Google
   account. Confirm its name, services, employees, outstanding payments,
   attendance and advances before new billing.
5. On a fresh employee phone choose Join my studio's team and enter the
   owner's invite. The employee must receive the existing studio, not create
   a new one. Check that owner-only controls and other staff's records are
   inaccessible.
6. Make a test bill containing a normal service and a custom amount/reason.
   Test pending payment, confirmation and an owner void. Check official
   invoice numbers and totals on both devices.
7. Create a bill offline, close/reopen the app and reconnect. Confirm the
   same bill reaches the owner exactly once. Repeat with a network interruption.
8. Remove the employee's phone access. Reconnect that phone and verify it is
   signed out and no longer sees the studio's records.
9. On a spare device, restore the saved backup and verify its records. On the
   counter device check rotation, background/resume and repeated service taps.
10. Record the device models, Android versions, exact release commit and
    results. Start with one studio; distribute further after these checks pass.

If Firebase sign-in or sync fails, confirm Google Authentication is enabled,
the release certificate is registered on the project's Android app, and the
matching Firestore rules/indexes are deployed. Do not loosen the rules to
make sign-in pass. This candidate preparation does not deploy rules or change
Firebase billing.

## Later WhatsApp activation

Follow WHATSAPP.md: configure the Meta app/number/templates and webhook,
approve Firebase billing and deploy the secure functions, then complete a
live test with the owner's approved test recipient. Only then create a
separate signed build with `--dart-define=WHATSAPP_ENABLED=true`. The standard
rollout workflow deliberately produces a disabled build. Keep sending paused
until that test passes. Current server PDF receipts use a Latin font; Malayalam
or other non-Latin names need an appropriate embedded font before enabling
those receipts.
