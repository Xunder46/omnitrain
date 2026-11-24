# Plan 316 — The Wear rest screen says what you just did and what comes next, and Next opens the exercise it names (series 310-314 follow-up, audit item 5, part 1)

Status: seeded 2026-11-23, planned as two units: 316a (the rule, the state and `leaveRest`; no screen) and 316b (the rest screen draws the two lines and Next uses `leaveRest`). Base commit: `8cbe523f`. Analyze baseline: 174 issues, 0 errors (re-measure before building). Owner defaults taken 2026-11-23 ("plan 316a with the defaults"): copy the Apple rule exactly; the set caption and plan-first values are plan 318, the sensor notices plan 319.

## What the audit found

The Apple rest screen (`watch/watchos/Sources/WatchSessionEngine/WatchRestView.swift` 55-160) shows the exercise just done with its set number (`Barbell Bench Press · Set 2 done`), the elapsed rest, and above the Next button what comes next (`Next set: Set 3 of 3`, or `Next exercise: Barbell Back Squat · Set 1 of 2`). Next moves to the exercise the line names when it names one (`WatchLoggingState.leaveRest(advance:)` 604-613, plans 51b, 79, 149, 243). The rule is the pure function `deriveRestLabels` (`WatchRestLabels.swift` 137-229). The Dart wrist (`lib/watch/logging/watch_rest_screen.dart` 82-130) shows only the exercise name, the clock, the calories line and Next; Next always returns to the same exercise (`wear_app.dart` `_endRest` 323). The Dart wrist never reads the phone's plan: `grep -rn "plannedSets\|plannedEfforts" lib/watch` finds nothing, although the slot maps the engine stores already carry both keys when the phone sent them (`lib/state/watch/watch_session_adoption_bridge.dart` 320; `watch/sync_protocol/PROTOCOL.md` 333-347).

## Goal and acceptance

During a rest the Wear screen shows, in plain words: the exercise you just did (with `· Set k done` after a set), the rest clock, and one line saying what Next does: `Next set: Set 3 of 3` while sets are left, `Next exercise: <name>` or `Next exercise: <name> · Set 1 of 2` when the exercise's plan is met, and the Apple words for nothing planned. Next opens the exercise the line names and ends the rest; when the line names no exercise it only ends the rest. Counts come from the phone's plan; with no plan the lines still work with no `of N`.

Acceptance: S-31601..S-31616 green and each guard red without its change; `flutter analyze` at most 174 issues, 0 errors; no new failure in the watch/wear reader set against a clean checkout; Docs delta applied. Not provable without a real watch: owner check 34.

## Decision Ledger

| ID | Decision | Backing |
|---|---|---|
| D-31601 | Port `deriveRestLabels` rule for rule into a new `lib/watch/logging/watch_rest_labels.dart` (`WatchRestLabels {now, next, nextSlotId}`, `WatchRestLabelCopy`, `deriveRestLabels`). Words verbatim from Apple: `Next set: `, `Next exercise: `, `Nothing planned next`, `No exercise`, `· Set k done`, kind words `Hold`, `Interval`, the modality's round noun (singular). | `WatchRestLabels.swift` 31-48, 137-229 |
| D-31602 | The effort kind of a slot is resolved by ONE function shared by the labels and `WatchLoggingState.effortKind` (declared kind if valid, else the capabilities' kind, else `set`), so the two cannot drift. Add `WatchEffortKind.ofSlot(slot, capabilities)` (name free for the builder) and make the getter call it. | `WatchRestLabels.swift` 85-92 (`RestLabelSlot.kind(of:)`, "the mirror of `WatchLoggingState.effortKind`"); Dart `watch_logging_state.dart` 374-389 |
| D-31603 | `WatchLoggingState.restLabels` is derived on every read from the engine's session slots, `engine.entries` and the session's `currentExerciseIndex`, never stored, so a set the phone logs during the rest is counted. `nextRound` ("Period 2") is passed only for a round effort with no `plannedEfforts`; the round noun is `roundsLabel` with a trailing `s` dropped. | `WatchLoggingState.swift` 647-668; Dart `nextRoundNumber` 394, `roundsLabel` 391 |
| D-31604 | `WatchLoggingState.leaveRest({required Future<bool> Function(String slotId) advance})`: read `restLabels.nextSlotId`; when there is one and `advance` returns true the session has moved; THEN end the rest; return the slot id moved to, else null. Move first, end after (the shell swaps the rest screen for the logger the instant the rest ends). | `WatchLoggingState.swift` 596-613 |
| D-31605 | `WatchRestScreen` gains `advance` (default: never moves) and its Next calls `leaveRest`; `wear_app.dart` passes `_menu.jump`. A refused jump (a work clock is running, the slot is gone) leaves the session where it is and still ends the rest. `onNext` keeps re-reading the ticker. | `watch_menu_state.dart` 147-150; `wear_app.dart` 323, 471 |
| D-31606 | Layout: the top line is the `now` label (up to two lines, scaled down to 0.8 before it is cut), the clock stays the centre, the calories line stays under it, the `next` line (up to two lines, same scaling) sits directly above the Next button. When room is short the order that wins is clock, next line, now line, calories. Measured at 192, 227 and 300 dp by a probe before the screen test is written. The Next button carries the `next` text as its semantic hint. | `WatchRestView.swift` 70-160; plan 28b layout rules (`wear_os_app.md` 248-256) |
| D-31607 | Out of scope: the logging header's `Set k of N` and starting values from the plan (plan 318), the sensor notices and the summary note (plan 319), any change to rest pings or the rest clock. A slot with no plan reads as an unplanned set (`Next set: Set 2`), exactly as Apple. | audit item 5 |

## Input-reality checklist

- **Writers/units.** One reader (`restLabels`), several writers of what it counts: the wrist's own log, the phone's entries and corrections folded into `engine.entries`. Counts are whole numbers of entries; `plannedEfforts` arrives as a JSON number (read it as an int when it is an integral number, else treat as absent, as `minimum: 1` forbids 0).
- **Lifecycle.** A set logged by the phone during the rest changes the lines on the next tick (derived on read). A relaunch restores slots with their plan keys from the store (checked under Hive, S-31615). A rest left over from a finished session shows nothing (existing S-rest test). A phone `structure_change` that removes the named exercise while Next is pending: the jump is refused (`selectExercise` returns null), the rest still ends.
- **Settings changing while open.** None read (words are fixed).
- **Time edges.** None (counts, no clock).
- **Load cost.** One pass over the ladder (at most dozens of slots) and the entries (hundreds) once per second on the rest screen's existing tick.
- **Wording.** All words are Apple's; the screen text for a long exercise name wraps to two lines and scales to 0.8.
- **Slot competition.** The rest screen has the personal-record banner overlay on top (`WatchPersonalRecordBanner`), the calories line and the Menu strip under it; the added `next` line and the two-line `now` label must fit at 192 dp without overflow (S-31613).

## Scenarios

Fixture names are unusual on purpose: `Alpha Press` (id `a`), `Bravo Row` (id `b`), `Charlie Plank` (id `c`). Slots are the engine's slot maps (`sessionExerciseId`, `exerciseId`, `name`, `capabilities`, optional `effortKind`, `plannedSets` as a list of `{reps, loadKg}` rows, `plannedEfforts`). `n set` = n entries of kind `set` for the slot. Expected values were derived with a throwaway port of the Apple rule (`/private/tmp/claude-501/s316/derive.py`).

| ID | Fixture | Expect (`now` / `next` / `nextSlotId`) | Fails without the change because |
|---|---|---|---|
| S-31601 | pure rule: Alpha Press (set, plannedSets 3 rows, 1 set), Bravo Row (set, plan 2, none logged); current Alpha | `Alpha Press · Set 1 done` / `Next set: Set 2 of 3` / null | the function does not exist |
| S-31602 | same, Alpha has 3 sets (plan met) | `Alpha Press · Set 3 done` / `Next exercise: Bravo Row · Set 1 of 2` / `b` | the function does not exist |
| S-31603 | Alpha 3 sets (met), Bravo 2 sets (met) | next `Next exercise: Bravo Row` (a done exercise is named by name alone), slot `b` | a done following exercise would show a stale count |
| S-31604 | wrap: current Bravo (2 of 2 sets), Alpha 3 of 3 / and a second case Alpha 1 of 3 | `Bravo Row · Set 2 done` / `Next exercise: Alpha Press` / `a`; second case `Next exercise: Alpha Press · Set 2 of 3` / `a` | the last exercise would announce nothing |
| S-31605 | one exercise, plan 0 (free), 1 set | `Alpha Press · Set 1 done` / `Next set: Set 2` / null; and one exercise with plan 3 met: `Nothing planned next` | no plan would crash or say `of 0` |
| S-31606 | Charlie Plank (declared `drill`, `plannedEfforts` 3, 1 `hold` entry), Bravo plan 2 none logged; current Charlie | `Charlie Plank` / `Next set: Hold 2 of 3` / null; with 3 holds: `Next exercise: Bravo Row · Set 1 of 2` / `b` | a hold would count sets or never name its own count |
| S-31607 | timed slot (declared `timed`, `plannedEfforts` 2, 1 `timed` entry): `Next set: Interval 2 of 2`; with 2: moves to Bravo | words `Interval` | the kind word is missing |
| S-31608 | round slot with no plan, caller `nextRound` `Period 2`, noun `Period`; and a planned round (`plannedEfforts` 2) with 1 round | `Next set: Period 2` / null for the unplanned one; `Next set: Period 2 of 2` / null for the planned one | a planned round would show the unbounded line |
| S-31609 | no valid slot / empty ladder | `No exercise` / `Nothing planned next` / null | an empty ladder would throw |
| S-31610 | plans of the other kind are ignored: a `set` slot carrying `plannedEfforts` 5 reads `plannedSets`; a `drill` slot carrying `plannedSets` reads `plannedEfforts` | both ignore the foreign key | the two keys would mix |
| S-31611 | the engine path: a session built through the engine (`createSession` with the slots), 1 set logged through `WatchLoggingState.log()` with a rest started | `restLabels` equals S-31601; the phone's set arriving through the importer path (a phone `session_snapshot` carrying one more set entry for the same slot) during the rest moves it to `Set 2 done` / `Next set: Set 3 of 3` | the state getter does not exist |
| S-31612 | `leaveRest` order: plan met (S-31602), a recording `advance` | `advance` called once with `b` BEFORE the rest row stops; the returned id is `b`; rest ends; with `advance` returning false: returns null, the session stays on Alpha, the rest still ends; with sets left (S-31601): `advance` is never called, returns null, rest ends | Next would not move, or would end the rest first (the shell would rebuild the logger on the old exercise) |
| S-31613 | screen: S-31602 at 800x600, 227x227 and 192x192, long name `Single-Leg Glute Bridge Hold` for Alpha | the `now` text and the `next` text are on screen, no overflow (`tester.takeException()` null), the `next` line sits above the Next button, the clock is between the two lines, the Next button keeps its height (roomy `OmniTheme.buttonPrimaryHeight`, compact 40) | the screen shows only the name |
| S-31614 | screen: tapping Next on S-31602 | the session's current exercise is Bravo Row, the rest row is stopped, the logging surface shows Bravo Row; tapping Next on S-31601 keeps Alpha and ends the rest | Next always stays on the exercise |
| S-31615 | Hive: the same slots with plans stored, the engine restored from the store (relaunch) | S-31601 and S-31606 lines read identically after the restore (Mock and Hive groups both run S-31601..S-31612) | a plan key lost on restore would read as no plan |
| S-31616 | the Next button's semantic hint, and a state with no rest running (the logging surface is up) | the hint equals the `next` text; the rest labels are not drawn on the logging surface | the button carries no hint |

Readers of the changed code (all must stay green): `test/watch_rest_surface_test.dart` (S-161, S-162, S-163, S-332, S-336 and `the elapsed and exactly one control, Next`: its text finders may need the new two-line label), `test/watch_logging_surfaces_test.dart`, `test/wear_calories_test.dart`, `test/wear_pager_screen_test.dart`, `test/wear_phone_settings_test.dart`, `test/wear_personal_record_banner_test.dart`, and every `test/wear_*menu*`, `test/watch_logging_*`, `test/watch_menu_*` file (the lead runs `test/watch_*.dart` and `test/wear_*.dart` and compares by name with a clean checkout).

Mutation pass by the lead over every guard family (each branch of the rule: unplanned set, planned stay, plan met, following exercise done or not, wrap, single exercise; kind words; the foreign-key ignore; the `plannedEfforts` floor of 1; the round noun singular; the `max(planned, held+1)` rule; `leaveRest` order and the refused jump; the screen's hint; each layout size).

## Phases

| Phase | Agent | Scope | Marks |
|---|---|---|---|
| P1 (316a) | `crew-builder-watch` | new `lib/watch/logging/watch_rest_labels.dart`, `lib/watch/logging/watch_logging_state.dart` (`effortKind` via the shared resolver, `restLabels`, `leaveRest`) | exact code in the brief; no screen |
| P2 (316a) | `crew-builder-watch` | new `test/wear_rest_labels_test.dart` (S-31601..S-31612, S-31615; Mock and Hive) | after P1 |
| P3 (316b) | `crew-builder-watch` | `lib/watch/logging/watch_rest_screen.dart`, `lib/watch/app/wear_app.dart` | after the lead verifies 316a; layout probed at 192/227/300 dp first; exact code in the brief |
| P4 (316b) | `crew-builder-watch` | new `test/wear_rest_labels_screen_test.dart` (S-31613, S-31614, S-31616), reader fixes in the listed files only if their text finders break | after P3 |
| P5 | `crew-docs-keeper` | `docs/wear_os_app.md`, `docs/wear_os_app_verification.md`, plan evidence | after the lead's mutation pass over both units |

## Docs delta

Stale-term sweep (`grep -rIn "one Next\|elapsed rest and\|rest surface\|rest screen" docs | grep -v "docs/plans\|docs/history\|docs/releases"`): the Wear hits are `docs/wear_os_app.md` 96, 253, 311-314 and 398; the Apple hits (`docs/watch-app-*`, `docs/state_management/watch_surface_*`) describe the Apple wrist and stay.

| Doc | Change | Old marker | New marker | Backed by |
|---|---|---|---|---|
| `docs/wear_os_app.md` | MODIFIED | (the elapsed rest and one Next), and the nutrition quick-log. | (what you just did, the elapsed rest, what comes next and one Next), and the nutrition quick-log. | S-31613 |
| `docs/wear_os_app.md` | ADDED | - | The rest surface names what you just did and what comes next | S-31601, S-31602, S-31614 |
| `docs/wear_os_app.md` | ADDED | - | 34. (owner) on a real Wear watch paired with a phone | S-31614 (owner check) |
| `docs/wear_os_app_verification.md` | ADDED | - | `test/wear_rest_labels_screen_test.dart` | S-31613 |

## Progress

- [ ] P1 production (316a)
- [ ] P2 tests (316a)
- [ ] Lead verification, mutation pass (316a)
- [ ] P3 screen (316b)
- [ ] P4 tests (316b)
- [ ] Lead verification, mutation pass (316b)
- [ ] P5 docs
- [ ] Review and commit

## Assumption Log

- A-1 (lead, 2026-11-23): "copy Apple exactly" is the owner's default for the rule and its words (`Next set: Hold 2 of 3` keeps Apple's `Next set:` prefix for any effort that stays, plan 149 D-14907).
- A-2: the slot maps the Dart engine stores carry the phone's `plannedSets` / `plannedEfforts` unchanged (the wire validator allows both; the engine keeps the session record's `exercises` as sent). To check in P1 by reading `watch_session_engine.dart` `_exerciseSlot`-style code and by S-31615 under Hive. A session the wrist started from a routine carries no plan until the phone's `session_snapshot` arrives: its lines read as unplanned (`Next set: Set 2`), as on Apple.
- A-3: scope guard (`pr-scope-guard`): about 170 production lines in the new rule file (mostly comments and copy), 40 in the state, 60 in the screen, two test files and four doc lines; two units inside the budget.
- A-4: the new plan numbers: the set caption and plan-first values become plan 318, the sensor notices plan 319; plan 317 is the watch position-echo fix (the audit's earlier names 316-319 were only candidates).
