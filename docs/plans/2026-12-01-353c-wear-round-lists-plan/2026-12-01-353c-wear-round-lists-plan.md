# Plan 353c — on a round Wear watch, lists and fitted screens stay inside the circle

> Status: built and verified 2026-12-01 (base `c76db3ab`, after 353b). Last unit of series 353 (the Wear OS
> app fits a round screen). Wear track only. No model, repository, wire or schema change.

## Goal

Owner O-2: every Wear screen is round-aware. Seen on the 192 dp round emulator before this unit: the menu's
first row was cut ("arbell Bench Press"), and the effort-rating screen's question, its 1 and 5 boxes, the
scale words and `Confirm` ran into the edge (`menu-before-192.png`, `rating-before-192.png`).

Done: on a round watch the menu (and its End / Discard questions), the workout summary, Diagnostics, the
food screen and the effort rating keep their words inside the circle; square or unknown screens unchanged.

## Ledger

- D-35320 The shared piece grows one helper, `WatchRoundInset.listPadding(context, base, alreadyHorizontal,
  alreadyVertical)`: on round, sides of at least 5.2% of the width (10 dp at 192) and ends of at least the
  inscribed square's 14.64% of the height (28 dp at 192); the base unchanged otherwise.
- D-35321 Applied to: both menu lists, the summary list, Diagnostics, the food screen's frame and the effort
  rating's frame. The summary's `Done` also gets `WatchRoundInset`, counting the list's own side padding.
- D-35322 The effort rating is a fitted surface: the extra room makes it scale down inside the circle, and
  it is now centred across (`Align(topCenter)`); on a square screen it already filled the width, so nothing
  moves there.
- D-35323 Left alone: the Start screen, the compact exercise picker and the planned picker keep their own
  16 dp bezel room from plan 296 (the Start diamond was placed against it in 353a). A list row's rounded
  corners can still touch the edge while at the very top or bottom; no words are cut. A Wear-style scaling
  list (rows shrinking near the edge) would be a separate product call.
- D-35324 The new tests draw with Roboto from the SDK (`FLUTTER_ROOT/bin/cache/artifacts/material_fonts`),
  so positions match the watch; the test fails loudly if the font is missing.

## Scenarios

- S-35320 the helper: round 192 → (10, 28.1, 10, 28.1) from base (8, 4); the screen's own outer room is
  subtracted; square and unknown → the base.
- S-35321 the summary, round: title starts at or below 28 dp; `Done` 135.8 dp wide, centred, all four corners
  inside the 192 dp circle; square: `Done` 176 dp.
- S-35322 the effort rating, round: `Confirm` centred and inside the circle; the five numbers and the 1 and 5
  boxes inside; square: `Confirm` 176 dp.

## Predicted Files

`lib/watch/widgets/watch_controls.dart`, `lib/watch/logging/watch_menu_screen.dart`,
`lib/watch/logging/watch_workout_summary_screen.dart`, `lib/watch/logging/watch_effort_rating_screen.dart`,
`lib/watch/diagnostics/watch_diagnostics_screen.dart`, `lib/watch/nutrition/watch_nutrition_screen.dart`,
`test/wear_round_lists_test.dart`, docs `docs/wear_os_app_round.md` (new), `docs/wear_os_app.md`,
`docs/README.md`, `docs/wear_os_app_parity_checks.md` (owner check 60).

## Progress

- [x] built · [x] tests · [x] emulator (menu, End/Discard, rating, summary) · [ ] food screen and Diagnostics
  seen on the emulator (no foods or diagnostics entry in the harness; covered by the shared helper's tests)
  · [ ] owner check 60 on a real round watch
