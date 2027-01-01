# Attendance and leave

This replaces the four-button marking described in
`PEOPLE_ATTENDANCE_ADVANCES.md`.

## Attendance

- A team member taps **Mark present** once a day. That saves their login
  time. There is no absent button: a day without a login is "Not present".
- They can only mark today. The owner adds a forgotten day or corrects a
  wrong one (Present, Half day or Not present) by tapping the person or the
  day. Staff cannot change a day once it is marked.
- The phone saves the login even without internet, but it must reach the
  studio on the same date. After that the owner adds the day. If a login
  arrived more than 15 minutes late, the owner sees when it arrived.

## Leave

- Leave can be requested for today and up to 30 days ahead, one or several
  days at once. Days asked for together are answered together.
- Approved leave stands until the owner approves a cancellation. A person on
  approved leave cannot mark themselves present that day.
- An unanswered request can be taken back without the owner, and marking
  present today takes back an unanswered request for today.
- Leave the owner adds is approved immediately.
- Pay is unchanged: leave earns no daily wage, and the older monthly payroll
  still follows its "Leave days are paid" setting.

## Storage and rollout

- Local schema v9 adds `check_in_at` and `received_at` to attendance and a
  `leave_requests` table. Existing records are kept.
- On Firebase, leave is stored at
  `studios/{studio}/records/leave_{date}_{employee}`.
- `firestore.rules` enforces all of the above. Publish the rules, then update
  every phone: older versions let staff mark Absent, Half day or a past day,
  which the new rules refuse, and that stops the older app's sync.
- The older Spring Boot server does not store login times or leave; there,
  both stay on the phone they were entered on.
