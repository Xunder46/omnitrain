# Plan 346 — evidence

Base commit 184d905846575ad2dde9efeba08cd258f509c3be. Uncommitted, on `claude_develop`, in a tree shared with plans 342-345 and 336.

## Runs
- P1 `crew-builder-app` (glm-5.3-flash): helper + importer + bridge wiring, 4.6 min. Lead read the diff: matches the brief.
- P2 `crew-builder-app`: three test files, 8.9 min. The builder reported its bridge file at +58; the lead re-ran: 69 passed over the three files.
- Docs: one sentence in `docs/watch_session_sync.md` written by the lead (51,189 bytes, under the 52,428 band). `plan-lint after` clean.

## Verification (observed)
- New + reader tests (`watch_routine_blocks_test`, `watch_routine_blocks_import_test`, `watch_session_adoption_bridge_test`, `watch_routine_link_import_test`, `watch_session_import_test`): 176 passed.
- `flutter analyze` on the touched files: no issues. `ui_standards_contract_test` + `docs_indexing_contract_test`: 54 passed. Invariant grep: clean.
- Full `flutter test` (JSON report), run last: 10,448 passed, 4 skipped, 1 failed: `S-34507 two overlapping drops...` in `test/session_drag_settle_screen_test.dart` (plan 345's untracked file, another session's work in progress; fails alone too; touches no file of this plan). Two earlier full runs had 3 and 2 failures in `pre_release_gate_ios_artifact_test` / watch files that pass alone (peer crew runs and edits in the same tree).

## Mutation pass (lead, isolated copy under the scratchpad because peer runs were live)
13 mutants over the helper, importer and bridge: 12 killed first time; M7 (the helper's two `sort`s) survived and was proved equivalent (both stores already return the routine's segments and efforts sorted), so the sorts were deleted and a guard test S-34610 added. Final: all remaining mutants killed.

## Both watches (D-34609)
Apple Watch (`WatchRoutineRecords.swift:252`) and Wear OS (`WatchRoutineEffort.slotFor`) build the same slot id and reach the same phone importer/bridge. Covered by S-34609a (Wear ids through the helper), S-34609b (source guard on the Swift statement), S-34609c (Wear ids through the importer). The Apple watch's behaviour on a device was not run.

## Not done / limits
- No independent reviewer run (the lead read both diffs and ran the mutation pass).
- Owner's three stored sessions not inspected; the repair for them is plan 347.
