# Feature: The "New best" share card and the A/B switch (plan 351b, part 2 of series 351)

> Status: Built, reviewed and verified 2026-11-30, uncommitted. Owner confirmed Q1-Q3 defaults (2026-11-30).
> Next handoff: owner commit and device checks
> Series index: `docs/plans/2026-11-29-351-session-share-card-plan/2026-11-29-351-session-share-card-plan.md` (owner decisions O-1..O-13, shared facts for 351b)
> Builds on: plan 351a, committed as c7ace496 (`docs/plans/2026-11-29-351a-share-card-readout-plan/`)
> Binding conventions: docs/global_conventions.md (+ docs/design_system.md "Shared pieces and rules per job", "How these rules are enforced"; docs/session_summary.md "Share")
> Base: `claude_develop` at c7ace496. Analyze baseline: re-measure before Phase 1 and record it in the evidence file.

Classification: STANDARD, phone track only (`lib/`). No model, repository, schema or `computePRs` change, so no dba phase.

## Overview

On the post-workout summary, when the summary found at least one new best, the share preview opens on
a second card, "New best": one record as a hero number (est. 1RM for a loaded lift, reps for a
bodyweight exercise), what it was before, and the session's Time / Sets / Volume tiles. A two-part
switch above the preview flips between this card and the 351a readout card; Share image shares the
one on show. A summary opened from the calendar, or a session with no record, keeps 351a's sheet
exactly (card A, no switch). Sharing still never ends or saves the session.

## Resolved Decisions (Ledger)

- **D-35201 Records source.** B uses exactly the list `computePRs` returned in the summary's last
  load (`_summary.exercises`, `currentSessionId`), in that list's order: all `e1RM` records in exercise
  order, then all `reps` records. No second record computation anywhere. Edit Session reloads it.
- **D-35202 When B is offered.** `!widget.openedFromCalendar && records.isNotEmpty`, evaluated when
  Share is tapped. Otherwise the sheet is 351a's: card A only, no switch. Record rules are
  `computePRs`'s: strictly greater than the standing best (a tie is no record), and a first-ever
  exercise (standing best 0) is no record.
- **D-35203 Hero pick.** gain(r) = (r.newBest − r.previousBest) / r.previousBest, in `double`, on the
  stored values (kg or reps; unit-independent). Entries with previousBest ≤ 0 are ignored. Hero = the
  largest gain. Ties (exact `==` on the gain): `e1RM` before `reps`, then the earlier list index.
  No entry left → no hero → B not offered.
- **D-35204 Hero texts.** `e1RM`: value `formatWeight(newBest)` (the summary's `UnitFormatter.formatWeight`,
  so kg/lbs and decimals equal the summary's record line), label `est. 1RM`, was-line
  `was <formatWeight(previousBest)>`. `reps`: value `newBest.toInt()` as text, label `reps`, was-line
  `was <previousBest.toInt()> reps`. A reps hero never shows a weight, even with added weight.
- **D-35205 Badge and name.** Badge text `New best` (exactly that case). Exercise name =
  `PRAchievement.exerciseName`, up to 2 lines, ellipsis.
- **D-35206 Other records (default of Q1).** When more than one record exists, one muted line
  `Also new bests: <names>`: the other records' names in D-35201 order, joined by `, `, one line,
  ellipsis. One record → no line.
- **D-35207 B tiles (derived from O-11; vetoable).** In order: `TIME` (`formatSummaryDuration(totalDurationMs)`)
  unless rolling; the strength group's count tile (`primaryLabel` upper-cased, `primaryCount`);
  `VOLUME` = `formatWeight(strength.totalVolumeKg)`, dropped when the volume is 0 (default of Q3).
  Then 351a's spare-slot rule: `CALORIES` (`312 kcal` / `~288 kcal`), then `AVG HEART RATE`; at most
  three tiles; empty slots dropped. B ignores the modality's preferred group: a cardio session with a
  bench record still shows Time / Sets / Volume. If the strength group is absent, its tiles are dropped.
- **D-35208 B header and footer (derived; vetoable).** Same title and date line as card A for the same
  session (same helper, `formatSummaryDateTime`), footer `OmniTrain` (O-6). B has no exercise rows.
- **D-35209 B card layout.** Fixed 360 x 450 logical, `TextScaler.noScaling`, opaque `surface`
  background, captured at pixel ratio 3.0 (1080 x 1350), as D-35108/D-35109. Top to bottom: date line,
  title, then a centred block — badge, exercise name, hero value (largest text on the card, scales
  down to fit, one line), hero label, was-line, also-line — then the tiles, a divider, the footer.
- **D-35210 B colours.** Only the Check 20 pairings: background `surface`; badge, hero value and tile
  values `primary`; title, exercise name and footer `textDominant`; date line, hero label, was-line,
  also-line and tile labels `textMuted`; dividers and tile outlines `divider`. No new pairing, so
  `test/palette_legibility_contract_test.dart` is not edited; S-35221 guards the set.
- **D-35211 The switch (default of Q2).** Shown only when B is offered: a single-choice
  `SegmentedButton` above the preview, segments `New best` (left) and `Workout` (right), key
  `share_sheet_card_switch`, styled like the food form's serving control (`food_form_basis`: selected
  `primary` fill, `buttonUtilityRadius` shape, no check icon). It opens on `New best` every time the
  sheet opens. While a share runs the switch is disabled, so the captured card is the one on show.
  Share image captures the card on show; file name unchanged (`omnitrain-workout-YYYY-MM-DD.png`).
- **D-35212 Card A unchanged.** `buildShareCardContent` and `SessionShareCard` take no record and
  print no record text (D-35115 still binds card A). D-35201..D-35211 add a second card; they supersede
  D-35115 only where 351a's sheet had "no record claim anywhere": the sheet may now show B.
- **D-35213 Test supersedure.** 351a's `S-35149 the card claims no record, on either entry point`
  asserts the post-workout session with a record gets no switch; that half is now wrong. It is replaced
  by S-35149a (calendar half kept, renamed) and S-35230 (post-workout half, new behaviour).

## Feature Invariants

- B claims only a record the summary's own record lines show, with the same figures (D-35201, D-35204).
- A calendar-opened summary never shows B or the switch (D-35202).
- Opening, switching, sharing or dismissing never changes the session; Done after Share is Done.
- With no record, the sheet renders as 351a's (no switch, card A).

## Requirements

- R1 Hero pick and B content, pure (D-35203..D-35208). R2 B card widget (D-35209, D-35210).
- R3 Sheet switch and summary wiring (D-35201, D-35202, D-35211). R4 Docs in the same phase.

## Acceptance Criteria

- AC1 Hero pick follows D-35203 (S-35201..S-35206).
- AC2 B texts, tiles and the also-line follow D-35204..D-35208 in kg and lbs (S-35207..S-35214).
- AC3 B follows all six themes, uses only the Check 20 pairings, and fits worst-case content (S-35220..S-35223).
- AC4 B and the switch appear only on the post-workout summary with a record; tie, first-ever, stale
  and calendar cases show 351a's sheet (S-35230, S-35233..S-35236, S-35149a).
- AC5 The switch flips cards, opens on B, shares the card on show, locks while sharing, fits narrow screens (S-35231, S-35232, S-35238, S-35239).
- AC6 Bodyweight and lbs on the real screen (S-35237, S-35240).

## Existing-Functionality Impact

| Touched surface | Readers (grep) | Effect | Guarded by |
|---|---|---|---|
| `SessionShareSheet` (new optional `newBestContent`) | `grep -rln "SessionShareSheet" lib test` → `session_summary_screen.dart`, `session_share_sheet.dart`, `test/session_summary_share_test.dart` | null → 351a's sheet unchanged | S-35140..S-35148 stay green; S-35149a |
| `SessionSummaryScreen._loadAsyncData` keeps the flat record list beside `_prsByGroup` | `grep -n "_prsByGroup" lib/features/session/session_summary_screen.dart` → lines 100, 225, 1150 | group-card record lines unchanged | `test/no_first_time_records_test.dart`, `test/services_test.dart`, `test/state_test.dart` |
| `computePRs` (read only) | `grep -rn "computePRs" lib` → service 223, summary 197 | not changed | the same three suites |
| `test/session_summary_share_test.dart` S-35149 | the only test asserting "no switch" on a post-workout record session | rewritten as S-35149a | D-35213 |
| Card A builder and widget | `grep -rln "buildShareCardContent\|SessionShareCard" lib` → `share_card_content.dart`, `session_share_card.dart`, the sheet, the summary | not edited | S-35134 (`test/session_share_card_test.dart`), `test/share_card_content_test.dart` |
| ui_standards scans | `sheetOwner`, raw colours, `handBuiltSheetRatchet` 16, button shape | new files under `lib/widgets/share/`; no new `showModalBottomSheet`; no raw colour | `test/ui_standards_contract_test.dart`; `git diff --stat test/helpers/ui_standards_allowlist.dart` prints nothing |
| Docs set | 64 KiB ceiling, design-doc token rule | `session_summary.md` 46.0 KB (+≤ 2.5 KB), `widget_catalog/session_widgets.md` 45.1 KB (+≤ 2 KB), `widget_catalog.md` 21.9 KB (+1 line); `design_system.md` (51.2 KB) NOT touched | `test/docs_indexing_contract_test.dart` |

## UI Standards Impact

Uses the existing sheet piece (`SessionShareSheet.show`), the food form's segmented-control look, and
theme tokens only. No new sheet, no allowlist entry, no raised ratchet, no new theme pairing.

## Scenarios

Builder fixtures (S-35201..S-35214) are plain `test()` with hand-made `PRAchievement`s; weights in kg;
`formatWeight` is `UnitFormatter.formatWeight` with the stated unit. Screen fixtures (S-35230..S-35240)
use `MockWorkoutRepository` + `initialize()`, feeling survey off, kg unless stated, Mock-only
`testWidgets`, the helpers of `test/session_summary_share_test.dart` (copied, not imported). "Bench"
means `Bench Press` (`set`, `load`). Epley: 100 kg × 6 = 120; 110 × 6 = 132; 105 × 6 = 126.

### S-35201: one record is the hero
- Fixture: [Bench e1RM 120 → 132]. Expected: hero Bench. Fails without the change: no picker exists. Edge case of: none.
### S-35202: largest relative gain wins
- Fixture: [Bench e1RM 120 → 132 (0.1), Squat e1RM 120 → 126 (0.05), Pull-Up reps 10 → 12 (0.2)]. Expected: Pull-Up. Edge case of: S-35201.
### S-35203: tie, est. 1RM beats reps
- Fixture: [Pull-Up reps 10 → 11 (1/10 = 0.1), Bench e1RM 120 → 132 (12/120 = 0.1)], reps listed FIRST so order cannot decide. Expected: Bench. Mutation: dropping the label rule picks Pull-Up. Edge case of: S-35202.
### S-35204: tie, earlier entry wins
- Fixture: [Bench e1RM 120 → 132 (0.1), Squat e1RM 100 → 110 (0.1)]; then reversed. Expected: Bench; then Squat. Edge case of: S-35202.
### S-35205: nothing to pick
- Fixture: []; then [Bench e1RM 0 → 132]. Expected: no hero both times. Edge case of: none.
### S-35206: relative, not absolute
- Fixture: [Deadlift e1RM 200 → 210 (+10 kg, 0.05), Curl e1RM 20 → 24 (+4 kg, 0.2)]. Expected: Curl. Edge case of: S-35202.
### S-35207: loaded hero in kg
- Fixture: records [Bench e1RM 120 → 132]; title `Push Day`; start 2026-11-30 18:05 local; 12-hour; duration 3,723,000 ms; strength metrics count 2 (`Sets`), volume 1080 kg; not rolling; no energy, no heart rate.
- Expected: title `Push Day`; date `Nov 30 at 6:05 PM`; badge `New best`; name `Bench Press`; hero `132 kg`; label `est. 1RM`; was `was 120 kg`; no also-line; tiles `TIME 1h 2m`, `SETS 2`, `VOLUME 1080 kg`; footer `OmniTrain`. Fails without the change: no B builder. Edge case of: none.
### S-35208: loaded hero in lbs
- Fixture: S-35207 with lbs. Expected: hero `291.0 lbs` (132 × 2.20462 = 291.0098); was `was 264.6 lbs` (120 × 2.20462 = 264.5544); `VOLUME 2381.0 lbs` (1080 × 2.20462 = 2380.99). Edge case of: S-35207.
### S-35209: bodyweight hero
- Fixture: records [Pull-Up reps 10 → 12]; otherwise S-35207. Expected: hero `12`; label `reps`; was `was 10 reps`; the hero, label and was texts contain no `kg`. Edge case of: S-35207.
### S-35210: several records, also-line
- Fixture: S-35202's records; otherwise S-35207. Expected: hero Pull-Up (`12`, `reps`, `was 10 reps`); also `Also new bests: Bench Press, Squat` (D-35201 order, hero removed). Edge case of: S-35207.
### S-35211: rolling session
- Fixture: S-35207 with rolling true and energy 312 kcal measured. Expected: tiles `SETS 2`, `VOLUME 1080 kg`, `CALORIES 312 kcal`; no TIME. Edge case of: S-35207.
### S-35212: bodyweight-only volume
- Fixture: records [Pull-Up reps 10 → 12]; strength count 3, volume 0; no energy; heart rate avg 130, max 150. Expected: `TIME 1h 2m`, `SETS 3`, `AVG HEART RATE 130 bpm`; no VOLUME tile. Edge case of: S-35209.
### S-35213: record in a cardio session
- Fixture: S-35207 with modality `cardio_endurance` and group metrics strength (2, 1080 kg) plus cardio (1 round); distance 5000 m. Expected: tiles `TIME 1h 2m`, `SETS 2`, `VOLUME 1080 kg`; no ROUNDS or DISTANCE. Edge case of: S-35207.
### S-35214: no record, no B
- Fixture: S-35207 with records []. Expected: the builder returns null. Edge case of: S-35205.
### S-35220: B follows all six themes
- Fixture: S-35210 content; each `AppTheme.values` as `OmniTheme.activeTheme` (restored in `tearDown`).
- Expected: background `surface`; hero value and badge `primary`; name and title `textDominant`; was-line and also-line `textMuted`; no `takeException`; no exercise-row text. Fails without the change: no B widget. Edge case of: none.
### S-35221: only Check 20 pairings
- Fixture: S-35220, every theme. Expected: every `Text` colour inside the card ∈ {`textDominant`, `textMuted`, `primary`}. Mutation: a stub giving the was-line `textDisabled` fails. Edge case of: S-35220.
### S-35222: text size does not change B
- Fixture: S-35220 (one theme) under `TextScaler.linear(2.0)`. Expected: card `MediaQuery.textScalerOf` is `noScaling`; size 360 x 450; no exception. Edge case of: S-35220.
### S-35223: worst-case B fits
- Fixture: name `Single-Arm Dumbbell Romanian Deadlift to Overhead Press Complex` (62 chars); hero `99999.9 lbs`; was `was 99999.9 lbs`; also-line with five copies of that name; tiles `TIME 10h 59m`, `SETS 999`, `VOLUME 99999.9 lbs`; all six themes. Expected: no exception; the name takes at most 2 lines. Edge case of: S-35220.
### S-35230: post-workout record opens on B
- Fixture: session `prev` 10 days ago: Bench 100 kg × 6. Session `cur` 3 days ago, post-workout (`openedFromCalendar: false`): Bench 110 × 6, Plank one 60 s hold.
- Expected: Share → `share_sheet_card_switch` with `New best` selected and `Workout`; the preview shows the B card with `New best`, `Bench Press`, `132 kg`, `est. 1RM`, `was 120 kg`. Fails without the change: 351a's sheet shows card A and no switch. Edge case of: none.
### S-35231: switching
- Fixture: S-35230. Expected: tap `Workout` → card A shown, no B card; tap `New best` → B again; dismiss and reopen → opens on `New best`. Edge case of: S-35230.
### S-35232: Share image shares the card on show
- Fixture: S-35230 with a recording fake gateway, capture inside `tester.runAsync`; share once on B, reopen, switch to `Workout`, share again.
- Expected: two gateway calls; both decode to 1080 x 1350; pixel (5, 5) = the theme's `surface` (±1); the two byte arrays differ; `currentSession.id`, `endedAtMs`, note unchanged. Mutation: always capturing card A makes the bytes equal. Edge case of: S-35230.
### S-35233: calendar-opened record session
- Fixture: S-35230's two sessions; open `cur` with `openedFromCalendar: true` (computePRs still finds Bench 132 > 120). Expected: card A, no switch, no `New best`. Fails without the gate: the switch shows. Edge case of: S-35230.
### S-35234: stale record on a post-workout summary
- Fixture: `old` 10 days ago Bench 100 × 6 opened post-workout, while `later` 3 days ago Bench 110 × 6 exists. Expected: card A, no switch (computePRs counts the later session, so no record). Guard: passes today; fails if B gets its own "earlier sessions only" record rule. Edge case of: S-35233.
### S-35235: first-ever exercise
- Fixture: `cur` alone (no earlier Bench). Expected: card A, no switch. Guard: fails if B treats standing best 0 as a record. Edge case of: S-35230.
### S-35236: tie with the previous best
- Fixture: `prev` Bench 100 × 6, `cur` post-workout Bench 100 × 6 (120 = 120). Expected: card A, no switch. Guard: fails if B uses ≥. Edge case of: S-35230.
### S-35237: bodyweight with added weight
- Fixture: `prev` 10 days ago Push-Up (`set`, no `load`): reps 12, weight 0. `cur` post-workout Push-Up: set 0 reps 12, weight 0, extra-weight 10 kg (`MetricIds.extraWeight`); set 1 reps 15, weight 0.
- Expected: B with hero `15`, label `reps`, `was 12 reps`; no text in the B card's hero block contains `kg`. Fails without the change: no B. Edge case of: S-35230.
### S-35238: switch locked while sharing
- Fixture: S-35232 with a fake whose share waits on a completer. Expected: while pending, tapping `Workout` leaves B selected; one gateway call; after completion the sheet closes. Edge case of: S-35232.
### S-35239: narrow screen with the switch
- Fixture: S-35230 at 280 x 653 with `TextScaler.linear(2.0)`. Expected: no exception; the switch and Share image are visible; the preview width ≤ the sheet width. Edge case of: S-35230.
### S-35240: lbs on the real screen
- Fixture: S-35230 with weight `lbs`. Expected: `291.0 lbs` and `was 264.6 lbs`, equal to the summary's record line figures (`prLineText`). Edge case of: S-35230.
### S-35149a: calendar card claims no record (supersedes S-35149)
- Fixture: 351a's S-35149 sessions (`s-100kg` 10 days ago, `s-110kg` 3 days ago, 5 reps); open `s-100kg` from the calendar. Expected: card A, no switch, no `New best`, `est. 1RM` or `record` text. Edge case of: S-35134.

## Iteration 1

### Phase 1: Hero pick and B content builder (@developer)
1. [ ] Pure hero picker and B builder; values in, formatters passed in (as `buildShareCardContent`) — `lib/core/utils/share_card_new_best.dart` · hero pick (D-35203), B content type and builder (D-35204..D-35208); title/date via `formatSummaryDateTime`, duration via `formatSummaryDuration`
2. [ ] Tests S-35201..S-35214 — `test/share_card_new_best_test.dart` (plain `test()`; date line with `DefaultMaterialLocalizations`)

**Done Criteria**: `bash .claude/scripts/macos/with-timeout.sh 300 flutter analyze` (≤ baseline, 0 errors); `bash .claude/scripts/macos/with-timeout.sh 900 flutter test test/share_card_new_best_test.dart test/share_card_content_test.dart`
**Predicted Files**: `lib/core/utils/share_card_new_best.dart`, `test/share_card_new_best_test.dart`.
**Docs delta**: none (the builder is documented with the card in Phase 2 and the screen in Phase 3).

### Phase 2: The B card widget (@developer)
1. [ ] B card widget, 360 x 450, `noScaling`, own `RepaintBoundary` with an optional boundary key, colours per D-35210, layout per D-35209 — `lib/widgets/share/session_new_best_card.dart`
2. [ ] Tests S-35220..S-35223 — `test/session_new_best_card_test.dart`
3. [ ] Docs: a B card entry beside `SessionShareCard` in `docs/widget_catalog/session_widgets.md` (≤ 1.5 KB, token names, no unit values); one index line in `docs/widget_catalog.md`

**Done Criteria**: analyze as above; `bash .claude/scripts/macos/with-timeout.sh 900 flutter test test/session_new_best_card_test.dart test/session_share_card_test.dart test/palette_legibility_contract_test.dart test/ui_standards_contract_test.dart test/docs_indexing_contract_test.dart`
**Predicted Files**: `lib/widgets/share/session_new_best_card.dart`, `test/session_new_best_card_test.dart`, `docs/widget_catalog/session_widgets.md`, `docs/widget_catalog.md`.
**Docs delta**: widget catalog entry + index line.

### Phase 3: Switch in the sheet, summary wiring (@developer)
1. [ ] Sheet: optional B content; when given, the switch (D-35211) above the preview, one capture boundary for the card on show, switch disabled while busy — `lib/widgets/share/session_share_sheet.dart` · `SessionShareSheet`, `show`
2. [ ] Summary: keep the flat record list from `_loadAsyncData`; in `_openShareSheet` build B only when D-35202 holds and pass it — `lib/features/session/session_summary_screen.dart` · `_loadAsyncData`, `_openShareSheet`
3. [ ] Tests S-35230..S-35240 — `test/session_summary_share_new_best_test.dart` (Mock only; captures in `tester.runAsync`)
4. [ ] Replace S-35149 by S-35149a (calendar half only, renamed) — `test/session_summary_share_test.dart`
5. [ ] Docs: `docs/session_summary.md` "Share": replace the "No record claim" bullet with the B rules (when offered, hero pick, texts, tiles, switch) citing S-ids; cite S-35149a; keep the file ≤ 48.5 KB. `docs/widget_catalog/session_widgets.md` `SessionShareSheet` entry: the switch.
6. [ ] Residue: `grep -rn "S-35149 the card claims no record" test docs` prints nothing; `grep -n "showModalBottomSheet" lib/features/session/session_summary_screen.dart` prints nothing; `git diff --stat test/helpers/ui_standards_allowlist.dart` prints nothing.

**Done Criteria**: analyze as above; `bash .claude/scripts/macos/with-timeout.sh 900 flutter test test/session_summary_share_new_best_test.dart --plain-name "S-352"` then the files `test/session_summary_share_new_best_test.dart test/session_summary_share_test.dart test/no_first_time_records_test.dart test/services_test.dart`; `bash .claude/scripts/macos/with-timeout.sh 900 flutter test` (full suite; paste counts; reds compared with the Phase 1 baseline); the two AGENTS.md invariant checks.
**Predicted Files**: `lib/widgets/share/session_share_sheet.dart`, `lib/features/session/session_summary_screen.dart`, `test/session_summary_share_new_best_test.dart`, `test/session_summary_share_test.dart`, `docs/session_summary.md`, `docs/widget_catalog/session_widgets.md`.
**Docs delta**: Share section rules; sheet entry.

### Phase 4: Review (@code-reviewer)
1. [ ] Diff against the union of Predicted Files; re-run every Impact row grep
2. [ ] Per-S-id fixture conformance; mutation checks S-35203, S-35221, S-35232, plus: forcing `openedFromCalendar` out of the gate turns S-35233 red
3. [ ] No `Color(0x` / `Colors.` in `lib/widgets/share/`; allowlist untouched; `handBuiltSheetRatchet` 16
4. [ ] Assumption Log adjudication; findings in `<plan>.review.md`

**Done Criteria**: the reviewer re-runs the Phase 3 commands and pastes the counts.

## Files Affected

- New: `lib/core/utils/share_card_new_best.dart`, `lib/widgets/share/session_new_best_card.dart`, 3 test files.
- Changed: `session_share_sheet.dart`, `session_summary_screen.dart`, `test/session_summary_share_test.dart`, docs as listed.
- Read-only dependents: `computePRs`, `buildShareCardContent`, `SessionShareCard`, `summary_text.dart`.

## Notes

- Dependency graph: 1 → 2 → 3 (2 only needs 1's content type; 3 needs both). No useful re-order.
- Intermediate states: nothing visible until Phase 3.
- Edit Session: the post-workout summary reloads its records, and B is built at tap time from the
  latest list (D-35201), so an edit that removes the record removes B. Not a separate scenario.
- Q1/Q3 defaults are inside D-35206/D-35207; an owner answer that differs supersedes them with a new D.

## Progress

- [x] Phase 1 · [x] Phase 2 · [x] Phase 3 · [x] Phase 4 (evidence: `.evidence.md`; review: `.review.md`)

## Assumption Log

- (planner) D-35207 (B tiles ignore the modality's group) and D-35208 (B keeps A's header) derived from O-11; vetoable before Phase 1. Owner kept all defaults 2026-11-30.
- (lead) Docs for Phase 2 item 3 and Phase 3 item 5 were written by one docs run after the build, not by the builders; the sheet's switch uses `OmniTheme.colors` like the food form's serving control.
- (lead) Extra scenarios from the mutation pass, not in Scenarios: S-35214a, S-35215, S-35241, S-35242..S-35245 (survivors: also-line first-ever entry; the screen's duration, rolling flag, energy and heart rate into card B).

## Feedback

- Review: approve, 0 blockers, 0 majors, 1 minor (S-35241 doc tie, fixed), 2 nits (stale comments, fixed).
