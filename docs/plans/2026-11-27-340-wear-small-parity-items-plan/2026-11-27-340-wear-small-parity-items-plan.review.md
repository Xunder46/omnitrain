# Review: plan 340 — Group A (Start order, notice clearing, restore surface, menu divider, Rest caption, Add-list empty text, confirm order)

Scope: `lib/watch/` start/app/logging changes, the seven Start/menu/rest/ambient test files, Apple
`WatchStartView.swift` / `WatchMenuView.swift` / `WatchRestView.swift` / `WatchMenu.swift` for
comparison. Diff read against base `5152cd7f` via `gateway.sh git-diff`, scoped to the brief's paths.

Verdict: APPROVE

Counts: blocker 0 · major 0 · minor 2 · tests: 10466 passed, 0 failed, 4 skipped (`gateway.sh test`,
full suite, 2026-11-29 17:35, 33098 lines, `.work/gateway/test-20261129-173516-73603.log`:
`05:00 +10466 ~4: All tests passed!`)

Diff vs Predicted Files: conforms (the working tree also carries plan-file and docs-keeper edits —
plan md, `wear_os_app_parity_checks.md`, `wear_os_app_start.md`, `wear_os_app_verification.md`,
evidence file — all inside the plan's own P phase; nothing outside the named scopes).

## Answers to the brief's five questions

1. **Start order (`watch_start_screen.dart` `_list` 253-310) — matches Apple.** Against
   `WatchStartView.swift` 164-266 the item order is identical: grid, planned button (when
   `startablePlannedSessions` is not empty), routines or the empty sentence, the missing-routine
   sentence, `Nutrition` (only when `onOpenNutrition != null`), a `Divider` and the Sync control
   (both only when `onRequestSync != null` — Apple's `phoneStatus.offersSync` is `true` whenever a
   transport exists, `WatchStartPaths.swift` 147, so the two conditions are equivalent), then the
   status, problem, waiting and Health lines, `Diagnostics`, and Wear's `Search on phone` hint last
   (Apple has no hint). The pinned roomy layout is gone: the single `ListView.separated` has no
   `Expanded` ancestor (asserted by the roomy order test), the compact list keeps its 16 dp vertical
   bezel inset and 40 dp heights (only the inset the old compact body had; the outer padding is
   unchanged), and there is no double scroll — one list, no nested scrollable. What the merge gives
   up is the old roomy pin of Sync/Nutrition/Diagnostics under the list; Apple scrolls those too, so
   that is the parity being bought, not a regression. No bezel inset or pinned control was lost.

2. **Shell restore (`wear_app.dart` 695, `_startScreen` 764-783) — nothing reads unready state.**
   While `!_ready` the Start screen is painted under `IgnorePointer`. Everything `_startScreen()`
   reads is safe before the restore ends: `transport.reachability` returns `.unknown` until the
   platform answers (`wear_watch_transport.dart` 113), so no status line and no problem line;
   `isLinkUnavailable` is a `false` field until the platform says otherwise (line 77/122);
   `_syncNotice` derives from `engine.unconfirmedObservations`, an empty projection before the
   restore (engine reads its store in `restore()`), and `deriveSyncNotice` returns `null` for an
   empty pending list (`watch_sync_notice.dart` 34); `sensors.healthAccessOff` is `false` until a
   question was answered (`watch_sensor_recording.dart` 465); `_isSyncing`/`_syncNoAnswer` start
   false. No spinner exists in the Start screen's own tree, so nothing flashes. `_arrivals` is
   bumped after every `orchestrator.receive` (line 412) and the snapshot-request early return
   (line 402) deliberately does not bump — a snapshot answer is not a content arrival. A test
   asserts the through-the-shell clear (S-34013 shell test) and the held-restore surface, tap miss
   and post-restore tap (S-34014).

3. **Rest caption (`watch_rest_screen.dart` 196-205) — no fit, redraw or speech break.** The
   caption is one `labelSmall` line at the top of the Column; the clock row under it is
   `Expanded(Center(FittedBox(scaleDown)))`, which absorbs the extra line, and S-28207b (192 and
   227 dp, the rest surface after a logged set) plus the three S-34002 caption tests in
   `wear_ambient_screen_test.dart` are green in the full run. The dimmed redraw rule is untouched:
   the caption is static text drawn by the same `setState`, and the dimmed timer still skips
   redraws while the minute stands (`_drawnMinute`); dimmed, the caption stays on screen (asserted).
   Speech: a plain `Text`, exactly as Apple's `Text(WatchRestSurfaceCopy.restCaption)`
   (`WatchRestView.swift` 72) — one extra node VoiceOver reads, same as Apple; the clock's
   `Rest time` Semantics node is unchanged. The PR banner overlay now covers the caption for its
   ~4 s window when a record lands during a rest — the same overlap Apple has (`.overlay(alignment:
   .top)` over the caption in `WatchRestView.swift`), so not a finding.

4. **Confirm order (`watch_menu_screen.dart` `_ConfirmScreen` 322-360) — reads right.** The action
   is first: the Discard question's first button is a `FilledButton` filled with
   `theme.colorScheme.error` and `onError` text (destructive), Cancel is a plain `OutlinedButton`
   (quiet); the Finish question's action is the primary `FilledButton`, no destructive colour. TalkBack
   traversal follows the widget order, so the action is reached first and its pop value (`true`)
   matches the first focusable — the same order Apple uses (`WatchMenuView.swift` `finishQuestion`
   / `discardQuestion`, action then `role: .cancel`). S-34016 covers both questions. The `Divider`
   between the exercise rows and `Add Exercise` builds no Semantics node (plain `SizedBox` +
   `DecoratedBox`), so it adds no traversal noise.

5. **Standards.** Buttons in every changed surface set `shape:` explicitly from `OmniTheme`
   radius tokens (`WatchPrimaryButton`/`WatchUtilityButton`, the menu rows, `_ConfirmScreen`, the
   rest `Next`); no raw `Card`, `SnackBar` or bare `IconButton`; no hex or `Colors.*` literal in the
   changed Dart (the rest screen's `Colors.black` dimmed background is plan 336b code, and
   `lib/watch/` sits outside the colour ratchet's scan per `ui_standards_allowlist.dart` 90-91).
   No allowlist entry was added and no ratchet count was raised. One doc conflict, finding 2 below.

## Findings

1. [Minor] docs/design_system.md:376 — the ordering rule reads "dismissal action first (left or
   top), confirming action last (right or bottom) on every confirmation", written for the phone's
   shared `ConfirmationDialog`. Plan 340 group A deliberately reverses this on the wrist (action
   first, `Cancel` second, D-34007, Apple order), and `docs/wear_os_app_start.md` 277-279 now
   documents the Wear order — but `design_system.md` was not touched, so the two docs disagree and a
   maintainer reading `design_system.md` as the source of truth would flag the watch screens as a
   violation. Fix: scope the sentence to the phone's `ConfirmationDialog`/phone surfaces, or add the
   Wear exception with a pointer to `docs/wear_os_app_start.md`. Guard: unguarded (doc-only).
2. [Minor] lib/watch/start/watch_exercise_picker.dart:103-108 — the empty-state copy keys on
   `keepPosition`, whose meaning is "a pick never moves the session" (plan 281). The menu's Add list
   is today the only `keepPosition: true` call site (`watch_menu_screen.dart` 98), so the mapping is
   correct, but the copy rides on an unrelated layout flag: a future caller that wants keep-position
   behaviour on the Start surface inherits Apple's Add-list sentence. Fix: name the coupling in a
   comment at the parameter or split an explicit `addListEmptyText` flag. Guard:
   `test/wear_menu_screen_test.dart` `S-34015 the Add list, empty, says to sync with the phone`
   covers today's mapping either way.

## Assumption Log rulings

- A-1 (items are small): ratified — group A is 8 production/test files and ~300 changed lines of
  scope, all named in phases A1/A2.
- A-2 (Apple's order read from the Swift by the builder): ratified — I re-read
  `WatchStartView.swift` 164-266, `WatchMenuView.swift`, `WatchRestView.swift` and `WatchMenu.swift`
  100-145; the built order and words match (`addExerciseEmpty`, `restCaption` in
  `WatchLoggingState.swift` 32).
- A-3 (ids unused): not applicable to this review.

## Scenario coverage

S-34001 -> `test/wear_start_order_test.dart` · `S-34001 the order, roomy…`, `S-34001 the order,
compact…`, `S-34001 compact, no Sync offer…` (plus `test/wear_start_screen_compact_test.dart`
S-29601/S-31314/S-31411 guards re-pointed at the one list)
S-34013 -> `test/wear_start_order_test.dart` · `S-34013 the notice clears on an arrival, in either
direction`; `test/wear_start_restore_shell_test.dart` · `S-34013 a frame from the phone clears the
missing-routine sentence, through the shell`
S-34014 -> `test/wear_start_restore_shell_test.dart` · `S-34014 a held restore paints the Start
screen, ignores a tap, then the same tap opens the picker`
S-34002 -> `test/wear_menu_screen_test.dart` · `S-34002 a divider sits between the exercise rows and
Add Exercise`; `test/wear_ambient_screen_test.dart` · `S-34002 the rest screen shows the Rest
caption above the effort name`, `S-34002 the Rest caption stays in the always-on look`, `S-34002 the
caption colour is the muted one when not dimmed`
S-34015 -> `test/wear_menu_screen_test.dart` · `S-34015 the Add list, empty, says to sync with the
phone`
S-34016 -> `test/wear_menu_screen_test.dart` · `S-34016 the Finish question lists Finish above
Cancel`, `S-34016 the Discard question lists Discard above Cancel`
S-34011 -> guarded by the order test's `SearchOnPhoneHint.label` last row and the unchanged
picker/orchestrator suites (all green); pass-by-design holds

## Docs delta

- `docs/wear_os_app_parity_checks.md` ADDED 58 (owner check, the small ones) -> applied
  (`wear_os_app_parity_checks.md:33`)
- `docs/wear_os_app_start.md` MODIFIED "then `Nutrition`, a divider, `Sync`, the status lines…" ->
  applied (`wear_os_app_start.md:7`)
- `docs/wear_os_app_start.md` MODIFIED "with every other button after it in the same list" ->
  applied (`wear_os_app_start.md:7`)
- Doc edit the table does not name: `docs/wear_os_app_verification.md:410` and the new
  `wear_os_app_start.md` 264-282 section (divider, Rest caption, Add-list empty text, confirm
  order, Menu-button keep) — applied, each sentence names an existing test (S-28120 verified at
  `test/wear_app_test.dart:134`).
- Stale old wording (`pinned under the list`, `then Sync, Nutrition`) remains only in historical
  plan records; no live wear doc carries it.
- Not in the table and stale after this change: `docs/design_system.md:376` (finding 1).

## Group A resolution (lead, 2026-11-29)

- Finding 2 (`keepPosition` carrying the empty text): fixed by a comment at `_nothingToOffer` naming the coupling; `S-34015` holds today's mapping.
- Finding 1 (`docs/design_system.md:376`, confirmation order): not edited here. That file carries another session's uncommitted edits (plans 342-345), so a commit of it would absorb their hunks. Open item: scope the ordering sentence to the phone's confirmation dialogs and point at `docs/wear_os_app_start.md` for the wrist's action-first order, after that session commits.
- Verdict stays APPROVE.

# Review: plan 340 — Group B (the Start picker shows the workout's own exercises first and never re-offers one already on the ladder)

Scope: `lib/watch/start/watch_session_start_paths.dart`, `lib/watch/start/watch_exercise_picker.dart`,
`test/wear_picker_session_rows_test.dart`, `test/wear_exercise_picker_order_test.dart`; Apple
`WatchStartPaths.swift` 176-260 and 855-940, `WatchStartView.swift` 440-522 for comparison. Diff read
against base `d5d02f70` via `gateway.sh git-diff`, scoped to the brief's paths.

Verdict: APPROVE

Counts: blocker 0 · major 1 · minor 2 · tests: 10476 passed, 0 failed, 4 skipped (`gateway.sh test`,
full suite, 2026-11-29 18:08, 33033 lines, `.work/gateway/test-20261129-180828-16303.log`:
`05:28 +10476 ~4: All tests passed!` — 10 more than Group A's +10466, exactly the ten tests of
`wear_picker_session_rows_test.dart`)

Diff vs Predicted Files: conforms (the working tree also carries the plan file's own group-B rows —
D-34008, S-34017/S-34018, phase B, the `## The picker over a running workout` docs-delta row, the
progress checkbox — all the plan's own edits).

## Answers to the brief's four questions

1. **`inSessionRows` / `availablePickerExercises` / `selectExercise` match Apple's
   `pickerRows` / `availablePickerExercises` / `selectExercise`.** Live session: both sides require
   `engine.session` with `status == .active` (`watch_session_start_paths.dart:176-179`; Apple
   `liveSession`, `WatchStartPaths.swift:765-770`) — a completed or abandoned workout lends no rows
   (pinned by the "a completed workout lends no rows either" half of S-34017's second test). Order:
   the ladder's slots in ladder order, one row per slot, skipping a slot whose exercise does not
   parse (`if (WatchCatalogExercise.fromSlot(slot) case final exercise?)`,
   `watch_session_start_paths.dart:183-185`; Apple `guard let ... else { continue }`,
   `WatchStartPaths.swift:220-227`), then `addableExercises` minus every ladder exercise id
   (`availablePickerExercises`, `watch_session_start_paths.dart:196-202`; Apple
   `WatchStartPaths.swift:885-896`) — the A-to-Z order is unchanged, so available rows keep
   `addableExercises` order on both sides. Slot id: `(slot['sessionExerciseId'] as String?) ??
   exercise.slotId`, the same fallback Apple uses (`WatchStartPaths.swift:228-231`). `selectExercise`
   guards the same live check and delegates to the engine's move (`watch_session_start_paths.dart:203-207`
   → `watch_session_engine.dart:457-467`, which returns null and changes nothing for a gone slot),
   as Apple's `selectExercise` does (`WatchStartPaths.swift:924-938`). Two structural differences,
   both equivalent: Apple routes available rows through one `select(.available)` that calls
   `addExerciseToSession`, while Dart keeps `_add` → `addExerciseToSession` for them
   (`watch_exercise_picker.dart:150-157`); Apple's `select` special-cases `startModality` on
   available rows (`WatchStartView.swift:512-517`), as `_add` does
   (`watch_exercise_picker.dart:201-203`). No difference in what is live, the row order, or the
   filter.

2. **`_select` cannot double-pop; the shared `_adding` flag covers both handlers.** `_add`
   (`watch_exercise_picker.dart:199-200`) and `_select` (`:233-234`) both begin
   `if (_adding) return; setState(() => _adding = true);` on the one field set synchronously before
   either handler's first await, so a second handler entered in the same turn — either kind of row —
   returns at once: no second `Navigator.pop` (`:247`, `:214`), no second `onExerciseAdded`
   hand-back. A back gesture while a pick or a move is in flight is refused by the shared
   `PopScope(canPop: !_adding)` (`:83`). `_select` is the null-safe twin: the gone-slot / no-session
   path resets `_adding` and keeps the list (`:241-244`), so the surface stays usable after a refused
   move, and only the success path pops and hands back (`:246-248`) — a move that lands after the
   list was popped cannot re-enter because the state is gone. Caveat: the `if (_adding) return;`
   guard in `_select` is unproven — the prover's 12-mutant pass left it alive (the brief's facts;
   the widget tester cannot deliver a second tap inside one frame, so the S-34003 double-tap test
   passes with the guard mutated away). It is the same guard and the same field as `_add`'s, which
   S-28134 covers; keep it, but it is unproven on its own line.

3. **`build`: the empty state, the hint and the bezel inset are right at 192 dp.** `nothing` is
   `leading.isEmpty && exercises.isEmpty` (`:73`), so with leading rows but no available exercises the
   compact branch still takes the list (`isCompact && !nothing`, `:91`), not the empty sentence: the
   ladder's rows render as the list's only items, the `SearchOnPhoneHint` rides last inside the same
   ListView when the phone is reachable (`:179-181`), and the 16 dp vertical `compactEdgeInset`
   (`:183-185`) plus the 4 dp outer `surfaceInsetCompact` (`:88-89`) are unchanged from plan 312b, so
   the round-bezel clearance rule holds and the ListView scrolls — nothing can overflow at 192 dp.
   Grouping: `deriveExerciseGroups` is called on `exercises` only (`:74-78`), never on `leading`, so
   the `Recommended`/`Other` groups rank the available rows exactly as Apple's
   `deriveExerciseGroups(paths.availablePickerExercises, ...)` does (`WatchStartView.swift:490`) —
   the prominent rows sit above all headers, ungrouped, on both sides. The keepPosition Add list
   keeps its whole `addableExercises` and no leading rows (`:66-69`), S-34018-pinned. One coverage
   gap, finding 3 below.

4. **Standards: nothing broken.** The new leading rows use the shared `WatchPrimaryButton` and the
   available rows the shared `WatchUtilityButton` (`watch_exercise_picker.dart:140-155`), both of
   which set `shape:` explicitly from `OmniTheme.buttonBorderRadius` /
   `OmniTheme.buttonUtilityRadius` (`watch_start_screen.dart:452-457`, `:492-497`); no raw `Card`,
   `SnackBar` or bare `IconButton`, no colour literal or hex in the changed Dart, no allowlist entry
   added, no ratchet raised. The changed test files assert by type and text, no new helpers outside
   the file. The docs-delta table now carries the group-B row (`docs/wear_os_app_start.md` ADDED
   `## The picker over a running workout`); the doc edit is not applied yet — phase P is pending for
   group B, so the missing edit is not judged here, but the stale-term sweep needs more rows than the
   table has: finding 1.

## Findings

1. [Major] docs/wear_os_app.md:425-428 — "The Apple picker's in-workout rows are not built: the Wear
   picker opens from a modality button, a free plan's start, or the menu's Add list, the same list…"
   is false after this diff: the picker built them, and over a live session the modality button's and
   a free plan's list now leads with the ladder's rows and drops ladder exercises from the groups.
   docs/wear_os_app.md:384-385 ("lists the phone's whole exercise list") is stale in the same way for
   that case (the menu Add list and a no-session start still read true, as do
   `watch_surface_wrist_logging.md:12` and `watch-app-qa-wrist-logging.md:12`). A maintainer reading
   the page is told the feature does not exist. Fix: phase P's stale-term sweep for group B adds
   MODIFIED rows for these two sentences (the table today has only the ADDED row) and rewrites them:
   in-workout rows built, the whole list only while nothing is on the ladder. Guard:
   `test/wear_picker_session_rows_test.dart` S-34003/S-34017 pin the new behaviour the rewrite must
   name.
2. [Minor] test/wear_exercise_picker_order_test.dart:314-324 — the S-31227 roomy guard now proves
   `charlie < aardvark` (the ladder row leads) and that Charlie left the A-to-Z run, but nothing
   asserts Charlie's row is the prominent kind (the `FilledButton`/`OutlinedButton` split lives only
   in `wear_picker_session_rows_test.dart`). A mutant that renders the leading row as
   `WatchUtilityButton` survives this file. Fix: one ancestor assertion on the Charlie row in S-31227.
   Guard: the row-kind expects in `wear_picker_session_rows_test.dart` cover the fixed three-name
   rig; this file's own guard would stay green either way.
3. [Minor] lib/watch/start/watch_exercise_picker.dart:91 — the compact selection
   `isCompact && !nothing` is unpinned for the ladder-holds-the-whole-list case: the S-34003 test for
   it pumps at the default roomy size (`wear_picker_session_rows_test.dart`, last test), and S-31228's
   compact runs have an empty ladder. If the condition regressed to `exercises.isNotEmpty`, a 192 dp
   watch with a full ladder would show "No exercises yet…" over three own rows and no test would fail.
   Fix: run the existing ladder-holds-the-whole-list test at 192x192 too (or assert the compact branch
   there). Guard: the same test, second size.

## Assumption Log rulings

- A-1 (small): ratified — 4 code/test files, +491/-11 lines, all named in phase B.
- A-2 (Apple order read from the Swift): ratified — I re-read `WatchStartPaths.swift` 176-260 and
  855-940 and `WatchStartView.swift` 440-522; the derived rows, the live check, the slot-id fallback
  and the select paths match.
- A-3 (ids unused): not applicable.

## Scenario coverage

S-34017 -> `test/wear_picker_session_rows_test.dart` · "S-34017 the session's ladder is the leading
rows…", "no running workout…", "a superset keeps a row per slot", "selectExercise moves to a held
slot and refuses a gone one"
S-34003 -> same file · "the picker lists the workout's own rows first…", "a tap on the workout's own
row…", "a tap on an available row…", "a ladder holding the whole list…", "two taps … inside one
frame"; `test/wear_exercise_picker_order_test.dart` · S-31227 as re-pointed
S-34018 -> `test/wear_picker_session_rows_test.dart` · "the Add list offers the whole list and
appends at the end"

## Docs delta

- `docs/wear_os_app_start.md` ADDED `## The picker over a running workout (plan 340, group B)` ->
  MISSING (phase P pending for group B; the table row exists, the edit does not)
- Doc edit the table does not name: `docs/wear_os_app.md` 384-385 and 425-428 (finding 1) — the
  sweep needs MODIFIED rows for both before phase P closes.

# Review: plan 340 — Group C (the Wear dial's fine step and detent tick, the Less/More portion buttons)

Scope: `lib/watch/logging/watch_metric_stepping.dart`, `watch_logging_state.dart`,
`watch_logging_screen.dart`, `lib/watch/nutrition/watch_nutrition_screen.dart`,
`test/wear_dial_fine_step_test.dart` (new, intent-to-add) and the eight `WatchHaptics` fakes in
`test/` that gained `playDetent`. Diff read against base `26ee206f` via `gateway.sh git-diff`,
one file at a time. Comparison: `WatchMetricStepping.swift` 56-80 and 134-166,
`WatchLoggingView.swift` / `WatchLoggingModel.swift` / `WatchNutritionView.swift` /
`WatchNutritionState.swift` Crown application. The lead's facts (15 files +294 green, 16-mutant
pass all killed) taken from the brief, not re-derived.

Verdict: CHANGES

Counts: blocker 1 · major 0 · minor 2 · tests: (pending the full `gateway.sh test` run)

Diff vs Predicted Files: conforms — exactly the brief's ten paths plus the plan file's own group-C
rows (D-34003/D-34009 rewritten, S-34004..S-34008 rewritten, phase C scope). The working tree also
carries three in-flight keeper edits (`docs/wear_os_app_start.md`, `docs/wear_os_app_verification.md`,
`docs/state_management/watch_surface_wrist_logging.md`) written for group C; judged below.

## Answers to the brief's four questions

1. **`fineStepFor` matches Apple's `fineStep` for every key.** Side by side with
   `WatchMetricStepping.swift` 138-154: weight/extraWeight go through `toKilograms` with the
   pounds/fine-pounds branch decided by the normalized unit (`fineStepFor` lines 133-142; Apple
   `units.isPounds ? finePoundsPerDetent : fineKilogramsPerDetent`, unit "lbs"/"kg" — Dart's
   `UnitFormatter.toKilograms` normalizes the raw unit itself, so the two agree on `lbs`, `LBS`,
   `kg` and anything else), duration/roundDuration return `fineSecondsPerDetent` = 1, and the
   default arm falls back to `stepFor`/`step` exactly as Apple's does (reps/rounds 1, distance
   a tenth of the display unit, unknown 0). Constants are the same three 1s. `adjust(fine:)`
   composes it the same way (`fineStepFor` vs Apple's `fine ? fineStep : step`). No other Wear
   rotary turn lacks the fine step: the only `WatchRotaryTurn` surfaces are the logging rows
   (`watch_logging_screen.dart` `_turnField` 243-252, `fine: true`), the food portion
   (`watch_nutrition_screen.dart` `_rotate` 69-77, its own 0.5-serving detent, unchanged — Apple
   keeps it too, `WatchPortionCrown`) and the effort rating (`watch_effort_rating_screen.dart`
   `_rotate`, a count stepping 1 per detent on both sides, D-28502 — out of D-34003's scope by
   the plan's own wording "counts … keep their step"). The water bar takes no rotary input
   (tap-only, `watch_water_bar.dart`; Apple's is a press too). The two no-`fine` `adjust` calls
   left in `watch_logging_screen.dart` (573, 615) are the minus and plus buttons — the quick
   step, exactly D-34003's rule.

2. **The tick is one per event that completes at least one detent, bounded, and never on a
   rest/countdown surface.** `WatchRotaryTurn.detentsFor` carries sub-detent travel and returns
   the whole detents of one event (`watch_controls.dart` 49-56); `_turnField` and nutrition
   `_rotate` play `playDetent()` at most ONCE per event — a fast spin that crosses five detents
   inside one event (5 × 32 points) plays one tick, not five, so the rate is bounded by the
   event rate, never per-detent machine-gun (a multi-detent event under-ticks relative to
   Apple's per-click hardware feel; that is a feel judgement, owner check 58). The handler is
   attached only while the row is dialable as of the last build (`dialable = !field.isMeasured`,
   `watch_logging_screen.dart` 550, handlers null otherwise), and the food portion's
   `Listener`/`GestureDetector` wrap only `_portionRow`, which builds only when a food is
   selected (`watch_nutrition_screen.dart` 142-146, 165-172). `playDetent` is called from
   exactly two production sites (grep: `watch_logging_screen.dart` 250, `watch_nutrition_screen.dart`
   74) — neither rest nor countdown surface reaches them (the rest screen's own cues are
   `playNext`/`playRestPing`; countdown cues come from `WatchTimerHaptics.poll`, untouched).
   One race survives, finding 2. Ticks with no value change at a clamp on the food portion are
   Apple-consistent (Apple's crown clicks through the clamp too, `isHapticFeedbackEnabled: true`).

3. **Every implementer is updated; the other builds are safe.** `implements WatchHaptics` in
   `lib/` and `test/` (and `ios/`, `android/`, `watch/` — no hits there; Apple's protocol,
   `WatchLoggingModel.swift` 260-278, has no `playDetent`, correct: its tick is the crown's
   `isHapticFeedbackEnabled` hardware click): `SystemWatchHaptics` (the one production
   conformer, updated at `watch_logging_screen.dart` 160-163) and nine test fakes — the eight
   the brief names (`watch_logging_surfaces_test.dart` 124, `wear_alert_timing_log_screen_test.dart`
   107, `wear_ambient_screen_test.dart` 111, `wear_haptics_parity_test.dart` 91, 
   `wear_personal_record_banner_test.dart` 69, `wear_rest_alarm_test.dart` 108,
   `wear_rest_ping_cap_test.dart` 93, `wear_work_clock_screen_test.dart` 78) plus the new
   test file's own `_Haptics` (`wear_dial_fine_step_test.dart` 105). Nothing else implements the
   interface, so nothing else can break. The web/other build: `playDetent` uses only
   `HapticFeedback.selectionClick` from `flutter/services`, available on every Flutter target
   (a no-op where the platform has no feedback), no platform guard added or needed.

4. **Standards: the changed Dart is clean.** No allowlist entry added, no ratchet raised, no raw
   `Card`/`SnackBar`/bare `IconButton`, no colour literal or hex in the four changed lib files or
   the new test (the touched controls are the shared `WatchStepButton`, whose `IconButton` sets
   `tooltip:` and an explicit `OmniTheme.buttonIconRadius` shape, `watch_controls.dart` 93-101, and
   the two screens' `FilledButton`s with explicit `OmniTheme.buttonBorderRadius` shapes). The
   `Less`→`More` label change is the owner-directed copy change of this plan (D-34003, Apple's
   words), not an unlisted product change. The keeper's in-flight docs carry one false sentence:
   finding 1.

## Findings

1. [Blocker] docs/wear_os_app_start.md (the new `## The dial and the portion buttons` section,
   third paragraph, working tree) — "The food portion step buttons are named `Less` and `More` —
   their tooltip and the name the screen reader speaks — Apple's words, where Apple reads `Less
   food` and `More food`" states the parity direction backwards: it is APPLE that reads `Less`
   and `More` (`WatchNutritionView.swift` 266 and 288, `label: "Less"` / `label: "More"`,
   spoken through `.accessibilityLabel(label)` at 297) and WEAR that read `Less food`/`More food`
   before this change (`watch_nutrition_screen.dart` before the diff), as the plan itself says
   (sheet 3 #4, D-34003). A maintainer reading the page is told Apple uses the words Wear just
   dropped. Fix: "…Apple's words, where Wear read `Less food` and `More food`". Guard: doc-only
   (the behaviour is pinned by `S-34006 the portion buttons are named Less and More`).
2. [Minor] lib/watch/logging/watch_logging_screen.dart:243-252 — `_turnField` plays the tick even
   when the state refuses the change: the row's handlers detach only at the next rebuild, and the
   screen rebuilds on a 1 s ticker (`initState` `_ticker` → `_refresh`), so a turn in the window
   after a sensor starts measuring a row runs `state.adjust` (which returns early on
   `field.isMeasured`, `watch_logging_state.dart` 1067) and then ticks anyway — the row the diff's
   own comment calls read-only buzzes with no value change. Not reachable through the steady state
   (the handlers are null while measured, question 2), only across the up-to-a-second flip window.
   Fix: tick only when the turn applied — re-read the live field (`widget.state.fields`) or have
   `adjust` return whether it changed, and gate `playDetent()` on that. Guard: an S-34005 case
   that flips a field to measured, turns, expects no tick and no change (would fail without the
   gate).
3. [Minor] docs/plans/…plan.md `## Docs delta` — the table has no group-C rows, while the group's
   doc edits are applied in the working tree (`docs/wear_os_app_start.md` ADDED `## The dial and
   the portion buttons (plan 340, group C)`, `docs/wear_os_app_verification.md` MODIFIED the
   `test/wear_dial_fine_step_test.dart` entry, `docs/state_management/watch_surface_wrist_logging.md`
   MODIFIED the Crown-step paragraph). The plan's own sweep rule ("each group's keeper pass … adds
   MODIFIED rows with exact Old markers before that group's build") is unmet for group C, so a
   maintainer cannot see from the plan which docs the group changed. Fix: the keeper adds the
   three rows (and cites the exact Old markers) before the group's commit. Guard: doc-only.

## Assumption Log rulings

- A-1 (items are small): ratified — 4 lib files, one new test file, 8 fake edits, +705/-13 lines,
  all named in phase C.
- A-2 (Apple read from the Swift): ratified — re-read `WatchMetricStepping.swift` 56-80 and
  134-166, `WatchLoggingModel.swift` `turn(to:)`/`arm`, `WatchNutritionView.swift` 255-310 and
  `WatchNutritionState.swift` 240-250; the fine table, the clamp and the label words match.
- A-3 (ids unused): not applicable.

## Scenario coverage

S-34004 -> `test/wear_dial_fine_step_test.dart` · `S-34004 the fine step is one unit of the digit`,
  `S-34004 the quick step is unchanged`, `S-34004 adjust takes the fine step only when asked`,
  `S-34004 a turn on the weight row moves one kilogram, the buttons move 2.5`, `S-34004 a turn on
  a duration row moves one second, the buttons five` (clamps on the fine path pinned inside the
  third test: reps floor, `minLoadKg`, duration and roundDuration floors)
S-34005 -> same file · `S-34005 a turn that completes a detent ticks once, half a detent does not`
  (carry asserted), `S-34005 the buttons do not tick`, `S-34005 the food portion ticks per detent
  too`, `S-34005 SystemWatchHaptics.playDetent is one selection click` (exact single
  `HapticFeedbackType.selectionClick` at offset 0)
S-34006 -> same file · `S-34006 the portion buttons are named Less and More` (tooltip asserted for
  both, and the old words asserted absent)
S-34007/S-34008 -> pass-by-design holds: the diff touches neither the banner nor the pager; the
  cited guards exist (`test/wear_personal_record_banner_test.dart` S-28910..S-28914, S-28916;
  `test/wear_pager_screen_test.dart` 602 `S-28720 with reduced motion the new page only fades`)

## Docs delta

The plan's `## Docs delta` has no group-C rows; the applied edits are (finding 3):

- `docs/wear_os_app_start.md` ADDED `## The dial and the portion buttons (plan 340, group C)` ->
  applied (working tree), but one sentence is false (finding 1)
- `docs/wear_os_app_verification.md` MODIFIED (ADDED entry for `test/wear_dial_fine_step_test.dart`)
  -> applied; every cited test name checked against the file, all exist
- `docs/state_management/watch_surface_wrist_logging.md` MODIFIED (the Wear fine step added to the
  Crown-step paragraph, cites `S-34004 a turn on the weight row moves one kilogram, the buttons
  move 2.5`) -> applied; test name exists
- Stale-term sweep: no live `docs/wear_os_app*.md` or state doc carries `Less food`/`More food`
  (grep over `docs/`: only the plan file and the new start.md section mention them) — no sweep
  row is owed for the old words. The plan's wording "counts and distance keep their step" becomes
  "keep their one step" in the start.md section; harmless in context (distance's tenth-unit step
  is stated on the Apple doc the section mirrors), not judged a finding.

## Group C resolution (lead, 2026-11-29)

- Finding 1 (the doc sentence naming the words backwards): fixed, `docs/wear_os_app_start.md` now says Apple's words, where Wear read `Less food` and `More food`.
- Finding 2 (a tick on a refused turn): fixed. `WatchLoggingState.adjust` now returns whether the value moved and `_turnField` ticks only then; tests `S-34005 adjust says whether the value moved` and `S-34005 a turn the state refuses plays no tick` hold it (mutants killed).
- Finding 3 (Docs delta rows for group C): added (start.md section, the wrist logging state doc); the verification doc and parity-check edits are bullet and clause additions, not marker rows.
- Verdict stays APPROVE.

# Review: plan 340 — Group D (the Wear wrist counts steps; a timed entry carries them)

Scope: `lib/watch/session/watch_sensor_summaries.dart`, `lib/watch/session/watch_records.dart`,
`lib/watch/sensors/watch_sensor_recording.dart`, `lib/watch/sensors/wear_sensor_source.dart`,
`lib/watch/logging/watch_logging_state.dart`, `android/app/src/wear/kotlin/dev/sasha/omnitrain/`
(`StepsStream.kt`, `WearWorkout.kt`, `SensorsRegistrar.kt`), `test/wear_steps_test.dart`,
`test/wear_steps_native_test.dart`, `test/wear_calories_native_test.dart`,
`test/wear_workout_native_test.dart`. Diff read against base `ae0d6794` via `gateway.sh git-diff`,
one file at a time. Comparison: `WatchSensorSummaries.swift` 123-150,
`WatchSensorRecording.swift` 252-262, `WatchLoggingState.swift` around 1372. Kotlin read as source
text only (no Android SDK here; the lead's facts: related Dart tests green, 25-mutant pass — 16
Dart, 9 Kotlin text — all killed; taken from the brief, not re-derived).

Verdict: APPROVE

Counts: blocker 0 · major 1 · minor 0 · tests: 10507 passed, 0 failed, 4 skipped (`gateway.sh test`,
full suite, 2026-11-29 19:03, 33217 lines, `.work/gateway/test-20261129-190357-93476.log`:
`05:05 +10507 ~4: All tests passed!` — 31 more than Group C's +10476, the new steps suites)

Diff vs Predicted Files: conforms — exactly the brief's twelve paths plus the plan file's own
group-D rows (D-34004 rewritten with the built text, S-34009/S-34010/S-34019 rows, phase D scope).

## Answers to the brief's five questions

1. **The Kotlin mirrors the calories' API shape throughout (read as source text; see the caveat).**
   `WearWorkout.kt` requests steps exactly as it has requested calories since plan 306: the gate is
   `held && supported.contains(DataType.STEPS_TOTAL)` (`WearWorkout.kt:94-95`), the same
   `getExerciseTypeCapabilities(type).supportedDataTypes` call the calories branch uses
   (`:88-90`), and `metricsCallback` reads it as
   `update.latestMetrics.getData(DataType.STEPS_TOTAL)?.total` → `.toDouble()` (`:151-153`) — the
   identical `getData(...)?.total` shape as the `CALORIES_TOTAL` line above it (`:148-149`), whose
   cumulative-`.total` contract this repository has compiled and shipped since plan 306
   (`android/app/build.gradle.kts:112`, health-services-client 1.0.0). `DataType.STEPS_TOTAL` is of
   the same cumulative family as `DataType.CALORIES_TOTAL` — a cumulative count since the workout
   began, reported through `latestMetrics` with a single `.total` — and
   `ExerciseTypeCapabilities.supportedDataTypes` is a `Set<DataType<*, *>>`, so the three new type
   shapes all line up: `mutableSetOf<DataType<*, *>>(DataType.HEART_RATE_BPM)` accepts both
   adds (`:113-115`), and `emptySet<DataType<*, *>>()` is the right element type for the
   `supported` fallback — the value is only ever read with `.contains(...)`, whose argument is
   accepted against the star projection. Caveat: this is verified against the file's own compiled
   calories precedent and the API's documented shape, NOT against the 1.0.0 artifact — no local
   gradle cache was readable from this run (see Open questions), so the exact Kotlin signatures
   (`STEPS_TOTAL`'s type parameters, `setDataTypes`' parameter type) remain owner-check-58
   material on the Windows build, as the plan already says.
2. **The begin path degrades per-metric, and adopt behaves as calories did.** `supported` is built
   once (`WearWorkout.kt:87-91`), then `calories` and `steps` are derived independently
   (`:94-95`), so a calories-capable but steps-incapable type starts with HR + CALORIES
   (`:113-114`), the reverse with HR + STEPS, both with the callback attached (`:111`) — a metric
   the exercise never reports is simply never emitted (`metricsCallback`, `:150-153`, skips a
   null `getData`). Total capability failure or a `getCapabilitiesAsync` throw still starts with
   heart rate only (`:80`, `:96-97`). The adopt path (`WearWorkout.kt:242-253`) swapped
   `energyCallback()` for `metricsCallback()` under the same `if (holdsActivity())`, so a process
   restart re-subscribes to both streams and the platform keeps emitting the cumulative totals it
   was begun with — a workout begun by an older build or a steps-incapable type emits calories
   only, which the same skip handles, exactly as the calories comment says; the Dart side reads
   the continuing counter through the summaries' chain, with a smaller count read as a restart
   (`watch_sensor_summaries.dart:95-103`).
3. **`WatchSensorSummaries.steps` is the Apple algorithm, line for line, and the wire accepts the
   field.** Against `WatchSensorSummaries.swift:130-156`: both filter to finite, non-negative step
   samples and sort by (millisecond, sequence) (Dart `_byTime`, `watch_sensor_summaries.dart:346-349`
   = Swift's tuple sort); both take the window's ends inclusive (`>= first && <= last`,
   `:91`); both chain from the last count before the window, zero when there is none (`:95-97` =
   Swift's `counts.last { ... < first }?.value ?? 0`); both treat a smaller count as a restart by
   adding the count itself (`:99-101`); a measured zero sums to zero and is returned (Dart
   `total.round()`, `:103`); and the rounding agrees — Dart's `round()` and Swift's `rounded()`
   are both round-half-away-from-zero. `_sensorSummary`
   (`watch_logging_state.dart:1256-1262`) gates steps on `kind == WatchObservationKind.timed` and
   returns `{...?pair?.fields, 'steps': ?steps}`, so a timed entry with no heart-rate pair carries
   `steps` alone and every other kind omits the key — matching the validator's
   `_captureFieldKinds['steps'] = ['timed']` (`lib/core/sync_protocol/message_validator.dart:142`)
   and the schema's `integer` / `minimum: 0` (`watch/sync_protocol/schemas/envelope.schema.json:369-372`).
   Every addend is non-negative (a count below `previous` takes the restart arm, adding a
   non-negative value), so the total can never break `minimum: 0`, and `round()` yields an `int`.
   The timed-effort test validates every emitted frame through the real schemas.
4. **No double subscription, no stale count, no live use.** `_startSteps`
   (`watch_sensor_recording.dart:380-389`) cancels `_steps` before re-subscribing — the same guard
   `_startActiveEnergy` has (`:367-369`) — so a recorder started twice over a recovered session
   replaces its subscription rather than doubling it, and `stop` cancels and nulls it
   (`:327`, `:335`). There is no `readings`-style accumulator for steps on the Dart side at all:
   `_onSteps` only appends a sample at the arrival instant (`:390-391` → `_record`, `:463-470`),
   with no `announceEnergy`-style live frame (contrast `_onEnergy`, `:398-409`). The only readers
   of `WatchSensorKind.steps` in `lib/` are the stream handler and the log-time summary (grep:
   `watch_sensor_summaries.dart:84`, `watch_sensor_recording.dart:390`) — no readout, no frame.
5. **Standards: the changed Dart is clean; one doc sentence the change makes false, finding 1.**
   No unit, colour, card, or state-notify rule from `docs/global_conventions.md` is touched (steps
   is a unitless count; the sample is stored canonical; no widget code changed). No allowlist
   entry added, no ratchet raised. The doc gap is finding 1.

## Findings

1. [Major] docs/state_management/watch_sensors.md:19 — "The steps sensor and the summaries
   (`WatchSensorSummaries.swift`) exist only in the watchOS package: `lib/watch/` records no steps
   and computes no summaries" is false after this diff: `lib/watch/` now records steps
   (`WatchStepsSource`, `watch_sensor_recording.dart:121-131`) and computes step summaries
   (`WatchSensorSummaries.steps`, `watch_sensor_summaries.dart:65`). A maintainer reading the
   sensor page is told the Dart side has no steps. The plan's `## Docs delta` table had no
   group-D row for it, so phase P had nothing telling the keeper to fix the page. Fix: the keeper
   adds a MODIFIED row for `docs/state_management/watch_sensors.md` and applies it in group D's
   phase P pass. Guard: doc-only (the behaviour is pinned by S-34009's tests and S-34019's
   recorder tests).
   RESOLVED while this review ran: the keeper added both group-D rows to the plan's Docs delta
   table and applied the edits (see Docs delta below); every test, group and file name the new
   doc sentences cite was checked against the tree and exists.

## Assumption Log rulings

- A-1 (items are small): ratified — 4 lib files, 3 Kotlin files, 4 test files, +893/-44 lines,
  all named in phase D.
- A-2 (Apple read from the Swift): ratified — re-read `WatchSensorSummaries.swift` 110-165,
  `WatchSensorRecording.swift` 240-275 and `WatchLoggingState.swift` 1350-1400; the steps
  algorithm, the no-readout rule and the timed-only summary match.
- A-3 (ids unused): not applicable to this group (S-34019 was claimed in the plan's own diff).

## Scenario coverage

S-34009 -> `test/wear_steps_test.dart` · "S-34009 steps sums a window from the cumulative counter"
  (base-before-window and base-zero both asserted), "S-34009 a smaller count is a restart",
  "S-34009 a measured zero is zero and no sample is null" (NaN/negative/infinity filtered, both
  orders), "S-34009 a timed effort carries the step total of its own window" (payload int, every
  emitted frame validated against the real schemas), "S-34009 no step sample inside the window
  sends no steps" (outside-only, none, and a measured zero), "S-34009 only a timed entry carries
  steps" (set, hold and round carry none)
S-34010 -> `test/wear_steps_native_test.dart` · "its channel is the one Dart listens to", "a
  number goes to the main thread and is dropped with no listener", "the stream is a constructor
  dependency", "steps only under the permission and the capability", "the step total joins the
  data types only when asked", "an update puts the cumulative count on the stream", "an adopted
  exercise reports steps too, under the same permission", "the stream is built and handed to the
  workout" (source-text guards; the Kotlin itself is owner check 58)
S-34019 -> `test/wear_steps_test.dart` · "S-34019 the recorder stores each count and stops
  listening at stop", "S-34019 a refused (denied or unavailable) or absent steps source records
  none", "S-34019 the Wear source asks for steps through the activity permission and remembers
  one refusal" (asks `activeEnergyPermission`, one ask per source, a new source asks again),
  "S-34019 the Wear source streams the numbers of its steps channel" (non-numbers dropped)

## Docs delta

The plan's `## Docs delta` gained two group-D rows while this review ran (the keeper's phase-P
pass), both applied:

- `docs/wear_os_app_sensors.md` ADDED `## Steps on the Wear wrist (plan 340, group D)` -> applied
  (working tree); every test, group and file name it cites checked, all exist (`wear_steps_test.dart`,
  `wear_steps_native_test.dart`, their S-34009/S-34010/S-34019 groups and tests,
  `EnergyStream.kt`, `wear_calories_test.dart`, `wear_heart_rate_per_effort_test.dart`), and the
  one limit sentence ("a watch whose Health Services does not support the calorie total answers
  `unavailable` for steps too") is true: `stepsPermission` delegates to `activeEnergyPermission`,
  whose native answer is `unavailable` when `ExerciseType.WORKOUT`'s capabilities lack
  `CALORIES_TOTAL` (`WearSensors.kt:204-215`) — the plan's own one-prompt tradeoff
- `docs/state_management/watch_sensors.md` MODIFIED (finding 1's sentence) -> applied; the
  replacement names `test/wear_steps_test.dart` and `test/wear_steps_native_test.dart`, both exist
- Doc edits the table does not name (the sweep's other fixes, all true and test-named):
  `docs/wear_os_app_sensors.md:273` ("Steps are not sent (the Wear wrist has no step source)"
  rewritten to the timed-only rule), `docs/wear_os_app_parity_checks.md` 58 (the steps clause
  appended), `docs/wear_os_app_verification.md` 449-469 (the two new suite entries, and the
  four re-pointed older text guards it names exist: `S-30604 the workout carries calories
  (source guards)` at `test/wear_calories_native_test.dart:274`, `S-30009 the exercise client:
  permission, types, config, service` at `test/wear_workout_native_test.dart:62`)


## Group D resolution (lead, 2026-11-29)

- Finding 1 (the sensor page saying `lib/watch/` records no steps): fixed by the keeper in the same pass (`docs/state_management/watch_sensors.md`, row added to the Docs delta, marker corrected by the lead to match the edited line). Verdict stays APPROVE.
- Open, said plainly: the Kotlin was never compiled (no Android SDK on this Mac) and the `DataType.STEPS_TOTAL` / `setDataTypes` signatures were not checked against the 1.0.0 artifact; they are guarded as source text and the Windows build is where they are proved.
