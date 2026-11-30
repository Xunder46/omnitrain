# Feature: Share the workout as a readout card (plan 351a, part 1 of series 351)

> Status: Iteration 1 active
> Next handoff: @developer (Phase 1)
> Series index: `docs/plans/2026-11-29-351-session-share-card-plan/2026-11-29-351-session-share-card-plan.md` (owner decisions O-1..O-13)
> Binding conventions: docs/global_conventions.md (+ docs/design_system.md "Buttons", "Primary Bottom CTA", "Shared pieces and rules per job", "How these rules are enforced"; docs/session_summary.md)
> Base: `claude_develop` at 2bfb5500. Analyze baseline: re-measure before Phase 1 (plan 333 recorded 174 issues, 0 errors).

## Overview

A Share button sits to the right of Done on the Session Summary, on both the post-workout summary
and a summary opened from the calendar. It opens a preview sheet holding a readout card for the
session: three stat tiles for the session's type, up to four exercise rows, and a footer. The card
is drawn in the user's selected theme. "Share image" turns the card into a 1080 x 1350 PNG and
hands it to the phone's system share sheet. The app adds no accounts, feed or posting inside the
app (O-13): the share sheet is how users post the image to their own social media or send it to
anyone. Sharing never ends or saves the session.

This PR has no "New best" card. A session with a record also gets the readout card, with no record
claim; 351b adds the "New best" card and the A/B switch.

## Resolved Decisions (Ledger)

- **D-35101 Side action on the shared bottom bar.** `OmniBottomCTA` gains an optional side action:
  `sideIcon`, `sideTooltip`, `onSidePressed`, `sideButtonKey`. Icon and tooltip are given together
  or not at all (assert). When given, the primary row is `Expanded(primary)`, a gap of
  `OmniTheme.bottomCTASecondaryGap`, then the side button. The side button is
  `OmniUtilityIconButton` (outline, `OmniTheme.buttonUtilityRadius`, tooltip = spoken label) on a
  square of `OmniTheme.buttonPrimaryHeight`. Margins, safe area and fade are unchanged. With no
  side action the layout is byte-for-byte today's. With a secondary action as well, the secondary
  stays full-width above the Done + side row. `onSidePressed == null` disables only the side button.
- **D-35102 Icon-button size.** `OmniUtilityIconButton` gains an optional `dimension` (default
  `OmniUtilityIconButton.size`, 48). Only the CTA passes `OmniTheme.buttonPrimaryHeight`, so the
  two existing call sites (the summary's rating pen and the distance-row pencil) are unchanged.
- **D-35103 The summary's Share button.** Icon `Icons.ios_share`. Key `session_summary_share_button`.
  - Tooltip `Share workout`, or `Nothing to share yet` when the session has no logged work (D-35110).
  - Enabled only when the figures are ready (`_hasLoadedOnce && !_isLoading`) AND there is logged work.
  - Same on both entry points: both load through `_loadAsyncData`, because
    `viewHistoricalSession` sets `currentSession`.
  - Opening the sheet changes no session field and calls no `WorkoutState` method that writes.
- **D-35104 Layout A tiles: up to three, in this order.**
  1. Time = `SessionSummary.totalDurationMs` in the summary's Duration text. No Time tile on a
     rolling session (`workoutState.isRollingSession`), mirroring the summary.
  2. Two group tiles, from the group the modality prefers:
     - `resistance_lifting` → strength: Sets = `totalSets`, Volume = `UnitFormatter.formatWeight(totalVolume)`.
     - `cardio_endurance` → cardio: Rounds = `groupMetrics['cardio'].primaryCount`, Distance (D-35105).
     - `sports` → rounds: `<roundNoun>s` (Periods in sports) = `totalRounds`. No second tile.
     - `isometric_stretching` → isometric: Holds = `groupMetrics['isometric'].primaryCount`,
       Hold time = `totalDrillDurationMs` in the Duration text.
     - `null` (free training), or a modality whose preferred group has no logged work: the first
       group present in `buildGroupMetrics`, in the summary's order strength, cardio, rounds,
       isometric. Derived from the effort-kind rule in global_conventions (a lifting session that
       logged only holds shows Holds, never "Sets 0"); the owner may veto.
  3. Spare slots (fewer than three tiles) are filled in order: Calories (`312 kcal` measured,
     `~288 kcal` estimated, kcal as `getSessionEnergy` rounds them), then Avg heart rate (`141 bpm`).
     The same rule applies on both entry points (O-9). Whatever stays empty is dropped, not drawn
     blank.
- **D-35105 Distance tile.** Sum the metres of every entry the summary's DISTANCE card lists
  (`_buildDistanceRows`' source: `getEffortDistanceEntries` per exercise). Shown in the preferred
  distance unit through `UnitFormatter.metresPerUnit`, two decimals, then the unit label
  (`UnitFormatter.distanceLabelForUnit`). The unit gets ` est.` when ANY contributing entry is
  estimated (`DistanceSource.isEstimated`). A sum of 0 drops the tile.
- **D-35106 Exercise rows.** From `buildSummaryExerciseRows` with the summary's own weight label and
  formatter, in its order. At most 4 rows. When there are more, one line `+N more`, N = rows − 4
  (5 rows → 4 + `+1 more`; 4 rows → no line). On the card a row is the name on one line (ellipsis)
  and its items joined by two spaces on one line (ellipsis).
- **D-35107 Header and footer.**
  - Title = `session.title ?? ModalityDisplay.getName(session.modality)` (the summary's app-bar title).
  - Date line = the exact text of the summary's info header (`Nov 29 at 6:05 PM`, or `18:05` with
    the phone's 24-hour setting).
  - Footer = `OmniTrain` (O-6).
  - The summary's private `_formatDuration` and `_formatDateTime` move to one shared helper in
    `lib/core/utils/`. The screen and the card both call it, so the two cannot drift.
- **D-35108 Card colours follow the active theme (O-3).** Every colour comes from
  `OmniTheme.colorsForTheme(OmniTheme.activeTheme)`, read at build time (the summary's own source):
  - background: `surface`, opaque and full-bleed with no rounded corners, so the PNG has no
    transparent pixel;
  - title, exercise names, footer word: `textDominant`;
  - tile labels, items, date line, `+N more`: `textMuted`;
  - tile values: `primary`;
  - row dividers: `divider`.
  No new theme token, no raw colour, no `Colors.white/black`. The pairings were measured against
  all six themes on 2026-11-29 and pass (Notes). A failing pairing is an owner finding, never a
  relaxed assertion.
- **D-35109 Image geometry.** The card lays out at a fixed 360 x 450 logical size inside its own
  `MediaQuery` with `TextScaler.noScaling`, so the image is the same whatever the phone's text size.
  It is captured from its `RepaintBoundary` at pixel ratio 3.0, which gives 1080 x 1350 px (O-7).
  The preview shows the same boundary scaled down to the sheet width with `FittedBox`; the scaling
  does not change the captured size. Because the sheet is inside the app theme, the capture uses the
  theme that is active when the user taps Share image.
- **D-35110 "Logged work"** = `buildSummaryExerciseRows(...)` returns at least one row. No row →
  Share disabled with `Nothing to share yet` (O-10).
- **D-35111 Preview sheet.** A shared piece in `lib/widgets/share/`, opened by its own static
  `show(...)` (the `EffortRatingSheet` pattern), so the summary never calls `showModalBottomSheet`.
  `sheetOwner` covers `lib/widgets/`, and `handBuiltSheetRatchet` stays 16.
  - Contents: the scaled card, then one full-width `FilledButton` `Share image` (key
    `share_sheet_share_image`), with `shape` set inline (`OmniTheme.buttonBorderRadius`) and height
    `OmniTheme.buttonPrimaryHeight`.
  - The sheet is dismissible (barrier, swipe, back). It has no A/B switch in 351a.
  - While the capture and share run, Share image is disabled, so two taps share once.
  - Gateway true → the sheet closes. Gateway false → `OmniMessage.error(context, 'Could not share
    the card. Try again.')`; the sheet stays open and Share image works again.
- **D-35112 Share gateway.** `lib/core/services/share_image_gateway.dart`: an abstract
  `ShareImageGateway.sharePng({fileName, bytes, origin})` returns `bool`, and
  `PlatformShareImageGateway({ShareImageFn? share})` uses the injectable function, as
  `backup_file_gateway.dart` does.
  - The `XFile` is built behind a conditional import, like `image_storage_service.dart`.
    `share_image_file_io.dart` writes the bytes to `getTemporaryDirectory()/<fileName>` and returns
    `XFile(path, mimeType: 'image/png')`. `share_image_file_stub.dart` (web) returns
    `XFile.fromData(bytes, name:, mimeType: 'image/png')` and imports neither `dart:io` nor
    `path_provider`.
  - The return value is true when the share sheet was shown, false on any exception (no rethrow).
  - `origin` = the global rect of the Share image button, passed as `sharePositionOrigin` (iPad
    needs it).
  - File name `omnitrain-workout-YYYY-MM-DD.png`, from the session's start, local date.
- **D-35113 Gateway injection.** `SessionSummaryScreen` takes an optional
  `ShareImageGateway? shareImageGateway`, defaulting to `PlatformShareImageGateway()`, so its four
  call sites and 23 test constructions stay unchanged. Tests inject a recording fake. No repository
  is involved, so the layer rule holds.
- **D-35114 `share_plus` stays in `lib/core/services/`.** The existing guard
  (`test/backup_file_gateway_test.dart` S-27832) scans `lib/features`, `lib/state` and
  `lib/widgets` only. The sheet imports the gateway interface, never `share_plus`. A new guard
  (S-35109) allows the import only in `backup_file_gateway.dart` and `share_image_gateway*.dart` /
  `share_image_file_*.dart`, across all of `lib/`.
- **D-35115 No record claim in 351a.** The card builder takes no `PRAchievement`; no card text says
  "New best", "est. 1RM" or "record". The 351b fact sheet in the index covers records.
- **D-35116 Doc correction.** `docs/session_summary.md` "Heart rate" wrongly says a
  calendar-opened summary does not show the heart-rate row. It does: `viewHistoricalSession` sets
  `currentSession`. This PR corrects the sentence.

## Feature Invariants

- Opening the sheet, sharing or dismissing never changes the session, its end time, its note or the
  calendar. Done after Share behaves exactly as Done without it (S-35143).
- The card's text equals the summary's text for the same figure (shared formatter, D-35107; same
  row builder, D-35106; same volume and kcal sources).
- With no side action, every existing `OmniBottomCTA` host renders as today (S-35102).

## Requirements

- R1 The side action on `OmniBottomCTA` (D-35101, D-35102).
- R2 The share gateway with phone and web variants (D-35112, D-35114).
- R3 The pure card content builder (D-35104..D-35107, D-35110).
- R4 The themed card widget (D-35108, D-35109).
- R5 The preview sheet and the summary's Share button (D-35103, D-35111, D-35113).
- R6 Docs updated in the same phase as the code; the doc correction (D-35116).

## Acceptance Criteria

- AC1 Share sits right of Done with Done's height, on both entry points (S-35101, S-35140).
- AC2 Share is disabled while loading and when nothing is logged (S-35141, S-35142).
- AC3 The tiles follow the modality rules, the distance rule and the spare-tile rule (S-35110..S-35122, S-35148).
- AC4 Rows, `+N more`, header and footer as pinned (S-35123..S-35125, S-35128).
- AC5 The card follows all six themes, stays legible, and renders with no overflow (S-35130..S-35133).
- AC6 Share image produces a 1080 x 1350 PNG in the active theme and opens the share sheet. A failure
  says so. The session is untouched (S-35143..S-35146).
- AC7 Narrow width and large text show no overflow (S-35104, S-35147).
- AC8 There is no record text anywhere on the card in 351a (S-35134, S-35149).

## Existing-Functionality Impact

| Touched surface | Readers (grep) | Effect | Guarded by |
|---|---|---|---|
| `OmniBottomCTA` | `grep -rln "OmniBottomCTA(" lib` → 11 files; tests `screen_widget_test`, `nutrition_test`, `rest_timer_docked_strip_test`, `omni_bottom_cta_secondary_test` | new optional props, default null | S-35102 + those four suites |
| `OmniUtilityIconButton` | `grep -rn "OmniUtilityIconButton(" lib` → summary pen (780), `session_distance_card.dart` 129 | `dimension` defaults to 48 | S-35106, `omni_utility_button_test`, `session_summary_calories_test`, `session_summary_distance_test` |
| `SessionSummaryScreen` | `grep -rln "SessionSummaryScreen(" test` → 23 files; lib call sites `calendar_screen.dart` 266, `day_session_list_screen.dart` 221, `workout_session_screen.dart` 389, `workout_session_finish.dart` 120 | one more button in the bottom row; optional gateway param | full summary suite (Phase 3B Done Criteria); no test counts `OutlinedButton`/`OmniUtilityIconButton` on the summary (`grep -rn "byType(OmniUtilityIconButton)\|byType(OutlinedButton)" test` → no summary hit) |
| `_formatDuration` / `_formatDateTime` moved to a shared helper | the summary's Duration, Rest Time, Hold-time pills and info header | text unchanged | S-35128 + `summary_polish_test`, `session_summary_effort_row_test`, `summary_rest_days_elapsed_test` |
| `share_plus` imports | `grep -rln "package:share_plus" lib` → only `backup_file_gateway.dart` | a second importer in `lib/core/services` | S-27832 (unchanged scope) + S-35109 |
| ui_standards scans | `sheetOwner`, `rawColourFindings`, the colour ratchets, button shape, IconButton tooltip | new files in `lib/widgets/share/` own their sheet; no raw colour; shapes inline | `flutter test test/ui_standards_contract_test.dart`; `handBuiltSheetRatchet` stays 16 and the allowlist gains no entry (the reviewer diffs `test/helpers/ui_standards_allowlist.dart`: it must be untouched) |
| Docs set | `docs_indexing_contract_test` (64 KiB ceiling; design docs: no unit value or percentage, every named `Omni…` symbol declared) | design docs name tokens, never "56 dp" or "1080 x 1350" (those numbers go in `session_summary.md` only) | `flutter test test/docs_indexing_contract_test.dart` |
| Theme legibility | `test/palette_legibility_contract_test.dart` | adds Check 20 for the card's pairings, relaxes nothing | S-35131 |

## UI Standards Impact

Uses `OmniBottomCTA` (new side action), `OmniUtilityIconButton`, `OmniMessage` (failure) and the
theme colours. The new sheet is a shared piece under `lib/widgets/share/`, so it adds no hand-built
sheet. No new exception, no allowlist entry, no raised ratchet. The card is not an outlined card
(it is an image surface), so it does not use `OmniSurface`; it builds no raw `Card(`.

## Scenarios

Common fixture: `MockWorkoutRepository` with `initialize()`. Settings come from
`fakePreferencesService()` with the feeling survey off, weight `kg`, distance `km`. The session
starts 2026-11-29 18:05 local and is finished unless stated. Builder scenarios (S-35110..S-35128)
are plain `test()` against the builder, given the inputs the screen passes. Widget scenarios use
`testWidgets`, Mock only, with no persisting tap except Done in S-35143.

### S-35101: side action geometry
- Fixture: a 390 x 844 host with `OmniBottomCTA(label: 'Done', sideIcon: Icons.ios_share, sideTooltip: 'Share workout', onSidePressed: f)`.
- Expected: the side button is `buttonPrimaryHeight` square; its right edge = 390 − `bottomCTAHorizontalPadding`; Done's right edge = side left − `bottomCTASecondaryGap`; Done's left edge = `bottomCTAHorizontalPadding`; Done's height = `buttonPrimaryHeight`; the side outline radius = `buttonUtilityRadius`; the tooltip reads `Share workout`. Edge case of: none.
### S-35102: no side action, no change
- Fixture: the same host with no side props; then with `secondaryLabel: 'Delete food'`.
- Expected: Done's width = 390 − 2 × padding, as today; the secondary stays directly above Done. Edge case of: S-35101.
### S-35103: disabled side action
- Fixture: S-35101 with `onSidePressed: null`.
- Expected: tapping the side calls nothing; Done still fires once. Edge case of: S-35101.
### S-35104: narrow and large text
- Fixture: S-35101 at 280 x 653 with `TextScaler.linear(2.0)`.
- Expected: no exception; the side stays a `buttonPrimaryHeight` square; Done width = 280 − 2 × padding − `buttonPrimaryHeight` − gap. Edge case of: S-35101.
### S-35105: secondary plus side
- Fixture: S-35101 plus `secondaryLabel: 'Delete food'`.
- Expected: the secondary is full width above the row; the row holds Done and the side. Edge case of: S-35101.
### S-35106: icon-button size
- Fixture: `OmniUtilityIconButton` with no `dimension`; one with `dimension: OmniTheme.buttonPrimaryHeight`.
- Expected: 48 x 48 and 56 x 56; the radius is the same. Edge case of: none.
### S-35107: gateway shares
- Fixture: `PlatformShareImageGateway(share: recorder)`; bytes `[1,2,3]`; fileName `omnitrain-workout-2026-11-29.png`; origin `Rect.fromLTWH(10,20,30,40)`.
- Expected: the recorder is called once with exactly those three values; the result is true. Edge case of: none.
### S-35108: gateway failure
- Fixture: S-35107 with a recorder that throws `PlatformException`.
- Expected: the result is false, nothing is thrown. Edge case of: S-35107.
### S-35109: plugin import guard
- Fixture: every `.dart` file under `lib/`.
- Expected: `package:share_plus` appears only in `lib/core/services/backup_file_gateway.dart`, `share_image_gateway.dart`, `share_image_file_io.dart`, `share_image_file_stub.dart`; `dart:io` and `package:path_provider` do not appear in `share_image_file_stub.dart` or under `lib/widgets/share/`. Mutation check: adding `import 'package:share_plus/share_plus.dart';` to the sheet file turns it red. Edge case of: none.
### S-35110: lifting readout
- Fixture: modality `resistance_lifting`, title `Push Day`, duration 3,723,000 ms. Bench Press (`set`): 10 × 60 kg, 8 × 60 kg. Plank (`timed`): one entry, 60 s. No energy, no heart rate.
- Expected:
  - tiles `TIME 1h 2m` (3723 s = 1 h 2 m 3 s; hours > 0 → h m), `SETS 2`, `VOLUME 1080 kg` (600 + 480);
  - rows `Bench Press` / `10×60 kg  8×60 kg` and `Plank` / `01:00`;
  - no more-line; footer `OmniTrain`; logged work true. Edge case of: none.
### S-35111: lifting in lbs
- Fixture: S-35110 with weight `lbs`.
- Expected: `VOLUME 2381.0 lbs` (1080 × 2.20462 = 2380.99, one decimal); the row reads `10×132.3 lbs  8×132.3 lbs` (60 × 2.20462 = 132.277). Edge case of: S-35110.
### S-35112: cardio with distance
- Fixture: modality `cardio_endurance`, 1,800,000 ms. Run (`timed`) with 2 entries of 900 s: 2500 m entered and 2600 m estimated.
- Expected: `TIME 30m 0s`, `ROUNDS 2`, `DISTANCE 5.10 km est.` ((2500 + 2600) / 1000). Edge case of: none.
### S-35113: cardio, no distance, calories measured
- Fixture: S-35112 with both entries at 0 m and no estimate; energy 312 kcal measured.
- Expected: `TIME 30m 0s`, `ROUNDS 2`, `CALORIES 312 kcal`; no distance tile. Edge case of: S-35112.
### S-35114: estimated calories
- Fixture: S-35113 with energy 287.6 kcal estimated.
- Expected: `CALORIES ~288 kcal`. Edge case of: S-35113.
### S-35115: heart rate fills the slot
- Fixture: S-35113 with no energy; heart rate avg 141, max 168.
- Expected: `AVG HEART RATE 141 bpm`. Edge case of: S-35113.
### S-35116: nothing for the spare slot
- Fixture: S-35113 with no energy and no heart rate.
- Expected: exactly two tiles, TIME and ROUNDS. Edge case of: S-35113.
### S-35117: sports
- Fixture: modality `sports`, 2,400,000 ms. Match (`round`) with 4 periods of 600 s. Energy 500 measured; heart rate avg 150.
- Expected: `TIME 40m 0s`, `PERIODS 4`, `CALORIES 500 kcal`; no heart-rate tile (one spare slot, calories first). Edge case of: none.
### S-35118: holds
- Fixture: modality `isometric_stretching`, 900,000 ms. Plank (`drill`) with 3 holds: 60, 45, 30 s.
- Expected: `TIME 15m 0s`, `HOLDS 3`, `HOLD TIME 2m 15s` (135 s). Edge case of: none.
### S-35119: free training, sets plus timed
- Fixture: modality null. Bench Press with 3 × (10 × 50 kg). Rower (`timed`) with one entry of 600 s at 0 m. 1,500,000 ms.
- Expected: `TIME 25m 0s`, `SETS 3`, `VOLUME 1500 kg` (strength comes first); rows Bench Press and Rower. Edge case of: none.
### S-35120: free training, timed only
- Fixture: modality null, Rower only (600 s, 0 m), no energy or heart rate.
- Expected: `TIME 25m 0s`, `ROUNDS 1`; two tiles. Edge case of: S-35119.
### S-35121: lifting modality, only holds logged
- Fixture: modality `resistance_lifting`; Plank (`drill`) with 2 holds of 30 s; no sets.
- Expected: `HOLDS 2`, `HOLD TIME 1m 0s` after TIME; never `SETS 0`. Edge case of: S-35110.
### S-35122: rolling session
- Fixture: S-35110 with `isRolling: true`, no energy, heart rate avg 120.
- Expected: `SETS 2`, `VOLUME 1080 kg`, `AVG HEART RATE 120 bpm`; no TIME tile. Edge case of: S-35110.
### S-35123: nothing logged
- Fixture (a): Bench Press with one set `skipped: true` and one set with reps 0. Fixture (b): a session with zero exercises.
- Expected: no rows, logged work false (both). Edge case of: none.
### S-35124: many exercises
- Fixture: exercises E1..E7, each with one set of 5 × 20 kg, in that order; then the same with E1..E5 and with E1..E4.
- Expected: rows E1..E4 and `+3 more`; E1..E4 and `+1 more`; E1..E4 and no line. Edge case of: none.
### S-35125: bodyweight with added weight
- Fixture: Push-Up (`set`): reps 12, weight 0, extra-weight 10 kg; reps 15, weight 0.
- Expected: the row reads `12 reps +10 kg  15 reps`; `SETS 2`; VOLUME equals `UnitFormatter.formatWeight(summary.totalVolume)` for the same summary (parity, not a literal). Edge case of: none.
### S-35126: historical session beaten later
- Fixture: Bench Press 5 × 100 kg, finished 10 days ago; Bench Press 5 × 110 kg, finished 3 days ago; the first opened from the calendar.
- Expected: used by S-35149; the card has no record text. Edge case of: none.
### S-35127: long name
- Fixture: S-35110 with Bench Press renamed `Single-Arm Dumbbell Romanian Deadlift to Overhead Press Complex` (62 characters).
- Expected: one line, ellipsised, no overflow (widget level, Phase 3A). Edge case of: S-35110.
### S-35128: header text
- Fixture: S-35110 at 2026-11-29 18:05 local; then title null with modality null.
- Expected: `Push Day` / `Nov 29 at 6:05 PM`; with `alwaysUse24HourFormat` the date line reads `Nov 29 at 18:05`; title `Free Training`. The summary's header shows the same text (shared helper). Edge case of: none.
### S-35130: the card follows all six themes
- Fixture: S-35110 content; for each `AppTheme.values`, set `OmniTheme.activeTheme` (restored in `tearDown`) and pump the card.
- Expected:
  - background = that theme's `surface`; a tile value's colour = `primary`; the title's colour = `textDominant`; a label's colour = `textMuted`;
  - the six backgrounds are pairwise distinct;
  - `tester.takeException()` is null for every theme.
  Edge case of: none.
### S-35131: card legibility (Check 20)
- Fixture: `AppTheme.values` in `test/palette_legibility_contract_test.dart`.
- Expected: `textDominant` (composited over `surface`) ≥ 4.5:1; `textMuted` ≥ 4.5:1; `primary` ≥ 4.5:1; all against `surface`, on every theme. Mutation check: a stub pairing `textDisabled` on `surface` fails. Edge case of: none.
### S-35132: phone text size does not change the image
- Fixture: S-35130 (one theme) under `MediaQuery(textScaler: TextScaler.linear(2.0))`.
- Expected: the card's own `MediaQuery.textScalerOf` is `TextScaler.noScaling`; the card's size is 360 x 450; no exception. Edge case of: S-35130.
### S-35133: worst-case content fits
- Fixture: 7 exercises named as in S-35127, each with 12 items `10×132.3 lbs`; tiles `TIME 10h 59m`, `SETS 999`, `VOLUME 99999.9 lbs`; all six themes.
- Expected: 4 rows plus `+3 more`; no exception on any theme. Edge case of: S-35130.
### S-35134: no record text
- Fixture: S-35110 plus S-35133 content.
- Expected: `find.textContaining('New best')`, `'est. 1RM'` and `'record'` find nothing. Edge case of: none.
### S-35140: button on both entry points
- Fixture (a): the S-35110 session as the post-workout summary. Fixture (b): the same session opened through `viewHistoricalSession` with `openedFromCalendar: true`.
- Expected: `session_summary_share_button` is to the right of Done, enabled after load, tooltip `Share workout`, in both. Edge case of: none.
### S-35141: disabled while loading
- Fixture: a `MockWorkoutRepository` subclass whose `getSessionEnergy` waits on a `Completer` the test holds.
- Expected: the button is disabled (`onPressed == null`) until the completer completes, then enabled. After Edit Session returns, it is disabled again during the reload (`_isLoading`). Edge case of: S-35140.
### S-35142: nothing to share
- Fixture: S-35123 (a) as the post-workout summary.
- Expected: the button is disabled after load; the tooltip reads `Nothing to share yet`. Edge case of: S-35140.
### S-35143: share leaves the session alone
- Fixture: S-35140 (a) with a recording fake gateway.
- Expected:
  - tapping Share opens the sheet with the card and `Share image`;
  - dismissing it via the barrier leaves the summary open, `currentSession.id`, `endedAtMs` and the note unchanged, the gateway not called, and no `Workout session saved successfully`;
  - tapping Done then runs today's Done flow (back to the first route plus the saved message).
  Edge case of: none.
### S-35144: the image is the active theme at 1080 x 1350
- Fixture: S-35143 with themes `abyssalNeon` then `crimsonDojo`. The capture runs inside `tester.runAsync` (the avatar-capture precedent, `test/avatar_crop_capture_pixels_test.dart`).
- Expected:
  - one gateway call with fileName `omnitrain-workout-2026-11-29.png` and a non-null origin;
  - the bytes decode to a 1080 x 1350 image;
  - pixel (5, 5) equals that theme's `surface` within ±1 per channel, so the two captures differ;
  - the sheet closes.
  Edge case of: S-35143.
### S-35145: share failure
- Fixture: S-35143 with a fake that returns false.
- Expected: `Could not share the card. Try again.` is shown; the sheet stays open; Share image is enabled again. Edge case of: S-35144.
### S-35146: double tap
- Fixture: S-35144 with a fake whose share waits on a completer.
- Expected: a second tap while it is pending does nothing (the button is disabled); the gateway is called once. Edge case of: S-35144.
### S-35147: narrow screen
- Fixture: S-35140 (a) at 280 x 653 with `TextScaler.linear(2.0)`; open the sheet.
- Expected: no exception on the summary or the sheet; the preview's rendered width ≤ the sheet width; Share image is visible. Edge case of: S-35140.
### S-35148: heart rate on a past session
- Fixture: S-35113's session with no energy, finished 2 days ago, with a session-scope `SensorSummary` (avg 141, max 168), opened from the calendar.
- Expected: the sheet's card shows `AVG HEART RATE 141 bpm`. Edge case of: S-35115.
### S-35149: no record claim anywhere in 351a
- Fixture: S-35126 (calendar-opened), plus the 3-days-ago session as a post-workout summary (it holds a record over 5 × 100).
- Expected: both sheets show the readout card, with no record text and no switch. Edge case of: S-35134.

## Iteration 1

### Phase 1: Shared pieces: CTA side action, icon size, share gateway (@developer)
1. [ ] Add `dimension` (default `size`) — `lib/widgets/buttons/omni_utility_button.dart` · `OmniUtilityIconButton` (D-35102)
2. [ ] Add the side action — `lib/widgets/layout/omni_bottom_cta.dart` · `OmniBottomCTA` (D-35101)
3. [ ] Add the gateway and the conditional `XFile` builders — `lib/core/services/share_image_gateway.dart`, `share_image_file_io.dart`, `share_image_file_stub.dart` · `ShareImageGateway`, `PlatformShareImageGateway` (D-35112)
4. [ ] Tests S-35101..S-35105 — `test/omni_bottom_cta_side_action_test.dart`
5. [ ] Test S-35106 — `test/omni_utility_button_test.dart` (new test in the existing file)
6. [ ] Tests S-35107..S-35109 — `test/share_image_gateway_test.dart` (plain `test()`)
7. [ ] Docs: `docs/widget_catalog/layout_and_inputs.md` (`OmniBottomCTA` props table: the four side props; `OmniUtilityButton` entry: `dimension`). `docs/design_system.md` "Primary Bottom CTA": REPLACE the secondary-action sentence "A screen has at most one secondary action." with one that also names the side action; no new section (the file is 50.8 KB, band 52 KB). Token names only, no unit values.

**Done Criteria** (run until green):
- `bash .claude/scripts/macos/with-timeout.sh 300 flutter analyze` (issue count ≤ the baseline, 0 errors)
- `bash .claude/scripts/macos/with-timeout.sh 900 flutter test test/omni_bottom_cta_side_action_test.dart test/omni_utility_button_test.dart test/share_image_gateway_test.dart test/omni_bottom_cta_secondary_test.dart test/rest_timer_docked_strip_test.dart test/screen_widget_test.dart test/nutrition_test.dart test/session_summary_calories_test.dart test/session_summary_distance_test.dart test/backup_file_gateway_test.dart`
- `bash .claude/scripts/macos/with-timeout.sh 300 flutter test test/ui_standards_contract_test.dart test/docs_indexing_contract_test.dart`
- `grep -rln "import .*hive_workout_repository" lib/state lib/features lib/widgets lib/core` prints nothing

**Predicted Files**: the 3 lib files of items 1-2, the 3 gateway files, the 3 test files, `docs/widget_catalog/layout_and_inputs.md`, `docs/design_system.md`.

### Phase 2: Card content builder (@developer)
1. [ ] Move the summary's duration and date-time texts to one shared helper; the summary calls it — `lib/core/utils/summary_text.dart`, `lib/features/session/session_summary_screen.dart` · `_formatDuration`, `_formatDateTime` (D-35107)
2. [ ] Pure builder: tiles, rows, `+N more`, header, footer, logged-work flag; inputs are values only (no state, no settings object; formatters passed in, as `buildSummaryExerciseRows` does) — `lib/core/utils/share_card_content.dart` (D-35104..D-35107, D-35110)
3. [ ] Tests S-35110..S-35125, S-35128 (date-time text through the shared helper, using `DefaultMaterialLocalizations`) — `test/share_card_content_test.dart` (plain `test()`, except S-35128's localization part)
4. [ ] Regression: the summary's Duration and header text unchanged — run the summary suites below

**Done Criteria**:
- `bash .claude/scripts/macos/with-timeout.sh 300 flutter analyze`
- `bash .claude/scripts/macos/with-timeout.sh 900 flutter test test/share_card_content_test.dart test/summary_exercise_rows_test.dart test/summary_polish_test.dart test/session_summary_effort_row_test.dart test/summary_rest_days_elapsed_test.dart test/summary_exercise_list_screen_test.dart test/session_summary_heart_rate_test.dart`

**Predicted Files**: `lib/core/utils/summary_text.dart`, `lib/core/utils/share_card_content.dart`, `lib/features/session/session_summary_screen.dart`, `test/share_card_content_test.dart`.

### Phase 3A: Themed card widget (@developer)
1. [ ] Card widget: 360 x 450 logical, `TextScaler.noScaling`, colours per D-35108, wrapped in a `RepaintBoundary` the sheet can capture — `lib/widgets/share/session_share_card.dart` · `SessionShareCard` (D-35108, D-35109)
2. [ ] Tests S-35127, S-35130, S-35132..S-35134 — `test/session_share_card_test.dart`
3. [ ] Check 20 (S-35131), a new test in the existing file; no existing check is edited — `test/palette_legibility_contract_test.dart`
4. [ ] Docs: the `SessionShareCard` entry — `docs/widget_catalog/session_widgets.md` (42.7 KB; keep the entry under 1.5 KB; token names, no unit values)

**Done Criteria**:
- `bash .claude/scripts/macos/with-timeout.sh 300 flutter analyze`
- `bash .claude/scripts/macos/with-timeout.sh 900 flutter test test/session_share_card_test.dart test/palette_legibility_contract_test.dart test/ui_standards_contract_test.dart test/docs_indexing_contract_test.dart`

**Predicted Files**: `lib/widgets/share/session_share_card.dart`, `test/session_share_card_test.dart`, `test/palette_legibility_contract_test.dart`, `docs/widget_catalog/session_widgets.md`.

### Phase 3B: Preview sheet and the summary's Share button (@developer)
1. [ ] Sheet with static `show`, capture at pixel ratio 3.0, PNG encode, gateway call with origin, busy state, failure message — `lib/widgets/share/session_share_sheet.dart` · `SessionShareSheet` (D-35111)
2. [ ] Summary: `shareImageGateway` param; side action on the Done CTA with the D-35103 enable and tooltip rules; builds content from `_summary`, `getExercisesWithEntries()`, `_groupMetrics`, `_energy`, `_heartRate` and the distance entries — `lib/features/session/session_summary_screen.dart` (D-35103, D-35113)
3. [ ] Tests S-35140..S-35149 (Mock only; the capture in `tester.runAsync`) — `test/session_summary_share_test.dart`
4. [ ] Docs: `docs/session_summary.md` gets a "Share" section (the button, the sheet, tiles, 1080 x 1350, theme) and the heart-rate correction (D-35116); 40.5 KB now, keep it under 46 KB. `docs/widget_catalog/session_widgets.md`: the `SessionShareSheet` entry. `docs/widget_catalog.md` index: one line for both. `docs/navigation_and_screens.md`: `SessionSummaryScreen → SessionShareSheet` in the screen tree, as `AvatarCropSheet` is listed.
5. [ ] Residue sweep: `grep -n "_formatDuration\|_formatDateTime" lib/features/session/session_summary_screen.dart` shows only calls to the shared helper (no private copies); `grep -rn "showModalBottomSheet" lib/features/session/session_summary_screen.dart` prints nothing; `git diff --stat test/helpers/ui_standards_allowlist.dart` prints nothing.

**Done Criteria**:
- `bash .claude/scripts/macos/with-timeout.sh 300 flutter analyze`
- `bash .claude/scripts/macos/with-timeout.sh 900 flutter test test/session_summary_share_test.dart --plain-name "Mock"` and then the file in full
- `bash .claude/scripts/macos/with-timeout.sh 900 flutter test` (full suite; paste the counts; compare red tests with the Phase 1 baseline)
- the two invariant checks in AGENTS.md

**Predicted Files**: `lib/widgets/share/session_share_sheet.dart`, `lib/features/session/session_summary_screen.dart`, `test/session_summary_share_test.dart`, `docs/session_summary.md`, `docs/widget_catalog/session_widgets.md`, `docs/widget_catalog.md`, `docs/navigation_and_screens.md`.

### Phase 4: Review (@code-reviewer)
1. [ ] Diff against the union of Predicted Files (out-of-bounds files and untouched predicted files are both findings)
2. [ ] Per-S-id test conformance, fixture as written; the Impact table greps re-run; the named dependent suites green
3. [ ] The allowlist is untouched; `handBuiltSheetRatchet` = 16; no `Color(0x` / `Colors.` in `lib/widgets/share/`
4. [ ] Mutation checks: S-35109 (plugin import in the sheet turns it red), S-35131 (`textDisabled` pairing fails), S-35144 (forcing the card colour to one theme makes the second capture fail)
5. [ ] Assumption Log adjudication; findings in `<plan>.review.md`

**Done Criteria**: the reviewer re-runs the Phase 3B commands and pastes the counts.

## Files Affected

- New: `lib/core/services/share_image_gateway.dart`, `share_image_file_io.dart`, `share_image_file_stub.dart`; `lib/core/utils/summary_text.dart`, `share_card_content.dart`; `lib/widgets/share/session_share_card.dart`, `session_share_sheet.dart`; 5 test files.
- Changed: `omni_bottom_cta.dart`, `omni_utility_button.dart`, `session_summary_screen.dart`, `test/omni_utility_button_test.dart`, `test/palette_legibility_contract_test.dart`; docs as listed.
- Read-only dependents: the 11 `OmniBottomCTA` hosts; the 4 summary call sites; `session_distance_card.dart`.

## Notes

- Dependency graph: Phase 1 and Phase 2 are independent (either can go first). 3A needs 2. 3B needs 1 and 3A.
- Intermediate states: after Phase 1 no screen shows the side action. After 2 and 3A nothing is visible yet. The button appears in 3B.
- Card pairings measured 2026-11-29 (WCAG contrast against `surface`; text dominant / muted / primary):
  - abyssalNeon 13.58 / 5.10 / 9.35
  - forgeEmber 11.84 / 4.89 / 5.53
  - obsidianVolt 13.76 / 5.32 / 7.91
  - voidPulse 13.14 / 5.06 / 4.61
  - crimsonDojo 14.18 / 5.81 / 4.76
  - malachiteCore 13.18 / 5.51 / 5.59
  All pass 4.5:1. The tightest is voidPulse primary (4.61).
- Web: the stub shares `XFile.fromData`; browsers without file sharing make the gateway return false, so the user sees the failure message. Nothing in the web build imports `dart:io`.
- 351b adds the "New best" card and the A/B switch to this sheet; it is seeded after this PR lands.

## Progress

- [x] Phase 1: side action, `dimension`, share gateway + web stub; 22 tests green (lead re-run)
- [x] Phase 2: shared summary text helpers, card content builder; 18 + 93 green
- [x] Phase 3A: themed card, Check 20; 62 green
- [x] Phase 3B: sheet, Share button (3B-1), screen tests (3B-2), docs; screen file 16 green; 26/26 mutants killed
- [x] Phase 4 review: 0 blocker, 1 major, 2 minor, all fixed (fix 2 + a docs sentence); evidence in `.evidence.md`
- Not committed. Full suite: +10667 ~4 -12; the 12 reds are in 3 planned-session test files and fail without this plan's code too.

## Assumption Log

- (lead) Built in two units inside this plan (Phase 1 first, then Phases 2-3B) because the scope check found 4 build phases and 43 scenarios (two soft signals); plan stayed 436 lines on one track. plan-lint was not run: this plan uses the conductor-v2 layout, not the crew's. Extra scenarios S-35150..S-35154 came from the mutation pass and are not in the Scenarios section; the evidence file lists them.
- (planner) D-35104 free-training fallback, the rolling no-Time rule, the 4-row limit and the normal-size image text: small calls the owner accepted on 2026-11-29.

## Feedback

Review findings: `2026-11-29-351a-share-card-readout-plan.review.md`. All three fixed: fix 2 added the post-workout Done-after-Share test and the S-35142 fixture (a); the start-date wording is in `docs/session_summary.md`.
