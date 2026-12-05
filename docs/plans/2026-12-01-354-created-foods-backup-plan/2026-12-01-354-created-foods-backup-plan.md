# Plan 354 — created foods survive a backup; imported foods behave like created ones

Owner report: after importing the iPhone backup into the Android app, the foods created by hand on the
iPhone show in the global Library list with only a trash icon, while foods created on Android have Add,
edit and the check. In Foods I Eat they behave normally.

Cause: the backup carries the personal-library copies but not the catalog rows the user created (the
`foods_catalog` box was excluded as "bundled"). A copy with no original is listed as an old-style
library-only row (trash only).

## Decisions

| ID | Decision |
|---|---|
| D-35401 | The export carries the user-created catalog rows (id not in `bundledCatalogFoodIds`) as a collection of its own, `created_foods`. `foods_catalog` stays a box the backup never carries. |
| D-35402 | A restore replaces the device's created foods with the file's; a shipped id in the file is skipped; a file without the collection (made before this plan) leaves the device's created foods alone. |
| D-35403 | The shipped-id set moves to `lib/core/constants/bundled_food_ids.dart` so the repositories can use it; `FoodLibraryState.isBundledCatalogFood` reads it. |
| D-35404 | Data-migration step 23 `promoteOrphanFoodCopies` (`OrphanFoodCopiesPromotion`) gives every library food with no original one, so already-restored foods behave like created ones. Library-only customs with no `catalogId` are promoted too (owner chose: behave like created foods). |

## Scenarios

S-35401..S-35404 export/import (Mock and Hive); S-35405..S-35408 the promotion; S-35409 the Library tab
shows Add/edit/check for a promoted food. All in `test/created_foods_backup_test.dart`; step lists in
`test/data_migration_test.dart`.

## Open

Owner device checks: restore the iPhone backup on Android, restart, open the Library tab, and a food
made on the iPhone shows the check and pencil, and still deletes from the pencil screen's Delete food.
