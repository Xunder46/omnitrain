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

## Group B

Not built.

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
