# Nutrition State

> Part of [State Management & Services](../state_management.md). Return to the index for the full class list and dependency graph.

---

### `NutritionState`

**File**: `lib/state/nutrition_state.dart`
**Depends on**: `WorkoutRepository`

Manages the user's daily nutrition targets and the cached "today's
consumed foods" used by the calorie ring on the nutrition page. Targets
are keyed by date (start-of-day ms) and roll over from the most recent
ancestor day when no explicit entry exists. See
[Daily targets persistence](../db_integration.md#nutrition-targets-daily-rollover)
and [Consumed-Food State Cache](../data_models.md#consumed-food-state-cache-nutritionstate).

#### Key State Fields

| Field | Type | Purpose |
|---|---|---|
| `_nutritionTarget` | `NutritionTarget?` | The currently loaded (or rolled-over) target for the active day. |
| `_isLoading` | `bool` | Loading state for async target operations. |
| `_targetsByDate` | `Map<int, NutritionTarget?>` | Per-date cache of loaded targets. Avoids re-fetching the same day on subsequent navigation. |
| `_consumedToday` | `List<ConsumedFood>` | Cached list of today's consumed-food snapshots. Empty until first load. |

#### Key Methods

| Method | Purpose |
|---|---|
| `loadNutritionTargetForDate(int dateMs)` | Loads the target for [dateMs]. Repository walks backward to find the most recent ancestor if no entry exists for the requested day. Updates cache + `_nutritionTarget` and notifies listeners. |
| `saveNutritionTargetForDate(int dateMs, NutritionTarget target)` | Persists [target] for [dateMs]. The repository forward-propagates to future dates that still hold the old values; past dates are never modified. Updates cache + `_nutritionTarget` and notifies listeners. |
| `getTodayTarget()` | Convenience: loads today's target, returns it, updates the cache, and notifies listeners. |
| `rolloverToDate(int dateMs)` | Day-rollover safety net (also run by `rolloverIfDayChanged` on resume and before a log). Clears the in-memory `_consumedToday` cache, the per-date `_targetsByDate` cache, and the `_waterTodayMl` cache (so a long-running app cannot leak yesterday's totals or volume into today), then delegates to `loadNutritionTargetForDate(dateMs)` (backward-walk fallback for the new day) and `loadWaterForDate(dateMs)` (re-reads the new day's volume, typically 0 ml). Past `ConsumedFood` rows and prior dates' stored ml in the water log are unaffected — only the in-memory caches are cleared. |
| `rolloverIfDayChanged()` | Plan 237: `Future<bool>`. Rolls the today-caches over when the clock's day is no longer the day they were loaded for (`rolloverToDate(today)` then `loadConsumedToday()`); returns whether a rollover ran. `false` at once when nothing was loaded yet or the day is the same. A rollover already in flight is shared: a concurrent caller waits for it and returns `false`. Called by `HomeScreen` on app resume and after its first load, and by `logConsumedFood` before it reads the cache. The constructor takes an optional `clock` (default `DateTime.now`) so tests move the day. Verified by `test/nutrition_day_follows_the_clock_test.dart` (S-23701..S-23708) and `test/home_day_rollover_on_resume_test.dart` (S-23706). |
| `getCachedTargetForDate(int dateMs)` | Returns the cached target for [dateMs] without re-fetching. `null` if not yet loaded. |
| `loadNutritionTarget()` | Legacy; delegates to `loadNutritionTargetForDate(todayMs)`. |
| `saveNutritionTarget(NutritionTarget target)` | Legacy; delegates to `saveNutritionTargetForDate(todayMs, target)`. |
| `consumedToday` | Unmodifiable view of today's cached consumed-food snapshots. Drives the calorie ring. |
| `todayConsumedCalories` | Derived sum of `ConsumedFood.caloriesConsumed` over `consumedToday`. Pure / derived; 0 when the cache is empty. |
| `todayConsumedProtein` | Derived sum of `protein * amountConsumed / referenceAmount` over `consumedToday`, accumulated as a `double` and rounded **once at the end**. Matches the `caloriesConsumed` rounding contract (which is also a single per-snapshot round) and avoids per-row rounding drift on fractional servings. |
| `todayConsumedCarbs` | Same shape as `todayConsumedProtein`, for carbs. |
| `todayConsumedFiber` | Same shape as `todayConsumedProtein`, for fiber. `ConsumedFood.fiber` is `int?`; `null` is treated as 0. |
| `todayConsumedFat` | Same shape as `todayConsumedProtein`, for fat. |
| `todayConsumedSodium` | Same shape as `todayConsumedFiber`, for sodium. D-7 freeze: `null` source sodium (or rows logged before the freeze) is treated as 0. Rendered as the corner chip `Na N mg` on the calorie-ring card. |
| `consumedTodaySorted` | `consumedToday` sorted by `loggedAtMs` ascending. New list; the cache stays in insertion order. |
| `loadConsumedToday()` | Reloads today's snapshots from the repository, replaces the cache, notifies listeners. Idempotent. |
| `getTodayConsumedFoods()` | Convenience wrapper around `loadConsumedToday()`; returns the resulting list. |
| `refreshConsumedToday()` | Sugar for `loadConsumedToday()` that returns the resulting list. |
| `logConsumedFood(Food, double amount)` | Builds a frozen `ConsumedFood` snapshot from the source food plus the cached daily target, persists it via the repository, and appends it to the cache so the ring updates immediately. The snapshot freezes: food name, unit type, reference amount/label, macros, the source food's `sodium` (D-7), and the daily target fields. After the `ConsumedFood` write succeeds, the source food's `lastAmountConsumed` is updated to `amount` via `updateFood(food.copyWith(lastAmountConsumed: amount))` (June 2026, `food-last-amount-plan.md`). The food-row write is best-effort — a transient `updateFood` failure does not roll back the `ConsumedFood` row or block returning the new id. Returns the new id, or `null` on invalid amount (≤ 0) or persistence failure. No two logged rows share an id: the id is built from a stamp that only goes up, so foods logged in the same millisecond (the wrist's several-foods message) never overwrite each other (plan 231, `test/food_rows_never_share_an_id_test.dart`). |
| `logConsumedFoodAt(Food, double amount)` | Day-uniqueness variant: if a row for `(sourceFoodId, today)` already exists, updates its `amountConsumed` in place; otherwise delegates to `logConsumedFood`. Used by the per-row checkbox + amount-input UI on the food library card. Same write-through to `lastAmountConsumed` as `logConsumedFood` on every successful save. Returns the row id, or `null` on invalid amount or persistence failure. |
| `logConsumedFoodOnDay(Food, double amount, {required DateTime loggedAt})` | Files a log on the local day of `loggedAt` when that day is before today (plan 112): the wrist taps a food and the phone may receive it after midnight. One row per `(sourceFoodId, that day)` like `logConsumedFoodAt`: a repeat updates the amount; a new row freezes THAT day's saved targets (`getNutritionTargetForDate`), with `loggedAtMs` = `loggedAt`. `consumedToday` is never touched. A `loggedAt` on or after today delegates to `logConsumedFoodAt`. Tested by `test/nutrition_log_on_day_test.dart` (S-18608, S-18609) under Mock and Hive. |
| `unlogFoodToday(String foodId)` | Removes the day-log row for `foodId` (today). Returns `true` if a row was removed, `false` otherwise. Does NOT touch `lastAmountConsumed` on the source food — the remembered value persists across an unlog so the next log pre-fills with it. |
| `findLoggedTodayForFood(String foodId)` | Cache-only lookup of the day's row for `foodId`. Returns `null` when not logged today. |
| `isFoodLoggedToday(String foodId)` | True when a day-log row exists for `foodId`. Drives the row's checkbox `value:` binding. |
| `deleteConsumedFood(String id)` | Removes a consumed-food row via the repository and refreshes the cache. No-op (and returns `false`) if the id is not in the cache. |
| `clearConsumedToday()` | Empties the consumed-food cache and notifies listeners. Intended for day rollover. |
| `waterTodayMl` | Cached water volume in milliliters for the most recently loaded day. `0` until the first explicit load runs. Drives the bottom-right `WaterTrackerControl` on the calorie-ring card. The canonical unit is milliliters so the historical record stays unit-clean; the on-screen total is shown in the user's volume unit (verified by `test/state_test.dart`, group `NutritionState volume unit`: `S-13206 a unit switch notifies NutritionState exactly once; another setting is silent; waterTodayMl never rewrites`). |
| `waterVolumeUnit` | The user's volume unit (`ml` or `floz`): it follows the weight unit — `lbs` gives `floz`, anything else `ml` (`ml` when no settings are bound), via `UnitFormatter.volumeUnitForWeightUnit` applied to the optional `SettingsState` passed at construction. The step derived from it is `waterStepMl` (250 ml or 237 ml). Verified by `test/state_test.dart` (group `NutritionState volume unit`: `S-13218 the water unit follows the weight setting: lbs flips to floz, kg back to ml; the distance unit is silent (plan 132 Rev 1)`; `S-13216 a null-settings NutritionState stays ml; an unbound SettingsState mutation notifies nothing here`). |
| `loadWaterForDate(int dateMs)` | Reloads the day's stored ml from the repository, replaces the cache, records `dateMs` as the day the cache belongs to, notifies listeners. Idempotent; safe to call repeatedly. |
| `loadWaterForToday()` | Convenience wrapper that delegates to `loadWaterForDate(todayMidnightMs)`. Called from `NutritionScreen.initState` alongside the target + consumed loads. |
| `incrementWaterForDate(int dateMs)` | Adds the water step (`waterStepMl`) — 250 ml with the ml unit, 237 ml with the fl oz unit — persists via the repository, updates the cache, and notifies listeners. Always succeeds — the step is positive and the repository clamps at 0. Verified by `test/state_test.dart` (group `daily water log`: `incrementWaterForDate stores +250 ml and notifies`; group `NutritionState volume unit`: `S-13205 the fl oz unit steps 237 ml through plus, minus and watch taps; the ml unit still steps 250`). |
| `decrementWaterForDate(int dateMs)` | Subtracts the step (`waterStepMl`, floors at 0 ml), persists, updates the cache, notifies. A minus at 0 is a no-op (no write, no notification, no spurious row) — mirrors the disabled minus button in `WaterTrackerControl`. Verified by `test/state_test.dart` (group `daily water log`: `decrementWaterForDate at 0 is a no-op (no negative ml)`; group `NutritionState volume unit`: `S-13215 a 237 ml step reaches a non-multiple day and floors exactly at 0`). |
| `applyWatchWaterTap({dateMs, tapId, add})` | A glass tapped on the watch (plan 94 D-12): `applyWaterTap` with ±`waterStepMl`, so the volume and the tap id change in one write and a tap already applied changes nothing. Returns whether storage changed. Updates the cache and notifies once only when `dateMs` is the day the cache was loaded for; a tap on another day, or before any load, touches neither. A tap on the day the Nutrition screen is viewing refreshes that view's water (plan 247; verified by `test/nutrition_day_view_state_test.dart`, group `Mock: viewed day`: `S-24714 a wrist water tap on the viewed day refreshes the viewed water only`). Verified by `test/watch_water_log_test.dart` (group `NutritionState.applyWatchWaterTap`) and, for the step per unit, `test/state_test.dart` (group `NutritionState volume unit`: `S-13205 the fl oz unit steps 237 ml through plus, minus and watch taps; the ml unit still steps 250`). |
| `viewDay(DateTime day)` | Plan 247: shows [day] (any local time of that day). A day at or after today shows today (`S-24715 viewing today or a future day shows today`; `S-24718 a viewed day that is no longer before today counts as today (the clock moved back)`); an earlier day clears the viewed caches at once — no day ever shows under another day's numbers — then reads that day's rows, water and target. A later call wins: a read that finishes after a newer `viewDay` is dropped (verified by `test/nutrition_day_view_state_test.dart`, group `Mock: gated reads`: `S-24704 a late first view is dropped when a newer viewDay wins`). The day's reads land on the screen with the ring, donut, sodium chip, water and ticks; today's caches are never touched (group `Mock: viewed day`: `S-24701 viewing yesterday shows its rows, water and target and leaves today alone`). |
| `shiftViewedDay(int delta)` | Moves the view [delta] calendar days (negative = earlier). Calendar arithmetic, not 24-hour steps: a clock-change day is 23 or 25 hours long. Verified by `test/nutrition_day_view_state_test.dart` (group `Mock: viewed day`: `S-24702 shifting back two days shows D-2 empty and forward three lands on today and stays`, `S-24703 the shift crosses a clock-change day by calendar days`). |
| `resetDayView()` | Back to today without notifying; `NutritionScreen` calls it from `initState`, before its first build, so reopening the screen always starts on today. Verified by `test/nutrition_day_view_state_test.dart` (group `Mock: viewed day`: `S-24705 resetDayView returns to today without notifying a listener`). |
| Viewed reads: `isViewingToday`, `canViewNextDay`, `viewedDayMs`, `todayDayMs`, `isViewedDayLoaded`, `viewedConsumed`, `viewedTotals` (`NutritionDayTotals`), `viewedWaterMl`, `viewedTarget` | Plan 247 getters over the viewed day. On today each answers from the today caches, so behaviour on today is unchanged; on an earlier day each answers from that day's own cache (`S-24712 on today the viewed methods delegate to the today methods`). `canViewNextDay` is false on today — there are no future days. `isViewedDayLoaded` is false from the moment an earlier day is requested until its reads land (verified by `test/nutrition_day_view_state_test.dart`, group `Mock: gated reads`: `S-24717 isViewedDayLoaded is false while the reads are in flight`). `viewedTotals` reads `NutritionDayTotals` (`lib/state/nutrition/nutrition_day_totals.dart`). |
| Viewed reads: `findLoggedViewedForFood(String foodId)`, `isFoodLoggedViewed(String foodId)` | Cache-only lookup of the viewed day's row for `foodId` and its boolean wrapper; on today they answer from the today cache. Drives the row's checkbox `value:` binding. Verified by `test/nutrition_day_view_state_test.dart` (group `Mock: viewed day`: `S-24712 on today the viewed methods delegate to the today methods`). |
| Viewed edits: `logConsumedFoodViewed(Food, double amount)` | Logs the food on the viewed day, or changes that day's amount (one row per food per day: a repeat keeps ONE row, `S-24707 logging rice again on yesterday keeps ONE row at 300 g`). On today it delegates to `logConsumedFoodAt`; on an earlier day to `logConsumedFoodOnDay`, so a new row freezes THAT day's saved target (`S-24706 logging the egg on yesterday writes it on that day with that day's target and today stays alone`). A late wrist log whose day is the viewed day also lands in the viewed cache (verified by `test/nutrition_day_view_state_test.dart`, group `Mock: viewed day`: `S-24713 a late wrist log on the viewed day appears in the viewed cache`). |
| Viewed edits: `unlogFoodViewed(String foodId)`, `deleteConsumedFoodViewed(String id)` | Remove the viewed day's row for `foodId` / by id; `false` when there is none, and a second call is `false` (verified by `test/nutrition_day_view_state_test.dart`, group `Mock: viewed day`: `S-24708 unticking rice on yesterday deletes the row and the second call is false`, `S-24710 deleting the yesterday row by id is true then false for an unknown id`). |
| Viewed edits: `setLoggedAmountViewed(ConsumedFood row, double amount)` | Sets the amount of [row] (a row on the viewed day) and nothing else. For a food no longer in the library it never writes a library food (`S-24709 editing a removed-food row on yesterday never writes a library food`); fractional grams round once, not per row (verified by `test/nutrition_day_view_state_test.dart`, group `Mock: viewed day`: `S-24716 fractional grams round once, not per row`). |
| Viewed water: `incrementWaterViewed()`, `decrementWaterViewed()` | One water step more / less on the viewed day, floored at 0 ml; the viewed water cache is written, never the today cache. On today they delegate to `incrementWaterForDate` / `decrementWaterForDate`. A minus at zero on an earlier day is a no-op (no write, no notification). Verified by `test/nutrition_day_view_state_test.dart` (group `Mock: viewed day`: `S-24711 the water step writes the viewed day only and a minus at zero is a no-op`, `S-24719 a minus at zero on an earlier day changes nothing and tells nobody`). |

Water writes run one at a time: the load, the two buttons and `applyWatchWaterTap` queue on one internal chain, so a phone tap and a watch tap landing together both count, and a write that throws does not block the next. Verified by `test/watch_water_log_test.dart` (S-94a-10 to S-94a-12).

---

---

### `FoodLibraryState`

**File**: `lib/state/food_library_state.dart`
**Depends on**: `WorkoutRepository`

Manages the user's food library: food groups and food items with macronutrient metadata. Provides caching, CRUD operations, and search functionality. All operations route through the repository interface, enabling environment-agnostic persistence (Hive web, SQLite native).

#### Key State Fields

| Field | Type | Purpose |
|---|---|---|
| `_foodGroups` | `Map<String, FoodGroup>` | Cache of food groups keyed by id |
| `_foods` | `Map<String, Food>` | Cache of food items keyed by id |
| `_catalogFoods` | `Map<String, Food>` | Cache of bundled catalog foods (read-only); separate from `_foods` so catalog rows never leak into the library view |
| `_isLoadingGroups` | `bool` | Loading state for food groups |
| `_isLoadingFoods` | `bool` | Loading state for foods |
| `_isLoadingCatalog` | `bool` | Loading state for the catalog cache |

#### Key Methods (library + groups + search — unchanged surface in this iteration; see Catalog + Custom below for additions.)

| Method | Purpose |
|---|---|
| `loadFoodGroups({includeArchived})` | Loads all food groups from repository, updates cache, notifies listeners |
| `loadFoods({includeArchived})` | Loads all foods from repository, updates cache, notifies listeners |
| `createFoodGroup(String name, {String? color})` | Creates a new food group with optional color, persists, and notifies; throws `DuplicateFoodGroupNameError` (nothing written) when another active category already has the name, compared trimmed and case-insensitively (S-30311 in `test/duplicate_food_groups_merge_test.dart`) |
| `freeGroupName(String base)` | Returns `base`, or `base 2`, `base 3`, … — the first name no active category has; the header "+" uses it so a second press makes "New Category 2" (S-30313) |
| `updateFoodGroup(FoodGroup group)` | Updates an existing food group and persists changes |
| `archiveFoodGroup(String id)` | Archives (soft-deletes) a food group by setting `isArchived = true`; refuses a shipped category with `ShippedFoodGroupError` before anything is written (S-13703 in `test/shipped_food_groups_lock_test.dart`) |
| `renameFoodGroup(String id, String newName)` | Renames a food group in place (preserves id / color / createdAtMs / isArchived). Used by the Groups tab's inline `TextField`. No-ops on empty / unchanged names; throws if the group is not in the cache; throws `DuplicateFoodGroupNameError` (nothing written) when another active category has the name, while a change of case on the category's own name is allowed (S-30312). |
| `deleteFoodGroupReassigningFoods(String id, String? toGroupId)` | Archives the group while reassigning its non-archived, user-owned foods (library and user-created catalog foods) to `toGroupId` (or `null` for "Ungrouped"). Foods are never deleted. **Refuses the deletion** by throwing `ShippedFoodGroupError` when the category is one the app ships with (`shippedFoodGroupIds`), as its first check after the group lookup, before anything is read or written (S-13702/S-13703 in `test/shipped_food_groups_lock_test.dart`). |
| `getFoodGroupById(String id)` | Retrieves a food group from cache or repository; returns null if not found |
| `createFood(Food food)` | Creates a new food item, persists, and notifies (forces `isCatalog = false`) |
| `updateFood(Food food)` | Updates an existing food and persists changes |
| `archiveFood(String id)` | Archives (soft-deletes) a food by setting `isArchived = true` |
| `removeFood(String id)` | Hard-deletes a food from the library; no-op for unknown ids; no-op for catalog foods; does not throw |
| `isInLibrary(String catalogFoodId)` | Returns `true` iff a non-archived, user-owned library row matches the catalog source by the durable `catalogId` linkage. Falls back to name + reference + macros identity only for legacy rows that pre-date the `catalogId` field. Thin wrapper over [libraryIdFor](#libraryidfor) — does the same lookup, returns a boolean. |
| `libraryIdFor(String catalogFoodId)` | Returns the matching library row's id (or `null`) using the durable `catalogId` linkage first, with a value-based (name + reference + macros) match as a legacy fallback only. UI callers that need to call `removeFood` / `unlogFoodToday` against the matching row use this; `isInLibrary` is the boolean wrapper. |
| `nameExistsInLibrary(String name, {Food? excluding})` | Read-only, name-only duplicate predicate behind the food form's quiet note; it never writes and never blocks a save. True when a non-archived catalog or library row's name equals [name] after trimming and lower-casing; blank → `false`. [excluding] is the food being edited, and its `catalogId` twin is skipped in either direction (a library copy ignores its catalog row, a catalog row ignores its copies); a legacy row with no `catalogId` is a separate food and still counts. `_matchesIdentity` is deliberately not reused. Verified by `test/food_library_state_test.dart` (group `nameExistsInLibrary`) and `test/food_form_label_test.dart` (`S-92c.8: an existing catalog name shows the note, Save works`, `S-92c.8: editing a library copy of a bundled food shows none`). |
| `getFoodById(String id)` | Retrieves a food from cache or repository; returns null if not found |
| `searchFoods(String query, {includeArchived})` | Case-insensitive substring search; queries repository, does not cache results |

#### Caching Behavior

- Food groups and foods are cached in-memo, remove) immediately update the cache
- `removeFood()` only calls `notifyListeners()` when the food was in the cache (avoids spurious notifications for cold-cache no-ops)
- `getFoodGroupById()` and `getFoodById()` check cache first, then repository
- `searchFoods()` queries the repository directly without caching

#### Removal Semantics

The library supports two distinct deletion operations:
- `archiveFood(id)` — soft-delete: sets `isArchived = true`, row retained for history and recovery
- `removeFood(id)` — hard-delete: drops the row from storage. Past `ConsumedFood` snapshots are unaffected because they store a frozen copy of every food attribute at log time (`sourceFoodId` may become a dangling reference — this is expected and supported).

#### Catalog Operations (Add-from-Catalog flow)

The catalog is a bundled, read-only collection of common foods that
ships with the app. Catalog rows live in their own repository box and
are never returned by `WorkoutRepository.getFoods()`. The state
caches them in `_catalogFoods` and exposes them through a separate
getter so the Add-from-Catalog tab can re-render without a repository
hit per frame.

| Method | Purpose |
|---|---|
| `loadCatalogFoods({includeArchived})` | Loads the bundled catalog into `_catalogFoods`; idempotent. |
| `catalogFoods` | Unmodifiable list of cached catalog foods (empty until `loadCatalogFoods` resolves). |
| `isLoadingCatalogFoods` | Loading flag for the catalog cache. |
| `addCatalogFoodToLibrary(String catalogFoodId)` | Copies a catalog food into the library via `WorkoutRepository.addCatalogFoodToLibrary`, inserts the new library row into `_foods`, and notifies listeners so the browse card picks it up. The catalog itself is unchanged. |
| `searchCatalogFoods(String query)` | Pure local filter on `_catalogFoods` by case-insensitive substring on `name`; returns an alphabetical list. Empty query returns the full list. No network call. |
| `createCatalogFood(FoodDraft draft)` | Creates a new food in the **catalog** (the global managed library). Persists via `WorkoutRepository.createCatalogFood`, inserts the row into `_catalogFoods`, and notifies listeners. Returns the new id. The new row has `isCatalog = true`; it appears in the **Library** tab on `AddFoodScreen` and can be added to the personal library via the **Add** button on the row. This is the path the header **+** on Manage Food Library uses (labelled **New Food** on the Library tab). |
| `updateCatalogFood(Food existing, FoodDraft draft)` | Updates an existing **catalog** food. Persists via `WorkoutRepository.updateCatalogFood`, updates the in-memory catalog cache, and notifies listeners. Preserves the original `id` and `isCatalog = true`; only `updatedAtMs` advances. Propagates the edit to every linked library copy, clearing that copy's `lastAmountConsumed` when the serving triple changes and keeping it otherwise (92b D-92b.7). Throws `StateError` if `existing.isCatalog` is not `true`; throws if the id is not in the catalog cache. Past `ConsumedFood` snapshots for past days are NOT modified (the snapshot model freezes name, macros, and reference at log time and does not include the image). The propagation rule is verified by `test/food_library_edit_test.dart` (`S-92b.10 a serving-changing catalog edit clears the linked copy's remembered amount`, `S-92b.10 a name-only catalog edit keeps the linked copy's remembered amount`, `S-92b.17 the legacy-upgrade propagation clears a changed serving and keeps an unchanged one`). |

##### Default-food copy flow (plan 133)

| Method | Purpose |
|---|---|
| `createOwnCopyOfDefault(Food source, FoodDraft draft, {required bool addToList})` | Creates a catalog food of the user's own from a default food: a new id, no `catalogId`, no seed-touched marker, and the bundled source row untouched. Persists via the repository, updates the caches, notifies listeners. The photo is copied on the new save's terms: a picked photo's file is copied to a fresh managed basename, an untouched shipped photo is re-written from its asset, and any failure leaves the row without a photo while the save still succeeds. When the default is in the list the new food is added to the list first and then the replaced copy row is removed (its own managed photo deleted), so a failed add leaves the old copy as it was and drops the new catalog row and its photo (`S-13329`, `S-13330`); otherwise the new food is created in the Library only. Throws `StateError` when the source is not a default. The editor's log carry (unlog, swap, re-log of today's amount, put back on the list row on failure) lives in the screen helper `saveDefaultAsOwnFood` (`lib/features/nutrition/widgets/save_default_as_own_food.dart`), not here. Verified by `test/food_library_own_copy_test.dart` (groups `FoodLibraryState create own copy (Mock)` / `FoodLibraryState create own copy (Hive)`: `createOwnCopyOfDefault not in list adds nothing (S-13317)`, `createOwnCopyOfDefault in list swaps the row (S-13317)`, `createOwnCopyOfDefault (source not a default) throws (D-13310)`; group `FoodLibraryState create own copy (Mock) — photo (S-13314)`: the `S-13314 (a)`, `S-13314 (b)` and `S-13314 (c)` tests) and by `test/edit_default_food_test.dart` (group `Edit a default food (plan 133)`: `S-13313 Confirm on an in-list logged default replaces it and carries today's amount`, `S-13319 Cancel on the dialog leaves the log alone`, `S-13327 a failed swap keeps today's log`). |
| `isDefaultFood(Food food)` | True for a bundled catalog row and for the user's library copy of one; false for a food the user created and for its copy. `EditFoodScreen` uses it to choose the copy flow; the copy flow itself refuses a non-default source. Verified by `test/food_library_own_copy_test.dart` (group `FoodLibraryState create own copy (Mock)`: `isDefaultFood: bundled row and copy true, user food false (D-13310)`, `createOwnCopyOfDefault (source not a default) throws (D-13310)`). |
| `libraryFoodFor(String catalogFoodId)` | The user's library copy for a catalog id (the row `libraryIdFor` points at), or `null`. Verified by `test/food_library_state_test.dart` (group `FoodLibraryState libraryFoodFor (Hive)`: `libraryFoodFor returns the copy, null before add (S-12718)`) and by `test/library_row_toggle_test.dart` (group `Library row toggle (plan 77a S-12710..S-12717)`: `S-12713: the pencil on an in-list bundled food opens its copy; Save asks and makes a food of your own`). |

#### Custom-Food (Library) Edit / Create — kept for future use

The `createCustomFood` and `updateCustomFood` API on `FoodLibraryState`
is **kept** for any future code that wants to write to the personal
library directly. The iteration-3 UI redirects the create + edit
affordances to the catalog (above); the personal library still
receives catalog copies via the existing **Add** flow on the
catalog row. No screen currently calls `createCustomFood` /
`updateCustomFood`.

| Method | Purpose |
|---|---|
| `createCustomFood({name, groupId, unitType, referenceAmount, referenceLabel, protein, carbs, fiber, fat, sodium, notes, imagePath})` | Builds a `Food(isCatalog: false, ...)` with a fresh id assigned by the state, persists via the repository, inserts the row into `_foods`, and notifies listeners. Returns the new id. |
| `updateCustomFood({id, name, groupId, unitType, referenceAmount, referenceLabel, protein, carbs, fiber, fat, sodium, notes, imagePath})` | Updates an existing library food. Preserves the original `id`, `isCatalog = false`, and `createdAtMs`; only `updatedAtMs` advances. |

#### Consumed-Food Cache (in `NutritionState`, not `FoodLibraryState`)

Consumed-food logging lives on `NutritionState` (see the
`ConsumedFood State Cache` section of [Data Models](../data_models.md#consumed-food-state-cache-nutritionstate))
because it is day-scoped and powers the calorie ring on the nutrition
page. `FoodLibraryState` owns the library (groups + foods) but does not
own the day-log. The two states are independent: logging a consumed food
does not mutate the library, and editing a library food does not
retroactively change past day-log snapshots (the snapshots are frozen).

#### Current Consumers

- `NutritionScreen` (read-only browse card) — calls `loadFoodGroups()` and `loadFoods()` from `initState` and renders the cached data through `foodsIEatSections` (`lib/core/utils/foods_i_eat_order.dart`), which owns the grouping and the order for this card and for the watch's synced list alike. Each row is a `LogFoodRow` whose checkbox toggles the food in/out of the viewed day's log via `NutritionState` (verified by `test/nutrition_day_view_state_test.dart`, group `Mock: viewed day`: `S-24706 logging the egg on yesterday writes it on that day with that day's target and today stays alone`). The bottom "Manage Food Library" primary CTA and the `NutritionSummaryCard` were removed; the manage flow is reached via a pencil `IconButton` (key `food_library_manage_pencil`) in the Food Library card header.
- `NutritionScreen` (calorie ring header) — calls `NutritionState.loadConsumedToday()` and `NutritionState.loadWaterForToday()` from `initState` and on return from `NutritionTargetScreen`; renders the day header (`Today`, `Yesterday` or the date) with `OmniCardHeader` above `CalorieRingCard`, which reads `nutritionState.viewedTarget`, `nutritionState.viewedTotals` and `nutritionState.viewedWaterMl` / `.waterVolumeUnit` (the today caches while the screen shows today) through a single `ListenableBuilder` (verified by `test/nutrition_test.dart`, group `WaterTrackerControl — total in the volume unit (S-13207, S-13210, S-13214)`: `S-13208 the card follows a weight-unit change with no other call`; the earlier day's ring, rows, water and target are verified by `test/nutrition_day_view_state_test.dart`, group `Mock: viewed day`: `S-24701 viewing yesterday shows its rows, water and target and leaves today alone`). The water tracker's increment / decrement buttons are wired to `nutritionState.incrementWaterViewed()` / `.decrementWaterViewed()`, which call `incrementWaterForDate` / `decrementWaterForDate` on today and step the viewed earlier day alone otherwise.
- `NutritionScreen` (Food Library card pencil) — pushes `AddFoodScreen`; the icon does not call any state methods directly, the new screen owns the catalog load and the add-from-catalog / create-custom invocations.
- `AddFoodScreen` (Library tab) — calls `loadCatalogFoods()` from a post-frame callback in `initState` and renders the cached catalog foods grouped under category headings in the Library's fixed first-run order (Proteins first; `_libraryHeadingOrder` in `add_food_screen.dart`; Foods I Eat keeps its alphabetical order). Each row reflects whether the catalog food is in the user's library (via `libraryIdFor(catalogFoodId)` returning non-null — see [FoodLibraryState `libraryIdFor`](#libraryidfor)). The whole row is the toggle: tapping a not-in-list row calls `addCatalogFoodToLibrary(food.id)` (the trailing `Add` button, key `add_catalog_food_<id>`, does the same); tapping an in-list row re-resolves the id via `libraryIdFor(food.id)`, asks `Remove <name> from your library?` first (keys `food-remove-cancel` / `food-remove-confirm`), and on confirm calls `unlogFoodToday(libraryId)` (if logged today) then `removeFood(libraryId)`. A food the user created (tagged Yours) also shows the pencil while not in the list, so it can be edited and deleted (Delete food, in the editor) without being added first. An in-list row shows the user's copy with a primary-colour outline, a pencil (`edit_catalog_food_<id>`) and a check (key `remove_catalog_food_<id>`) — there is no red trash button. All actions stay on the screen — the user can add and remove multiple foods in one visit and only leaves via the system back arrow. Verified by `test/library_row_toggle_test.dart` (group `Library row toggle (plan 77a S-12710..S-12717)`: S-12710, S-12711, S-12712, S-12715) and by `test/food_library_edit_widget_test.dart` (`Library row tap adds the food; its pencil opens EditFoodScreen (S-001)`).
- `AddFoodScreen` (Library tab, pencil) — the pencil on every Library row opens `EditFoodScreen` via `EditFoodScreen.push(context, food: …, foodLibraryState: state)`: with the **library copy** (`libraryFoodFor(food.id)`) for a bundled food in the list, and with the catalog row itself (`widget.food`) for a bundled food not in the list and for a user-created food. `EditFoodScreen` saves a default through the screen helper `saveDefaultAsOwnFood` (`confirmSaveAsOwnFood` asks the `Save as your own food?` dialog, then `createOwnCopyOfDefault` runs the copy flow) and a user-created food through `updateCatalogFood` (unchanged), whose edit still propagates to the copy — including the conditional remembered-amount rule: a serving change clears it, an unchanged serving keeps it (92b D-92b.7). Verified by `test/library_row_toggle_test.dart` (group `Library row toggle (plan 77a S-12710..S-12717)`: `S-12713: the pencil on an in-list bundled food opens its copy; Save asks and makes a food of your own`, `S-12714: the pencil does not toggle the row`, `S-12716: source guard on _CatalogRowState`, `S-12719: the Edit screen routes a default food's save through the copy flow`, `S-12720: the Edit screen routes a user-created catalog food's save through updateCatalogFood (propagates to the library copy)`) and by `test/edit_default_food_test.dart` (group `Edit a default food (plan 133)`: `S-13310 the pencil shows on a not-in-list default row and opens the editor on it`, `S-13312 Confirm makes a food of your own, not added to the list`) and by `test/food_library_edit_test.dart` (`S-92b.10 a serving-changing catalog edit clears the linked copy's remembered amount`, `S-92b.10 a name-only catalog edit keeps the linked copy's remembered amount`).
- `WatchNutritionLogBridge` — the wrist's half of the same day log: a food quick-logged on the watch is written here through `logConsumedFoodAt` (or, when the wrist says it was tapped on an earlier day than the phone's, through `logConsumedFoodOnDay` on the day the wrist logged it), which is what makes redelivery idempotent. See [The Watch Surface](watch_surface.md) and `test/watch_nutrition_quick_log_test.dart` (S-002). The phone answers every wrist routines request from storage rather than from this cache: `WatchSyncRequestHandler._sendRoutines` reloads the food library before it builds `foods_down` (skipped while the repository's `referenceRevision` stands still, so an idle wrist raise reads nothing: plan 74), because `_writeThroughLastAmount` writes `lastAmountConsumed` to the repository row only, so a cache loaded once goes stale after every log (`test/watch_sync_request_handler_test.dart`, group `S-8308…S-8310, S-8316 the handler reloads the food library per request`).
- `AddFoodScreen` (New Food form, opened by the header "+" labelled `New Food` on the Library tab; on the Categories tab the same "+" is `New Category` and calls `createFoodGroup`; verified by `test/nutrition_test.dart` group `AddFoodScreen — header + (S-9161..S-9166)` and `test/library_merge_test.dart` `S-12814`) — calls `createCatalogFood(draft)` from the Save handler. Iteration 3 redirects the create path to the catalog so every new food the user creates is browsable in the Library tab and can be added to the personal library via the Add button on the row. The form is purely local; no state reads until save time. The form includes the Notes field, saves only to the catalog (the food is NOT added to Foods I Eat until the user taps Add on its row), and pops once back to the Library tab; on failure the form stays open and the screen shows a message through the shared `OmniMessage` (*unguarded* — no test renders the create-failure path; the no-exception-text rule for messages is scanned by `test/ui_standards_contract_test.dart`, group `S-2703 no exception text in a message` · "no message in lib/ interpolates an exception").

---

---

### `NutritionPrimerState`

**File**: `lib/state/nutrition/nutrition_primer_state.dart`
**Depends on**: `WorkoutRepository`

Tracks the once-per-install "primer seen" flag for the Daily Nutrition page primer sheet (see `docs/widget_catalog.md` → `NutritionPrimerSheet`). The primer auto-shows the first time the Daily Nutrition screen opens (the screen shows it over itself, not the home screen) and explains the "curate once / check daily / rollup" model in three short blocks. The seen-flag is persisted via `WorkoutRepository.setPreferenceBool` so it survives a full app close + relaunch.

| Field | Type | Purpose |
|-------|------|---------|
| `_seen` | `bool` | `true` once the user has dismissed the auto-shown primer (or the persisted flag is set on cold start). Defaults to `false` (safer than assuming "seen" on a missed hydration). |

| Method | Purpose |
|--------|--------|
| `init()` | `async` — reads `'primer_seen_nutrition'` from repository preferences on startup. Hydration failure falls back to `_seen = false` so the user sees the primer at least once. |
| `shouldShowPrimer` | Getter — returns `!_seen`. The home strip's tap handler consults this to decide whether to show the primer. |
| `hasSeen` | Getter — returns `_seen`. |
| `markSeen()` | Idempotent: sets `_seen = true`, persists via `repository.setPreferenceBool('primer_seen_nutrition', true)`, notifies listeners. The header "?" control on the nutrition page never calls this — it reopens the primer without mutating the seen state. |

Persisted — survives app restart via `WorkoutRepository.getPreferenceBool` / `setPreferenceBool` backed by the Hive `meta` box.

**Important**: the seen-flag is NOT modelled on `HomeState._maintenanceHintSeen` even though the patterns look similar. The maintenance hint is in-memory only; the nutrition primer MUST survive a relaunch, so the wrong-pattern guard test (`S-006` in `docs/plans/nutrition-page-primer-plan.md`) asserts on the persisted value to catch a regression that drops persistence.

---

> **Doc freshness** — Last reconciled against source: 2026-07-26. This page is one part of [State Management & Services](../state_management.md); see that index for the full class list. This doc is derived from source, not hand-maintained. Source of truth: the `lib/` tree. If you find a claim here that disagrees with `lib/`, `lib/` wins.
