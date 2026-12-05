# Review: plan 322

Verdict: CHANGES REQUESTED

Counts: blocker 0 · major 2 · minor 3 · tests: not run (the brief forbids tests; the brief's own facts: every new file passes, analyze 174 issues / 0 errors at baseline, full suite running by the lead — no counts pasted by me)
Diff vs Predicted Files: conforms — the 16 files of `git diff dcb61b56 --stat -- lib test docs` are exactly the plan's phase scopes (8 lib, 5 test, 3 docs); nothing outside.

## Findings

1. [Major] `test/wear_start_connection_shell_test.dart:196-210` (`_populateFinishedSession`) — the fixture receipts the finished session's `session_end` row before `_open` (`await harness.engine.confirmObservations([end.entryId]);`), so every shell case shows the count of the sets only. A maintainer who "simplifies" `lib/watch/start/watch_sync_notice.dart:19-23` `_logged` to also drop `WatchObservationKind.sessionEnd` sees every test stay green, while a real just-finished workout's line loses one entry (`1 entry` becomes nothing for a single set) — the plan's decided Apple-parity fact "the workout's `session_end` counts as an entry until receipted" is pinned by no test. The fixture itself is honest (a phone that receipted the end row is a real state, and the comment says so); the just-finished case is the missing one. `docs/wear_os_app_start.md:141-149` states the behaviour citing S-32207 tests that do not cover it. Fix: one case in `test/wear_sync_notice_test.dart` that finishes a session, leaves the end row unreceipted, and asserts the count includes it (one set + the end row → `2 entries waiting for your phone`). Guard: that new case.
2. [Major] `docs/wear_os_app_verification.md:250-254` — claims `test/wear_start_connection_screen_test.dart` covers "300, 227-class and 192 dp". The file has only 300 dp and 192 dp cases (every `_open` call uses 300 or 192; no 227 anywhere). A reader hunting the 227 dp overflow case finds nothing. Fix: drop "227-class" from the sentence, or add the 227 dp case the plan's rule-o probe names.
3. [Minor] `docs/wear_os_app.md:701` — check 39 ends mid-sentence: "bring the phone back and let it sync: the line goes" — no "away", no period; the reader cannot tell whether the clause is complete. Fix: "…the line goes away."
4. [Minor] `lib/watch/app/wear_app.dart:449-471` — `_followSync` can create the 500 ms `Timer.periodic` after `dispose`: `_boot`'s `await _catchUp()` (wear_app.dart:478-486) resumes on a defunct State, and `dispose`'s `_syncWatch?.cancel()` already ran against null. Bounded and self-healing — the first tick sees `!mounted`, cancels, and no `setState` runs after dispose — but a test that unmounts mid-boot leaves a pending timer for one tick. Fix: `if (!mounted) return;` at the top of `_followSync`.
5. [Minor] `docs/wear_os_app_start.md:126-127` — "a resume catch-up runs the same `catchUp` path" is a behaviour sentence naming no test (no new or known test drives `didChangeAppLifecycleState`; true by code identity, wear_app.dart:289-291). Fix: mark the clause owner-checked or add a shell case that pumps the lifecycle change.

## Answers to the brief's four questions

1. **Timers and the manual flag (wear_app.dart).** No lost flag, no two timers, no realistic stuck-true path. `_followSync` cancels `_syncWatch` before assigning (one timer ever) and re-captures the same `progress` object, so a resume catch-up during a manual sync loses nothing; the flag is a field, consumed at the window's end with the correct verdict. `_manualSyncPending` cannot stick in practice: `sync()` calls `progress.begin()` before its first await (`watch_sync_orchestrator.dart:119-121`, the comment says so), so `_followSync` right after the call always sees the window active; the tick consumes the flag when `isActive()` goes false. The only theoretical stick is a >20 s forward clock jump between `begin()` and the `_followSync` read (the plan accepts clock jumps, "the same as Apple"). Post-dispose: both timers are cancelled in `dispose`; their callbacks are `mounted`-guarded; finding 4 is the one bounded leak.
2. **Port vs Swift (watch_sync_progress.dart).** No rule changed. Cap: Swift `now.timeIntervalSince(beganAt) >= capSeconds` (WatchSyncProgress.swift:60) = Dart `now.difference(began) >= cap` (watch_sync_progress.dart:60). Quiet: Swift `< quietSeconds` (:62) = Dart `< quiet` (:63). `begin`: Swift `guard !isActive(at: now)` then resets `newestReplyAt`/`routinesArrived` (:85-90) = Dart `if (isActive(at: now)) return;` then the same reset (:78-83). `noteArrival`: Swift refuses when `!isActive` or a non-reply type, sets `newestReplyAt`, flags `routines_down` (:97-103) = Dart identical (:86-95). `endedWithoutAnswer`: `beganAt != nil && !isActive && !routinesArrived` (:73) = Dart identical (:67). The seven reply types match one for one.
3. **The tests.** No cannot-fail case found: the absence pins can fail against the real mutation classes (the tri-state mutant makes the cold-start line appear), the window edges are exact (89/90 s, 19.5/20 s, 1.9/2.0 s), and the re-arm cases assert a line that only the timer can draw. No loosened assertion found. The fixture question: honest but incomplete — see Major 1 (the `session_end` count is pinned nowhere).
4. **The docs.** Every sentence traced to a test it names, except the two Majors above and Minor 5. Old markers: the delta table has only ADDED rows with `-`; the stale-term sweep is still true (live hits are the new sections in `wear_os_app_start.md` and check 39, plus the declared-unchanged Apple descriptions in `state_management/watch_surface_wrist.md:95,125` and `watch-app-qa-wrist-logging.md:234`). `docs/wear_os_app.md` size: not checked — no byte-measuring command is permitted to me; the plan's 50.3 KB + <1 KB estimate leaves the band, and the keeper's band report is not in the evidence file.

## Assumption Log rulings

- A-1 (Apple rules and words) — ratify: the copy constants and both ports match the Swift sources; the tests pin the words.
- A-2 (one plan, three serial units) — ratify: process, and the shared files show no seams.
- A-3 (scope guard ~250 lines) — ratify: 3107 insertions, all in the predicted set.
- A-4 (real-radio event timing unproven) — ratify: correctly deferred to owner check 39, and check 39 tells the owner to record the latency and treats "never changes" as a finding.
- A-5 (S-32201..32209 unused) — ratify: the ids are used consistently across the five test files and the docs.

## Docs delta

- `docs/wear_os_app_start.md` ADDED status line -> applied
- `docs/wear_os_app_start.md` ADDED Syncing row -> applied
- `docs/wear_os_app_start.md` ADDED waiting line -> applied (behaviour sentence needs Major 1's guard)
- `docs/wear_os_app.md` ADDED check 39 -> applied (Minor 3 truncation)
- `docs/wear_os_app_verification.md` ADDED reachability test row -> applied
- `docs/wear_os_app_verification.md` ADDED shell test row -> applied (Major 2's "227-class")
- `docs/wear_os_app_verification.md` ADDED progress test row -> applied
- `docs/wear_os_app_verification.md` ADDED notice test row -> applied
- Doc edits in the diff the table does not name: none.

## Scenario coverage

- S-32201 -> test/wear_phone_reachability_test.dart · group `S-32201 phone reachability` (6 cases, read)
- S-32202 -> wear_phone_reachability_test.dart · `unknown says nothing, an answer says the Apple words`; wear_start_connection_screen_test.dart · the S-32202 group; wear_start_connection_shell_test.dart · the three S-32202 cases (read)
- S-32203 -> test/wear_sync_progress_test.dart · group `S-32203 the ported arithmetic` (11 cases, read)
- S-32204 -> wear_sync_progress_test.dart · group `S-32204 the orchestrator feeds the window` (4 cases, read)
- S-32205 -> test/wear_start_connection_screen_test.dart · group `S-32205 the Syncing row and the no-answer line (plan 322b)` (6 cases, read)
- S-32206 -> test/wear_start_connection_shell_test.dart · group `S-32206 the shell follows the sync window (plan 322b)` (6 cases, read)
- S-32207 -> test/wear_sync_notice_test.dart · four groups (13 cases, read)
- S-32208 -> wear_start_connection_shell_test.dart · group `S-32208 the waiting line (plan 322c)` (7 cases, read); wear_start_connection_screen_test.dart · group `S-32208 the waiting line (plan 322c)` (3 cases, read)
- S-32209 -> asserted inside the S-32206/S-32208 shell cases (`isTicking`/`isFollowingSync` false after each settle) (read)
