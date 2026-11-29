# Plan 347 — evidence

Follows plan 346. Uncommitted, `claude_develop`, shared tree.

## Runs
- P1 `crew-builder-app`: repair service + `currentDataVersion` 22 (2.2 min).
- P2 `crew-builder-data`: step 22 in both stores + the 21 -> 22 pins in `test/data_migration_test.dart` (4.5 min). It left `test/duplicate_food_groups_merge_test.dart` S-30310 red (a last-step pin); the lead repointed it to "the step at version 21 is second to last".
- P3 `crew-builder-app`: `test/watch_routine_blocks_repair_test.dart` (5.7 min).
- Docs by the lead: `docs/db_integration.md` (step 22 paragraph, "latest step" sentence), `docs/constants_reference.md` (value 22). `plan-lint after` clean.

## Verification (observed)
- Migration readers (`data_migration_test`, `duplicate_food_groups_merge_test`, `backup_service_test`, `retire_orphan_template_rows_test`): 91 passed. Repair tests: 8 passed (Mock and Hive).
- Doc contract tests 54 passed. The full run is the one recorded in plan 346's evidence (same tree state): 10,448 passed, 1 failed (plan 345's S-34507, unrelated).

## Mutation pass (lead, isolated copy)
12 mutants: first pass left R1 (intent check), R7, R8 (each half of the stored-id check), R9 (block stamp) alive, plus three dead guards (R3 template check, R4 sort, R6 final `sx-` check) that the helper already makes redundant. The dead guards were deleted; tests S-34707 and S-34708 were added; all five then killed. R2 (the repair's own "has blocks" check) is an equivalent mutant: `WatchRoutineBlocks.apply` has the same check; the repair's copy only saves reads.

## Not done / limits
- No independent reviewer run.
- Not run on the owner's real store: the repair is proved on fixtures shaped like the importer's and the bridge's stored ids. Owner check: open the three sessions that showed loose after updating.
