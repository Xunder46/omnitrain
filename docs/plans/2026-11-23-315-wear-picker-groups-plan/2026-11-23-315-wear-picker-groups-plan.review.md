# Review: plan 315 (Wear picker Recommended/Other groups; units 315a+315b) · all phases · 6b055f90..working tree
Verdict: APPROVE
Counts: blocker 0 · major 0 · minor 2 · tests: not run (brief says the governor did: 9499 passing, the same six unrelated `day_key_repair_test.dart` failures, analyze 174/0 errors; `wear_exercise_groups_test.dart` 35 and `wear_exercise_groups_screen_test.dart` 11 green)
Diff vs Predicted Files: conforms (11 files: plan + evidence, 3 docs, 4 lib, 2 new tests — all in the plan's predicted set)

## Findings

1. [Minor] `docs/wear_os_app.md:364` — the modality rule is cited as `(S-31504a..h)`, but the h-arm tests are named `S-31504h1`, `S-31504h2`, `S-31504h3`; there is no test literally called `S-31504h` (a maintainer greps the marker and matches only by prefix). Fix: cite `S-31504a..h3`. Guard: none needed (marker only).
2. [Minor] `docs/plans/...-plan.md` `## Docs delta` — the table has no row for `docs/wear_os_app_verification.md`, yet the diff adds two entries there (named by phase P5 and the brief). The entries themselves are applied and true. Fix: add the row so the table covers every doc edit. Guard: none (table row only).

No blocker, no major. Answers to the brief's five questions:

1. `watch_exercise_picker.dart` — OK. Eager `_items` builds a few hundred simple `OutlinedButton`s per build, the cost the plan's load-cost note accepts; the compact layout already did this. The `onPressed` closures capture the State's build `context`, which outlives the rows and is mounted-checked in `_add` (`context.mounted` after the await, `mounted` before the error `setState`) — safer than the old `itemBuilder` context. `_GroupHeader` reads `Theme.of` inside its own `build`. `PopScope`/`_adding` are untouched by the diff. `_add` is byte-identical; the roomy rows now pass `compact: false` explicitly, the same as the old default (`watch_start_screen.dart:421`).
2. `listModality` / `fallbackExercises` — OK. `listModality` (`watch_session_start_paths.dart:536`) is Apple 761-784 arm for arm: pending wins while the live (ACTIVE) session holds no exercise, the session's own non-empty modality otherwise, ended/empty → null; pending also wins with no session at all. The first-mention map runs over `[..._catalogList, ..._syncedFallback]` — the active list first, then the routine catalog's fallback, the same winner as Apple's `activeExercises + catalogFallback`; `putIfAbsent` keeps an empty list (the phone said none), matching Apple's `== nil` check; `?? exercise.recommendedFor` matches Apple's `?? $0.recommendedFor`. `deriveFallbackExercises` is untouched (recents → catalog → syncedFallback → efforts, first mention wins); the list's order and set are unchanged and pinned (`S-31505`). Callers: the only lib readers of the three getters are `addableExercises` (paths:160) and the picker (`watch_exercise_picker.dart:61,64`). No store write, JSON compare or wire frame sees a changed `recommendedFor`: session slots go through `toSlot`, which never carries it, and no `toJson` consumer serialises getter rows.
3. Layout — OK. `_GroupHeader` is the planned picker's title idiom verbatim (`watch_planned_picker.dart:44-52`: `Semantics(header: true)`, `titleSmall`, centred); no colour or size literal, so nothing for the ui-standards contract to flag. No fixed header height; headers ride the same 4 dp separators; the compact list's `vertical: compactEdgeInset` (16 dp, `watch_start_screen.dart:71`) is asserted as the header's minimum top offset at 192 and 227 dp, and a long translated title wraps and scrolls (a `ListView` row cannot overflow).
4. Tests — OK, none passes for the wrong reason. S-31511a/b: header top ≥ 16 dp, compact row height pinned at 40 (= `WatchLayout.compactButtonHeight`), full order verified across two scroll positions (Charlie < Other < Bravo after scroll-back, hint below Delta and on screen), no exception. S-31513: `currentExerciseIndex == 0` pins staying on Echo, and the headers prove the live session's modality is read. S-31515's shadowing is real: `S-31505` pins `fallbackIds.first == 'x1'` (the recent first, carrying the phone's list), so without `carrying` Alpha lands in Other and the screen test's top-to-bottom order fails. Every two-arm guard has both arms tested: both-non-empty (S-31502b, S-31502c), pending-wins (S-31504c; S-31504f's second arm), first-mention (S-31505c catalog-beats-fallback, S-31505d fallback-when-catalog-silent), ended session (S-31504f both ways), pick in either group (S-31514, S-31514b), empty modality (S-31504g, S-31504h1-h3). The lead's one equivalent mutant ("own recommendation first") is genuinely equivalent: recents and routine efforts are built through `fromSlot`, which drops `recommendedFor`, so a non-recent row's own list is always empty in production.
5. Docs — read true. Every behaviour sentence names an existing test (S-31227 exists at `wear_exercise_picker_order_test.dart:292`; the `What the wrist shows` anchor is `wear_os_app.md:308`; "40 dp rows" = `WatchLayout.compactButtonHeight`; owner check 31 is marked `(owner)`). No sentence claims the wire-enum restriction or an unproven unknown-key wire rule; the unknown-key rule is stated in the plan and held by the pure S-31502e only, as the evidence file says.

## Docs delta
- `docs/wear_os_app_start.md` MODIFIED (button/Recommended-first) -> applied
- `docs/wear_os_app_start.md` MODIFIED (not-built list narrowed) -> applied
- `docs/wear_os_app.md` MODIFIED (recommendedFor is what the groups are made from) -> applied
- `docs/wear_os_app.md` MODIFIED (same list: two groups … otherwise one run) -> applied
- `docs/wear_os_app.md` ADDED (owner check 31) -> applied
- Doc edit the table does not name: `docs/wear_os_app_verification.md` two new test entries (applied; finding 2)

## Assumption Log rulings
- "Match the Apple watch is the standing default, so no owner question" — ratify; the deviations are named and the header style's Wear precedent is verifiable.
- "Header style is the planned picker's `titleSmall`, not Apple's list-section header" — ratify (D-31505; `watch_planned_picker.dart:44-52`).

## Scenario coverage
S-31501 -> test/wear_exercise_groups_test.dart · S-31501
S-31502a..e -> test/wear_exercise_groups_test.dart · S-31502a..S-31502e
S-31503 -> test/wear_exercise_groups_test.dart · S-31503
S-31504a..g -> test/wear_exercise_groups_test.dart · S-31504a..S-31504g (plus S-31504h1..h3 for the empty-string modality)
S-31505 -> test/wear_exercise_groups_test.dart · S-31505, S-31505b, S-31505c, S-31505d
S-31510 -> test/wear_exercise_groups_screen_test.dart · S-31510
S-31511 -> test/wear_exercise_groups_screen_test.dart · S-31511a, S-31511b
S-31512 -> test/wear_exercise_groups_screen_test.dart · S-31512a..S-31512d
S-31513 -> test/wear_exercise_groups_screen_test.dart · S-31513
S-31514 -> test/wear_exercise_groups_screen_test.dart · S-31514, S-31514b
S-31515 -> test/wear_exercise_groups_screen_test.dart · S-31515
