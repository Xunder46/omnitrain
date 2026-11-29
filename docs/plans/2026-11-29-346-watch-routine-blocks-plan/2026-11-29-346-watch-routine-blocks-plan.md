# Plan 346 — A routine run the watch brings to the phone keeps the routine's blocks

Owner 2026-11-29: a routine's sessions sometimes show their exercises loose, with no block, in the edit-session screen (three times this month); a routine always has at least one block. Cause found by reading the code (no data inspected): a session the watch creates on the phone is tagged as the routine (`title`, `intent: 'routine'`, `routineTemplateId`) but its efforts are written with no `SessionBlock` and no `blockId`. The phone's own routine start builds one block per routine block (`populateSessionFromManifest`). Both watch paths skip it: `WatchSessionImporter` (a finished wrist run the phone never held) and `WatchSessionAdoptionBridge._writeLadder` (a live wrist snapshot the phone adopts). Owner: "implement the fix". The one-off repair for sessions already stored loose is plan 347 (separate unit, per the scope budget).

## Goal and acceptance

When a wrist run is recognised as one of the phone's routines and the phone creates the session from it (import or adoption), the session carries the routine's blocks: one block per routine block that has an exercise in the run, named as the routine's block (or `Block N` when it has no name), blocks in the routine's order, each exercise inside its block in the routine's order. Anything the routine does not list stays loose, below the blocks. A free session and a session the phone already holds are unchanged. Phone only: no wire, watch, schema or storage change. It covers both watches: the Apple Watch and the Wear OS app name a routine's slots the same way (`sx-<routine effort id>~<token>`) and reach the same phone importer and adoption code (D-34609).

Acceptance: S-34601..S-34609 green (S-34601..S-34607 and S-34609a/c fail today); analyze not above the baseline (174), 0 errors; ui standards and docs contract tests pass; full `flutter test` observed; Docs delta applied.

## Decision Ledger

| ID | Decision | Backed by |
|---|---|---|
| D-34601 | Root cause: neither watch creation path writes a `SessionBlock` or sets `blockId`; both create efforts one by one in the one default segment. `_createSession` / `_adopt` already resolve the routine (`WatchRoutineMatcher.templateFor`, `_routineFor`) but use it only for the title, intent and Focus. | `watch_session_importer.dart: _createSession, _placeEffort`; `watch_session_adoption_bridge.dart: _adopt, _writeLadder, _effort` |
| D-34602 | One shared helper, `WatchRoutineBlocks.apply`, in `lib/core/services/watch_routine_blocks.dart`, used by both paths. It reads the routine's segments and efforts, groups the session's efforts by the routine effort their slot id names (`WatchRoutineMatcher.effortIdOf`), makes one block per routine segment that has at least one such effort (named `segment.name ?? 'Block $n'`, n counting only the blocks made, exactly as `populateSessionFromManifest`), and assigns each effort to its block in the routine's effort order with `assignEffortToBlock`. Efforts no routine effort claims stay loose and are moved after the blocks (top-level place `blocks + i`). | `session_core_io.dart: populateSessionFromManifest` lines 375-411 |
| D-34603 | Idempotent: the helper does nothing when the session already has any block, so a second call (a report-opened row that a first snapshot fills, a re-import) never doubles blocks and never undoes a block the user changed. | `getSessionBlocks` |
| D-34604 | Importer: only the pass that CREATES the session builds blocks (`existing == null`); a later top-up pass never builds them. `_createSession` returns the template it matched. A late entry for an exercise the first pass did not have still lands loose (a rare edge; recorded, not built). | `_Pass.run` |
| D-34605 | Importer `_placeEffort` rewrites an existing effort's `order_index`/`top_level_order_index` to its rank on every later pass. For an effort that has a `blockId` those two numbers are the block's, not the rank's, so a later pass must leave them alone (it still moves `created_at_ms`/`updated_at_ms` as before). | `_placeEffort` lines 905-925 |
| D-34606 | Bridge: `_writeLadder` calls the helper after it has written every slot's effort when `routine != null`. The slot id IS the phone effort id there. `_writeLadder` is the one place both a fresh adoption and a report-opened row's first snapshot write a ladder. | `_writeLadder` |
| D-34607 | Block ids: `block-<sessionId>-<n>` (deterministic, so a retry after a crash finds the same ids; `createSessionBlock` is a put). Block `orderIndex` and `topLevelOrderIndex` are `n - 1`. | `createSessionBlock` (Hive and Mock both put by id) |
| D-34609 | Both watches are covered by the one phone-side fix: the Apple watch (`WatchRoutineRecords.swift:252`) and the Wear OS app (`watch_routine_catalog.dart` `slotFor`) build the same slot id form and send through the same inbox and bridge (`createWatchSync`). No watch code changes. | `WatchRoutineMatcher.effortIdOf` |
| D-34608 | A free workout never links, so it never gets blocks (`routine == null` / template null): unchanged. A phone-started routine that the watch only follows is merged by `_mergeHeld` / `phoneOwnsSession` and never reaches `_createSession` or `_adopt`: unchanged. | `WatchSessionImporter.apply`, `_applyFollowedEnd` |

## Scenarios

Mock AND Hive for every stored scenario (plain `test()`, never `testWidgets`). Fixtures: copy the routine/segment/effort seeding from `test/watch_routine_link_import_test.dart` (importer) and from `test/watch_session_adoption_bridge_test.dart` `seedRoutine` near line 2729 (bridge, `tpl-149`).

| S-n | Fixture | Expect | Fails without the change |
|---|---|---|---|
| S-34601 | importer, `test/watch_routine_blocks_import_test.dart` (new): routine with segment 0 named `Push` holding `eff-a` (ex-bench) and `eff-b` (ex-squat) and segment 1 with no name holding `eff-c` (ex-row); a completed wrist run with slots `sx-eff-a`, `sx-eff-b`, `sx-eff-c` and one set each, no phone copy | after `apply`: `getSessionBlocks` = two blocks, names `Push` and `Block 2`, order 0 and 1; the efforts for a and b have the first block's id, c the second's; within `Push` a before b | `getSessionBlocks` is empty |
| S-34602 | same file: the wrist's slot ids carry a token (`sx-eff-a~9f3`, plan 81) | same blocks (the token is ignored) | no block is made at all today, token or not |
| S-34603 | helper unit test, `test/watch_routine_blocks_test.dart` (new): a session with the efforts of S-34601 plus one effort whose slot id names no routine effort (`sx-gone`) | three efforts in blocks as above; the extra effort has `blockId == null` and a top-level place of 2 (after the two blocks), blocks' top-level places are 0 and 1 | the extra effort ties a block's place, or there are no blocks |
| S-34604 | helper test: a segment of the routine has no effort in the run | no block is made for it and the next block is named `Block 2` only if it has no name (the count is of blocks made) | a block exists for an empty segment, or a wrong name |
| S-34605 | helper test: call `apply` twice | the second call leaves exactly the same blocks and the same efforts' block ids (no doubled blocks) | doubled blocks |
| S-34606 | bridge, added to the existing S-149 group of `test/watch_session_adoption_bridge_test.dart` beside S-14908 (it has `seedCatalog`, `seedRoutine`, `adopt`): the routine `tpl-149` (one segment named `Main`: `eff-hold`, `eff-round`), adopted from a wrist snapshot | the adopted session is the routine and has ONE block named `Main` holding the hold effort then the round effort; after `loadHistoricalSession` the phone state's `getSessionBlocks()` returns it | no block exists |
| S-34607 | importer, new file of S-34601: a second pass (a late entry of `eff-c` arrives, so ranks change: c's first entry is now earlier than a's) after the first pass built the blocks | blocks and every effort's `blockId` unchanged; each blocked effort's `order_index` and `top_level_order_index` unchanged (b is still after a inside `Push`) | the blocked efforts' places are rewritten to the new ranks |
| S-34608 | guards, same files: (a) a free session (slot ids that match no routine) gets no blocks; (b) a session the phone already holds as its own (`phoneOwnsSession`) gets no new blocks; (c) the routine start on the phone still builds the same block names (`populateSessionFromManifest`, no change) | no blocks / unchanged | n/a (regression guard; green today, must stay green) |
| S-34609 | both watches, in the S-34601/S-34603 files: (a) the Wear OS wrist's own slot ids (`WatchRoutineEffort.slotFor('tokw')`) go through the helper and the importer; (b) source guard: the Apple watch's slot id statement in `WatchRoutineRecords.swift` is `"sx-\(effortId)~\(token)"` | the same blocks and memberships as S-34601; the guard finds the statement | the helper builds no block today, so (a) fails; (b) is a guard that goes red if the Apple format changes |
| S-34610 | helper test: the routine's segments and efforts are stored back to front (segment 1 first, `eff-b` before `eff-a`) | blocks `Push` then `Block 2`; `eff-a` before `eff-b` inside `Push` | the blocks would follow the stored order instead of the routine's order (found by the lead's mutation pass, M7) |

Reader grep before building (done by the lead 2026-11-29): tests that pin the importer's and the bridge's efforts: `test/watch_session_import_test.dart`, `test/watch_routine_link_import_test.dart`, `test/watch_session_adoption_bridge_test.dart`, `test/watch_session_wrist_modality_test.dart`, `test/watch_session_finish_test.dart`. A routine fixture there that now also gets blocks may change what `getSegmentEfforts` returns for `orderIndex`/`topLevelOrderIndex`; the builder runs these five files and reports, never edits an assertion without telling the lead.

## Input-reality checklist

1. Writers and units: the helper writes block rows and effort rows through the repository only; no unit conversion. 2. Lifecycle: a crash between creating a block and assigning its efforts leaves a block with fewer efforts; the next call sees blocks and stops (D-34603), so the leftover efforts stay loose. Accepted edge (the next top-up never rebuilds). 3. Settings changing while open: none read. 4. Time: block timestamps are the session creation instant passed in (`end.startedAtMs` for the importer, `atMs` for the bridge); no clock read. 5. Load: two reads of the template (segments, efforts per segment) and one write per block and per effort; routines hold a handful of exercises. 6. Wording: block names come from the routine; no new text. 7. Slot competition: the watch's slot ids are the routine's effort ids plus a per-session token; two slots naming the same routine effort both go into that effort's block, in `efforts` order.

## Phases

| Phase | Owner agent | Items | Write scope | Parallel? |
|---|---|---|---|---|
| P1 | crew-builder-app | the helper file + the importer and bridge wiring (exact code in the brief) | `lib/core/services/watch_routine_blocks.dart`, `lib/core/services/watch_session_importer.dart`, `lib/state/watch/watch_session_adoption_bridge.dart` | first |
| P2 | crew-builder-app | two new test files and one addition, S-34601..S-34608 | `test/watch_routine_blocks_test.dart`, `test/watch_routine_blocks_import_test.dart`, `test/watch_session_adoption_bridge_test.dart` | after P1 |
| P3 | crew-docs-keeper | Docs delta | docs | last |

## Docs delta

Stale-term sweep 2026-11-29: `grep -rIn "WatchRoutineMatcher\|no block\|loose" docs` outside plans/history/releases: the one paragraph in `docs/watch_session_sync.md` that says the importer "creates the session as the routine its slot ids spell" gets one added sentence; no row is made false.

| Doc | Change | Old marker | New marker | Backed by |
|---|---|---|---|---|
| `docs/watch_session_sync.md` | ADDED | - | `WatchRoutineBlocks` | S-34601, S-34606 |

## Progress

- [ ] P1  - [ ] P2  - [ ] docs  - [ ] mutation pass  - [ ] review  - [ ] final full suite

## Assumption Log

- A-1 Cause is from reading code; the owner's three stored sessions were not inspected. The user's "last three times this month" fit a watch-started or phone-away routine run; the phone-started-then-followed path keeps its own blocks.
- A-2 The seed is written by the lead with exact code; no architect run.
- A-3 Plan 347 (separate unit): a one-time repair that gives blocks to routine sessions already stored loose.

## Open items

- A late wrist entry that creates an exercise after the creating pass lands loose (D-34604).
