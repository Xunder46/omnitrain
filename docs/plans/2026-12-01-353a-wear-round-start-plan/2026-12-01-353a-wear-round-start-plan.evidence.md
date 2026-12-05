# Plan 353a — evidence

Lead-built on Windows (2026-12-01). The Kotlin half is outside the crew's write ceiling and the Dart
half was smaller than a builder brief with exact code, so the lead wrote both.

## Tests

- `flutter test test/wear_round_start_test.dart`: `00:00 +11: All tests passed!`
- Failing without the change (old grid restored, the two geometry constants kept so the file compiles):
  `00:00 +7 -4: Some tests failed.` — S-35301 at 192 and 227 dp fail (no round buttons, not inside the
  circle); S-35304 fails on the old grid only because the old cell set `borderRadius`, not `shape`.
  S-35302 and S-35303 pass both ways by design: they guard that the diamond keeps the grid's taps and
  spoken names. Restored; 11/11 again.
- Start, modality, contract, wear shell suites together: 173 pass, 12 fail; every failure is in
  `test/ui_standards_contract_test.dart` / `test/docs_indexing_contract_test.dart` and is the known
  Windows path artefact (their `lib/watch/` and doc-path filters match forward slashes; on Windows the
  paths carry backslashes, so watch files are wrongly scanned). None names this unit's doc.
- `flutter analyze lib/watch test/wear_round_start_test.dart`: `No issues found!`

## Emulator

Release build of `lib/watch/wear_main.dart` on `OmniWear_Small` (192 dp round, 384 px): `start-diamond-192.png`.
Semantics dump: `Start Cardio workout` at (192,104), `Start Resistance workout` (94,202), `Start Sports workout`
(290,202), `Start Isometric workout` (192,300) — all four buttons whole inside the circle. Tapping Resistance
opened the exercise list (`No exercises yet…`, no phone paired here); Back returned to the diamond.
The `No routines yet…` line below still sits at the circle's bottom edge: series 353's list unit.
