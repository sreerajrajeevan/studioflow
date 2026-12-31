# Daily pay and grooming — agreed rules

Implementation status: the app screens, shared source-linked ledger, billing integration and owner controls are implemented in this branch. The isolated Firebase emulator tests pass. Final app checks and the signed APK build are in progress. The new rules have not been published to the live Firebase project.

All amounts below are rupees. App calculations use integer paise, with half-up rounding.

## Daily regular service pay

An employee's finalized regular bills belong entirely to the employee selected at the start of the bill. Sales are after discounts and before tax. Grooming sales do not count.

| Grade | Daily own service sales | Full-day wage |
|---|---:|---:|
| Super Senior | Below 7,000 | 1,050 |
| Super Senior | 7,000–7,999.99 | 1,300 |
| Super Senior | 8,000–8,999.99 | 1,450 |
| Super Senior | 9,000–9,999.99 | 1,550 |
| Super Senior | 10,000–11,099.99 | 1,650 |
| Super Senior | 11,100 onward | 1,750 |
| Senior | Below 7,000 | 1,050 |
| Senior | 7,000–7,999.99 | 1,200 |
| Senior | 8,000 onward | 1,300 |
| Junior | All sales | 950 |

Below 4,000 sales, there is no incentive. At or above 4,000, incentive = 10% × (actual daily sales − applicable full-day wage). Continue the lower wage until the next threshold; calculate the incentive on actual sales between thresholds.

Present earns full wage. Half day earns 50% wage and the normal daily incentive using the full-day wage and unchanged 4,000 target. Absent, leave and unmarked earn no regular wage or incentive. For example, a Senior half day with 4,000 sales earns 525 + 295 = 820.

## Grooming

| Customer package | Employee fee |
|---:|---:|
| 3,500 | 500 |
| 6,000 | 1,000 |
| 10,000 | 1,500 |
| 15,000 | 2,000 |

Fees are identical for all grades. Junior grooming defaults off; the owner can enable or disable it per employee. Senior and Super Senior default on.

The employee enters total kilometres and extra time in 30-minute blocks. Default travel rate: 2.50/km. Default extra-time rate: 50/30 minutes. The owner can change both rates. Store the rates and amounts on finalization so later rate changes do not rewrite existing earnings.

The customer pays only the selected package price. Grooming fee, travel and extra time are tracked separately and added to monthly salary earnings. Salary payment is recorded separately.

## Integration requirements

- A separate Grooming bill entry keeps package billing understandable.
- Credit finalized bills once, using deterministic source-linked contributions.
- A void reverses its contribution once; retrying must not duplicate money.
- Recalculate the day's regular wage/incentive after bill or attendance changes.
- Preserve payments, advances, bonuses, deductions and prior fixed salary references during explicit migration to daily pay.
- Keep employee salary data private; only the owner assigns grades and rates.
- Keep manual/auto advance approval and the in-app inbox.
- Firebase stays on Spark. Background phone push remains pending.
- Produce a separately downloadable signed APK with the existing application ID and signing certificate, so it installs as an update.

## First setup and rollout

On the owner phone, open Salary, choose Set daily pay grade for each employee, then save the grade and grooming switch. Setup starts today. Already calculated days retain their grade; later grade edits apply to new days. It initializes the current monthly balance to accrued daily earnings and preserves recorded adjustments and payments, with the prior fixed amount retained in previousBase. Earlier fixed-monthly payroll records are not reinterpreted.

Update every studio phone before enabling daily pay: older app versions do not attach the source date metadata used by this ledger. New grooming bills require an online connection. If finalization is interrupted, a saved pending request retries the same bill ID. Regular billing keeps its existing offline queue and reconciles earnings when uploaded.

Live activation requires publishing the exact tested firestore.rules after confirming the current deployed rules still match the known baseline. This PR remains unmerged pending device review.
