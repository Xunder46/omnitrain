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
