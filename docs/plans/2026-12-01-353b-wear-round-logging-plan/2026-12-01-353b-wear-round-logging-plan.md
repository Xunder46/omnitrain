# Plan 353b — on a round Wear watch, Log, Next and the rest line stay inside the circle

> Status: built and verified 2026-12-01 (base `9884e3c6`, after 353a). Series 353 (the Wear OS app fits a
> round screen). Wear track only. No model, repository, wire or schema change.

## Goal

The seed (`.work/2026-12-01-353-wear-round-layout/seed-brief.md`) reported overflow, a cut `Log`/`Next` bar
and an unreachable `Menu` on the 192 dp round emulator. Re-seen with the debug harness given the real
screen: the overflow and the unreachable Menu were the harness's own (it forced a 227 dp face plus a desktop
Back button onto a 192 dp watch). What was real: the full-width `Log` / `Start` / `Next` button's corners
and the rest screen's top line were cut by the circle.

Done: on a round watch the logging screen's primary button, the rest screen's `Next` and its top line sit
inside the face's inscribed square; square or unknown screens unchanged.

## Ledger

- D-35310 One shared piece, `WatchRoundInset` in `lib/watch/widgets/watch_controls.dart`: on a round screen,
  side padding to the inscribed square, `width * (1 - 1/sqrt 2) / 2` (28.1 dp at 192) less the side room
  the screen already gives (`alreadyInset`); nothing on a square or unknown screen. Screens never hand-roll
  a round inset.
- D-35311 Applied to: `WatchLoggingScreen`'s primary button, `WatchRestScreen`'s `Next` and its top line.
  The header, value rows and `Menu` already fit (plan 301 and the emulator) and are left alone.
- D-35312 The debug harness (`lib/watch/debug/wear_menu_debug_main.dart`) on Android runs the shell on the
  real screen and shape with the system back; the desktop frame stays for macOS.
- D-35313 The seed's Roboto-loaded layout test is not needed for this unit: the emulator showed no overflow
  with the real font. Left for 353c if a list screen shows one.

## Scenarios

- S-35310 at 192 x 192: round → `Log` and `Next` are 135.8 dp wide and centred, the rest line inside that
  width; square and unknown → 176 dp (the screens' 8 dp sides). Fails with the inset switched off.

## Predicted Files

`lib/watch/widgets/watch_controls.dart`, `lib/watch/logging/watch_logging_screen.dart`,
`lib/watch/logging/watch_rest_screen.dart`, `lib/watch/debug/wear_menu_debug_main.dart`,
`test/watch_rest_surface_test.dart`, `docs/wear_os_app.md`.

## Progress

- [x] built · [x] tests · [x] emulator · [ ] owner check on a real round watch
