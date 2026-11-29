# Generic-studio release — customisation, redesign and fixes

StudioFlow started as a grooming-studio POS for one customer. This
release makes it a product any studio can install and make its own.

## Customisation model

`StudioBranding` (lib/branding/studio_branding.dart) is still the single
source of studio identity. New fields:

| Field | Purpose | Default |
|---|---|---|
| `businessType` | Starter menu, icons, default wording | `other` |
| `staffTerm` / `customerTerm` / `serviceTerm` | Words used across the UI (plurals derived) | Employee / Customer / Service |
| `followSystemTheme` (+ existing `dark`) | Light / Dark / Auto | light |
| `currencyCode` (existing column, now honoured) | Formatting everywhere, PDF-safe symbol on invoices | INR |
| `taxName`, `taxIdLabel` | "GST"/"GSTIN", "VAT"/"VAT No." … | GST / GSTIN |
| `taxRatesBp`, `defaultTaxBp` | Quick-pick rates in the bill sheet; tax applied to every new bill | 0,5,12,18,28 / 0 |
| `phoneFormat`, `requireCustomerPhone` | India 10-digit or international; optional for walk-ins | India / required |

Defaults reproduce the previous behaviour exactly, so an existing
installation looks and works the same until the owner changes something.

**Storage — no schema migration.** The original columns stay in
`studio_profiles`; the new fields are a versioned JSON document in the
existing `sync_metadata` key/value table (key `studio_preferences`),
written in the same transaction as the profile. Unknown or corrupt values
fall back to defaults; a missing document means "defaults".

**Currency.** Only two-decimal currencies are offered, so the money
engine's integer minor units are unchanged. `ActiveCurrency` is set by
the app root from the profile; `inr()` (historical name) and
`formatMoney()` follow it. PDFs use `pdfSafe` symbols (e.g. `Rs. `)
because the standard PDF fonts cannot draw ₹ and similar glyphs.

**Dates.** Business dates (attendance, advances, payroll periods) now
follow the device's time zone (`StudioTime.useDeviceTimeZone`, enabled
in `main()`); tests keep the original fixed Asia/Kolkata offset.

## First-run setup and demo-data separation

`main()` no longer seeds sample data. A device with no saved studio
profile opens `/setup` (lib/features/setup/): name & type → look →
details → how to start (starter menu / demo data / empty / keep existing
data) plus an optional first team member. Nothing is written until
Finish, so an abandoned setup leaves no half-configured studio. Starter
menus (lib/features/setup/starter_menus.dart) are ordinary editable
services; their placeholder prices are converted roughly for the chosen
currency. Settings → Data can add the starter menu later, load demo data
(only into an empty catalog) or re-run setup.

## Redesign

`ThemeConfig` (lib/core/theme.dart) is one modern neutral system in light
and dark variants; the studio supplies the accent. Light mode deepens a
too-light accent until white text passes AA on it; dark mode brightens a
too-dark accent to at least 3:1 against the surfaces. `AppPalette` adds
success/warning colours. Navigation: phone bottom bar with pill
indicators, portrait-tablet icon rail, landscape/desktop labelled
sidebar, and a tile grid for "More". Dashboard, Reports, Settings,
History and empty states were rebuilt on shared components
(`ScreenHeader`, `StatCard`, `SectionTitle`, `EmptyState`).

## Fixes

- Billing showed **demo services** whenever the catalog was empty (the
  catalog provider started with, and fell back to, the sample list).
  It now mirrors the database exactly and shows an empty state.
- Service tiles **dropped the paise** from prices (₹299.50 → ₹299).
- PDF invoices printed **blank boxes for ₹** (and other non-Latin-1
  symbols).
- Dashboard and Reports showed **hardcoded sample figures**; they now
  aggregate real finalized bills (voided excluded).
- Attendance, Employees, Salary and Advances carried a **SAMPLE DATA**
  badge although they show real records.
- The native launch splash was D POISE black for every studio; it is
  now neutral and follows the device's dark mode.
- Hardcoded ₹ labels, GST slabs, "GSTIN", Indian-only phone validation
  and "Employee/Customer/Service" wording now follow the settings.

## Known limits

The applicationId is still `com.dpoise.studioflow` (changing it would
install a separate app and strand existing data on the D POISE tablet).
Bills do not snapshot their currency — changing currency later re-labels
old bills. Secure roles, backend sync and real payments remain future
work (see README).

## Design-review renders

`flutter test --update-goldens tool/preview_shots_test.dart` renders 16
screens (setup, billing, dashboard, reports, settings, history — light
and dark, phone and tablet) from the real widgets into `tool/shots/`.
It is not part of the test suite.
