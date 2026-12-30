# StudioFlow phone UI redesign

This branch focuses on people who want clear daily actions on Android phones.
The billing screens and billing workflow are preserved.

- Home: visible shortcuts for attendance, bills, team, services, salaries and
  advances. Staff see their own pay actions and no owner management shortcuts.
- Navigation: the history tab says Bills; More uses full-width descriptions
  instead of a grid of small icons.
- Attendance: Today/Month tabs and two-column status buttons. Saved attendance
  remains editable and audited by the same repository.
- Team: names and salary summaries have room. Edit details and Phone access
  are labelled. Deactivation asks for confirmation and preserves history.
- Services: one Add service button. Categories are accessible on phones; an
  empty studio is guided through creating its first category.
- Settings: collapsed groups, short descriptions and a save bar that appears
  when something changes. Closing a section keeps unsaved inputs.
- Salary and advances: plain-language payment labels; policy configuration
  is behind an Advance settings section.
- Existing light/dark colours remain studio-controlled. No global theme or
  billing colours have been changed.

CI covers the existing app tests, navigation/role guards, 320px phone layouts
at 130% text size, settings edits, employee deactivation confirmation and
phone category access. A separate workflow renders actual Flutter widgets
with sample records at 390x844 in light and dark themes. Generated previews
are saved on a separate codex/phone-previews-COMMIT branch.

This is a review build. Real-device feedback and the rollout feature decisions
in ROLLOUT.md remain open.
