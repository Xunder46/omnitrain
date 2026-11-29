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
