# StudioFlow — Studio Management for Any Studio

Offline-first billing (POS), team, attendance, payroll and reports for
**any** appointment-and-walk-in business: hair salons, barbershops, spas,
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
- **Settings** — identity, appearance (accent palette + presets +
  theme mode, live preview), wording, currency (22 two-decimal
  currencies), tax name/registration label/quick rates/default rate,
  customer phone format (India 10-digit or international) and whether
  it's required, UPI, invoice prefix/footer, role preview, starter menu
  and demo-data actions, re-run setup.
- **Modern design system** — neutral light and dark themes driven by the
  studio's accent colour, with automatic contrast correction so any
  colour stays readable. Phone bottom bar, tablet rail, desktop sidebar.

## Verify

```
cd flutter_app
flutter pub get
flutter analyze
flutter test
flutter build apk --debug
```

GitHub Actions runs exactly this on every push (see
`.github/workflows/flutter-ci.yml`) and uploads the debug APK.

## Not yet implemented

The backend (Spring Boot API in `docs/BACKEND_API_REQUIREMENTS.md`),
multi-device sync and backup, secure authentication (the Owner/Staff
switch is a UI preview only), official invoice numbers (backend-assigned)
and real payment collection (the UPI QR stays a labelled demo
placeholder until a studio's merchant setup is verified).

## Money rule

Money is **integer minor units** everywhere (paise for INR), totals come
only from the single money engine, and a bill line's price is a snapshot
from the moment it was added. These are release-blocking rules.

## Repository layout

- `flutter_app/` — the product.
- `legacy-android/` — the preserved Kotlin generation (reference only).
- `docs/` — design records, including `GENERIC_STUDIO.md` for this
  release's customisation model.
