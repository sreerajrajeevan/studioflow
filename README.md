# StudioFlow — Studio Management for Any Studio

Offline-first billing (POS), team, attendance, payroll and reports for
**any** appointment-and-walk-in business: men's, ladies' and unisex beauty parlours, spas,
nail and makeup studios, tattoo parlours, gyms, yoga and dance studios,
photo studios, pet groomers, clinics — or anything else. One codebase,
Android phones and tablets now; desktop and web later.

Nothing about a particular studio is hardcoded. Name, logo, colours,
light/dark mode, currency, tax, wording ("Stylists" vs "Trainers",
"Clients" vs "Members", "Services" vs "Classes"), phone rules and the
starting menu are all configured by the owner — first in a short setup
wizard, then any time in **Settings**. **D POISE Groom Studio** remains
available as an optional demo preset.

## What's in the app (`flutter_app/`)

- **First-run setup** — studio name & type → logo, accent colour,
  light/dark/auto → contact, currency, tax and wording → how to start:
  a ready-made **starter menu** for the chosen studio type, **demo
  data** to explore, or an empty catalog. Demo data is never seeded
  behind the owner's back.
- **Billing** — who's billing → customer → tap-to-add catalog → bill
  panel (quantities, discounts, tax) → checkout with split payments →
  invoice (text + PDF share). Integer minor units, one money engine,
  price snapshots, crash-safe drafts.
- **Dashboard & Reports** — real figures from finalized bills: today's
  revenue/bills/average, who's in, 7-day trend, recent bills; reports by
  period with daily revenue, top services, team performance and payment
  methods. Voided bills are excluded.
- **Services, Team, Attendance, Advances, Salary** — owner-managed
  catalog, team, daily attendance with audit, salary advances ledger,
  monthly payroll runs.
- **My pay (staff)** — each person sees what they have earned so far
  this month and takes or asks for a salary advance within the studio's
  limit; requests reach the owner (dashboard, badge, Advances) to
  approve or decline. See [docs/ADVANCES.md](docs/ADVANCES.md).
- **Settings** — identity, appearance (accent palette + presets +
  theme mode, live preview), wording, currency (22 two-decimal
  currencies), tax name/registration label/quick rates/default rate,
  customer phone format (India 10-digit or international) and whether
  it's required, UPI, invoice prefix/footer, role preview, starter menu
  and demo-data actions, re-run setup.
- **Modern design system** — neutral light and dark themes driven by the
  studio's accent colour, with automatic contrast correction so any
  colour stays readable. Phone bottom bar, tablet rail, desktop sidebar.

## Production pieces

- **Security** — owner PIN turns on the device lock; each team member
  unlocks with their own PIN (works offline). Owner screens (settings,
  prices, team, salary, discounts, voids) need the owner.
- **Firebase cloud account** — Google sign-in, one-time staff invites,
  shared studio/catalog and official invoice numbering. Fresh staff phones
  join the owner's studio. Local billing continues offline and syncs when
  connected. The Spring backend remains an alternative for legacy installs.
- **Backup & restore** — daily automatic on-device backups plus "Back up
  now" (shareable `.sfbackup` file) and validated restore.
- **Payments** — a real UPI QR for the exact amount from the studio's own
  UPI ID; staff confirm once the money arrives.
- **Release** — app ID `com.studioflow.app`, signed AAB/APK from CI once
  the signing secrets are added, see `docs/RELEASE.md`.

## Verify

```
# App
cd flutter_app && flutter pub get && flutter analyze && flutter test
python3 tool/release_config.py --require-release --output=/tmp/studioflow-defines.json
flutter build appbundle --release --dart-define-from-file=/tmp/studioflow-defines.json

# Backend (needs Docker for the integration tests)
cd backend && mvn verify
```

GitHub Actions runs both on every push (`flutter-ci.yml`,
`backend-ci.yml`) and uploads the debug APK and the release AAB/APK.

## Not yet implemented

Payment-provider verification (soundbox/PSP webhooks), payroll runs in
the cloud (they stay on the device and in backups), push notifications
to the owner's phone (requests show in the app),
iOS/web builds, and SMS receipts. WhatsApp code is present but disabled in
rollout builds until its separate Meta/backend setup and live test pass.

## Money rule

Money is **integer minor units** everywhere (paise for INR), totals come
only from the single money engine, and a bill line's price is a snapshot
from the moment it was added. These are release-blocking rules.

## Repository layout

- `flutter_app/` — the product.
- `legacy-android/` — the preserved Kotlin generation (reference only).
- `backend/` — the Spring Boot API (accounts, sync, invoice numbers).
- `docs/` — `RELEASE.md` (signing, Play), `BACKEND.md` (API, deploy),
  `GENERIC_STUDIO.md` (customisation model) and earlier design records.

Firebase rollout, device acceptance and remaining limits:
[docs/ROLLOUT.md](docs/ROLLOUT.md).

Legacy server sign-in (Google, invite codes, counter mode): [docs/SIGN_IN.md](docs/SIGN_IN.md).
