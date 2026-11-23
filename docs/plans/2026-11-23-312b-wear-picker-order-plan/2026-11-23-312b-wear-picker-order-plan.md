# Plan 312b — The Wear exercise picker lists A to Z and fits a small round watch (series 310-314)

Plan 312 (unit 312a, commit `039cb860`) put the phone's whole exercise list into the Wear picker, after the exercises the user used recently. The Apple picker does not float recents: its Add Exercise list is the same list sorted A to Z (`watch/watchos/Sources/WatchSessionEngine/WatchStartPaths.swift` `addableExercises` 896-905: `fallbackExercises` sorted by lowercase name, the exercise id breaking a tie; `WatchMenu.swift` 318). The Wear picker is also still the roomy layout on a 192 or 227 dp watch: 56 dp rows, a pinned hint under the list, no room for the round bezel (the defect plan 296 fixed on the Start screen). Base commit: `039cb860`. Analyze baseline: 174 issues, 0 errors.

## Goal and acceptance

The Wear picker (Free workout list and the menu's Add Exercise) lists every exercise it can offer A to Z by name (case-insensitive, id as the tie-break), as the Apple wrist does; on a screen shorter than 260 dp its rows are 40 dp, the list keeps 16 dp clear above the first row and below the last, and the `Search on phone` hint is the last item of the scrolling list. A taller screen keeps its layout.

Acceptance: S-31226..S-31230 green and each guard red without its change; `flutter analyze` at most 174 issues, 0 errors; no new failure in the watch/wear test set against the base; Docs delta applied. Not provable without a round watch: owner check 28.

## Decision Ledger

| ID | Decision | Backing |
|---|---|---|
| D-31226 | `WatchSessionStartPaths.addableExercises` (new getter): `fallbackExercises` sorted by `name.toLowerCase()`, ties by `exerciseId`, unmodifiable. `fallbackExercises` keeps its order (recents, the phone's list, the routine catalog's list, routine efforts: plan 312's S-31211 pins it). | Apple `addableExercises` |
| D-31227 | OWNER-VISIBLE, taken as the owner's standing default ("match the Apple watch where possible"): the picker no longer lists recently used exercises first; the whole list is plain A to Z, as on the Apple watch. Plan 312's docs paragraph said recents come first: rewritten here. | Apple `WatchMenu.swift` 318, 321 |
| D-31228 | `WatchExercisePickerScreen` reads `addableExercises`. Under `WatchLayout.compactBelow` (260 dp, `WatchLayout.isCompact`) and with at least one exercise it builds ONE scrolling `ListView.separated`: compact rows (`WatchUtilityButton(compact: true)`, 40 dp), `WatchStartScreen.compactEdgeInset` (16) of vertical padding, a 4 dp gap (`WatchStartScreen.rowGap`), and the `SearchOnPhoneHint` as the last item when `paths.phoneReachable`. Taller screens and the empty state keep today's Column. | `WatchStartScreen._compactBody` (plan 296) |
| D-31229 | Out of scope, and why: the Apple picker's in-session rows first (`derivePickerRows`) are not reachable on the Wear wrist (the picker opens on an empty free-workout session or from the menu's Add list, which is `addableExercises`; a phone push while the picker is open does not rebuild it today) so nothing is built; the Recommended / Other groups are plan 314; no letter strip (the owner dropped it in plan 199); the picker does not re-read when the paths change while it is open (unchanged). | `WatchMenu.swift` 321-324 |

## Input-reality checklist

- **Writers / units.** Read only: the getter sorts a copy on each build of the picker (a few hundred names at most, once per open or per `setState`).
- **Lifecycle.** A list that changes while the picker is open shows on the next open (unchanged).
- **Settings changing while open.** None.
- **Time edges.** None.
- **Load cost.** One sort of the list per build; no per-frame work.
- **Wording.** No words change (`Search on phone`, `No exercises yet. Search on the phone and send one over.`).
- **Slot competition.** At 192 dp the hint no longer takes pinned height from the list: it is the last scroll item (as on the Start screen).

## Scenarios

Fixtures: the phone's list, as an active `exercises_down` version, in the phone's order `[Charlie, Alpha, Bravo]` (ids `e3`, `e1`, `e2`, capabilities `["sets","reps","load"]`); an exercise used recently (a stored session holding `e3`); a routine catalog fallback entry `Aardvark` (`r1`).

| ID | Fixture | Expect | Fails without the change because |
|---|---|---|---|
| S-31226 | `paths.addableExercises` for names `apple` (`e2`), `Apple` (`e1`), `Banana` (`e3`), `cherry` (`e0`) from the phone's list `[cherry, Banana, apple, Apple]` | ids `[e1, e2, e3, e0]` (lowercase name, id breaks the `Apple`/`apple` tie); the list is unmodifiable; `fallbackExercises` for the same state still starts with the recents | there is no getter; a case-sensitive sort would put `Apple`, `Banana`, `apple`, `cherry` |
| S-31227 | the picker (800x600) over the fixture with `e3` used recently and `Aardvark` in the routine catalog | rows top to bottom: `Aardvark`, `Alpha`, `Bravo`, `Charlie` (`tester.getTopLeft` ascending) | the picker would list `Charlie` (recent) first, then the phone's order |
| S-31228 | the picker at 192x192 and at 227x227, 60 exercises `Ex 00`..`Ex 59`, phone reachable | no exception; first row exactly 40 dp tall, top at least 16 dp from the top, left 8, right `side - 8`, bottom within `side`; the second row starts 4 dp below the first; after scrolling to the end the last row is on screen and the `Search on phone` hint sits below it with its bottom at most `side - 16`; no `Search on phone` above the list's first row | 56 dp rows, a pinned hint, no edge inset |
| S-31229 | the same 60 exercises at 800x600 | first row exactly 56 dp tall; the `Search on phone` hint is on screen without scrolling and below the visible rows (pinned) | guards that the compact layout does not leak onto a tall screen (passes at the base too: a regression guard, named as such) |
| S-31230 | 192x192 compact, with a tap and the empty state: (a) tap `Ex 00` adds one slot with `exerciseId` of that exercise to a started empty session; (b) no exercises and the phone reachable | (a) one slot added; (b) the sentence `No exercises yet. Search on the phone and send one over.` and the `Search on phone` hint both on screen, no exception | (a) a compact row must still be tappable; (b) the empty state keeps its Column |

Readers of the changed code (all must stay green): `test/wear_exercise_list_wiring_test.dart` (S-31217), `test/wear_menu_screen_test.dart` (picker ~851-925), `test/wear_start_screen_compact_test.dart` (S-29603 opens the picker at 192 dp), `test/watch_session_start_test.dart`, `test/wear_exercise_list_down_test.dart`. The lead runs every `test/watch_*.dart` and `test/wear_*.dart` after the build.

Mutation pass by the lead over: the sort key (lowercase, id tie-break, direction), the picker reading `addableExercises`, `isCompact`, `compact: true`, the 16 dp padding, the hint position in the compact list, the empty-state branch.

## Phases

| Phase | Agent | Scope | Marks |
|---|---|---|---|
| P1 | `crew-builder-watch` | `lib/watch/start/watch_session_start_paths.dart`, `lib/watch/start/watch_exercise_picker.dart` | exact code in the brief; no tests |
| P2 | `crew-builder-watch` | new `test/wear_exercise_picker_order_test.dart` (S-31226..S-31230) | after P1 |
| P3 | `crew-docs-keeper` | `docs/wear_os_app.md`, plan evidence | after the lead's mutation pass |

## Docs delta

| Doc | Change | Old marker | New marker | Backed by |
|---|---|---|---|---|
| `docs/wear_os_app.md` | MODIFIED | user used most recently, then the phone's list in the phone's order | A to Z by name, as the Apple wrist's Add Exercise list is | S-31227 |
| `docs/wear_os_app.md` | REMOVED | The A-to-Z order and in-workout rows of the Apple picker | - | S-31227 |
| `docs/wear_os_app.md` | ADDED | - | the exercise picker on a screen shorter than 260 dp | S-31228 |
| `docs/wear_os_app.md` | ADDED | - | 28. (owner) on a real small round Wear watch | S-31228 |

## Progress

- [ ] P1 production
- [ ] P2 tests
- [ ] Lead verification, mutation pass
- [ ] P3 docs
- [ ] Review, commit

## Assumption Log

- 2026-11-23 (lead): D-31227 changes what a user sees (recents no longer first). Taken as the owner's standing "match Apple" default and flagged in the report; one line to revert (`addableExercises` back to `fallbackExercises` in the picker).
- D-31229: in-session rows are Apple-only because of how the Wear picker is opened; recorded so the omission is a decision.
