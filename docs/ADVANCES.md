# Salary advances

## For staff: My pay

After unlocking the app with their own PIN, a staff member opens
**More → My pay**. It shows:

- **You can take now:** the amount they can still ask for today.
- **Earned so far:** salary earned this month, worked out from
  attendance up to today with the studio's payroll rules. This is the
  same calculation payroll uses.
- **Advances taken:** money already given this month.
- **Waiting for owner:** requests the owner hasn't approved yet.
- **Balance so far:** earned minus taken.

To take an advance they enter an amount (quick chips: ₹100, ₹200, ₹500
and "Max"), optionally add a reason, and **swipe to confirm**. Below
that is the month's list, where each entry is marked *Waiting for
owner*, *Given*, *Declined* (with the owner's reason) or *Reversed*.

## For the owner

- **Phone notifications** (once set up, see NOTIFICATIONS.md): "Arun
  asked for ₹500" when approval is on, "Arun took ₹500" when it's off.
- **The dashboard card** says how many requests are waiting. A dot on
  **More** and a count on the **Advances** tile say the same.
- **On the Advances screen**, each request shows what that person has
  earned this month and what they've already taken.
  - **Approve** asks how the money was given (Cash, UPI or Other).
  - **Decline** asks for a reason, which the staff member sees.
- **Give an advance** records one directly, as before.
- **The ledger** covers one month. Filter it to one person or show
  everyone. Given advances can be reversed: a reversal entry is
  added and nothing is ever deleted.

## Rules (Advances → bottom card)

| Setting | Default | Effect |
|---|---|---|
| Let staff take advances themselves | on | Shows the form in My pay |
| Ask me to approve each advance | on | **On:** requests wait for the owner, whose phone asks them to approve. **Off** (the owner trusts staff): an advance within the limit counts as given straight away. The owner's phone is told each time, and the owner can reverse it. |
| Notify me on this phone | off | The owner's phone gets a notification for each request or advance taken (see [NOTIFICATIONS.md](NOTIFICATIONS.md)) |
| Limit | 50% | Advances (given + waiting) may reach this share of what the person has earned so far this month |
| Most per person per day | none | Caps given + waiting with today's date |

The limit is checked again when the request is saved, so a screen left
open can never get past it. Requests are idempotent: a double swipe
records one request.

## Payroll

Only **given** advances count. A waiting or declined request is never
deducted. When the owner approves a request whose month has already
been paid out, the advance is dated today instead, so the next payroll
deducts it.

## Across devices

Advances sync through the API (`/api/v1/advances` plus the sync feed),
so a request made on the counter tablet reaches the owner's phone. The
server enforces these rules:
- Amounts never change.
- A request is decided once, and only by the owner.
- Staff can only create their own requests.
- Staff only ever receive their own advances.

The rules themselves are stored in the studio profile, so every device
uses the same ones.
