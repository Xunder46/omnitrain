# Evidence — plan 340, the small parity items

## Group A (A1 and A2) — built and verified 2026-11-29, base `1900babc`

Facts from the lead's build:

- **Start screen (D-34005).** One scrolling list on every screen size, in
  Apple's order: the modality grid, the planned button, the routines (or the
  empty sentence), the missing-routine sentence, `Nutrition`, a divider and
  `Sync` (or the `Syncing` row; both only when the watch offers Sync), the
  status line, the phone-problem line, the entries-waiting line, the Health
  line, `Diagnostics` (debug and profile builds), then Wear's own
  `Search on phone` hint last. Nothing is pinned under the list. Held by
  `test/wear_start_order_test.dart` (`S-34001 the order, roomy: everything
  on, one list, nothing pinned under it`, `S-34001 the order, compact: the
  same order in content space`, `S-34001 compact, no Sync offer: the divider
  and Sync are out, Nutrition stays`); the older layout tests
  `test/wear_start_screen_compact_test.dart` (S-29604..S-29606) and
  `test/wear_start_connection_screen_test.dart` (S-32205) were adapted to
  one lazy list.
- **The missing-routine sentence clears on arrival (D-34006).**
  `WatchStartScreen.revision` changes clear it; the shell bumps one counter
  after every frame the orchestrator received. Held by
  `test/wear_start_order_test.dart` (`S-34013 the notice clears on an
  arrival, in either direction`) and, through the shell,
  `test/wear_start_restore_shell_test.dart` (`S-34013 a frame from the
  phone clears the missing-routine sentence, through the shell`).
- **Restore (D-34006).** While the watch restores what it holds it shows
  the Start screen at once (no spinner) and ignores taps until the restore
  ends. Held by `test/wear_start_restore_shell_test.dart` (`S-34014 a held
  restore paints the Start screen, ignores a tap, then the same tap opens
  the picker`).
- **Menu and rest wording (D-34007).** The session menu has a divider
  between the exercise rows and `Add Exercise`
  (`test/wear_menu_screen_test.dart`: `S-34002 a divider sits between the
  exercise rows and Add Exercise`). The rest screen shows a small `Rest`
  caption above the effort name, also in the always-on look, in the muted
  colour (`test/wear_ambient_screen_test.dart`: `S-34002 the rest screen
  shows the Rest caption above the effort name`, `S-34002 the Rest caption
  stays in the always-on look`, `S-34002 the caption colour is the muted
  one when not dimmed`). The Add Exercise list, when empty, says
  `No exercises yet. Sync with your phone.`; the Start picker keeps
  `No exercises yet. Search on the phone and send one over.`
  (`test/wear_menu_screen_test.dart`: `S-34015 the Add list, empty, says to
  sync with the phone`). The End Session (Finish) and Discard Session
  questions list the action button above `Cancel`
  (`test/wear_menu_screen_test.dart`: `S-34016 the Finish question lists
  Finish above Cancel`, `S-34016 the Discard question lists Discard above
  Cancel`). The menu's opener stays Wear's own bottom `Menu` button, not
  Apple's top list icon (Wear-only, kept: a round screen with the clock in
  the corner).

(The lead appends the observed counts and mutants here.)

## Group B — built and verified 2026-11-29, base `d5d02f70`

Facts from the lead's build (D-34008, D-34002):

- **What the user sees.** When the exercise picker opens over a workout
  that already holds exercises, its first rows are those exercises in the
  workout's order, one row per slot, in the primary (filled) button style; a
  tap on one moves the workout to that exercise and adds nothing, and hands
  the session back like any pick. Below them is the usual A-to-Z list
  without the exercises the workout already holds (grouped Recommended /
  Other as before). The menu's Add Exercise list is unchanged: it offers the
  whole list and a pick appends a slot at the end, so a superset can still
  be built. This is Apple's `WatchExercisePickerView` behaviour.
- **Where.** `WatchSessionStartPaths.inSessionRows`,
  `availablePickerExercises` and `selectExercise(slotId)`
  (`lib/watch/start/watch_session_start_paths.dart`), and
  `WatchExercisePickerScreen` (`lib/watch/start/watch_exercise_picker.dart`:
  the leading rows, `_select`, `keepPosition` keeping the whole list).
- **Tests.** `test/wear_picker_session_rows_test.dart`: `S-34017 the
  session's ladder is the leading rows and the list loses what the ladder
  holds`, `S-34017 no running workout: no leading rows, the whole list`,
  `S-34017 a superset keeps a row per slot`, `S-34017 selectExercise moves
  to a held slot and refuses a gone one`, `S-34003 the picker lists the
  workout's own rows first and never re-offers one`, `S-34003 a tap on the
  workout's own row moves to it and adds nothing`, `S-34003 a tap on an
  available row still appends and follows`, `S-34003 a ladder holding the
  whole list still shows its own rows, not the empty-list sentence`,
  `S-34003 two taps on the workout's own row inside one frame move once`,
  `S-34018 the Add list offers the whole list and appends at the end`.
  One older test body changed on purpose:
  `test/wear_exercise_picker_order_test.dart` (the compact-list order test
  that read Charlie after Bravo: the ladder's own Charlie now leads and the
  A-to-Z list no longer offers it again).

(The lead appends the observed counts and mutants here.)

## Group C

Not built.

## Group D

Not built.

## Group A observed output (lead, 2026-11-29, base `1900babc`)

- Start/shell tests before and after: 13 files, `+191 All tests passed`. Menu/rest/picker/shell files: `+241 All tests passed` before the new tests, `+69` on the five touched files after.
- New tests: `test/wear_start_order_test.dart` (4), `test/wear_start_restore_shell_test.dart` (2), four in `test/wear_menu_screen_test.dart`, three in `test/wear_ambient_screen_test.dart`.
- Mutation pass: 20 one-line mutants over `watch_start_screen.dart`, `wear_app.dart`, the menu, rest, picker and copy files. First pass: 17 killed, 3 survived (arrival counter not bumped, revision not passed to the screen, caption text changed). Added a through-the-shell S-34013 test and a literal `Rest` assertion; all 20 killed on re-run.
- Full suite `flutter test`: `+10466 ~4: All tests passed!`. `flutter analyze`: 174 issues (the baseline; one unused import in a new test was removed). `test/ui_standards_contract_test.dart` and `test/docs_indexing_contract_test.dart`: `All tests passed`. Hive-import invariant grep: empty.
- Not seen: how the one scrolling Start list, the `Rest` caption and the action-first questions look and feel on a real Wear watch (owner check 58). The menu's top list icon (Apple) was not built (D-34007, Wear-only keep).

## Group B observed output (lead, 2026-11-29, base `d5d02f70`)

- Picker/Start/shell tests before and after: 10 files, `+151 All tests passed`. One older test body changed on purpose: `test/wear_exercise_picker_order_test.dart` S-31227 (the ladder's own Charlie now leads and is not offered again).
- New file `test/wear_picker_session_rows_test.dart`: 4 plain tests (S-34017), the screen cases S-34003 (own rows first, tap moves and adds nothing, an available tap still appends, a ladder holding the whole list at 400 and 192 dp, two taps in one frame), and S-34018 (the Add list keeps the whole list and appends): `+11 All tests passed` with the reviewer's two follow-ups.
- Mutation pass: 13 one-line mutants over `watch_session_start_paths.dart` and `watch_exercise_picker.dart`. 11 killed, 2 survive and are not observable: the `if (_adding) return;` guard in `_select` (a second tap inside one frame never reaches the handler in the widget tester; it is the same guard and field `_add` uses, held by S-28134), and the compact-branch condition `isCompact && !nothing` (with leading rows and no available rows the Column branch draws the same rows; only the hint's place differs).
- Review: APPROVE with CHANGES-level docs finding fixed (`docs/wear_os_app.md` said the in-workout rows were not built; sentences changed, file kept under the 80% band at 52,369 bytes, 59 bytes of room: it needs a split before its next edit).
- Full suite: `+10476 ~4 -1` with the one red being the docs size band after the first docs edit (fixed, `test/docs_indexing_contract_test.dart` and `test/ui_standards_contract_test.dart` `+54 All tests passed`). `flutter analyze`: 174 issues (baseline). Not seen on a real watch: the picker over a workout the phone filled (owner check 58).
