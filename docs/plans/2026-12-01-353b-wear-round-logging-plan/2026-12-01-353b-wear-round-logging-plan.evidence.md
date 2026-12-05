# Plan 353b — evidence

Lead-built on Windows, 2026-12-01.

## Tests

- `flutter test test/watch_rest_surface_test.dart`: `00:00 +14: All tests passed!`
- Mutation (round inset switched off in `WatchRoundInset.sideFor`): `00:00 +12 -2: Some tests failed.` — S-35310
  `Log, shape true` and `Next and the rest line, shape true` fail; square/unknown pass. Restored: 14/14.
- Every `test/watch_*_test.dart` and `test/wear_*_test.dart` file: `+3565 ~1 -4`. The four:
  - S-31209, S-31220 (`wear_exercise_list_down_test.dart`, Hive file-lock timing on Windows, known).
  - S-28132 (`wear_os_config_test.dart`): fails with and without this change (backslash path, known).
  - S-29322 (`wear_diagnostics_shell_test.dart`): a source scan of `wear_main.dart` for the one-line
    `DiagnosticsLog(storage: await openDefaultDiagnosticsStorage())`. 353a's `dart format` wrapped that line.
    Fixed here: the line is back on one line, and S-29322 now passes (`+1: All tests passed!`).
- `flutter analyze lib/watch`: `No issues found!`

## Emulator (OmniWear_Small, 192 dp round, debug harness now on the real screen)

- `logging-353b-192.png`: set screen, `Log` inside the circle, no overflow, `Menu` at (192,352) px.
- `rest-353b-192.png`: rest line wraps to two lines inside the circle; `Next` inside.
- `hold-353b-192.png`: Plank hold, `Start` inside.
- Before (same harness on the real screen, no inset): the `Log` and `Next` corners were cut and the rest line
  read `arbell Bench Press · Se…` at both edges. The seed's overflow and zero-size `Menu` came from the
  harness forcing a 227 dp face and a Back button onto a 192 dp watch; they are not in the wear build.
