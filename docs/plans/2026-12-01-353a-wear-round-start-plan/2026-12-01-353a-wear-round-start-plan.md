# Plan 353a — a round Wear watch knows it is round, and its Start buttons form a diamond

> Status: built and verified 2026-12-01; seeded 2026-12-01 (base `b989f006`). Series 353 (the Wear OS app fits a round screen):
> 353a round detection + Start diamond, 353b logging/rest/pager fit at 192 dp, 353c list screens.
> Wear track only (`lib/watch/`, `android/app/src/wear/`). No model, repository, wire or schema change.

## Goal

Owner (2026-12-01): the Wear watch is round, unlike the Apple watch, so the app must know it is round and
lay out for it; the four Start buttons should sit on the corners of a rhombus.

Done: on a round watch the Start screen opens with four round buttons in a diamond — Cardio top,
Resistance left, Sports right, Isometric bottom — each fully inside the circle at 192 dp; a square watch
(and every existing test) keeps today's 2 x 2 grid.

## Ledger

- D-35301 (owner O-1) The diamond: four round buttons on the vertices of a rhombus, in the grid's reading
  order (cells 0..3 -> top, left, right, bottom). Same colours, labels, semantics and taps as the grid.
- D-35302 (owner O-3) Only a round screen gets it. Unknown shape (tests, desktop, a channel error) is square.
- D-35303 Round detection: the wear flavor's Kotlin answers `isRound` on `omnitrain/wear_screen` with
  `resources.configuration.isScreenRound`; `wear_main.dart` asks once before `runApp` and wraps `WearApp`
  in `WatchScreenShape(isRound: …)` (`lib/watch/widgets/watch_screen_shape.dart`, the one shared piece;
  `WatchScreenShape.isRoundOf(context)` reads it, false with no ancestor).
- D-35304 Geometry, relative to the screen width W (`MediaQuery.sizeOf(context).width`): button diameter
  `d = W / 3` (64 at 192), centre offset from the diamond's centre `o = W * 49 / 192` (49 at 192), diamond
  box side `S = 2o + d` (162 at 192), capped by the width the list gives it, centred. At 192 dp with today's
  Start padding (outer 4 + list 16 at the top, 8 at the sides) every button stays inside the circle
  (farthest edge 86.5 dp from the face centre) and neighbours keep a 5 dp gap (69.3 > 64).
- D-35305 Labels keep `labelLarge` w600 and shrink to fit (`FittedBox.scaleDown`) inside 90% of the
  diameter.

## Scenarios (fail without the change)

- S-35301 round, 192 x 192: four buttons are circles (`ShapeBorder` is `CircleBorder`), Cardio's centre is
  above the other three, Resistance left of Sports, Isometric below; every button's rect lies inside the
  192 dp circle centred on the screen (corners of the bounding box excluded: test distance of centre + radius).
- S-35302 round: tapping each of the four picks its own modality (onPick receives cells 0..3).
- S-35303 round: the four semantics labels are the grid's (`Start Cardio workout` …).
- S-35304 square (no `WatchScreenShape`, and `isRound: false`): today's 2 x 2 grid, unchanged (rounded
  rectangles, two rows).
- S-35305 `WatchScreenShape.isRoundOf` is false with no ancestor, and the channel reader returns false on a
  `PlatformException` / missing plugin.

## Phases

- P1 (lead, Kotlin + plumbing): `android/app/src/wear/kotlin/dev/sasha/omnitrain/WearScreenChannel.kt`,
  register in `SensorsRegistrar.kt`; `lib/watch/widgets/watch_screen_shape.dart`; `lib/watch/wear_main.dart`.
- P2 (crew builder): the diamond in `lib/watch/start/watch_modality_grid.dart`; tests
  `test/wear_round_start_test.dart` (S-35301..S-35305).
- P3 (lead): emulator screenshot at 192 dp round (release-like debug build of `wear_main.dart`), docs
  (`docs/wear_os_app.md` or its Start page), owner check.

## Predicted Files

`android/app/src/wear/kotlin/dev/sasha/omnitrain/WearScreenChannel.kt` (new),
`android/app/src/wear/kotlin/dev/sasha/omnitrain/SensorsRegistrar.kt`,
`lib/watch/widgets/watch_screen_shape.dart` (new), `lib/watch/wear_main.dart`,
`lib/watch/start/watch_modality_grid.dart`, `test/wear_round_start_test.dart` (new),
docs `docs/wear_os_app_start.md`.

## Progress

- [x] P1 · [x] P2 (lead-built) · [x] P3 (emulator, docs) · [ ] owner check on a real round watch
