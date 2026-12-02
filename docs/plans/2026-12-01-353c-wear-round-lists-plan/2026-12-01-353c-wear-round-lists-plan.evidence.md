# Plan 353c — evidence

Lead-built on Windows, 2026-12-01.

## Tests

- `flutter test test/wear_round_lists_test.dart`: `00:00 +7: All tests passed!`
- Roboto check: with the font loaded, the summary's `Done` measures `Rect.fromLTRB(28.1, 104.1, 163.9, 144.1)`,
  matching the emulator (105-143 dp); with the test font it measured 128.1-168.1 and its corners fell outside.
- Mutation (round switched off in both `sideFor` and `listPadding`): `+4 -3: Some tests failed.` — S-35320
  round, S-35321 round, S-35322 round fail; square/unknown pass. Restored: round tests in the three series-353
  files `+32: All tests passed!`
- Every `test/watch_*_test.dart` and `test/wear_*_test.dart`: `+3573 ~1 -3`, the three known Windows failures
  only (S-31209, S-31220 Hive lock timing; S-28132 backslash path).
- `flutter analyze lib/watch`: `No issues found!`
- `test/docs_indexing_contract_test.dart` names none of this unit's pages. `docs/wear_os_app.md` was already
  in the 80% size band (53,274 bytes at base); the round paragraphs moved to the new `wear_os_app_round.md`,
  leaving it at 53,446.

## Emulator (OmniWear_Small, 192 dp round, debug harness on the real screen)

- `menu-before-192.png` → `menu-353c-192.png`: the first row starts inside the circle, its name whole.
- `menu-bottom-353c-192.png`: End Session and Discard Session whole at the list's end.
- `confirm-353c-192.png`: the Discard question starts inside the circle.
- `rating-before-192.png` → `rating-353c-192.png`: the question, the 1-5 boxes, the scale words, `Confirm` and
  `Skip` all inside the circle and centred.
- `summary-353c-192.png`: `Workout done`, the rows and `Done` inside.
- Not seen: the food screen and Diagnostics (the harness has no foods and no Diagnostics entry); they use the
  same helper the tests pin.
