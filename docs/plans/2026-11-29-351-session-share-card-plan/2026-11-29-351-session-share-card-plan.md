# Plan 351 — Shareable workout card on the Session Summary (series index, two PRs)

> Status: 351a committed (c7ace496); 351b built, reviewed and verified 2026-11-30, uncommitted; owner confirmed the Q1-Q3 defaults. Owner device checks open.
> Next handoff: owner commit and device checks
> Binding conventions: docs/global_conventions.md

Classification: STANDARD, phone track only (`lib/`). No model, repository or schema change, so no
dba phase. Split because the whole feature carries more than 3 phases and more than 500 plan lines
(two soft signals in `.github/copilot/pr-scope-budget.md`).

## The PRs

| Order | Plan | Scope (one line) | Depends on |
|---|---|---|---|
| 1 | `docs/plans/2026-11-29-351a-share-card-readout-plan/2026-11-29-351a-share-card-readout-plan.md` | Share button on Done's row, the readout card (Layout A) in the user's theme, the preview sheet, the share gateway (phone + web), docs. Every session with logged work can be shared. | none |
| 2 | `docs/plans/2026-11-29-351b-share-card-new-best-plan/2026-11-29-351b-share-card-new-best-plan.md` | The "New best" card (Layout B), the hero pick, and the A/B switch in the preview sheet; post-workout summary only. | 351a |

The A/B switch belongs with B (it needs both layouts), so it ships in 351b; 351a's sheet has no switch.

## Owner decisions (2026-11-29; both PRs bind to these)

- O-1 Share is a square outlined icon-only button to the right of Done, the same height as Done, on
  the shared bottom action. It is on both the post-workout and the calendar-opened summary. It is
  disabled while the figures load. It never ends or saves the session.
- O-2 Tapping it opens a preview sheet; "Share image" hands a PNG to the phone's system share sheet.
- O-3 (changed by the owner, supersedes the brief's "fixed colours"): the card **follows the user's
  selected app theme** (all six), using only the existing theme colours.
- O-4 B only on the post-workout summary when the summary finds a record; the number is labelled
  "est. 1RM" (loaded lifts) or "reps" (bodyweight), weight in the user's unit.
- O-5 A for every other session and for every calendar-opened session; modality-aware tiles; exercise
  rows from the summary's own row builder. Layout C is out of scope.
- O-6 Footer reads "OmniTrain" only (no domain).
- O-7 Image is portrait 4:5, 1080 x 1350 px.
- O-8 Header: session title, date and start time, the time following the phone's 12/24-hour setting.
- O-9 Calories and heart rate may fill a spare tile on BOTH kinds of summary when stored; calories
  first ("~" when estimated), then average heart rate, else fewer tiles.
- O-10 A session with nothing logged: Share is disabled with the tooltip "Nothing to share yet".
- O-11 B shows the exercise name, the number with its label, "New best", "was X", and the session's
  Time / Sets / Volume tiles.
- O-12 (changed by the owner): when a record exists on the post-workout summary, the sheet offers a
  switch between B (selected by default) and A. A calendar-opened summary, or a session without a
  record, shows A only and no switch.
- O-13 What "not a social feature" means: the app itself adds no accounts, feed or posting inside
  the app. The image goes to the phone's share sheet, which is how users post it to their own social
  media or send it to anyone.

## Shared facts for 351b (verified against lib/ on 2026-11-29)

- `SessionSummaryService.computePRs` compares against EVERY finished session, later ones included,
  and excludes only the current session id. A past session that a later one beat yields no record.
  B stays off calendar-opened summaries because the screen passes `openedFromCalendar`, not because
  of the data. After Edit Session the post-workout summary recomputes its records, so B follows the
  edited figures; after Done the session reopens only from the calendar, where it is always A.
- `PRAchievement` carries name, metricLabel (`e1RM` / `reps`), previousBest, newBest; no id or order.
- Small calls the owner accepted for B: the hero is the largest relative gain
  ((new - previous) / previous). Ties go to an est. 1RM record, then to the earlier one in
  `computePRs` order. A bodyweight record's hero shows reps only, never the added weight.

## Progress

- [x] 351a planned; built; reviewed; committed c7ace496
- [x] 351b planned (2026-11-30); [x] built; [x] reviewed (approve, 0 blockers)

## Feedback

[empty]
