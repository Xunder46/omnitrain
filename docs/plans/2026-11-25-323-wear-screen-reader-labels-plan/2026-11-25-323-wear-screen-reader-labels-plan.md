# Plan 323 — The Wear wrist says what a screen reader needs to hear, and its food button reads `Nutrition` (series 310-314 follow-up, audit item 10)

Status: built, reviewed (APPROVE) and committed 2026-11-25 (seeded 2026-11-25), one unit in two builder runs plus one tests-only fix. Base commit: `9d3e0d3a` (the seed; code base `de6f4de6`). Analyze baseline: 174 issues, 0 errors (measured again after the build: 174 / 0). Owner default taken 2026-11-25 ("Yes, seed item 10"): copy the Apple wrist's words where Apple has them; where Apple has nothing (the page count, the food row) say the plain thing. One wording change is user-visible to everyone, not only to a screen reader: the Start button `Log food` becomes `Nutrition` (D-32301), the owner confirms it when the plan is accepted.

## What the audit found

Audit item 10 said: the food button reads `Log food` where Apple says `Nutrition`, and "Semantics labels missing on Start, menu, pager and the logging values (Apple has them on 9 views)". Read against the code on 2026-11-25 the second half is partly stale: since the audit the Wear wrist gained spoken labels on the modality grid (plan 314), the picker's group headers (315), the Syncing row (322), the calories line and the Next hint (305, 316), the PR banner, the water bar, the summary rows and the rating numbers. A flat Material button with a text label already reads its text, so the Start, menu and nutrition buttons need nothing. What a screen reader still gets wrong, observed in `lib/watch/`:

1. **Logging value rows** (`watch_logging_screen.dart` `_row`): the label, the number and the unit are three separate nodes, so `Load`, `60.0`, `kg` are read one by one. Apple speaks one phrase, `Weight 60 kg` (`WatchLoggingView.swift` 349-350).
2. **Rest clock** (`watch_rest_screen.dart` build): the elapsed time is a bare `1:05`, read as "one colon zero five". Apple names it `Rest time` and speaks `1 minute 5 seconds` (`WatchRestView.swift` 86-88, `WatchSpokenText.duration`).
3. **Rating numbers and Confirm** (`watch_effort_rating_screen.dart`): the numbers are named `3 of 5`, Apple says `Rating 3 of 5`; Confirm has no hint (Apple: `Saves your rating`, `WatchEffortRatingView.swift` 102).
4. **Finish/Discard question** (`watch_menu_screen.dart` `_ConfirmScreen`): the title is plain text; Apple marks it as a heading (`WatchMenuView.swift` 317).
5. **Page count** (`watch_logging_screen.dart` header, `n/N`): read as "2 slash 3". Apple's pager has no spoken label, so this one goes beyond parity (D-32305).
6. **Food rows** (`watch_nutrition_screen.dart` `_FoodRow`): the chosen food is shown by a border only, and the calories are a bare number next to the name. A screen reader hears neither that a row is chosen nor a unit. Apple has no label here either (D-32306).

The Start screen's own status, problem and notice lines are plain text and read fine; nothing changes there except the one button word.

## Goal and acceptance

A screen reader on a Wear watch says: `Load 60.0 kg` (label, number, unit, no trailing space when there is no unit) for each logging value, still with the `Less Load` / `More Load` buttons beside it; `Rest time, 1 minute 5 seconds` on the rest clock; `Exercise 2 of 3` for the page count; `Rating 3 of 5` for each rating number, selected state kept, and `Saves your rating` as Confirm's hint; the Finish/Discard title as a heading; and each food as `Oatmeal, 150 kilocalories`, chosen or not chosen. The Start screen's food button reads `Nutrition` in both layouts.

Acceptance: S-32301..S-32309 green and each guard red without its change; `flutter analyze` at most 174 issues, 0 errors; no new red in the watch/wear reader set; Docs delta applied. Not provable here: owner check 40 (TalkBack on a real watch).

## Decision Ledger

| ID | Decision | Backing |
|---|---|---|
| D-32301 | `WatchStartScreen.logFoodLabel` is `'Nutrition'` (the constant keeps its name: 14 places in 8 files read it, and renaming it is churn with no user effect). Apple's word, `WatchStartView.swift` 108. The phone's own `Log food` texts (stats fuel card, nutrition trend card) are phone screens and stay. | `watch_start_screen.dart` 101; `WatchStartView.swift` 108, 210 |
| D-32302 | New `lib/watch/widgets/watch_spoken_text.dart`: `abstract final class WatchSpokenText` with `duration({required int seconds})` (the Swift port: hours, minutes, seconds in that order, zero units dropped, singular for 1, a total of 0 or less is `0 seconds`), `rating(int value, {required int highest})` = `Rating $value of $highest`, and `String? page(String? label)` turning `n/N` into `Exercise n of N` (null for null or anything that is not two whole numbers around one slash). The calories and PR sentences stay where they are (already correct, shared with tests as they are). | `WatchSpokenText.swift` 14-35 |
| D-32303 | Logging value row: one `Semantics(label: '<label> <value> <unit>'.trim(), excludeSemantics: true)` around the row's centre `Column` only; the two step buttons and the drag/crown listeners are untouched. No button trait: a Wear value row has no tap action (only the steps, the drag and the crown), unlike Apple's tile. A measured row reads the same. | `watch_logging_screen.dart` 417-441; `WatchLoggingView.swift` 349-350 |
| D-32304 | Rest clock: `Semantics(label: 'Rest time', value: WatchSpokenText.duration(seconds: restElapsedSeconds ?? 0), excludeSemantics: true)` around the clock `Text` only (the calories node beside it is separate and unchanged). No `liveRegion`: Flutter would announce every second; Apple's `updatesFrequently` has no Flutter twin and the right Flutter behaviour is a node that holds the current value when read. | `watch_rest_screen.dart` 143-155; `WatchRestView.swift` 86-88 |
| D-32305 | Page count: `Semantics(label: WatchSpokenText.page(label) ?? label, excludeSemantics: true)` around the `n/N` `Text`. Beyond Apple (its pager has none), cheap, and the swipe itself stays unreachable by a screen reader exactly as on Apple; the menu reaches every exercise. Not built: an accessible swipe action. | `watch_logging_screen.dart` 268-272 |
| D-32306 | Food row: one `Semantics(button: true, selected: isSelected, label: '$label, $calories kilocalories', excludeSemantics: true)` with `onTap` around the row's button. A choice a screen reader can hear; Apple has nothing, so the sentence is ours (singular `1 kilocalorie`). | `watch_nutrition_screen.dart` 208-263 |
| D-32307 | Rating: each number's label is `WatchSpokenText.rating(value, highest: WatchEffortRatingCopy.highest)`; Confirm is wrapped in `Semantics(hint: 'Saves your rating')`. The group's `No rating` value is not ported (the selected flag already says which number is chosen). | `watch_effort_rating_screen.dart` 130-137, 180-184; `WatchEffortRatingView.swift` 74, 85-102 |
| D-32308 | Finish/Discard question title: `Semantics(header: true, child: Text(title))`. | `watch_menu_screen.dart` 270-283; `WatchMenuView.swift` 317 |
| D-32309 | Technical, stated not asked: no state, wire, storage, Kotlin or timer change; no new ticker (the rest node reads the value the screen already rebuilds each second); the exercise-list and summary labels already exist and are not touched. Not built: `Semantics` increase/decrease actions on the value rows, an accessible pager swipe. | `watch_rest_screen.dart` 56 |

## Input-reality checklist

- **Writers/units.** Pure presentation: the spoken sentences are derived at build from the values the screens already hold. Units: `field.unitLabel` (kg, lb, km, mi…) comes from the phone's preferences and is spoken as the screen shows it; calories are kilocalories.
- **Lifecycle.** The rest node holds the value of the last rebuild (the screen already rebuilds each second); a screen reader reading at second 65 says `1 minute 5 seconds`, at 125 `2 minutes 5 seconds`. A page turning replaces the whole logger page, so the page node is new with it.
- **Settings changing while open.** A units change rebuilds the rows; the label is built from the same field object as the text, so both change together (S-32304 changes the unit).
- **Time edges.** 0 s is `0 seconds`; 60 s `1 minute`; 3600 s `1 hour`; 3661 s `1 hour 1 minute 1 second`; a negative reading `0 seconds`.
- **Load cost.** A few `Semantics` nodes; no timer, no extra rebuild.
- **Wording.** Apple's where it has one (`Load 60.0 kg`, `Rest time`, `Rating n of 5`, `Saves your rating`, `Nutrition`); no "iPhone".
- **Slot competition.** No layout change: `Semantics` adds no size. The compact logging rows scale down inside a `FittedBox`; the label node sits inside the scaled child and is not affected.

## Scenarios

Fixtures: `test/wear_logging_layout_test.dart` (`_kindSession`, the channel mocks, `_open`, `_setView`) for the logging, pager and rest screens; `test/wear_effort_rating_screen_test.dart` for the rating and the menu End flow; `test/watch_nutrition_quick_log_test.dart` or `test/wear_water_bar_test.dart` for the food screen; `test/wear_start_screen_compact_test.dart` `_Paths` for Start. State tests are plain `test()`; screen tests are `testWidgets` with explicit pumps (the shells own periodic timers: no `pumpAndSettle`, no real `Future.delayed`), `tester.ensureSemantics()` disposed before the end of the test.

| ID | Fixture | Expect | Fails without the change because |
|---|---|---|---|
| S-32301 | `WatchStartScreen` in the roomy (300x300) and compact (192x192) layouts, `onOpenNutrition` set; then a tap | `find.text('Nutrition')` finds one widget, `find.text('Log food')` none; `WatchStartScreen.logFoodLabel == 'Nutrition'` (a literal, so the constant cannot drift with the test); the tap calls the callback | the button reads `Log food` and every existing test reads the constant, so none notices |
| S-32302 | `WatchSpokenText.duration` for 0, 1, 59, 60, 65, 3600, 3661, 7325, -5 | `0 seconds`, `1 second`, `59 seconds`, `1 minute`, `1 minute 5 seconds`, `1 hour`, `1 hour 1 minute 1 second`, `2 hours 2 minutes 5 seconds`, `0 seconds` | the helper does not exist |
| S-32303 | `rating(3, highest: 5)`; `page('2/3')`, `page('10/12')`, `page(null)`, `page('x')`, `page('2/3/4')`, `page('/3')` | `Rating 3 of 5`; `Exercise 2 of 3`, `Exercise 10 of 12`, null, null, null, null | the helper does not exist |
| S-32304 | the logging screen with a load 60 kg row, a reps row (no unit) and a distance row, at 390x844 and compact 192x192; then the phone's unit set to lb | the node for the weight row has label `Load 60.0 kg`, the reps row `Reps 8` (no trailing space), the distance row its own; `find.bySemanticsLabel('60')` finds nothing (children excluded); the `Less Load` / `More Load` buttons still found by label and still change the value; after the unit change the label says `lbs` | the row is three separate nodes |
| S-32305 | the pager with three exercises, the second current; then one exercise only | a node `Exercise 2 of 3`; with one exercise no page node and no `1/1` | the label reads `2/3` |
| S-32306 | the rest screen with a persisted rest of 65 s, then the clock moved +60 s and one tick pumped; the calories line present | the clock node label `Rest time`, value `1 minute 5 seconds`, then `2 minutes 5 seconds`; the calories node unchanged and separate; no node carries `liveRegion` | the clock is a bare `1:05` |
| S-32307 | the rating screen, nothing picked then 4 picked | the numbers read `Rating 1 of 5` … `Rating 5 of 5`, the picked one selected; Confirm's node has hint `Saves your rating`; the old S-28509 expectation (`N of 5`) is updated to the new words in the same change | the numbers read `4 of 5` and Confirm has no hint |
| S-32308 | the menu's End with work logged (Finish question) and with nothing logged (Discard question) | the title node of each carries the header flag | the title is plain text |
| S-32309 | the food screen with two foods, the first chosen, the second not, one food at exactly 1 kilocalorie | the chosen row's node has `selected`, label `<name>, <n> kilocalories`; the other not selected; the 1 kcal food reads `1 kilocalorie`; a tap on a row still chooses it | the row is a bare button, selected by border only |

Readers of the changed code (run the touched ones after each phase): `test/wear_effort_rating_screen_test.dart` (S-28509 changes), `test/wear_logging_layout_test.dart`, `test/watch_logging_surfaces_test.dart`, `test/watch_logging_stepping_test.dart`, `test/wear_logging_bezel_test.dart`, `test/wear_pager_screen_test.dart`, `test/wear_rest_labels_screen_test.dart`, `test/wear_calories_test.dart` (the rest node beside the calories node), `test/wear_menu_screen_test.dart`, `test/watch_nutrition_quick_log_test.dart`, `test/wear_water_bar_test.dart`, `test/wear_start_screen_compact_test.dart`, `test/wear_start_connection_screen_test.dart`, `test/wear_modality_start_screen_test.dart`, `test/wear_diagnostics_shell_test.dart`, `test/wear_workout_summary_screen_test.dart`, `test/wear_app_test.dart`, and any test that finds by `bySemanticsLabel` (grep before the build). Grep `S-3230` and `D-3230` in `test`, `docs`, `watch`, `lib` before numbering: empty on 2026-11-25 (the older `S-323` of the importer tests is a different id).

Mutation pass by the lead: the label swapped to `Log food`; each duration unit dropped or pluralised wrongly; the zero case; `rating` words; the page parse (no slash, extra slash); the trailing space on a unit-less row; `excludeSemantics` removed on the row, the clock, the page and the food row; the clock value frozen at build 0; `liveRegion` added; the food `selected` flag reversed; the singular `kilocalorie`; Confirm's hint dropped; the header flag dropped.

## Phases

| Phase | Agent | Scope | Marks |
|---|---|---|---|
| P1 | `crew-builder-watch` | new `lib/watch/widgets/watch_spoken_text.dart` (D-32302), `lib/watch/start/watch_start_screen.dart` (the one constant), `lib/watch/logging/watch_logging_screen.dart` (D-32303, D-32305), `lib/watch/logging/watch_rest_screen.dart` (D-32304), `lib/watch/logging/watch_effort_rating_screen.dart` (D-32307), `lib/watch/logging/watch_menu_screen.dart` (D-32308), `lib/watch/nutrition/watch_nutrition_screen.dart` (D-32306), `lib/watch/app/wear_app.dart` (the doc comment word only), new `test/wear_spoken_text_test.dart` (S-32302, S-32303); exact code in the brief; no full suite | serial |
| P2 | `crew-builder-watch` | new `test/wear_screen_reader_labels_test.dart` (S-32301, S-32304..S-32309, copying a named harness block) and the S-28509 edit in `test/wear_effort_rating_screen_test.dart` | separate run, after P1 |
| P3 | `crew-docs-keeper` | `docs/wear_os_app_start.md`, `docs/wear_os_app.md`, `docs/wear_os_app_phone_settings.md`, `docs/wear_os_app_water_and_bests.md`, `docs/wear_os_app_verification.md`, plan evidence | after the lead's mutation pass; the brief names the owner-check list (40) |

## Docs delta

Stale-term sweep (`grep -rIn "Log food" docs | grep -v "docs/plans\|docs/history\|docs/releases"`): the live Wear hits are `docs/wear_os_app_start.md` 7 and 163, `docs/wear_os_app_water_and_bests.md` 15, `docs/wear_os_app.md` 100, 512 and 539; `docs/stats_screen.md` 415 is the phone's fuel card and stays. The hit at `docs/wear_os_app.md` 100 quotes a test's title (`S-28137 the Log food button opens...`) and stays as it is; the other five are MODIFIED rows. Rating sweep (`grep -rIn "N of 5" docs`): `docs/wear_os_app_phone_settings.md` 166 only.

| Doc | Change | Old marker | New marker | Backed by |
|---|---|---|---|---|
| `docs/wear_os_app_start.md` | MODIFIED | then `Sync`, `Log food`, `Diagnostics` | then `Sync`, `Nutrition`, `Diagnostics` | S-32301 |
| `docs/wear_os_app_start.md` | MODIFIED | plus Sync, Log food, Diagnostics and the phone hint | plus Sync, Nutrition, Diagnostics and the phone hint | S-32301 |
| `docs/wear_os_app_start.md` | ADDED | - | What a screen reader says | S-32304, S-32305, S-32306, S-32309 |
| `docs/wear_os_app_water_and_bests.md` | MODIFIED | bottom of the Log food screen | bottom of the Nutrition screen | S-32301 |
| `docs/wear_os_app_phone_settings.md` | MODIFIED | named "N of 5" for a screen reader | named "Rating N of 5" for a screen reader | S-32307 |
| `docs/wear_os_app.md` | MODIFIED | Log food; the bar sits at the bottom | Nutrition; the bar sits at the bottom | S-32301 |
| `docs/wear_os_app.md` | MODIFIED | `Log food` can be scrolled to and pressed | `Nutrition` can be scrolled to and pressed | S-32301 |
| `docs/wear_os_app.md` | ADDED | - | 40. (owner) on a real Wear watch paired with a phone, with TalkBack turned on | S-32304..S-32309 (owner check) |
| `docs/wear_os_app_verification.md` | ADDED | - | `test/wear_screen_reader_labels_test.dart` | S-32304 |
| `docs/wear_os_app_verification.md` | ADDED | - | `test/wear_spoken_text_test.dart` | S-32302 |

`docs/wear_os_app.md` is 51,111 bytes of its 52,428 byte band; the two word changes add 2 bytes and check 40 must stay under 900 bytes. The keeper reports the final size; if over the band, split a whole section (the diagnostics log is the largest) before committing.

## Progress

- [x] P1 spoken-text helper and the seven production edits
- [x] P2 screen-reader tests and the S-28509 edit; mutation pass 24 of 24 killed
- [x] P3 docs, review, full suite, commit
- [ ] Owner check 40 (TalkBack on a real Wear watch, APK reinstalled)

## Assumption Log

- A-1 (lead, 2026-11-25): the audit's "Semantics missing on Start, menu, pager" was read against the code and is mostly stale or not needed (flat labelled Material buttons read their text); the six real gaps are listed above. Observable behaviour for sighted users changes in one place only, the `Nutrition` word.
- A-2: `Nutrition` follows the Apple Start button. The Wear food screen has no heading of its own, so the button word is the only name the user sees for it; confirm at acceptance. Fallback: keep `Log food` and drop D-32301, S-32301 and the five MODIFIED rows.
- A-3: Flutter has no twin of Apple's `updatesFrequently`; the rest node is not a live region on purpose (D-32304). Whether TalkBack reads the rest clock sensibly on a real watch is owner check 40.
- A-4: scope guard (`pr-scope-guard`): about 120 production lines in eight files plus two test files; one unit, two builder runs.
- A-5: S-32301..S-32309 and D-32301..D-32309 are unused (`grep -rn "S-3230\|D-3230" test docs watch lib` empty, 2026-11-25).
