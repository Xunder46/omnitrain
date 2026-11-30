# Nutrition — Feature Documentation

**Scope.** The nutrition feature: daily food and water logging, the food library
and the shipped food catalog, daily nutrition targets, the full-history trend with
its adherence target line, and the first-run primer. Covers the screens in
`lib/features/nutrition/`, their state owners (`NutritionState`,
`FoodLibraryState`, `NutritionPrimerState`), the nutrition models in
`lib/data/models/models.dart`, and the nutrition outputs of
`StatsProgressService`.

Not this document: the Stats screen's Fuel row is a Stats surface (its value type
is in [Data Models](data_models.md#fuelsummary), its row in
[Stats Screen](stats_screen.md)); the persistence contract and catalog versioning
are in [DB Integration](db_integration.md); the feature's widgets are catalogued
in [Nutrition Widgets](widget_catalog/nutrition_widgets.md).

---

## Overview

Nutrition is the intake half of the app, and it is deliberately shallow: log food
and water for a day, keep a library of the foods actually eaten, set a daily
target, and look back at the trend. Nothing in the feature computes a plan or
gives advice.

Two invariants run through everything below.

**A logged food is a snapshot, not a reference.** `ConsumedFood` copies the source
food's macros and reference amount at log time, so editing or deleting the source
food never rewrites an already-logged day. Every nutrition figure that looks
backwards — the ring, the trend, the Fuel row — reads those snapshots, never the
live library row.

**Absence is never zero.** A day with nothing logged is skipped rather than
plotted as a zero point, and a window with nothing logged reports nothing rather
than an average of zeros. A gap in a trend line means no data, not fasting.

---

## Entry points and navigation

```
HomeScreen
  └── nutrition summary card ──────→ NutritionScreen
                                        ├── target action ──→ NutritionTargetScreen
                                        ├── primer help ────→ the primer sheet (reopen, no state change)
                                        └── library action ─→ AddFoodScreen
StatsScreen
  ├── Fuel row ────────────────────→ NutritionTrendScreen
  └── Records & Trends row → RecordsAndTrendsScreen
        └── Nutrition entry ───────→ NutritionTrendScreen
```

`NutritionScreen` is the feature's home. The full-history trend has two
entries: the Stats screen's Fuel row, which with no recent food is burn-only
and stops opening the trend, and the Nutrition entry on Records & Trends (shown
whenever any food has ever been logged). Nothing else constructs it. Verified
by `test/fuel_section_widget_test.dart` (`S-20841 burn-only is not tappable`)
and `test/records_nutrition_entry_test.dart`.

---

## Screens

### `NutritionScreen`

Today's view by default, with arrows to any earlier day, and the only screen that fires the feature's loads.
(verified by
`test/nutrition_day_switcher_screen_test.dart`, group
`plan 247: nutrition day switcher screen`:
`S-24722: prev shows yesterday then D-2, next walks back`). It starts four
independent loads — today's target, today's consumed foods, today's water and the
food library — and none gates another, so a slow library does not delay the
calorie ring. The body renders a loading state while `NutritionState` reports
one.

It owns no computation: the ring, the macro split and the water control read
`NutritionState`'s derived totals.

The water control shows the day's total in the unit that follows the Weight
setting (`ml` with kg, `fl oz` with lbs — no separate volume setting) with the
per-tap step (`250 ml` or `8 oz`) as the caption under the glass icon, and the
tooltips and the semantics label speak the amounts. Verified by
`test/nutrition_test.dart` (group
`WaterTrackerControl — total in the volume unit (S-13207, S-13210, S-13214)`:
`S-13207 1500 ml in ml reads 1.5 L with step 250 ml`, `S-13210 tooltips and
the Semantics label speak the amounts (fl oz)`); the total follows a
weight-unit change at once (same group: `S-13208 the card follows a
weight-unit change with no other call`).

The primer is a first-run overlay. Its help affordance reopens the primer
**without** marking it seen, so a dismissed primer stays dismissed on the next
visit — reopening is inspection, not a reset.

An empty Foods I Eat list is the shared empty state (`OmniEmptyState`, title
`Pick the foods you eat`, hint `Choose them from the library, then tick them off
each day.`) with a filled **Choose foods** button (key
`foods_i_eat_choose_button`) that opens the manage screen on the Library, which
is grouped by category. The header pencil stays. Verified by
`test/first_run_path_test.dart` (`S-12911`, `S-12912`) and
`test/nutrition_test.dart` (group `FoodLibraryBrowse – empty`:
`empty Foods I Eat list renders the shared OmniEmptyState (S-2802)`).

The calorie card shows the sodium chip (`Na <n> mg`) only once something with
sodium is logged; on an empty day only the water control shows. Verified by
`test/first_run_path_test.dart` (`S-12913`) and `test/nutrition_test.dart`
(`hides the sodium chip when nothing is logged`).

The caption under a Foods I Eat amount box is the unit alone (`g`, `ml`,
`medium`), not the reference serving, so it no longer reads like the box counts
100-ml units; an unlogged food's thumbnail ring carries a small plus (the
thumbnail is still the log button). Verified by
`test/row_caption_and_primer_test.dart` (`S-13010`, `S-13011`, `S-13012`).

The home screen's nutrition card carries the label **Nutrition** between the
icon and the figure (key `nutrition_card_title`), so it says what it is; the
figure scales down on narrow screens and large text instead of being cut off.
Verified by `test/first_run_path_test.dart` (`S-12910`) and
`test/home_nutrition_summary_card_test.dart`.

Verified by `test/nutrition_test.dart`, `test/nutrition_primer_test.dart`,
`test/home_nutrition_summary_card_test.dart`.

Coming back from Daily Targets reloads the screen's data without replacing the screen: the scroll position and
any amount typed in a food row stay (only the first load shows a spinner). Tapping the carbs slice of the ring
always reads `Carbs` with total carbs (fibre included, the same number the carbs target counts), with or
without a target. A food row's amount error (`Amount must be greater than 0`, `Enter a number`) shows under the
row at full width and turns the amount box red (plan 265, `test/nutrition_polish_test.dart`,
`test/daily_targets_display_test.dart`).

### Earlier days

The `nutrition_day_prev` / `nutrition_day_next` arrows step back and forward and the title
reads `TODAY`, `YESTERDAY` or the uppercased date (`test/nutrition_day_switcher_screen_test.dart`,
group `plan 247: nutrition day switcher screen`: `S-24721: opens on today with prev enabled and
next disabled`, `S-24722: prev shows yesterday then D-2, next walks back`). Edits — tick, untick,
amount, water — write to the viewed day only, never today's caches (same group: `S-24724: ticking
a food on yesterday writes that day only`, `S-24726: an amount change on yesterday edits that row
only`); the target button shows on today only (`S-24723`) and reopening starts on today
(`S-24728`). A food no longer in Foods I Eat keeps its own editable named row under `No longer in
Foods I Eat`, never creating a library food (`S-24727`; state: group `Mock: viewed day` ·
`S-24709 editing a removed-food row on yesterday never writes a library food`).

### Search

A `nutrition_search_field` box sits on top of the Foods I Eat list, above the "Pick the foods you
eat" prompt too, so a new user can search at once (`test/nutrition_search_screen_test.dart`,
`S-25608`). Typing filters Foods I Eat by name, case-insensitive and trimmed, keeping the category
headings (`S-25602`, `S-25603`); below them `From the catalog` lists the catalog foods that match
and are not in Foods I Eat yet (at most 20, alphabetical, each with its calories per portion and an
`Add & log` button; a catalog food already in the list is not offered twice, `S-25604`). `Add & log`
puts the food into Foods I Eat and logs it on the day the screen shows with its first portion (a
grams food its reference amount, a count food 1; `S-25606`, `S-25607`, `S-25610`), clears the search
and says `Added to Foods I Eat and logged`. No match shows `No foods match "x"` (`S-25605`).

### `AddFoodScreen`

Two tabs — Library and Categories. The old My Foods tab is gone: everything it
showed lives in the Library list. Creating a new item is not a mode of this
screen: on the Library tab the header "+" (`OmniHeaderAddButton`, read aloud
`New Food`, key `new_food_button`) pushes a separate full-screen New Food form
(`_NewFoodFormScreen` in `lib/features/nutrition/add_food_screen.dart`); on the
Categories tab the same header "+" reads `New Category` (`new_group_button`).
There is no bottom button. The form it opens is the shared label-like
`FoodForm`: macro boxes blank with a faint `0`, printed in package order,
a Calories (kcal) box that follows the macros, the photo below the name and a quiet duplicate-name
note that never blocks Save (see
[`widget_catalog/nutrition_widgets.md`](widget_catalog/nutrition_widgets.md),
section `FoodForm`). Verified by `test/food_form_label_test.dart`
(`S-92c.2: the macros run top to bottom in package order`,
`S-92c.3: a new food starts with five blank boxes and a faint 0`,
`S-92c.1: the calories line follows the macros`,
`S-92c.7: the photo tile sits below the name, above Category`,
`S-92c.8: an existing catalog name shows the note, Save works`). Verified by `test/library_merge_test.dart` (`S-12810` two tabs, `S-12814` the header "+" opens the form and Categories
keeps its own) and `test/nutrition_test.dart` (group `AddFoodScreen — header +
(S-9161..S-9166)`: `S-9161` no bottom button, `S-9163` New Category).

The Library list holds every food, grouped under category headings while the search box is empty (headings alphabetical, `Uncategorized` last, foods alphabetical inside each, the same order as Foods I Eat via `foodsIEatSections`; a typed query shows the flat filtered list instead). Verified by `test/library_grouping_test.dart` (`S-12820`, `S-12821`, `S-12822`, `S-12823`, `S-12825`). The list is: bundled catalog foods,
foods the user created, and older custom foods that exist only in the library.
A food the user created carries a small **Yours** tag (key `yours_tag_<foodId>`)
at the end of its macros line, so the name above keeps the full row width
(`test/library_merge_test.dart` `S-13301: the Yours tag follows the macros, not the name`);
bundled foods never do. An older library-only custom food keeps its old row, with
its red delete button, and the same tag. A library copy of a bundled food is never
listed as a second row, even after the copy was edited. Verified by
`test/library_merge_test.dart` (`S-12811`, `S-12812`, `S-12812b`, `S-12813`
search) and `test/my_foods_unification_test.dart` (Library population).

The Library headings follow a fixed first-run order (Proteins, Dairy, Grains &
Starches, Fruits, Vegetables, Nuts Seeds & Fats, Snacks & Prepared, Drinks,
Condiments; the user's own categories after; Uncategorized last) while Foods I
Eat and the wrist keep their alphabetical order; a line under Search (key
`library_count_line`) says how many foods are in the user's list ("4 foods in
your list"); and the Library keeps its scroll and search when the user switches
to Categories and back. Verified by `test/picker_polish_test.dart` (`S-13110`,
`S-13111`, `S-13112`, `S-13117`). The calorie ring reads "Pick your foods to get
started" while the list is empty and "Log a food to start filling" once it has a
food (`S-13115`). Pressing Done after changing the amount of an unlogged Foods I
Eat row logs it with that amount; Done on an untouched or reset-to-shown number
logs nothing (`S-13118`).

**Created foods and deleting them.** A food the user created is edited from its
pencil like any other, and its editor ends with a **Delete food** button (key
`food_delete_created`) in the footer slot; a default food's editor has no
footer button at all. Editing a default food instead asks `Save as your own
food?` and creates a food of your own (see `Editing a default food` under
`EditFoodScreen` below). Tapping Delete food asks `Delete <name>?`; Cancel
keeps the food, Confirm
unlogs today's entry if there is one, removes the library copy and deletes the
catalog row. Past logs stay unchanged (the log holds frozen snapshots). The
sequence lives in `confirmAndDeleteCreatedFood`
(`lib/features/nutrition/widgets/delete_created_food.dart`). Verified by
`test/library_merge_test.dart` (`S-12815: deleting a created food from its
editor removes the catalog row, the library copy and today's log`,
`S-12816: Delete food is absent for a bundled food; a default's editor has no
secondary footer button`, `S-12816b no Delete food on a bundled catalog row`,
`S-12817: confirmAndDeleteCreatedFood returns false on Cancel and true on
Confirm`) and by `test/edit_food_save_test.dart` (`S-92a.9: a default food's
editor has no secondary button, Delete stays above Save`).

The catalog is read-only. Adding a catalog row **copies** it into the library; it
does not log it. Removing a library food that is already logged today removes
today's entry first, so the library and the day's log cannot disagree about a food
that no longer exists.

A Library row is a toggle, not an editor. Tapping a row whose food is not in
the library adds it (the trailing `Add` button, key `add_catalog_food_<id>`,
does the same); tapping a row whose food is in the library asks
`Remove <name> from Foods I Eat?` first — Cancel keeps the food, Confirm
removes it and unlogs it for today. An in-list row shows the user's own copy
(name, macros, photograph) with a primary-colour outline, a pencil that
opens the editor, and a check where the red trash button used to be; there is
no trash button any more. The row's text is two lines:
`<cal> cal per <amount> <label>` and `<P>P · <C>C · <F>F`. Verified by
`test/library_row_toggle_test.dart` (group `Library row toggle (plan 77a
S-12710..S-12717)`: `S-12710: row tap adds a not-in-list food to the library`,
`S-12711: in-list row tap asks before removing; Cancel keeps, Confirm removes
and unlogs today`, `S-12712: the in-list row carries the primary outline; the
not-in-list row has none`, `S-12714: the pencil does not toggle the row`,
`S-12715: the row macro line reads the copy after an edit`), by
`test/food_library_edit_widget_test.dart` (`Library row tap adds the food; its pencil
opens EditFoodScreen (S-001)`), and by `test/nutrition_test.dart` (group
`ManageFoodLibrary – add/remove toggle`: `tapping Remove asks first, and Cancel
keeps the food in the library (S-2903)`; the Library add/remove groups also
assert the check icon and the absence of `Icons.delete_outline`).

The categories the app ships with can never be deleted or archived
(`shippedFoodGroupIds`, plan 137): the state refuses both operations with a
`ShippedFoodGroupError` before anything is written. A shipped row
has no trash control in the Categories tab (renaming still works). A category the
user created still deletes with the existing dialogs. Verified by
`test/shipped_food_groups_lock_test.dart` (group
`<Mock|Hive> — shipped food categories locked (plan 137)`: `S-13702 delete of a
shipped category is refused, no food moves`, `S-13703 archive of a shipped
category is refused; a custom one archives`) and by
`test/shipped_food_groups_ui_test.dart` (group
`Categories tab — shipped categories (plan 137)`: `S-13705: no trash on any
shipped category, trash on a custom one`, `S-13705: a shipped category can
still be renamed`). Cancel and "move to uncategorised" are
distinct outcomes of the group dialog. Deleting an **empty** category asks
first too: the trash control on an empty category opens a two-choice
confirmation (`Delete category ${group.name}?`), and confirming it archives
the category; a category that still holds foods keeps the bespoke group
dialog. On a non-empty category, Cancel on that dialog closes it without
throwing and leaves the category and its foods unchanged. Verified by
`test/nutrition_test.dart` (group `AddFoodScreen — Groups
tab`: `trash on an empty category asks first, and Cancel keeps it (S-2904)`,
`confirming the delete archives an empty category (S-2904)`, `Cancel on a
non-empty category closes the dialog without throwing and keeps the category
and its foods (S-2910)`).

All three `FoodForm` hosts warn about unsaved changes — the New Food form, the
legacy edit shim and `EditFoodScreen`: leaving with edits opens a two-button
dialog (keep editing / discard), so typed values and a changed photo cannot be
lost silently. Each host keys its own pair (`new-food-unsaved-keep` /
`new-food-unsaved-discard`, `legacy-food-unsaved-keep` /
`legacy-food-unsaved-discard`, `edit-food-unsaved-keep` /
`edit-food-unsaved-discard`). Saving is each host's bottom `Save`
(`food_form_save`), which pops without going through the guard; the New Food
button reads `Save`, not `Create`. Verified by `test/nutrition_test.dart`
(group `AddFoodScreen — New Food form unsaved guard (S-2902)`: `Discard pops
without creating the food`; group
`AddFoodScreen — legacy edit shim unsaved guard (S-2902)`: `Discard pops and
leaves the stored food unchanged`) and by `test/edit_food_save_test.dart`
(`S-92a.3: back with edits asks; Discard drops them and Keep editing stays`,
`S-92a.18: Save pops without the guard`).

Verified by `test/food_library_test.dart`, `test/food_library_edit_test.dart`,
`test/food_library_state_delete_guard_test.dart`, `test/food_group_membership_test.dart`,
`test/my_foods_unification_test.dart`.

### `EditFoodScreen`

Edits a food's own values and its photograph. Nothing is written until the
user taps the bottom **Save** (key `food_form_save`), which runs the shared
`FoodForm` validation and then this screen's save path; a successful save pops
the screen. Leaving with edits — typed values or a changed photo — asks
`Unsaved changes` first (keys `edit-food-unsaved-keep` /
`edit-food-unsaved-discard`), while an untouched form closes with no dialog.
**Delete food** keeps its own confirmation and pops directly, so it never
raises the unsaved-changes dialog; a default food's Save instead asks
`Save as your own food?` first — only when the form was edited; Confirm saves
and pops, Cancel keeps the editor open with nothing written.

The serving is asked once, as `Nutrition facts are per`: a segmented control
(key `food_form_basis`) offers `100 g`, `100 ml` and `1 serving`, plus
`As saved: <amount> <label>` only for a food whose stored serving those three
cannot express. `100 g` / `100 ml` expose a package link
(`food_form_package_link`) and numeric amount (`food_form_package_amount`, g
and ml only); `1 serving` exposes a label field (`food_form_serving_label`)
and the slice / scoop / bar / piece / cup / tbsp / tsp chips
(`food_form_serving_chip_<word>`). The heading `food_form_per_heading` follows
typing and is shown only when it adds to the toggle (a package amount or a named
serving, e.g. `Nutrition per 30 g`); a plain 100 g / 100 ml hides it because the
selected segment already says it (`S-95.2`). In edit mode a note `food_form_per_note` reads `Check these
numbers are per <X>` while the serving differs from the one the food opened
with. The choice maps onto the unchanged `unitType` / `referenceAmount` /
`referenceLabel` fields through `lib/core/utils/food_serving.dart`. Verified
by `test/food_form_serving_test.dart` (group `FoodForm serving (S-92b)`:
`S-92b.2 New Food defaults to 100 g and saves grams / 100 / g`,
`S-92b.3 100 ml saves grams / 100 / ml`, `S-92b.4 1 serving requires a label
and the chips fill it`, `S-92b.5 package serving sets the amount, and Back
restores 100 g`, `S-92b.6 an edited food opens on its stored serving and
saves both ways`, `S-92b.7 a package-stored food opens with its amount and
keeps it on save`, `S-92b.8 As saved round trips and restores the opened
triple`, `S-92b.9 the check line appears off the opened serving and hides
again`, `S-92b.11 a millilitre food opens on 100 ml and saves it unchanged`,
`S-92b.12 a padded serving label saves trimmed`, `S-92b.13 package amount 0
and . are rejected`, `S-92b.14 the package row survives a parent rebuild`,
`S-92b.15 chips are hidden off the serving segment`, `S-92b.16 both edit
hosts render the same serving control`, `S-92b.18 switching segments keeps
the typed label and amount`, `S-92b.19 the note is hidden while the package
row reproduces the opened serving`) and by `test/food_serving_test.dart`
(group `food_serving`: `S-92b.1 round trip over every shipped catalog
triple`, `S-92b.1 round trip over the odd stored servings`, `S-92b.1 stored
serving loads as the matching choice`, `S-92b.1 odd stored servings load as
As saved`, `S-92b.1 each choice stores its triple`, `S-92b.1 heading
strings`).

The macro boxes and the duplicate-name note are the form's label-like block
(see [`widget_catalog/nutrition_widgets.md`](widget_catalog/nutrition_widgets.md),
section `FoodForm`): Fat, Carbs, Fiber, Protein, Sodium in package order, a
blank box showing a faint `0`, blank Protein/Carbs/Fat saving as `0` and blank
Fiber/Sodium saving as unset, a Calories (kcal) box that follows
`caloriesFromMacros` until the user types their own number, and a note when
the typed name already exists — name-only, ignoring the food being edited and
its catalog/library twin, and never blocking Save. Verified by
`test/food_form_label_test.dart` (`S-92c.2: the macros run top to bottom in
package order`, `S-92c.4: a name-only food saves blanks as 0.0 and null`,
`S-92c.5: edit prefills with formatGrams and keeps a null fiber empty`,
`S-92c.1: the calories line follows the macros`, `S-92c.8: an existing
catalog name shows the note, Save works`, `S-92c.8: editing a user-created
food notes only a rename`, `S-92c.8: editing a library copy of a bundled food
shows none`).

Verified by
`test/edit_food_save_test.dart` (`S-92a.1: Save writes the edited food and
closes the screen`, `S-92a.3: back with edits asks; Discard drops them and Keep
editing stays`, `S-92a.4: back on an untouched form closes with no dialog`,
`S-92a.7: a default food's Save asks and makes a food of your own`, `S-92a.16:
Delete pops through unsaved edits with no dialog`, `S-92a.18: Save pops without
the guard`).

Which save path runs depends on the food the screen is given. A default food
(`FoodLibraryState.isDefaultFood`: a bundled catalog row or the user's copy of
one) saves, after the `Save as your own food?` confirmation, through
`FoodLibraryState.createOwnCopyOfDefault` — a new catalog food of the user's
own; the shipped catalog row and its seed-touched marker are untouched. A
user-created catalog food (`isCatalog == true`) saves through
`updateCatalogFood` as before, and that edit still propagates to the personal
library rows linked to it through the durable `catalogId` linkage — including
the remembered log amount, which is cleared when the propagation changes the
serving and kept otherwise. Neither path touches already-logged snapshots —
history stays frozen. The propagation leg is verified by
`test/food_library_edit_test.dart` (`S-92b.10 a serving-changing catalog edit
clears the linked copy's remembered amount`, `S-92b.10 a name-only catalog
edit keeps the linked copy's remembered amount`, `S-92b.17 the legacy-upgrade
propagation clears a changed serving and keeps an unchanged one`).

The photograph is written on Save like every other field: a pick or a ×-clear
stays local to the form until then, and the state method deletes the managed
file the new path replaced (D-7), so a cleared photo leaves no orphan behind
and a Discard leaves both the stored path and its file untouched. Verified by
`test/food_photo_clear_legacy_edit_test.dart` (`clearing a legacy library
food's photo waits for the Save tap`).

**Editing a default food.** The pencil `edit_catalog_food_<id>` sits on every
Library row (`lib/features/nutrition/add_food_screen.dart`): a bundled food
not in Foods I Eat opens `EditFoodScreen` on the catalog row itself, a bundled
food in the list opens the user's copy, and a food the user created opens its
catalog row. A default food (`FoodLibraryState.isDefaultFood`) saves only
through the copy flow: the screen helper `saveDefaultAsOwnFood`
(`lib/features/nutrition/widgets/save_default_as_own_food.dart`, with
`confirmSaveAsOwnFood`) asks the confirmation above and calls
`FoodLibraryState.createOwnCopyOfDefault`, which creates a new catalog food of
the user's own — a new id, no `catalogId`, no seed-touched marker, the bundled
row untouched — with the photo copied on the same terms (a picked photo's file
goes to a fresh managed basename through
`ImageStorageService.copyManagedFileToNewBasename`, an untouched shipped photo
is re-written from its `.webp` asset, and any failure leaves no photo while
the save still succeeds). When the default is in the list the new food is
added to the list first and then the replaced copy row is removed (its own
managed photo deleted), so a failed add leaves the old copy, and today's log,
as they were (`S-13329`, `S-13334`); when it is not, the new food is created in the Library only. When
the default was logged today the same amount is logged again on the new
library row (unlog, swap, re-log); if a step fails the amount is put back on
the row that is in the list and the editor stays open. **Reset to original**
is gone: the editor's footer secondary slot shows only **Delete food**, for a
food of your own, and a library copy edited before this change stays an
ordinary row whose editor offers the same Save-as-your-own flow. Verified by
`test/edit_default_food_test.dart` (group `Edit a default food (plan 133)`:
`S-13310 the pencil shows on a not-in-list default row and opens the editor
on it`, `S-13311 Save on an edited default asks first; Cancel writes nothing;
an untouched form pops with no dialog`, `S-13311 (untouched form) Save pops
with no dialog`, `S-13328 Cancel shows no error snackbar`, `S-13312 Confirm
makes a food of your own, not added to the list`, `S-13313 Confirm on an
in-list logged default replaces it and carries today's amount`, `S-13319
Cancel on the dialog leaves the log alone`, `S-13327 a failed swap keeps
today's log`, `S-13315 a food of your own saves with no dialog`, `S-13316 no
Reset button; Delete food only for a food of your own`, `S-13320 after the
swap the default and the new food are both listed`; top level: `S-13318
source guards pin the copy flow`) and by `test/food_library_own_copy_test.dart`
(groups `FoodLibraryState create own copy (Mock)` / `FoodLibraryState create
own copy (Hive)`: `createOwnCopyOfDefault not in list adds nothing (S-13317)`,
`createOwnCopyOfDefault in list swaps the row (S-13317)`,
`createOwnCopyOfDefault (source not a default) throws (D-13310)`,
`isDefaultFood: bundled row and copy true, user food false (D-13310)`; group
`FoodLibraryState create own copy (Mock) — photo (S-13314)`:
`S-13314 (a) null draft + shipped asset: new managed basename, bytes equal the
asset bytes`, `S-13314 (b) draft carries a managed file: fresh basename, bytes
equal, the replaced copy file is deleted after the swap`, `S-13314 (c)
photo-resolution failure: save succeeds, no photo, no throw`) and by
`test/library_row_toggle_test.dart` (group `Library row toggle (plan 77a
S-12710..S-12717)`: `S-12713: the pencil on an in-list bundled food opens its
copy; Save asks and makes a food of your own`, `S-12714: the pencil does not
toggle the row`).

Verified by `test/food_library_edit_test.dart`, `test/food_form_shipped_photo_test.dart`,
`test/food_form_pick_saves_test.dart`, `test/food_photo_clear_legacy_edit_test.dart`.

### `NutritionTargetScreen`

Titled `Daily Targets`. The form loads and saves the calorie target and the
three macro targets — protein, carbs and fat, in grams — beside it. A macro box
left empty means no target for that macro, and a target that is unset or not
positive shows an empty field rather than a zero, so "no target" and "a target
of zero" cannot be confused. The default split and the calories the macro boxes
add up to come from `defaultMacroTargets` / `impliedCalories` in
`lib/core/utils/macro_targets.dart`: a calories entry fills every macro box the
user has not typed in, a macro entry moves Calories to what the three boxes add
up to, and a box the user typed in — or one loaded from a stored target — is
manual, so a later calories edit leaves it alone. Save writes all four values
(an empty macro saves as no target) and is never blocked by a calories/macros
mismatch; calories left empty or zero are saved as the macros' implied calories.
Verified by `test/daily_targets_screen_test.dart` (group `NutritionTargetScreen
— daily targets behaviour (S-14010..S-14022a)`: `S-14011 calories 2000 prefills
the default split`, `S-14012 protein 180 moves calories to 2123`, `S-14018
stored macros are manual on load`, `S-14015 Save stores the typed target for
today`, `S-14019 protein-only save derives calories`, `S-14020 negative protein
blocks Save`), by `test/nutrition_test.dart` (group `NutritionTargetScreen —
daily targets (plan 80)`: `renders calories and the three macro fields`,
`pre-fills the stored calories and macros`, `save keeps the stored macros`) and
by `test/macro_targets_test.dart` (groups `defaultMacroTargets (S-14001)`,
`impliedCalories (S-14002)`).

A stored calories-only target opens with the default split shown in the macro
boxes; that prefill becomes stored only on Save. Verified by
`test/daily_targets_screen_test.dart` (`S-14017 load-time prefill is not an
unsaved change`).

Leaving the form with unsaved edits warns first: a two-button dialog (keep
editing / discard) guards the back path, so a typed target cannot be
lost silently. Verified by `test/nutrition_test.dart` (group
`NutritionTargetScreen — unsaved changes guard (S-2902)`: `Discard pops and
leaves the stored target unchanged`).

Verified by `test/nutrition_target_button_test.dart`.

### `NutritionTrendScreen`

The full-history trend, reached from the Stats screen's Fuel row and from the Nutrition entry on Records & Trends. It builds one
`StatsProgressService` per load over the workout repository and computes both the
trend over the repository's whole food history and the adherence target line in
that same load. It is *not* scoped to the Fuel row's window or to the Stats
screen's four-week window.

The body is two cards stacked under their own headers — CALORIES, then MACROS —
each a `NutritionTrendCard` over the same loaded trend, so both charts are visible
at once with no toggle between them. With no logged day the screen shows a single
NUTRITION card holding the shared empty state instead of two empty cards.

The screen is theme-reactive through the settings state rather than through an
ambient theme lookup.

Verified by `test/nutrition_trend_screen_test.dart` (`S-1109`: both cards on
screen, Calories first, no segmented control; `no food logged`: one empty card).

---

## Widgets

The feature's presentation lives in `lib/features/nutrition/widgets/` and is
catalogued in [Nutrition Widgets](widget_catalog/nutrition_widgets.md). All of it
is presentation-only: no widget in that directory touches a repository or the
database, and all writes go through the state owners; the trend card's behaviour is
owned by this document.

Two widgets are platform-shaped rather than feature-shaped and are worth naming
Two widgets are platform-shaped rather than feature-shaped and are worth naming
here: `FoodThumbnail` has a conditional implementation behind a stub/IO split, so
the same call site works on web and native, and `NutritionTrendCard` is one of
the trend screen's two stacked cards (a `view` picks the calories or the macros
chart and its legend; the shared empty state replaces the chart when no day is
logged).

---

## State

### `NutritionState`

The day's cache. Single-day and local-time, cleared on rollover; it exists so the
calorie ring can rebuild without re-querying on every keystroke. Its per-macro
totals accumulate as doubles and round once at the end, so a day of fractional
servings does not drift from the per-row figures. The field-by-field contract is
in [Nutrition State](state_management/nutrition_state.md).

**Glasses tapped on the watch.** Each wrist tap arrives as one glass added or
removed, never a total, so glasses tapped on the phone and on the watch while
they were apart all count. The phone applies a tap once, however often it
arrives, to the day the glass was tapped, even when it is delivered after
midnight; the math is the phone's own buttons' (a minus at 0 ml stays at 0). An
open Nutrition screen showing that day updates at once. The phone answers the
watch with the day's glass count. Verified by `test/watch_water_log_test.dart` (S-94a-10 to S-94a-20).
The watch's Nutrition screen carries the water count
(`WatchWaterBarSourceTests.testS94b22TheBarIsOnTheListOnlyEmptyListIncluded`).
It shows the phone's count plus the watch's own taps the phone has
not counted yet, so a tap shows at once, even out of the phone's reach
(`WatchWaterStateTests.testS94b7ThePhonesCountPlusTheWristsUncountedTaps`,
`WatchWaterSyncTests.testS94b20APressWhileThePhoneIsOutOfReach`). A glass
tapped on the phone reaches the watch at the watch's next sync, which always
asks for the count
(`WatchWaterSyncTests.testS94b17EverySyncOfAWristWithAWaterStateAsksForTheCount`).

Verified by `test/state_test.dart` (the `NutritionState` group) and
`test/nutrition_test.dart`.

### `FoodLibraryState`

Owns the library: its groups, its foods and the shipped catalog, each cached and
reloaded on demand. It takes an optional image storage service; when none is
injected (as in tests) no file work happens at all, and when one is, the state
self-heals a food whose stored photograph path no longer resolves and deletes a
photograph it has replaced.

It is also the feature's guard rail: `deleteFoodGroupReassigningFoods` is the only
group-deletion path, and it refuses a shipped category rather than reassigning. `createOwnCopyOfDefault` is a state method; the copy flow's log
carry is the screen helper `saveDefaultAsOwnFood`
(`lib/features/nutrition/widgets/save_default_as_own_food.dart`), and
`libraryFoodFor` resolves the in-list row (their contracts are in
[Nutrition State](state_management/nutrition_state.md)). Verified by
`test/food_library_own_copy_test.dart` (groups `FoodLibraryState create own copy
(Mock)` / `FoodLibraryState create own copy (Hive)`).

Verified by `test/food_library_state_test.dart`, `test/food_library_state_delete_guard_test.dart`,
`test/food_library_persistence_test.dart`, `test/food_orphan_category_integration_test.dart`.

### `NutritionPrimerState`

One persisted boolean, hydrated from preferences by its `init()`. A failed read
leaves the primer *unseen* rather than seen — the safe direction, since the cost
of showing it twice is lower than never showing it. Marking it seen is
idempotent, notifies once, and persists.

Verified by `test/nutrition_primer_test.dart`.

---

## Data

### Models

`NutritionTarget`, `Food`, `FoodGroup`, `FoodUnitType` and `ConsumedFood` live in
`lib/data/models/models.dart`; their fields and round-trip contracts are in
[Data Models](data_models.md#nutrition-models). The only invariant this document
adds is the snapshot rule from the overview: `ConsumedFood` is frozen at log time
and is never re-derived from its source food.

**Calories override (plan 253).** A `Food` can carry an optional `caloriesOverride` (kcal per its
reference amount, stored as `calories_override`). When it is set it replaces the macro sum
(`protein x 4 + carbs x 4 + fat x 9`) in `Food.calories`, `calculateCalories`, the watch food list
(`caloriesPerServing`) and, frozen into the logged row at log time, in `ConsumedFood.caloriesConsumed`,
which the day ring, the trend and the Stats nutrition numbers all add up. A row logged before the
override existed, or from a food without one, keeps the macro sum. Macros, sodium and the macro
donut never change because of it. The food form's Calories (kcal) box sets it: the box follows the macros until the user types a number of their own (a number that rounds to the macro sum, or a blank box, stores none), and a quiet `Macros give N cal` line with a `Use macros` button brings the computed value back (plan 254). Verified by
`test/calories_override_test.dart` (`S-25301` to `S-25310`) and, for the box, `test/calories_field_form_test.dart` (`S-25406` to `S-25415`) and `test/calories_field_state_test.dart` (`S-25401` to `S-25405`, `S-25414`).

Verified by `test/models_test.dart`, `test/nutrition_data_audit_test.dart`.

### Foods I Eat ordering

`foodsIEatSections` in `lib/core/utils/foods_i_eat_order.dart` is the single
ordering rule for the "Foods I Eat" list: active groups in alphabetical order, the
uncategorised bucket last, and foods alphabetical within each group.

It is a shared rule rather than a screen-local sort because the same ordering
feeds the phone list and the watch quick-log. One rule, two surfaces, so a food
cannot be in a different place on the wrist than on the phone.

Verified by `test/watch_nutrition_quick_log_test.dart` (scenario S-003) and
`test/nutrition_test.dart`.

### Catalog loading

The shipped catalog's rows are identical on web and native, asserted by the
`FoodCatalogSeed parity` and `Loader ↔ seed parity (drift guard)` groups in
`test/food_catalog_load_test.dart`.

The catalog's human-readable category is resolved to a seeded group id at load
time; a category the seed map does not know falls through to no group rather than
inventing one. Pre-existing installs are backfilled once by the
`food_category_groupid_migrated_v1` Hive migration, whose equivalent SQL contract
is in `scripts/sqlite_schema.sql`.

Verified by `test/food_catalog_load_test.dart`, `test/food_category_groupid_migration_test.dart`,
`test/bundled_food_asset_contract_test.dart`.

### Photographs

`FoodPhotoService` is the single place a shipped food photograph's asset path is
built, and it is what keeps a library copy of a catalog food showing the shipped
image: a copy resolves its photograph through the catalog id it came from rather
than through its own id.

Verified by `test/food_photo_service_test.dart`, `test/bundled_food_photographs_test.dart`.

---

## Computation

### `computeNutritionTrend`

Sums one day's consumed-food snapshots into a `NutritionTrendPoint`: calories from
each row's own rounded figure, and macro grams scaled by the row's serving factor
and rounded **once** per day rather than per row. The carbs figure is total carbs,
not net carbs, so the trend's line colour matches the carbs the rest of the app
shows.

The `days` argument defaults to the service's trend constant; passing no limit
computes the whole history, which is what the trend screen does. Days with nothing
logged are skipped rather than zero-filled.

The per-day walk is shared. `StatsProgressService.nutritionSeries` takes the two
instants a caller owns and returns the same points for that range, and both reads
delegate to one private aggregation, so a day is summed one way wherever it is
read. The trend read keeps its real-clock anchor; the period read reads no clock,
which is what lets a period carry its own `now`.

Verified by `test/stats_progress_test.dart` and `test/nutrition_trend_screen_test.dart`,
and the period-scoped read by `test/nutrition_series_service_test.dart` (`the new
read equals computeNutritionTrend for the equivalent span`, `the logged days are
the rows' own days`, `a day without a row is absent`, `Mock and Hive give the same
points`).

### `computeNutritionAdherence`

Companion to the trend, and it reuses it: the actuals are the same series computed
over the whole history, and the target line is built by walking every saved target
change and carrying each value forward to the next one. The line is therefore a
step function, and saving a new target adds a step — it never rewrites historical
actuals.

The target line is empty when no target has ever been saved or nothing has been
logged, and the screen omits the line in that case rather than drawing a flat
zero.

When the earliest logged day is older than the first saved target, the line starts on the first
day that has a target and nothing is drawn before it, on both the Calories and Macros charts; a
day with no target is never filled in with a later one (plan 263,
`test/nutrition_target_line_late_target_test.dart`, `test/nutrition_trend_card_late_target_test.dart`).
The Daily Nutrition ring follows the same rule: a day before the first saved target shows no target.

Verified by `test/stats_progress_test.dart`, `test/nutrition_trend_screen_test.dart`.

### `computeFuelSummary`

The only nutrition figure on the Stats screen. Its value type and its logged-days
averaging rule are documented in [Data Models](data_models.md#fuelsummary); its
row is documented in [Stats Screen](stats_screen.md). Its window is the
service's own — the `kFuelWindowDays` finished days ending **yesterday**, the
previous range the same length immediately before, today in neither — never the
Stats screen's four-week window, and the summary is `null` only when there is
nothing to show: no logged day in the last `kFuelVisibilityDays` days, today
included, and no burn figure either. The optional `readDailyActiveEnergy`
callback reads the platform health store's daily active energy fresh on every load.
Burned per day averages Apple Health or Health Connect active energy over the days with data, and a
read that throws or outlives `kFuelActiveEnergyTimeout` hides only that line.

Verified by `test/fuel_summary_window_test.dart` (`S-17201 window is the 7
finished days ending yesterday`, `S-17203 a session started today does not make
a training day`, `S-17204 visibility: today alone shows, d14 hides, d13 is
previous`), `test/fuel_row_screen_test.dart` (S-1101–S-1104, S-1107, S-1108,
S-20801–S-20804, the entry-point half of S-1109, S-1111, S-1112, and
S-1259–S-1261) and `test/fuel_burned_per_day_test.dart` (`S-20834 the reader
gets exactly d7..d1 and is called once`, `S-20837 a throwing reader hides only
the burned-per-day line`, `S-20842 no food and no counted burn day: nothing to
show`, `S-20845 food on d13 counts as recent, d14 does not`).

### Logged-day consistency

`lib/core/models/nutrition_consistency.dart` is the shared foundation the
nutrition signals read, and it owns one rule: a week block counts as consistent
only when at least `kConsistentWeekMinLoggedDays` distinct local calendar days
inside it carry a logged day. A day with more than one row counts once, a day
outside the block counts not at all, and a day with nothing logged is absent
rather than present as a zero — the window is never widened to reach the floor.

The block boundaries are calendar days, computed from the anchor day and never
from a `Duration`, so a DST transition cannot shift a boundary. The constants are
in [Constants Reference](constants_reference.md#nutrition-consistency-constants).

Verified by `test/nutrition_consistency_test.dart` (the block starts, the
month-end block, the 5-of-7 boundary and the logged-days-only mean).

### Protein consistency

`lib/core/models/protein_consistency.dart` reads the same foundation and owns two
reading rules the nutrition figures depend on.

**The per-day target is read per day, not as one current value.** A window's
target figure is the mean of the stored protein target of each of the window's
logged days, so a target changed mid-window is averaged rather than replaced by
the most recent one. A single logged day whose stored target is zero or missing
takes the whole window out of the target comparison — there is no third mode, and
the rule falls back to the user's own usual level instead.

**Each day's stored target is resolved by rolling the last stored target
forward.** The service reads one value per local calendar day through the
repository's existing per-day lookup, which returns the target stored for that
day or the most recent earlier one, so a target saved once applies to every later
day until it is changed; a day before any stored target has none, and no day is
ever zero-filled. The Daily Targets screen saves the protein target the user
entered (none when the box is empty), so a rolled-forward protein figure arises
from the screen as soon as a protein target is stored; until then the Protein
Consistency card compares with the user's own usual level rather than with a
target. Verified by
`test/protein_consistency_service_test.dart` (`proteinTargetsByDay inherits the
last stored target forward`, `a day before any stored target is absent`) and, for
the screen's save, `test/daily_targets_screen_test.dart` (`S-14015 Save stores
the typed target for today`).

**The own baseline is pooled over logged days, never over the window.** The
baseline is the eight 7-day blocks abutting the window, and only blocks with at
least `kConsistentWeekMinLoggedDays` logged days contribute. Their logged days
are pooled into one mean, so the divisor is the number of logged days and never
the window length; a day with nothing logged is absent rather than a zero, and
the baseline is never widened past eight weeks to reach a figure.

The constants are in
[Constants Reference](constants_reference.md#protein-consistency-constants).

Verified by `test/protein_consistency_test.dart` (S-2210 for the per-day target
mean, S-2211 for the zero-target fallback, S-2205 for the pooled logged-day
divisor, S-2212 for the baseline floor).

---

## Persistence

The nutrition tables, the catalog's data versioning and the daily target rollover
contract are in [DB Integration](db_integration.md). The runtime is Hive on every
platform; `scripts/sqlite_schema.sql` and `scripts/sqlite_seed.sql` are the schema
contract, not a live persistence path.

---

## Related documentation

- [Data Models](data_models.md#nutrition-models) — nutrition model fields and round trips
- [Nutrition State](state_management/nutrition_state.md) — `NutritionState` field contract
- [Nutrition Widgets](widget_catalog/nutrition_widgets.md) — the feature's widgets
- [Home Screen & Nutrition Cards](widget_catalog/home_screen.md) — the home summary card
- [Stats Screen](stats_screen.md) — the Fuel row and its window
- [Navigation & Screens](navigation_and_screens.md) — where the screens sit in the app
- [DB Integration](db_integration.md) — schema, seed and catalog versioning

---

## Where these claims are verified

| Claim | Verified by |
|---|---|
| The screen's four loads are independent and the body has one loading state | `test/nutrition_test.dart` |
| The primer's help affordance reopens it without marking it seen | `test/nutrition_primer_test.dart` |
| The home summary card opens the feature | `test/home_nutrition_summary_card_test.dart` |
| Adding a catalog row copies it into the library instead of logging it | `test/nutrition_log_from_library_test.dart` |
| A shipped category cannot be deleted or archived | `test/food_library_state_delete_guard_test.dart`, `test/shipped_food_groups_lock_test.dart` |
| The target form carries the calorie target and the three macro targets | `test/daily_targets_screen_test.dart`, `test/nutrition_test.dart`, `test/nutrition_target_button_test.dart` |
| The trend screen plots the repository's full food history | `test/nutrition_trend_screen_test.dart` |
| Foods I Eat ordering is shared with the watch quick-log | `test/watch_nutrition_quick_log_test.dart` |
| Catalog rows load identically on every platform | `test/food_catalog_load_test.dart`, `test/bundled_food_asset_contract_test.dart` |
| A library copy shows the shipped photograph | `test/food_photo_service_test.dart`, `test/bundled_food_photographs_test.dart` |
| A Library row tap toggles the food in the library (add, or remove after asking) | `test/library_row_toggle_test.dart`, `test/food_library_edit_widget_test.dart` |
| A default food's edit saves as a new food of the user's own (`Save as your own food?`); the bundled row stays untouched | `test/edit_default_food_test.dart`, `test/food_library_own_copy_test.dart`, `test/library_row_toggle_test.dart` |
| Trend days are summed and rounded once per day, gaps skipped | `test/stats_progress_test.dart` |
| The target line steps at each saved target change | `test/stats_progress_test.dart`, `test/nutrition_trend_screen_test.dart` |
| The Fuel summary averages over logged days only | `test/fuel_row_screen_test.dart` |
| The Fuel window is the `kFuelWindowDays` finished days ending yesterday, today in neither the window nor the previous range | `test/fuel_summary_window_test.dart` |
| The Fuel card hides only when nothing to show — no recent logged day and no burn figure | `test/fuel_burned_per_day_test.dart` |
| Burned per day averages Apple Health or Health Connect active energy over the window's days with data | `test/fuel_burned_per_day_test.dart` |
