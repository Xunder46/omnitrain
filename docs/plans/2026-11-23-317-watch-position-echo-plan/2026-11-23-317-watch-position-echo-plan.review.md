# Review: plan 317 (the position echo rule on the Wear and Apple wrists) · P0–P4 · 8cbe523f..working tree

Verdict: APPROVE
Counts (the governor's run, per the evidence file and the brief — the brief says run no test): `flutter analyze` 174 issues, 0 errors (baseline 174); `test/wear_position_echo_test.dart` 36 tests green; Swift package 1621 tests, 0 failures (`WatchPositionEchoTests` 11, `WatchHoldSlotAfterJumpTests` 9 incl. V3b green); mutation pass 14 Wear + 15 Apple mutants all killed; docs contract tests green; `plan-lint after` clean. No individual RED AT verdicts were given to this review; the red-reason analysis below is my own reading of each guard.
Diff vs Predicted Files: conforms — all 17 files are the plan's predicted set (2 plan docs, 4 docs, 4 production, 6 tests, 1 contract); nothing outside scope.

## 1. Missed or false moves — OK

Every writer of a session row's `currentExerciseIndex`, per stack (Dart `watch_session_engine.dart` / Swift `WatchSessionEngine.swift`; `_noteWristMove`'s only call site is `_transitionTo` 1741, `noteWristMove`'s only caller `transitionToExclusive` 1697):

- **start** (Dart 394 / Swift 412, `createSession`): index 0 on a fresh session via `_appendSessionRow`/`storeSessionRow`. Not a move — the prior ladder is empty, `_slotIdAt`/`slotId(in:at:)` return nil, there is no left slot. Correct to not remember.
- **advanceExercise** (Dart 410 / Swift 429): through the transition → noted. Wrist move, should be remembered. On Wear no production UI calls it (only the debug surface and the mirror debug main); the engine API is still the right place for the note.
- **selectExercise** (Dart 429 / Swift 450): through the transition → noted. Covers the Wear menu jump (`watch_menu_state.dart:149`) and the Wear pager swipe (`watch_pager_state.dart:71` `land` → `menu.jump` → `selectExercise`), and on Apple the pager, the menu and the rest Next's jump (603-606, 1076-1079 → `selectExercise`). ✓
- **addExercise moveTo: true** (`addExerciseToSession`, Dart 521 / `WatchStartPaths.swift:854`): through the transition → the left slot IS recorded, and a stale echo of the slot the user was on is held correctly (echoed = old slot found in the moves; kept = the new slot's index in the snapshot's ladder). ✓
- **exercise push** (Dart `applyExercisePush` 548 → `insertExercise(announce: false)`; Apple via `ladderAfter` 1496, `moveTo: false`): a phone change through the transition on Wear — but the position's slot id never changes (an index shift keeps the id; an empty-session landing has a nil left), so `left == now` records nothing. Never wrongly remembered. ✓
- **structure change** (Dart 1007 / Swift 902) and **lifecycle** (Dart 1121 / Swift 1015): direct row writes, never noted. Phone-initiated. ✓
- **snapshot** (Dart 703 / Swift 718): `_positionAfterEcho` — never noted. ✓
- **Apple plan-54 pull** (D-31706, by design): the adoption's jump travels out as `outcome.jump` and is performed by the caller via `selectExercise`, so it IS remembered as a wrist move. After a pull-back, the momentarily-held slot is remembered as left and a stale snapshot naming it inside the window is held — consistent with the rule's intent, and the same deferred-cost class A-3 documents, but the jump → pull-back → echo-of-the-intermediate-slot sequence has no test. [Minor, coverage]
- D-31701 words the memory as `(leftSlotId, toSlotId, atMs)`; both stacks store `(leftSlotId, at)` — `toSlotId` is never read (the wrist's slot comes from the held row), so no behaviour difference. [Note only]

## 2. Apple concurrency and ordering — OK

- `transitionTo` wraps `transitionToExclusive` in `mutex.exclusive` (1636-1652); the note is written inside it, after `mirrored(...)` (1695-1697). `applySnapshot` wraps `applySnapshotExclusive` in the same non-reentrant `mutex.exclusive` (597-598); `positionAfterEcho` reads `state.record()` and `state.latestLeave` inside it (718-726). One mutex serialises both: a snapshot can never read the held row before the move's note is written, or the reverse. The plan-54 jump is deliberately performed AFTER the snapshot's exclusive section ends (the comment at 1137-1140: the select path re-takes the mutex), so it notes under its own acquisition. Lock order `mutex → state lock` is respected; `noteMove`/`latestLeave` take only the state lock in synchronous spans.
- The 8-move memory: `noteMove` clears on a session change and caps at 8 (`removeFirst`); `latestLeave` guards the session id and returns the most recent leave (`last(where:)`) — S-31716's "most recent leave counts". ✓
- `fill` touches only heldRows/current/appliedChangeIds/newestSnapshotAt — never `wristMoves`; a relaunch builds a new box, so the memory is empty by construction (D-31703, S-31713). ✓
- The whole-millisecond comparison: `wholeMilliseconds` rounds (`WatchSensorSummaries.swift:335`); `wholeMilliseconds(sentAt) − wholeMilliseconds(leftAt) < 10_000` gives +9999 held, exactly +10000 applies (strict), a negative offset held — the plan's edges and contract cases S-31702/S-31703a/S-31703b. Dart's `sentAt.isBefore(leftAt + 10 s)` compares at microsecond precision without rounding; the stacks can differ only for sub-millisecond stamps, below the protocol's whole-ms resolution and unexercised by the whole-ms contract. OK.

## 3. Tests — OK

- **S-31711 (Wear)**: logs a hold on a, moves to b, applies the echo (sentAt 1 s BEFORE the move), then logs the next hold and asserts both the stored entry and the `observations_up` wire event name `sx-b`. Without the rule the snapshot sets index 0 and the log names sx-a → fails. Genuine. (It asserts the next LOGGED hold, not a started work clock — the Wear wrist has no work clock; the evidence records the deviation.)
- **Contract loop**: every case asserts the wrist is on `start` before the first move (Dart explicitly, `expect(session…== row['start'])`; Swift via `applyMoves`'s `currentSlot == from` assert — all 11 cases start on the ladder's first slot, so the Swift `start != ladder.first` branch is dormant). Moves set the fixture clock to `base + atMs` before each `selectExercise`, and the snapshot's `sentAt` is `base + sentAtMs` — the engine clock carries the stated offsets on both stacks. [Minor: a future non-first `start` case would record the positioning select as a wrist move at base−1, a fixture move the table does not declare — assert starts are the first slot or position outside the window.]
- **S-31713**: a genuinely NEW engine over the same store on both stacks (Dart `_engine(store)` + `restore()`; Swift `FollowHarness(store: store).launch()`); the echo then applies. ✓
- **S-31718**: if a no-op pick were recorded as a leave, the snapshot (naming a, wrist on c after the lifecycle) would be held at c and the assertion `sx-a` would fail; it cannot pass via a stale refusal (no watermark, `applied` asserted true) or an other-session refusal (the snapshot names the held active session). ✓
- **S-31719a**: the snapshot for Y cannot be refused as stale (no snapshot applied before it) or as another session (it names Y, the held active non-empty session — the D-78 guard passes it; `applied` asserted and the position asserted `sx-a`, so a refusal would fail the assert). A leaked X memory would hold it at b; the test genuinely proves the per-session binding. **S-31719b** kills the no-drop mutant (without the drop, X's leave of a holds it at c). ✓
- **Both arms everywhere they exist**: window +9999/+10000 (contract, both stacks); 8 kept (S-31717) vs 9th evicts (both stacks); note written / not written (S-31714 both arms both stacks, plus the caught-up extension); S-31719 a/b; S-31705's apply arm (contract) and its no-note arm (S-31714ext). No arm without a test.

## 4. Reader edits — OK

- `test/watch_dialled_per_exercise_test.dart`: the helper's phone pick now comes a full window + 1 s after the wrist's own move; its S-6410 pick names the slot the wrist just left, so without the advance the new rule would hold the pick and the test's own expectation would break. Honest — the test keeps pinning the verbatim application for the unambiguous case. User-visible limit: **a phone pick that names the exercise the wrist just left and is sent within 10 s of the wrist's move does not move the wrist until the phone's next position-bearing frame.**
- `test/wear_diagnostics_shell_test.dart`: 3 occurrences with the reason naming the engine — matches `wear_main.dart` (engine, transport, shell). ✓
- `WatchEngineSerialisationTests.testS6502…`: the pick's row (real clock) leaves sx-a; the snapshot's fixed `sentAt` 2026-10-20T21:00:00Z is about a month before the pick on any realistic run date, so the one-sided window holds it and index 1 is right; the ladder/revision pins stay. No product regression hidden. [Minor: the new comment says the `sentAt` "is inside the echo window of that pick" — the offset is negative (S-31702's arm), not "within 10 s after the move"; reword, and note the assertion needs a run date after 2026-10-20T21:00:10Z.]

## 5. Docs — OK

- **PROTOCOL.md**, three edits: the MUST-replace sentence matches the Docs delta verbatim and is true; the rule block's conditions match the code (left slot in the snapshot's own ladder, strict 10 000 ms on the most recent leave, the wrist's slot still present; third slot / ≥10 s / lifecycle / structure change / the phone's running-timer adoption never held — each pinned: S-31704, S-31703b, S-31712 both stacks, S-31709, V7); the changelog row's section name "Idempotency and reconciliation (normative)" is right (heading at 512, the rule at ~536). The 10 s window, the diagnostics note and the relaunch limit are each pinned (S-31703a/b, S-31714, S-31713); the cross-clock sentence is rationale (D-31702), bounded by the window and the echo condition, not a test claim. [Minor: the rule's "when ALL of these hold" omits the implementation's `echoed != mine` guard — a snapshot naming the slot the wrist left and returned to (S-31705/S-31714ext) is never held and never notes; position-invisible but diagnostics-visible, so a maintainer implementing from the text alone would write a note the code never writes. Smallest fix: "and names a slot the wrist is not on now".]
- **docs/wear_os_app.md** (~133): the paragraph reads true (window, exceptions, 8 moves in memory only, relaunch, the note's exact shape), and every quoted test name exists verbatim in `test/wear_position_echo_test.dart` (checked name by name, including the group names). Owner check 33 (~597) reads true against S-31711's shape and the harmless note; the last earlier check is 31 and 32 is left for the seeded plan 316 (A-5). [Minor: "a pager jump, the menu or the rest Next" — on the WEAR wrist the rest screen's Next only ends the rest (`wear_app.dart:323` → `watch_logging_state.dart:265` → `stopTimer`); it never moves position. The trigger is Apple's (`WatchLoggingState.swift:595`). Drop "or the rest Next" from the Wear paragraph. The plan's A-2 guessed the Wear rest Next goes through `selectExercise` — it does not.]
- **docs/watch_session_sync.md**: the paragraph sits inside `## Catching up by itself` (433-547); the named tests exist with those exact names; the "wire wording" pointer `The position echo rule:` matches PROTOCOL.md. ✓
- **docs/wear_os_app_verification.md**: the entry's coverage list matches the test file. ✓
- No sentence claims something no test pins without marking it: nothing found unpinned.

## Assumption Log rulings

- A-1 (mechanism proven by V3b + log ordering) — **ratify**: V3b is a genuine red→green guard; the note closes the slot-id visibility gap on the next workout.
- A-2 (the Wear menu jump **and the rest Next** go through `selectExercise`) — **partly revert**: the menu jump and pager swipe do; the Wear rest Next does not (Minor above).
- A-3 (10 000 ms window) — **ratify**: the deferral cost is documented in both docs.
- A-4 (scope budget) — **ratify**: 17 files, all in the predicted set.
- A-5 (check 32 reserved for plan 316) — **ratify**: consistent with the tree (last check 31).

## Docs delta

- `watch/sync_protocol/PROTOCOL.md` MODIFIED (MUST-replace sentence) -> applied
- `watch/sync_protocol/PROTOCOL.md` ADDED (The position echo rule:) -> applied
- `docs/wear_os_app.md` ADDED (the rule paragraph) -> applied
- `docs/wear_os_app.md` ADDED (owner check 33) -> applied
- `docs/watch_session_sync.md` ADDED (the rule paragraph) -> applied
- `docs/wear_os_app_verification.md` ADDED (the test entry) -> applied
- Doc edit the table does not name: the PROTOCOL.md changelog row (applied, correct section name).

## Scenario coverage

S-31701..S-31709, S-31716 -> contract cases in `watch_position_echo_contract.json`, run by `test/wear_position_echo_test.dart` (Mock + Hive) and `WatchPositionEchoTests.testS31701ToS31715…` | S-31710 -> both stacks' S-31710 tests | S-31711 -> Dart `S-31711 a hold logged on a…` + Swift `testV3bStalePhoneSnapshotAfterTheJumpThenStart` | S-31712 -> both stacks | S-31713 -> both stacks | S-31714 -> both stacks + the caught-up extension | S-31715 -> the count literal 11 on both stacks | S-31717 -> both stacks (+ the 9th-evicts arm) | S-31718 -> both stacks | S-31719a/b -> both stacks. None MISSING.

## Overall

APPROVE — no blocker, no major; five Minors: the PROTOCOL rule text omits the `echoed != mine` guard (diagnostics-visible), the Wear doc over-lists "the rest Next" as a move trigger, the S-6502 comment misdescribes the negative offset, the Swift contract runner's dormant non-first-start branch would record an undeclared fixture move, and the jump → plan-54 pull-back → echo-of-intermediate-slot interaction has no test. All are wording or coverage notes; none changes behaviour.
