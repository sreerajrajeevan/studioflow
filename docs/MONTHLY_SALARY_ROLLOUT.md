# StudioFlow 1.6 phone review candidate

Android Back now dismisses dialogs and returns to the previous screen, or Home when a section was opened directly. Billing steps return in order. Back from Home may exit Android.

## Monthly salary

The Firebase build uses a shared, live monthly balance for each employee:

agreed monthly salary + owner bonuses + approved overtime - owner deductions - advances paid - salary payments.

Attendance does not automatically reduce this salary. An owner may set the agreed amount for a selected month, add a reasoned bonus or deduction, and record cash, UPI or other payments. All amounts use integer minor units.

Advance policy is owner-controlled: approval required or automatic approval, a monthly percentage cap, and an optional daily cap. Pending requests reserve allowance but do not count as paid. Approving an advance explicitly records money already given. In automatic mode, staff must record only money they have received; it deducts immediately. The app never transfers money.

Employee overtime requests need an amount and reason. Only owner approval adds that amount to salary. Bonus entries are salary additions, not cash payments. Activity and balance writes commit together in one Firestore transaction. Replays and stale decisions cannot deduct twice.

Salary months and daily caps follow India time (IST). Salary writes require a connection so two devices cannot independently use the same balance. Existing offline billing is unchanged.

## Earlier records

Existing attendance-based payroll tables and advances are preserved. Earlier payroll records remain accessible. A month containing earlier payroll or advance entries is blocked from new ledger writes until it is settled using the earlier workflow; records are not silently imported or counted twice.

## Notifications

The in-app Salary activity inbox includes requests, auto-approved advances and overtime decisions, with an unread badge and Mark all read.

The owner can register Android notifications under Salary > Advance settings > Alerts on this phone. The trusted sender is salaryActivityNotification in the existing functions codebase. It sends only validated staff salary events to the studio owner's registered devices, removes invalid tokens, and deduplicates completed delivery attempts.

The current review build keeps SALARY_PHONE_PUSH_ENABLED=false, as requested: Spark stays in place and the phone switch explains delivery is pending. The inbox continues to work.

Background phone delivery requires deploying that sender and then making a signed build with SALARY_PHONE_PUSH_ENABLED=true. The project's Spark plan cannot deploy Cloud Functions; activating Blaze billing and deploying the single salary sender is a separate rollout step. Registering a phone alone is not proof of background delivery. WhatsApp remains disabled.

Deploy only the intended function after billing approval:

    firebase deploy --project studio-flow-ba1ca --only functions:whatsapp:salaryActivityNotification

Publish the tested firestore.rules for the salary ledger and owner device registrations. No new composite indexes are needed for salary month views; filters use equality indexes and entries are sorted in the app.

## Review

CI checks Android Back behavior, the monthly salary repository, small-phone overtime submission, existing app persistence tests, Firestore access/arithmetic in an isolated emulator, and notification construction/deduplication. The signed APK retains com.studioflow.app and the pinned release certificate. Version 1.6.0+9 installs over the signed 1.5 builds without uninstalling or clearing data.

Real-device owner/staff approval, auto-approval, overtime, foreground notification and closed-app notification tests remain necessary before studio rollout.
