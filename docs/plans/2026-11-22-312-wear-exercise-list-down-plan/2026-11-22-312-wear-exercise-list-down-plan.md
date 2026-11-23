# Plan 312 (unit 312a) — The Wear wrist keeps the phone's exercise list and the picker shows it (series 310-314)

The phone sends its whole exercise list to the wrist as `exercises_down` batches (`lib/core/utils/watch_reference_sync.dart` `buildExercisesDown` 319-369; batches of 50, schema maximum 100; each exercise carries `recommendedFor` since plan 199). The Apple wrist stores and applies them (`watch/watchos/Sources/WatchSessionEngine/WatchStartPaths.swift` `applyExercisesDown` 566-631, `restoreActiveExerciseList` 633-668, `isComplete`, `assemble`; record `WatchRoutineRecords.swift` `WatchExerciseBatchRecord` 536). The Wear wrist's router drops them (`lib/watch/start/watch_sync_orchestrator.dart` `receive`, `default: return false`) and its picker lists only `paths.fallbackExercises` = recents + the routine catalog's fallback + routine efforts (`lib/watch/start/watch_fallback_list.dart`). A Wear user can add only an exercise that belongs to a routine, or one the phone pushes. This unit ports the store, the apply rules and the router case, merges the active list into the picker's list, and echoes the held version on the routines request so the phone does not resend a list the wrist holds. Base commit: `89c64c44`. Analyze baseline: 174 issues, 0 errors (re-measure on this Mac before building).

Split: this is 312a. **312b** (not in this unit) = the A-Z `addableExercises` order the Apple picker uses, in-session rows first, and the 192/227 dp picker measurement; plan 314 reads `recommendedFor`, which this unit keeps.

## Goal and acceptance

A Wear wrist that receives every batch of one `exercises_down` version holds that list (survives a relaunch), its Add Exercise / free-workout picker lists those exercises after the wrist's recents and before the routine exercises, a half-arrived or older list never replaces the list it holds, and its routines request names the version it holds. No change to the phone.

Acceptance: S-31201..S-31225 green and each guard red without its change; `flutter analyze` at most 174 issues, 0 errors; no new failure in the watch/wear test set against the base; Docs delta applied. Not provable without a watch + phone: owner check 27.

## Decision Ledger

| ID | Decision | Backing |
|---|---|---|
| D-31201 | New record `WatchExerciseBatchRecord` (`recordType` `exercise_batch`, empty `sessionId`, id `exb-<catalogVersion>-<batchIndex>`) in `watch_records.dart` with `catalogVersion`, `generatedAt`, `batchIndex`, `batchCount`, `totalCount`, `exercises` (`List<Map<String, Object?>>`, the phone's `catalogExercise` json untouched, so `recommendedFor` survives). Added to the `WatchRecord.fromJson` switch. Copy `WatchRoutineCatalogRecord` (714-779) for shape. | `WatchRoutineRecords.swift` 536 |
| D-31202 | `WatchStoreContents.exerciseBatches` (default empty, counted in `isEmpty`); filled by `readAll` in BOTH stores; the Hive `_allRows` type list gains `WatchExerciseBatchRecord.type` (a missed type is silently skipped). | `hive_watch_session_store.dart` 176-193 |
| D-31203 | Store contract gains `pruneExerciseBatches({required String keepingVersion})` returning the dropped record ids: drops every `exercise_batch` row whose `catalogVersion` differs; when no row of `keepingVersion` is stored it drops nothing (a stale call never empties the list the wrist decides by; same rule as `pruneBests`). Both stores. `test/watch_session_engine_test.dart` S-004's `allowed` set gains `pruneExerciseBatches` AND `pruneWaterTaps` (plan 302 added that one without updating the set: S-004 is red at the base, run observed 2026-11-22 on this Mac: `has too many elements (7 > 6)`; fix what you touch). `_SuspendingStore` in `test/watch_dialled_per_exercise_test.dart` forwards the new method. | `watch_session_store.dart` `pruneBests` |
| D-31204 | `WatchSessionStartPaths.applyExercisesDown(Map envelope)` returns `WatchExerciseBatchResult {decision, stored, activated}`. Rules in this order (Apple 566-631): (1) validator (`SyncProtocolValidator.evaluateOrAccept`) rejects -> `stored false, activated false`, nothing written; (2) a batch whose `generatedAt` is before the active list's `generatedAt` is dropped (understood, `stored false`); (3) read the stored rows of this `catalogVersion`: if any has a different `batchCount` or `totalCount` than the batch, refuse the batch whole (`stored false`); (4) `append` the record (idempotent by id); (5) **read again after the append** (two batches of one version can interleave at the awaits, Apple S-3836); (6) with no `await` between the check and the assignments: activate only when this version is not the active one, `activeGeneratedAt (or distantPast) <= max(generatedAt of the re-read rows)`, and the re-read rows are complete (`isComplete`: the set of `batchIndex` equals `0..<batchCount` and the exercise counts sum to `totalCount`); a version that fails (6) is still `stored true`; (7) after activating, `await _store.pruneExerciseBatches(keepingVersion:)`. | `WatchStartPaths.swift` 566-631 |
| D-31205 | `restore()` rebuilds the active list from `contents.exerciseBatches`: among versions whose rows are complete, the greatest `generatedAt` (max over its rows); a tie goes to the greatest row `sequence` (max over its rows). No complete version -> no list and no version, not an error. It never needs the prune to have run. The assembled list is parsed once into `List<WatchCatalogExercise>` (`batchIndex` order, malformed entries skipped) and cached, so the picker's getter does not re-parse the json on every build. | `WatchStartPaths.swift` 633-668 |
| D-31206 | `WatchCatalogExercise` gains `recommendedFor` (`List<String>`, default `const []`), read in `fromJson` (strings only), written by `toJson` only when non-empty. `fromSlot` and `toSlot` do not carry it. | plan 314 needs it; `exercises_down.schema.json` -> `catalogExercise` |
| D-31207 | `deriveFallbackExercises` gains a required `catalog` list: order = recents, catalog, `syncedFallback`, routine efforts; dedup by `exerciseId` keeping the first mention (unchanged). `paths.fallbackExercises` passes the active list. A wrist with no active list gives exactly today's list. `paths.exercisesVersion` (`String?`) is the active version. | `docs/state_management/watch_reference_data.md` 119-125 (the Apple order) |
| D-31208 | The orchestrator gains `case 'exercises_down'` -> `(await _paths.applyExercisesDown(envelope)).stored` (the Apple "reports `stored` as the arrival's result"). | `watch_reference_data.md` 221 |
| D-31209 | `WearWatchTransport` gains `String? Function()? exercisesVersion` (like `holdsBests`, line 103) passed to `WatchTransportRequest.routinesFrame(exercisesVersion: ...)` in `requestRoutines` (187-193); `wear_main.dart` wires `transport.exercisesVersion = () => paths.exercisesVersion;` beside the `holdsBests` line (74). Without it the phone resends the whole list on every sync (`watch_sync_request_handler.dart` `_sendExerciseList` 363-390 skips only when the version is named). | `watch_request_frames.dart` 44-62 |
| D-31210 | Out of scope: the A-Z picker order and in-session rows (312b); `healthActivity` and `roundDurationSecs` on a picked exercise (the fallback list never carried them either); the modality-first order (plan 314); any phone change. | |

## Input-reality checklist

- **Writers / units.** `applyExercisesDown` is the only writer of `exercise_batch` rows. Transport frames can reach `receive` concurrently (one `await` per frame), so rules 5 and 6 are the interleaving defence; S-31209 and S-31210 run them through a suspending store.
- **Lifecycle.** First launch with no list: picker = today's list. Kill between the last append and the prune: restore picks the complete version (S-31208). A newer version whose batches arrive over several syncs keeps the old list until complete (S-31205). The same version re-sent with a later `generatedAt` appends nothing new (same ids) and does not re-activate.
- **Settings changing while open.** None. A phone that changes its list mid-session: the picker reads the getter on each build, so the next open shows the new list; an open picker keeps what it built.
- **Time edges.** `generatedAt` equal to the active one is accepted (rule 2 is strict `<`); activation needs `<=`.
- **Load cost.** A full catalog is some hundreds of exercises in ~10 rows of 50. Stored once per version, pruned on activation, parsed once per activation/restore; `restore()` parses them at launch.
- **Wording.** No words change. The picker still shows `Search on phone` and `No exercises yet. Search on the phone and send one over.`
- **Slot competition.** None (no new control).

## Scenarios

Fixture (all tests, Mock AND Hive for the stored ones, copying the `_Harness` of `test/watch_session_start_test.dart` 192-240): `G1` = `2026-01-05T10:00:00Z`, `G2` = `10:05:00Z`, `G3` = `10:10:00Z`. Exercises `e1 Alpha`, `e2 Bravo`, `e3 Charlie`, `e4 Delta`, `e5 Echo` (capabilities `["sets","reps","load"]`; `e2` also `"recommendedFor": ["resistance_lifting"]`). Version `v-a` = batches `[e1,e2]` (index 0) and `[e3]` (index 1), `batchCount 2`, `totalCount 3`, at `G1`. Version `v-b` = one batch `[e4,e5]`, `batchCount 1`, `totalCount 2`, at `G2`. Envelopes are built like `watch/sync_protocol/fixtures/valid/exercises_down.json` and pass the real validator.

| ID | Fixture | Expect | Fails without the change because |
|---|---|---|---|
| S-31201 | `v-a` batch 0, then batch 1, applied through `paths.applyExercisesDown`; no routines, no recents | after batch 0: `stored true, activated false`, `exercisesVersion` null, `fallbackExercises` empty; after batch 1: `activated true`, version `v-a`, ids `[e1,e2,e3]` | the method and the router case do not exist |
| S-31202 | `v-a` batch 1 first, then batch 0 | activates on the second; ids `[e1,e2,e3]` (batchIndex order, not arrival order) | arrival-order assembly would give `[e3,e1,e2]` |
| S-31203 | `v-a` batch 0 applied twice | `readAll().exerciseBatches` has one row | a repeat would store a duplicate |
| S-31204 | `v-a` complete and active; then `v-b` at `G2` | `activated true`; ids `[e4,e5]`; `exerciseBatches` holds only `v-b` rows (the `v-a` rows are gone) | no replacement, no prune |
| S-31205 | `v-a` active; a `v-d` of `batchCount 2`, `totalCount 3` at `G2` with only batch 0 arriving, then its batch 1 | after batch 0: `stored true, activated false`, version still `v-a`, ids `[e1,e2,e3]`, rows of both versions stored; after batch 1: activated, only `v-d` rows remain | a half list would replace the whole one |
| S-31206 | `v-a` active at `G2` (arrange by giving `v-a` the time `G2`); then a complete `v-c` at `G1` | `stored false, activated false`; list unchanged; no `v-c` row | an older view would move the wrist back |
| S-31207 | `v-a` batch 0 stored (`batchCount 2`); then a batch of `v-a` with `batchCount 3` | `stored false`; one row; list unchanged | disagreeing counts would corrupt completeness |
| S-31208 | (a) `v-a` active and a half `v-d` stored; a new paths over the same store, `restore()` -> version `v-a`, ids `[e1,e2,e3]`. (b) store holds complete `v-a` (`G1`) and complete `v-b` (`G2`), no prune ever ran -> `v-b`. (c) two complete versions with the same `generatedAt`, `v-b` appended later -> `v-b`. (d) store holds only a half version -> no version, empty list, no error | as listed | restore does not read batches |
| S-31209 | Suspending store armed so the next `append` of `v-a` batch 0 waits; start batch 0 (suspends), apply batch 1 fully, then resume batch 0 | batch 0's result `activated true`, batch 1's `activated false`, ids `[e1,e2,e3]`, version `v-a` | without the re-read after the append batch 0 sees only its own row, never activates, and the wrist ends with no list |
| S-31210 | `v-a` batch 0 stored; start `v-a` batch 1 with its `append` armed to suspend; apply complete `v-b` at `G2` (activates); resume batch 1 | `v-a` batch 1's result `stored true, activated false`; version stays `v-b`, ids `[e4,e5]` | without the guard in rule 6 the older version would activate after the newer one |
| S-31211 | recents `[e3]` (a past session holding `e3`), active list `[e1,e2,e3]`, routine catalog fallback `[r1]` and one routine effort on `r2` | `fallbackExercises` ids `[e3,e1,e2,r1,r2]` | the active list is not in the derivation |
| S-31212 | `e2`'s `recommendedFor` after a store round trip (Mock and Hive) and a relaunch | `["resistance_lifting"]` on `e2`, `[]` on `e1`; a `WatchCatalogExercise` with an empty list serialises with no `recommendedFor` key (every existing exact-json assertion stays green) | the field is dropped |
| S-31213 | `WatchSyncOrchestrator.receive` with a `v-a` batch; with a batch dropped by rule 2; with a batch whose `batchIndex` equals `batchCount` (the validator refuses it) | `true`; `false`; `false` and no row written | the router drops the type |
| S-31214 | `WearWatchTransport` with `exercisesVersion = () => 'v-a'` sends `requestRoutines` (through the `WearWatchTransport` harness of `test/wear_water_wiring_test.dart`, in the new wiring file); with the callback unset; with it returning null or `''` | the frame carries `exercisesVersion: 'v-a'`; no key; no key | the request never names the version |
| S-31215 | source guard on `lib/watch/wear_main.dart`: the exact statement `transport.exercisesVersion = () => paths.exercisesVersion;` (statement, not a substring) | present | the wiring is missing (the picker works but the phone resends every sync) |
| S-31216 | both stores: rows of `v-a` and `v-b`, `pruneExerciseBatches(keepingVersion: 'v-d)` -> returns the `v-a` ids, `v-b` rows and every other record type remain; with a version not stored -> `[]`, nothing dropped; S-004 passes with the new `allowed` set | as listed | no method; S-004 red |
| S-31217 | Mock only: `WatchExercisePickerScreen` over a paths holding the active list `[e1,e2,e3]` (no routines) | the three names are listed, tapping `Alpha` adds that exercise (`addExerciseToSession`) | the picker lists only the fallback list |
| S-31218 | `v-a` active at `G1`; then a complete single-batch `v-c` `[e5]` at exactly `G1` | `activated true`, version `v-c`, ids `[e5]` (rule 2 is strict: an equal stamp is accepted) | a `<=` in rule 2 would drop it |
| S-31219 | `v-a` batch 0 stored (`batchCount 2`, `totalCount 3`); then a `v-a` batch 1 with `batchCount 2`, `totalCount 4` | `stored false`, one row, no version | only the batch count would be compared |
| S-31220 | gate the append of a single-batch `v-c` `[e5]` at `G1`; apply a complete `v-b` at `G2` (activates); release | `v-c` `stored true`, `activated false`; version stays `v-b`, ids `[e4,e5]` | S-31210's older version is incomplete after the newer one prunes its first batch, so only a single-batch older version isolates the active-list guard of rule 6 |
| S-31221 | `v-a` active; the same `v-a` batch 0 again | `stored true`, `activated false`, two `v-a` rows | the same version would re-activate |
| S-31222 | version `v-m` (`batchCount 2`, `totalCount 2`) with only batch 0 `[e1,e2]` | `activated false`, no version | counts that add up would hide a missing index |
| S-31223 | version `v-t` (`batchCount 2`, `totalCount 5`) with batches `[e1,e2]` and `[e3]` | `activated false` | every index present would activate a short list |
| S-31224 | store rows `v-o` at indexes 0 and 5 (`batchCount 2`, `totalCount 2`) written directly; fresh paths `restore()` | no version, empty list | an out-of-range index would complete the set |
| S-31225 | `v-x` batch 0 stamped `G3`, then batch 1 stamped `G1`; then a complete `v-c` at `G2` | `v-x` activates; `v-c` is dropped (the held list counts as generated at `G3`) | the activation stamp would be the last batch's own |

Readers of the changed code (all must stay green): every test that constructs `WatchStoreContents`, implements or subclasses a `WatchSessionStore` (`grep -rln "WatchSessionStore\|InMemoryWatchSessionStore" test`: the lead runs every `test/watch_*.dart`, `test/wear_*.dart`, `test/live_mirroring_test.dart` and compares by name against the base), and notably `test/watch_session_start_test.dart`, `test/wear_menu_screen_test.dart` (picker ~851-918), `test/wear_start_screen_compact_test.dart` (~150), `test/watch_transport_test.dart` (exact routines-request payloads: S-87c-9 and the `routinesFrame` cases must still read `{request: routines}` with no key when no version), `test/watch_dialled_per_exercise_test.dart` (`_SuspendingStore` must compile), `test/watch_session_engine_test.dart` (S-004).

Mutation pass by the lead over: each of the seven apply rules (rule 2 `<` vs `<=`, rule 3 either count, the re-read after the append, the activation `<=`, the completeness index set and the count sum, the prune call), `assemble` order, restore's greatest-`generatedAt` and the sequence tie-break, the catalog position in `deriveFallbackExercises`, the `recommendedFor` write and read, the router return value, the echo callback and the wiring line.

## Phases

| Phase | Agent | Scope | Marks |
|---|---|---|---|
| P1 | `crew-builder-watch` | `lib/watch/session/watch_records.dart`, `lib/watch/session/watch_session_store.dart`, `lib/watch/session/in_memory_watch_session_store.dart`, `lib/watch/session/hive_watch_session_store.dart`, `lib/watch/start/watch_routine_catalog.dart` (D-31206), `test/watch_session_engine_test.dart` (S-004 only), `test/watch_dialled_per_exercise_test.dart` (`_SuspendingStore` only), new `test/wear_exercise_batch_store_test.dart` (S-31212 store half, S-31216) | serial, first; items D-31201..D-31203, D-31206; no full suite |
| P2a | `crew-builder-watch` | `lib/watch/start/watch_session_start_paths.dart`, `lib/watch/start/watch_fallback_list.dart`, `lib/watch/start/watch_sync_orchestrator.dart`, `lib/watch/app/wear_watch_transport.dart`, `lib/watch/wear_main.dart` | serial after P1; exact code in the brief; items D-31204, D-31205, D-31207..D-31209 |
| P2b1 / P2b2 | `crew-builder-watch` x2 | P2b1: new `test/wear_exercise_list_down_test.dart` (S-31201..S-31210, S-31212 relaunch half; Mock and Hive). P2b2: new `test/wear_exercise_list_wiring_test.dart` (S-31211, S-31213, S-31214, S-31215, S-31217) | parallel (disjoint files), after P2a; the lead also fixed the one existing caller of `deriveFallbackExercises` (`test/watch_session_start_test.dart` S-003, `catalog: const []`) |
| P3 | `crew-docs-keeper` | `docs/wear_os_app.md`, `docs/state_management/watch_reference_data.md` (only if a stale claim shows), plan evidence | after the lead's mutation pass |

## Docs delta

| Doc | Change | Old marker | New marker | Backed by |
|---|---|---|---|---|
| `docs/wear_os_app.md` | ADDED | - | the phone's whole exercise list | S-31217 |
| `docs/wear_os_app.md` | ADDED | - | carries `exercisesVersion` | S-31214 |
| `docs/wear_os_app.md` | ADDED | - | 27. (owner) on a real Wear watch paired with a phone | S-31201 |

Stale-term sweep (`grep -rIn "fallback list\|fallbackExercises" docs`, plans/history/releases excluded): the hits in `docs/state_management/watch_reference_data.md` and `watch_surface.md` describe the Apple wrist and the phone's `routines_down`; none says the Wear picker lists only routine exercises, so no REMOVED or MODIFIED row. The docs keeper re-sweeps and reports any Wear-specific stale claim instead of editing it.

## Progress

- [ ] P1 store layer
- [ ] P2 apply rules, router, picker list, request echo
- [ ] Lead verification, mutation pass
- [ ] P3 docs
- [ ] Review, commit

## Assumption Log

- 2026-11-22 (lead, Mac): the scout sheet from the Windows PC is not on this machine; the Apple rules were re-read from `WatchStartPaths.swift` and the Dart touch points from the files themselves.
- S-004 was already red at the base (`pruneWaterTaps` missing from `allowed`): fixed here because the unit edits that set.
- Owner questions: none (matches Apple; the picker order for a wrist with an active list is recents, the phone's list, routine extras, as `watch_reference_data.md` documents).

## Not in this unit

312b: A-Z `addableExercises` and in-session rows first; picker measured at 192 and 227 dp with a long list. Then plan 313 (planned workout) and 314 (modality grid).
