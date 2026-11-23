# Review: 2026-11-22-313-wear-planned-workout-start-plan · units 313a/313b · 1053c744..working tree
Verdict: APPROVE WITH FIXES
Counts: blocker 0 · major 0 · minor 3 · tests: not run (brief says the governor ran them: `wear_planned_down_test.dart` 24 pass, `wear_planned_start_screen_test.dart` 14 pass, full suite 9403 passed / 4 skipped / 6 failed — the six pre-existing `day_key_repair_test.dart` failures; `flutter analyze` 174 issues, 0 errors)
Diff vs Predicted Files: conforms — all 12 predicted production/test files present; plus `docs/wear_os_app.md`, `docs/wear_os_app_verification.md` (docs phase) and the plan file itself. No unexplained production file.

## Findings
1. [Minor] lib/watch/start/watch_start_screen.dart:332 — `widget.onSessionStarted?.call(session)` runs after `await _paths.startFromRoutine(routineId)` with no `mounted` check, while the sibling paths all guard it (`_startPlanned` line 312, its catch line 319, `_startFreeWorkout`'s `if (!mounted) return;`). If the Start screen is disposed while the start is in flight (a phone snapshot can install a live session, so the shell swaps surfaces), the late callback `setState`s the shell — at worst a framework warning in the console, never a crash a user sees. Fix: `if (!mounted) return;` before line 332. Guard: none of the current tests dispose the screen mid-start; a widget test that pumps a start then unmounts would pin it (low value; consistency fix acceptable alone).
2. [Minor] docs/wear_os_app.md:138 — the `## The Start screen on a small watch` paragraph's new planned-button claims (`40 dp there (S-31314 192x192)`, `also 56 dp (S-31314 800x600)`) sit in a paragraph whose closing citation is `test/wear_start_screen_compact_test.dart`, and that file contains no planned coverage at all (no `Planned`, no plan name, no `applyPlannedDown` — searched). A maintainer verifying the planned heights against the cited file finds nothing; the pinning tests are `test/wear_planned_start_screen_test.dart:444,470`. Fix: name `wear_planned_start_screen_test.dart` in that paragraph (or move the planned sentences to `## The planned workout`).
3. [Minor] docs/wear_os_app.md:148-182 and the plan — the docs cite S-31309a, S-31309b and S-31317; the plan's scenario table defines neither S-31309 nor S-31317 (it runs S-31301..S-31308 then S-31310..S-31316). The tests DO exist (`wear_planned_down_test.dart:686,777`, `wear_planned_start_screen_test.dart:586`), so every doc claim is pinned — the plan's table is the stale half. Also the plan's acceptance line says "owner checks 29 and 30" while the docs define only check 29. Fix: plan bookkeeping (add the two scenario rows, drop "30"); no doc or code change needed.

## Answers to the brief's five questions
1. **OK.** `startablePlannedSessions` (watch_session_start_paths.dart:479-510): local-day bounds are `DateTime(y,m,d)` inclusive to `DateTime(y,m,d+1)` exclusive, computed from `_clock().toLocal()`, never a 24 h sum — matches D-31304. Sort is date, then `name`, then id — matches. One named difference, already in the plan's Assumption Log: Dart's `compareTo` orders by UTF-16 code units where Swift orders by Unicode scalars; they differ only for non-BMP characters — accepted. `startPlanned` (:513-560): unknown plan throws `StateError` before anything; a live session with exercises returns the held row (`createSession` refuses, watch_session_engine.dart:358-365) and reports nothing; a fill-in of the empty held session reports once; `WatchEmissionRejected` swallowed. The refused/fill-in arms match the engine's own refusal rule, so no arm can misfire.
2. **OK — no race as built.** `applyPlannedDown` reads `_plans` before the awaited `_store.append` (:254-273), but the router cannot interleave two frames: `WearWatchTransport.deliver` chains every frame's turn on `_lane` (`_lane.then((_) => _deliver(frame))`, lib/watch/app/wear_watch_transport.dart:70,163-169, "Frames are handed over one at a time"), and `wear_app.dart:264-271` awaits `orchestrator.receive` inside that turn. So delivery 1 completes (append and both field assignments) before delivery 2 begins. If dispatch ever became concurrent: two deliveries could both append (two rows for one list) and the slower `append` could leave the older list in `_plans` over the newer — bounded and self-healing, since `restore()` takes the newest row by `sequence` and the next sync overwrites. Not a defect today; it is safe only by the transport's serialisation contract, which the method's doc does not mention.
3. **Defect: Minor** (finding 1). Everything else guarded: `_openPlanned` checks `mounted` after the picker push; `_startPlanned` checks after `startPlanned`; every `setState` path checks `mounted`; `_startFreeWorkout` checks before pushing the picker. Tapping a plan while a session WITH exercises is live: `startPlanned` returns the held session, emits no false report (refused arm), and the screen calls `onSessionStarted` with it, so the shell lands on the live session's logging surface — the same thing the Apple screen does per the plan, and sensible: the user asked to start and is shown the workout that is actually running.
4. **OK.** The planned button is the shared `WatchUtilityButton` — 40 dp compact (`WatchLayout.compactButtonHeight`, watch_controls.dart:22), 56 dp roomy (`OmniTheme.buttonPrimaryHeight`, omni_theme.dart:551), shape from `OmniTheme` radius tokens — the same widget and constants as every other row. The 16 dp edge inset is `WatchStartScreen.compactEdgeInset` (:61) and the 4 dp gap `rowGap` (:57), the same constants the Start screen's list and the exercise picker use. `WatchPlannedPickerScreen`'s compact rule (vertical `compactEdgeInset` padding, `rowGap` separators, `compact: true` rows) is the exercise picker's `_compactList` rule (watch_exercise_picker.dart:115-137) verbatim. Per-row build cost: plans are parsed once at apply/restore (never per build); the per-build filter+sort of `startablePlannedSessions` is documented and bounded (tens of plans); picker rows are built lazily by `ListView.separated`; `_compactBody`'s build-the-list-per-build pattern is pre-existing.
5. **Defect: Minor** (findings 2 and 3). Every behaviour sentence in `## The planned workout` maps to a test I read: newest-wins/older-dropped/equal-accepted/empty-replaces (S-31301), unchanged-not-stored (S-31302), the startable rule and order (S-31303), the one durable `session_started` (S-31304, S-31313), refused/fill-in (S-31306a,b — tests at `wear_planned_down_test.dart` cover all three arms), the swallowed report (S-31309b, :777), the notice (S-31315, `wear_planned_start_screen_test.dart:490,518`), the three Apple sentences (S-31317, :586). No sentence claims something no test pins and no claim marks unproven; owner check 29 is the one unprovable-on-simulator claim and is marked (owner). The verification doc's two entries name real tests and describe them accurately.

## Out of scope in the diff (not fixed, one line each)
- `docs/wear_os_app.md:567-571` — owner check 27 rewritten ("all A to Z; the ones used recently no longer come first"): a plan 312b backfix, sanctioned by the plan's Assumption Log, not a 313 change.
- `docs/wear_os_app_verification.md:19-29` — the two new test entries: sanctioned by the brief, not a row of the plan's Docs delta table.
- The plan file itself grew by ~100 lines (status, ledger, scenarios) — bookkeeping.
No production file outside the plan's predicted list.

## Owner-visible changes, checked not hidden
- The routine button that used to throw unhandled now shows `That routine is no longer on the watch. Tap Sync.` — stated in `## The planned workout` and pinned by S-31315.
- The Start screen's planned button — stated (modified sentence, new section, owner check 29).
- Unstated but trivial: any start tap clears the notice line (`_openPlanned`, `_startFromRoutine`, `_startFreeWorkout` all reset `_notice`).

## Assumption Log rulings
- Entry 1 (standing "match the Apple watch" default; deviations D-31303 dedupe, D-31308 notice instead of throw, D-31311 modality unused) — RATIFY: each deviation is visible in the code (`applyPlannedDown`'s jsonEncode dedupe; the two `on StateError` catches; `modality` read nowhere in the start paths) and the docs state the dedupe and the notice.
- Entry 2 (owner check 27's stale "after the ones used recently" fixed by the docs keeper) — RATIFY: the edit is in the diff.

## Scenario coverage
- S-31301..S-31306 -> test/wear_planned_down_test.dart (Mock and Hive groups; file header maps them; individual test bodies not all read)
- S-31307 -> test/wear_planned_down_test.dart:617
- S-31308 -> test/wear_planned_down_test.dart:645
- S-31310 -> test/wear_planned_start_screen_test.dart:235, 272
- S-31311 -> test/wear_planned_start_screen_test.dart:304, 339
- S-31312 -> test/wear_planned_start_screen_test.dart:364, 376, 396
- S-31313 -> test/wear_planned_start_screen_test.dart:416
- S-31314 -> test/wear_planned_start_screen_test.dart:444, 470
- S-31315 -> test/wear_planned_start_screen_test.dart:490, 518
- S-31316 -> test/wear_planned_start_screen_test.dart:537
- None MISSING. S-31309a/b and S-31317 exist as tests but not as plan rows (finding 3).
- Guard redness: the brief carries no per-guard `prove-red` verdicts; it carries the lead's mutation pass (34 data-layer + 20 screen mutants, none alive) whose enumerated mutation targets cover the plan's guard list (older-stamp compare, dedupe, day bounds, held-routine filter, sort keys, free branch, refused arms, report keys and ordering, router case, name-or-Planned rule, compact position, picker result, notice catch). Anything outside that list: unproven.

## Docs delta
- `docs/wear_os_app.md` the routines-first sentence -> applied
- `docs/wear_os_app.md` `## The planned workout` -> applied
- `docs/wear_os_app.md` owner check 29 -> applied
- `docs/wear_os_app_verification.md` two entries -> applied (NOT named by the table; named by the brief)
- `docs/wear_os_app.md` owner check 27 rewrite -> applied (NOT named by the table; sanctioned by the Assumption Log)

## Files read
The brief, the plan (whole), the evidence file, the full diff of all 15 changed files, `lib/watch/app/wear_app.dart` (`_onFrame`, `_started`), `lib/watch/app/wear_watch_transport.dart` (`_lane`), `lib/watch/start/watch_exercise_picker.dart` (`_compactList`), `lib/watch/widgets/watch_controls.dart` (`WatchLayout`, `WatchUtilityButton`), `lib/core/constants/omni_theme.dart` (heights), `lib/watch/session/watch_session_engine.dart` (`createSession` refusal, `emitSessionStarted`), `lib/watch/start/watch_session_start_paths.dart` (`startFromRoutine`, `startFreeWorkout`, `applyPlannedDown`, `startPlanned`), `test/wear_planned_down_test.dart` and `test/wear_planned_start_screen_test.dart` (test names), `test/wear_start_screen_compact_test.dart` (planned-coverage search), the two docs diffs.
