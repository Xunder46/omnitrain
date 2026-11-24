# Review: plan 316 (the Wear rest screen's two lines and Next) · P1–P5 · fc0f3c4e..working tree

Verdict: APPROVE
Counts (the governor's run, per the brief and the evidence file — the brief says run no test): `flutter analyze` 174 issues, 0 errors (baseline 174); `test/wear_rest_labels_test.dart` 29 tests green (Mock and Hive); `test/wear_rest_labels_screen_test.dart` 10 tests green; the 8 reader files green, two text finders changed; the watch/wear reader suite clean except the known flaky Hive pair in `test/wear_exercise_list_down_test.dart` under load; mutation pass 34 mutants, 27 killed, 7 judged equivalent; `plan-lint after` clean. No individual RED AT verdicts were given to this review; the red-reason analysis below is my own reading of each guard.
Diff vs Predicted Files: conforms — all 10 files are the plan's predicted set (2 docs, 4 production incl. the new rule file, 4 tests); nothing outside scope.

## 1. Parity with the Apple rule — OK

`deriveRestLabels` and `_RestLabelSlot` against `WatchRestLabels.swift`, rule for rule:

- **Slot validity**: Apple's `WatchCatalogExercise(slot:)` guard (`exerciseId` and `name` as Strings, `WatchRoutineRecords.swift:96-98`) ≡ Dart's `exerciseId is! String || name is! String → continue`; a skipped slot leaves `position` unset the same way on both stacks. ✓
- **Slot id fallback**: `(sessionExerciseId as? String) ?? "sx-\(exerciseId)"` ≡ `(slot['sessionExerciseId'] as String?) ?? 'sx-$exerciseId'` (`slotId` = `"sx-\(exerciseId)"`, `WatchRoutineRecords.swift:128`). ✓
- **Kind resolver**: Apple `RestLabelSlot.kind(of:capabilities:)` → `WatchEffortKind.resolved` over `precedence = ["hold","rounds","reps","sets","load","time","distance"]` (`WatchLoggingState.swift:55`) ≡ Dart `WatchEffortKind.ofSlot` over the identical `kindPrecedence` (moved verbatim from the old `_kindPrecedence`; the getter's old `_capabilities` per-element filter is reproduced bit for bit in `ofSlot`, `watch_logging_state.dart:486-489`). ✓
- **Entry counting per kind** (sets/holds/timed/rounds/efforts), **plan keys** (`plannedSets` counted by list length for a set slot only; `plannedEfforts` for a non-set slot only), **the `now` line**, **the three stay branches and their order** (planned-efforts stay → unplanned set → unplanned round), **the wrap modulo**, **the single-ladder → nothing-planned case**: structurally identical, branch for branch. ✓
- **`_wholePlan` vs Apple's `as? Int`**: Dart accepts any whole `num` ≥ 1 (a JSON `3.0` decodes to `double` 3.0 and reads as plan 3); Apple's `as? Int` rejects a float-typed NSNumber, so the same payload reads as absence. Not visible to a user: the wire schema pins `plannedEfforts` as an integer with `minimum: 1`, and the plan's input-reality checklist prescribes exactly the Dart reading ("read it as an int when it is an integral number, else treat as absent"). The rejection arms (0, 1.5, `'3'`) are pinned by the S-31610 planless test. Note only.
- **Capabilities cast**: Apple casts the whole array `as? [String]` (one non-string element empties it → set); Dart filters per element. Malformed payload only; invisible from a conforming phone. Note only.
- **`restLabels` in the state**: the no-session arm (`exerciseName ?? 'No exercise'`), the singular noun (`roundsLabel` minus a trailing `s`) and `nextRound` built only for a round effort with no plan match Apple's (`WatchLoggingState.swift:647-668`) line for line; the state-side `_slotPlansEfforts` is redundant with the pure rule exactly as the lead's equivalence judgment says (the rule never reads `nextRound` when `plannedEfforts > 0`). The S-31608 state test pins all three modality nouns (Period / Interval / Round).

No difference a user can see.

## 2. Next and the rest, in the shell — OK

- **`_next` → `leaveRest` → `widget.onNext()` = `_endRest` → `endRest()` again**: silent. `stopTimer` returns early when the timer is null or already stopped (`watch_session_engine.dart:2203`) — no second timer row, no second rest emission; that idempotence is pre-existing and pinned (`watch_session_engine_test.dart:2824`, "a replayed end emits no second…"). ✓
- **Refused or slow jump**: `leaveRest` captures `restLabels.nextSlotId` BEFORE awaiting `advance`, then ends the rest unconditionally. A refusal (or a slow jump) leaves the session where it is, and the shell's rebuild in `_endRest` builds the pager on the session's current exercise — never the wrong one. A phone event that ends the rest during the `await` hits the same idempotent `stopTimer` when `leaveRest` proceeds. The rest screen stays up for the whole await (isResting stays true until `endRest` runs). ✓
- **What `_menu.jump` refuses**: `!_isActive || isLocked` (an elapsed/hold/round work clock running) or `selectExercise` returning null (slot gone) — `watch_menu_state.dart:147-150`; on every refusal the rest still ends, so the user always leaves the rest. ✓ (pinned: the S-31612 refused-jump test, the S-31614 refused-advance test).

## 3. Layout and design system — OK

- Standards: shape set explicitly from `OmniTheme.buttonBorderRadius`, colours only from the scheme/text theme, no raw Card/SnackBar/IconButton, `Semantics(hint:)` is additive over the button's own label, sizes come from `OmniTheme`/`WatchLayout` tokens (`WatchLayout.compactButtonHeight = 40`, `watch_controls.dart:22`). The compact pattern (40 dp + `shrinkWrap`) is the same one `watch_start_screen.dart`, `watch_logging_screen.dart:442-447`, the summary and the rating screens use. The new `EdgeInsets.only(bottom: 4)` is a layout inset in the class of `surfaceInsetCompact`, not a token violation. No hex literals.
- **PR banner overlap**: the `Positioned(top: 0)` banner overlay over the column's first child is the pre-existing arrangement (the banner drew over the exercise name before this change too, and the plan's slot-competition line names it); the change makes the `now` text smaller, not the overlap new. Not a defect.
- **Clock scaling at 192 dp**: a precise factor is not derivable statically (it depends on the live text metrics and the calories line's presence); `BoxFit.scaleDown` only shrinks, never enlarges. S-31613 pins no-overflow and the vertical order at 192 with the long fixture name; the FittedBox itself is load-bearing in the calories reader (the evidence's 12 px overflow at 192x110), so the scaling is guarded — by the reader file, not by a new test that fails without it. Acceptable.
- **`maxLines: 2` + ellipsis**: enough for the fixture's 28-character name at 192 (pinned); a longer translated or user-named exercise ellipsises on line 2 rather than overflowing. No doc claims otherwise. OK.

## 4. Tests — OK

- **S-31611**: built through the engine (`createSession` → `log()` → `applyMessage`), asserts the exact S-31601 labels, then the phone's set arriving moves the line to `Set 2 done` / `Next set: Set 3 of 3`. The carrier is a `session_snapshot` (re-stating the wrist's entry plus one), not the plan's `observations_up` wording — the snapshot is the inbound carrier the plan's own audit names for the phone's state, and the test's comment pins the re-statement-never-doubles property. Genuine; carrier-name deviation noted, not a defect.
- **S-31612**: the order guard asserts `surface.isResting` is TRUE inside `advance` — the rest really is still running during the jump; `calls == ['sx-b']` pins ask-once with the right id; refused and sets-left arms are separate tests. All arms of `advance`'s return value covered.
- **S-31615**: a genuinely NEW engine and surface over the same store (`restored = _engine(store…); restore()`), under both the Mock and Hive groups; both the S-31601 set lines and the S-31606 hold lines asserted after the restore. Hive opened in `setUp`, closed in `tearDown`, temp dir per test.
- **Screen tests**: the vertical order is asserted by rects (now bottom ≤ clock top ≤ … ≤ button top) and the button height pinned per size (compact 40 at 192/227, roomy at 800x600) — would fail without the layout change. No `pumpAndSettle`, no real `Future.delayed`; every tree handed back with a final `SizedBox` pump.
- **S-31614e** (the shell passes the menu's jump): would fail without the `advance: _menu.jump` argument — the default `_stay` never moves, so the logging surface after Next would still show Alpha and `find.text('Bravo Row')` would find nothing. X05's verdict confirmed.
- **S-31616**: the hint asserted for both arms (plan-met and sets-left), read off the wrapper Semantics.
- **Arms without a test**: one. The screen's default `advance` (`_stay`) has its "still ends the rest" arm pinned (the existing reader test taps Next on a screen built without `advance`), but its "never moves" arm is unpinned: no test taps Next on a plan-met multi-exercise ladder with the default advance and asserts the session stayed (the reader fixture is a one-slot ladder, where `nextSlotId` is null and the arm is unobservable). [Minor, coverage] `test/wear_rest_labels_screen_test.dart` — Fix: one test building the bare screen over the met Alpha/Bravo ladder, tapping Next, asserting `sx-a` unchanged. Guard: that test.

## 5. Docs and reader edits — OK

- The `docs/wear_os_app.md` paragraph cites six test names; all six exist verbatim, including the interpolated `S-31613 the rest screen draws the two lines at 192 dp` and the group-qualified `with the plan met it moves and ends the rest` under `S-31614 Next opens the exercise the line names`. Every behaviour sentence is true against the code: the numbers come from the plan keys, Next moves first, sets-left or a refused jump only ends the rest, Next keeps Log's 40 dp compact height (pinned by S-31613's height assertion), the clock block scales down (pinned by S-31613's fit plus the calories reader's overflow). No sentence claims something no test pins without marking it.
- Owner check 34 reads true against the rule and the tests; the hold line `Next set: Hold 2 of 3` is S-31606's pinned words.
- The reader edits are honest: both fixtures log exactly one set on `sx-bench` (capabilities `['reps','sets','load']`, no declared kind → set), so the new compound text `sx-bench · Set 1 done` is the exact string the now line draws, and the old bare `find.text('sx-bench')` would find nothing after the change. The edits strengthen the finders rather than weaken them.

## Assumption Log rulings

- A-1 (copy Apple exactly, `Next set:` prefix for any staying effort) — **ratify**: the words are verbatim against `WatchRestLabelCopy` and the Swift stay branches.
- A-2 (slot maps carry the plan keys unchanged; a wrist-started session reads as unplanned) — **ratify**: S-31611 proves the engine path and S-31615 the Hive round-trip of both plan keys.
- A-3 (scope budget) — **ratify**: 10 files, all in the predicted set; the two new test files dominate the insertions.
- A-4 (plan numbering) — outside this review's scope; not checked.

## Docs delta

- `docs/wear_os_app.md` MODIFIED (the elapsed rest and one Next → what you just did…) -> applied (marker matches the table verbatim)
- `docs/wear_os_app.md` ADDED (The rest surface names what you just did and what comes next) -> applied
- `docs/wear_os_app.md` ADDED (34. (owner) on a real Wear watch paired with a phone) -> applied
- `docs/wear_os_app_verification.md` ADDED (`test/wear_rest_labels_screen_test.dart`) -> applied
- Doc edit the table does not name: `docs/wear_os_app_verification.md` also gained an entry for `test/wear_rest_labels_test.dart` (accurate — the file exists and the description matches its groups; the table should have named it).

## Scenario coverage

S-31601 -> `test/wear_rest_labels_test.dart` `S-31601 a set under its plan stays on the slot` (+ the nothing-logged twin) | S-31602 -> `S-31602 a met plan moves Next to the following exercise` | S-31603 -> `S-31603 a met following plan is named by name alone` | S-31604 -> `S-31604 the wrap: the last is followed by the first` (both arms) | S-31605 -> `S-31605 one exercise: the unplanned line, then nothing planned` | S-31606 -> `S-31606 a hold counts holds and reads its own word` (both arms) | S-31607 -> `S-31607 an interval counts intervals and reads its own word` (both arms) | S-31608 -> the pure-rule test + `S-31608 the state names the round the way the modality does` | S-31609 -> `S-31609 an empty ladder and a nameless slot say nothing` | S-31610 -> four S-31610 tests (never-mix, planless values, past-the-plan, foreign plannedSets) | S-31611 -> the engine-path test, Mock + Hive | S-31612 -> three engine-path tests (order, refused, sets-left), Mock + Hive | S-31613 -> the three-size loop in `test/wear_rest_labels_screen_test.dart` | S-31614 -> four screen tests (met, sets-left, refused, order) + the shell test | S-31615 -> two restore tests × Mock and Hive | S-31616 -> two hint tests. None MISSING.

## Overall

APPROVE — no blocker, no major; one Minor: the screen's default `advance` never-move arm has no test that could observe it (a plan-met multi-exercise ladder, bare screen, tap Next, assert the session stayed). Plus two stack-parity notes (`_wholePlan`'s num tolerance and the per-element capabilities filter) that a conforming phone can never reach, and one carrier-name deviation in S-31611's wording (snapshot, not `observations_up`). Owner-visible changes to carry to the owner, none hidden: the compact Next button is now 40 dp (the doc names it), the clock block scales down to fit (named), and the `now` line dropped from `labelLarge` to `labelMedium` with a two-line cap (content documented, the type-size change not named in the docs).
