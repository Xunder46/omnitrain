# Plan 315 — The Wear exercise picker puts the modality's exercises first, under Recommended and Other (series 310-314 follow-up)

Status: seeded 2026-11-23, built as two units: 315a (the groups, the list's modality and the recommendation the list carries; no screen) and 315b (the picker draws the groups in both layouts). Base commit: `6b055f90`. Analyze baseline: 174 issues, 0 errors (re-measure before building). `docs/wear_os_app.md` was split first (the Start screen sections moved to `docs/wear_os_app_start.md`, commit `6b055f90`): it is 44.8 KB, band 52,428.

## What the review found

The Apple exercise list splits into **Recommended** (the exercises the phone recommends for the modality being started or worked) then **Other**, each A to Z, with a header shown only when both groups have rows (`deriveExerciseGroups` `watch/watchos/Sources/WatchSessionEngine/WatchMenu.swift` 75; the modality `listModality` `WatchStartPaths.swift` 778; the draw `WatchExerciseListView.swift` 25; plan 199). The Wear picker stores each exercise's `recommendedFor` (plan 312a) and draws one A-to-Z run: tapping Cardio lists "Bike" and "Bench Press" in name order, as if the choice of button did nothing to the list. One trap the Apple wrist already fixed (plan 199 D-19907, `WatchStartPaths.swift` 364-379): an exercise the user did recently comes into the list from the wrist's own sessions, which never carry the phone's recommendation, and the list keeps the FIRST mention of an id, so without a fix a recent exercise would sit under Other although the phone recommends it. The Wear `fallbackExercises` (`lib/watch/start/watch_session_start_paths.dart` 125) has the same shape (`deriveFallbackExercises`: recents, the phone's list, the routine catalog's fallback, routine efforts; first mention wins).

## Goal and acceptance

Opening the exercise list from a modality button (or from Add Exercise in a workout that has a modality) shows the exercises the phone recommends for that modality first, under a `Recommended` header, then the rest under `Other`, each group A to Z. When the phone recommends nothing for it, or everything, or the workout has no modality (a free plan's list), the list is the plain A-to-Z run it is today, with no header. An exercise the user did recently sits in the group the phone put it in.

Acceptance: S-31501..S-31505 and S-31510..S-31515 green and each guard red without its change; `flutter analyze` at most 174 issues, 0 errors; no new failure in the `test/watch_*` and `test/wear_*` set against the base; Docs delta applied. Not provable without a watch: owner check 31.

## Decision Ledger

| ID | Decision | Backing |
|---|---|---|
| D-31501 | New `lib/watch/start/watch_exercise_groups.dart`: `WatchExerciseGroup` (`title` nullable, `exercises`), `WatchExerciseCopy.recommendedGroupTitle` = `Recommended`, `otherGroupTitle` = `Other` (the phone picker's own words, `lib/features/exercise/exercise_picker_screen.dart` 338, 345), and `deriveExerciseGroups(List<WatchCatalogExercise>, {String? modality})`: empty input gives `[]`; a null modality gives one untitled group; otherwise a STABLE partition of the input by `recommendedFor.contains(modality)`; two titled groups only when both are non-empty, else one untitled group holding the whole list; unknown keys are kept and never match; the concatenation of the groups is the input (nothing dropped, repeated or reordered). | `WatchMenu.swift` 50-94 |
| D-31502 | `WatchCatalogExercise.carrying({required List<String> recommendedFor})` (new, in `watch_routine_catalog.dart`, copy of the Apple `carrying` `WatchRoutineRecords.swift` 185). `WatchSessionStartPaths.fallbackExercises` maps every offered exercise through it: the recommendation of the FIRST mention of its id in `[..._catalogList, ..._syncedFallback]` when either names the id (even an empty list: the phone said none), else the exercise's own. The order and the set of the list are unchanged. `addableExercises` sorts that list, so it carries the same. | Apple `fallbackExercises` 368-379, `syncedFallback` 385-392 |
| D-31503 | `WatchSessionStartPaths.listModality` (getter, copy of Apple 778-784): the live session is the one that is ACTIVE; while that session holds no exercise a pending modality start wins; otherwise the live session's own modality when non-empty; otherwise null. An ended session (abandoned or finished) counts as none. | `WatchStartPaths.swift` 761-784 |
| D-31504 | `addableExercises` stays the A-to-Z sort (plan 312b); the groups partition it, so each group is A to Z and nothing else orders the list. | `WatchMenu.swift` 69 |
| D-31505 | `WatchExercisePickerScreen` draws `deriveExerciseGroups(paths.addableExercises, modality: paths.listModality)` in both layouts (roomy `ListView` and the compact one-scroll list): a titled group puts one header item before its rows, an untitled group none. The header is `Semantics(header: true)` over a centred `Text` in `titleSmall` (the style of the planned picker's title, `lib/watch/start/watch_planned_picker.dart` 44-52); the rows, the row gap, the hint placement and the compact rule are unchanged. The modality is read on every build (the list does not re-read while open, as today). | Apple `WatchExerciseGroupList` 25-128 |
| D-31506 | The pick path is unchanged: a row in either group calls `_add` exactly as today (modality start, `keepPosition`, or `addExerciseToSession`). | scope |
| D-31507 | Out of scope, and why: the Apple picker's in-session rows (not reachable on Wear, plan 312 D-31229); a modality for a free plan (so its list stays plain); a letter strip (dropped by the owner, plan 199); re-reading the list while the picker is open; any phone change. | scope |

## Input-reality checklist

- **Writers / units.** None new. `recommendedFor` is the phone's list of modality keys (`resistance_lifting` and so on); no unit.
- **Lifecycle.** The pending modality lives in memory only (plan 314); a kill drops it and the next picker opens with the session's own modality or none. A phone push that makes the session non-empty while the picker is open changes `listModality` on the next build, not mid-draw (the picker does not rebuild on paths changes: unchanged). A stale pending modality cannot outlive its start: a session that holds an exercise ranks by its own modality (D-31503).
- **Settings changing while open.** None read.
- **Time edges.** None.
- **Load cost.** `addableExercises` already sorts per build; the partition is one extra pass over the same list, and `fallbackExercises` builds one id-to-keys map (the list is a few hundred exercises at most: the phone's catalog).
- **Wording.** `Recommended` and `Other`, as on the phone and the Apple wrist.
- **Slot competition.** One header per titled group adds 2 rows at most (`titleSmall`, about 20 dp each, 4 dp gaps). At 192 dp the compact list scrolls anyway; a header must not clip: tests measure the first header's top at least 16 dp from the screen top and no overflow exception at 192 and 227 dp.
- **Concurrent messages.** `listModality` and `fallbackExercises` are synchronous reads of in-memory fields; the one await in the area (`_add`) is plan 314's and untouched.
- **Data completeness.** An older phone that sends no `recommendedFor` leaves every list plain; a list the phone sent before plan 199 behaves so.

## Scenarios

Fixtures. Data scenarios (S-31501..S-31505) run the pure ones plain and the stored ones under Mock AND Hive, copying the `_Harness` of `test/wear_exercise_batch_store_test.dart` (the fake store pair, the real validator, `exercises_down` envelopes as built there). The exercises: `Alpha` (`x1`, recommended for `cardio_endurance`), `Bravo` (`x2`, none), `Charlie` (`x3`, recommended for `cardio_endurance` and `sports`), `Delta` (`x4`, `recommendedFor: ['mystery']`), all with capabilities `["time"]`. The screen scenarios build the same list through `applyExercisesDown` and arrange every state with awaits BEFORE the first `pumpWidget` (the helper of `test/wear_exercise_picker_order_test.dart`).

| ID | Fixture | Expect | Fails without the change because |
|---|---|---|---|
| S-31501 | `deriveExerciseGroups([Bravo, Alpha, Delta, Charlie] in that order, modality: 'cardio_endurance')` | two groups: `Recommended` holding `[Alpha, Charlie]` and `Other` holding `[Bravo, Delta]`, each in the INPUT order (stable, not re-sorted); the two lists together are the four exercises once each; the two titles are the literals `Recommended` and `Other` | no function; a re-sort or a dropped row |
| S-31502 | the same four exercises (`Alpha`, `Bravo`, `Charlie`, `Delta`) with (a) modality null, (b) modality `walking` (nobody lists it), (c) a variant list where every exercise is recommended for `cardio_endurance` and modality `cardio_endurance`, (d) an empty list, (e) modality `mystery` | (a) one untitled group of all four; (b) one untitled group of all four (nothing recommended); (c) one untitled group of all four (nothing is Other); (d) `[]`; (e) two groups, `Recommended [Delta]` and `Other [Alpha, Bravo, Charlie]` (an unknown key is a key like any other: the rule never judges the key) | each arm of the "titled only when both are non-empty" guard |
| S-31503 | `carrying` on `Alpha` with `['resistance_lifting']` and with `[]`; its JSON | the id, name and capabilities are unchanged; `recommendedFor` is the new list; an empty list leaves no `recommendedFor` key in `toJson` | no method |
| S-31504 | `listModality` on the paths, Mock and Hive: (a) nothing pending, no session; (b) `beginModalityStart('cardio_endurance')`, no session; (c) pending `cardio_endurance` while an ACTIVE session with modality `resistance_lifting` holds no exercise; (d) the same session holding one exercise; (e) an ACTIVE session with modality `sports` and no pending; (f) an ABANDONED session with modality `sports`; (g) an active session with an empty modality | (a) null; (b) `cardio_endurance`; (c) `cardio_endurance` (pending wins over an empty session); (d) `resistance_lifting` (a session that holds an exercise ranks by its own); (e) `sports`; (f) null; (g) null | each arm of the rule |
| S-31505 | the phone's list names `Alpha` for `cardio_endurance` and `Charlie` for `sports`; the wrist's own past session (stored, ended, with an `Alpha` slot that carries no recommendation) so `Alpha` is a recent; the routine catalog's fallback also names `Charlie` with `[]`; after `restore()` over the same store (a relaunch), under Mock and Hive | `fallbackExercises` and `addableExercises` carry `Alpha` with `['cardio_endurance']` although it comes in first as a recent; `Charlie` carries `['sports']` (the list's mention, which comes first in `[catalog, synced fallback]`, wins over the fallback's empty one); an exercise only a routine effort names keeps `[]`; the order of `fallbackExercises` is unchanged (recents first) | the recent shadows the phone's recommendation |
| S-31510 | the Start screen at 800x600 over the four-exercise list; tap `Cardio` | the picker shows, top to bottom: header `Recommended`, `Alpha`, `Charlie`, header `Other`, `Bravo`, `Delta` (by the vertical position of each text); each header is a semantics header | the picker draws one plain run |
| S-31511 | the same at 192x192 and at 227x227 | the same order; the first header's top is at least 16 dp from the screen top; no overflow exception; scrolled to its end the `Search on phone` hint (the paths' `phoneReachable` true) is the last item | compact layout without headers |
| S-31512 | (a) tap `Sports` where only `Charlie` is recommended for it and the list has four exercises, (b) tap `Isometric` where nobody is recommended, (c) a free plan's picker (no modality) | (a) `Recommended [Charlie]`, `Other [Alpha, Bravo, Delta]` as headed groups; (b) no header text on the screen and the rows A to Z; (c) no header text | the guard "no header when only one group" and the free plan's null modality |
| S-31513 | a live ACTIVE `resistance_lifting` session holding one exercise `Echo`; the picker in `keepPosition` mode (the menu's Add Exercise) over a list where `Alpha` and `Charlie` are recommended for `resistance_lifting` | headers `Recommended`, `Other` with `Alpha`, `Charlie` first; tapping `Charlie` appends it at the end and the user stays on `Echo` | the live session's modality is not read |
| S-31514 | tap `Cardio`, then tap `Charlie` (in Recommended) | the session carries modality `cardio_endurance`, one slot `Charlie` with the kind `timed`, `onSessionStarted` called once, the picker closed | the groups break the pick |
| S-31515 | the wrist has a stored ended session with an `Alpha` slot (a recent); tap `Cardio` | `Alpha` sits under `Recommended` (the phone recommends it), not under `Other`, although the recent list brought it in | the recents shadow the recommendation, end to end |

Readers of the changed code: `test/wear_exercise_picker_order_test.dart` (S-31226..S-31230: lists without `recommendedFor` stay plain, so green), `test/wear_modality_start_screen_test.dart`, `test/wear_planned_start_screen_test.dart`, `test/wear_start_screen_compact_test.dart`, `test/wear_menu_screen_test.dart`, `test/wear_app_test.dart`, `test/wear_exercise_list_wiring_test.dart`, `test/wear_exercise_batch_store_test.dart`, `test/wear_exercise_list_down_test.dart` (the last two carry `recommendedFor` fixtures and read `fallbackExercises`), `test/watch_session_start_test.dart`. The lead runs every `test/watch_*.dart` and `test/wear_*.dart` after each unit.

Mutation pass by the lead over: the partition predicate, the "both non-empty" guard (each arm), the null-modality arm, the stability of the order, the pending-wins rule (and its "session holds no exercise" condition), the ended-session arm, the first-mention map (first versus last), the carry's use of the map before the exercise's own, the one-group draw, the header item in each layout, and the semantics header.

## Phases

| Phase | Agent | Scope | Marks |
|---|---|---|---|
| P1 (315a) | `crew-builder-watch` | new `lib/watch/start/watch_exercise_groups.dart`, `lib/watch/start/watch_routine_catalog.dart`, `lib/watch/start/watch_session_start_paths.dart` | spec by analogue; no tests |
| P2 (315a) | `crew-builder-watch` | new `test/wear_exercise_groups_test.dart` (S-31501..S-31505) | after P1 |
| P3 (315b) | `crew-builder-watch` | `lib/watch/start/watch_exercise_picker.dart` | after the lead verifies 315a; exact code in the brief |
| P4 (315b) | `crew-builder-watch` | new `test/wear_exercise_groups_screen_test.dart` (S-31510..S-31515) | after P3 |
| P5 | `crew-docs-keeper` | `docs/wear_os_app.md`, `docs/wear_os_app_start.md`, `docs/wear_os_app_verification.md`, plan evidence | after the lead's mutation pass over both units |

## Docs delta

| Doc | Change | Old marker | New marker | Backed by |
|---|---|---|---|---|
| `docs/wear_os_app_start.md` | MODIFIED | button). Not built: the Recommended/Other grouping of the exercise list | button). The list a modality button opens puts the phone's recommendation for that modality first | S-31510 |
| `docs/wear_os_app_start.md` | MODIFIED | (`recommendedFor` is stored but unused), a modality for a free planned | a modality for a free planned | S-31512 |
| `docs/wear_os_app.md` | MODIFIED | is kept for the Recommended and Other groups (not built yet). The routines request | is what the picker's Recommended and Other groups are made from. The routines request | S-31510 |
| `docs/wear_os_app.md` | MODIFIED | same A-to-Z list (S-31227 above). | same list: two groups, `Recommended` then `Other`, each A to Z, when the button or the workout has a modality and both groups have rows (S-31510, S-31512), otherwise one A-to-Z run (S-31227 above). | S-31510 |
| `docs/wear_os_app.md` | ADDED | - | 31. (owner) on a real Wear watch paired with a phone | S-31510 |
| `docs/wear_os_app_verification.md` | ADDED | - | `test/wear_exercise_groups_screen_test.dart` | S-31510 |

## Progress

- [x] P1 production (315a)
- [x] P2 tests (315a)
- [x] Lead verification, mutation pass (315a)
- [x] P3 screen (315b)
- [x] P4 tests (315b)
- [x] Lead verification, mutation pass (315b)
- [x] P5 docs
- [x] Review and commit, one commit for both units

## Assumption Log

- 2026-11-23 (lead): "match the Apple watch" is the standing default, so no owner question is asked: the groups, their words, the "titled only when both" rule and the first-mention recommendation are all Apple's.
- Deviation: none planned. The Apple in-session rows stay unbuilt (D-31507). The header style is the planned picker's `titleSmall` (the Wear precedent), not Apple's list-section header.
