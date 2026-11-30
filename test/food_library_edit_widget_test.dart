import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/core/navigation/navigation.dart';
import 'package:omnitrain/data/models/models.dart';
import 'package:omnitrain/data/repositories/mock_workout_repository.dart';
import 'package:omnitrain/features/nutrition/add_food_screen.dart';
import 'package:omnitrain/features/nutrition/edit_food_screen.dart';
import 'package:omnitrain/features/nutrition/widgets/food_form.dart';
import 'package:omnitrain/features/nutrition/widgets/food_thumbnail.dart';
import 'package:omnitrain/features/nutrition/widgets/log_food_row.dart';
import 'package:omnitrain/state/food_library_state.dart';
import 'package:omnitrain/state/nutrition_state.dart';
import 'helpers/fake_asset_bundle.dart';
import 'helpers/test_image_helper.dart';

// ── Helpers ──────────────────────────────────────────────────────────────

Future<MockWorkoutRepository> _freshRepo() async {
  final repo = MockWorkoutRepository();
  await repo.initialize();
  return repo;
}

/// The vertically-scrolling list on a screen.
///
/// Screens that carry a horizontal tab strip or chip row above their content
/// contain several [Scrollable]s, and the horizontal ones come first in the
/// tree — so `find.byType(Scrollable).first` grabs the wrong one and dragging
/// it reveals nothing. Match on axis instead of position.
final Finder _verticalScrollable = find.byWidgetPredicate(
  (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
);

/// Test-only [NavigatorObserver] that records the most recent
/// route pushed from production code. Used by the Add Food
/// navigation route-alignment tests in [screen_widget_test.dart]
/// to assert the production push is an [OmniRoute], not a raw
/// [MaterialPageRoute]. The class is top-level so the test
/// groups inside [main] can use it; the production navigation
/// contract lives in `lib/core/navigation/navigation.dart`.
class _RouteTypeRecorder extends NavigatorObserver {
  Route<dynamic>? lastPushed;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    lastPushed = route;
  }
}

void main() {
  // ── Food library — edit + image + fiber (June 2026) ────────────────

  group('Food library — edit + image + fiber (catalog scope)', () {
    testWidgets(
      'FoodForm pre-fills the name field when initial Food is non-null (S-003)',
      (WidgetTester tester) async {
        final repo = await _freshRepo();
        final foodLibraryState = FoodLibraryState(repo);
        await foodLibraryState.loadCatalogFoods();

        const initial = Food(
          id: 'food-prefill-1',
          name: 'Pre-filled Chicken',
          unitType: FoodUnitType.grams,
          referenceAmount: 100,
          referenceLabel: 'g',
          protein: 31,
          carbs: 0,
          fiber: 0,
          fat: 4,
          isCatalog: true,
          imagePath:
              '/tmp/missing.jpg', // file is missing; falls back to placeholder
          createdAtMs: 1000,
          updatedAtMs: 1000,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: FoodForm(
                initial: initial,
                foodLibraryState: foodLibraryState,
                onSave: (_) async => true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Form's name field is pre-populated (top of form, always
        // visible without scrolling).
        expect(find.text('Pre-filled Chicken'), findsOneWidget);
        // Image tile is rendered.
        expect(find.byKey(const Key('food_form_image_tile')), findsOneWidget);
        // Name field is rendered with the initial value.
        expect(find.byKey(const Key('food_form_name')), findsOneWidget);
      },
    );

    testWidgets(
      'FoodForm renders an empty image tile when initial is null (S-008)',
      (WidgetTester tester) async {
        final repo = await _freshRepo();
        final foodLibraryState = FoodLibraryState(repo);
        await foodLibraryState.loadCatalogFoods();

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: FoodForm(
                initial: null,
                foodLibraryState: foodLibraryState,
                onSave: (_) async => true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Image tile is rendered (the placeholder is the "no
        // image" state).
        expect(find.byKey(const Key('food_form_image_tile')), findsOneWidget);
        // The "Add photo" text is the visible label of the
        // placeholder body.
        expect(find.text('Add photo'), findsOneWidget);
      },
    );

    testWidgets(
      'FoodForm shows no "Add photo" text when a bundled photo resolves '
      'successfully (form context, shipped-photo path)',
      (WidgetTester tester) async {
        // Tall surface so the full form is visible without scrolling.
        await tester.binding.setSurfaceSize(const Size(800, 1800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        // Pre-fix this path was unreachable: the helper always threw
        // for AssetManifest.bin, so the bundled tier's Image.asset
        // errorBuilder always fired and the caption was always
        // visible. With the helper fix, declaring the photo bytes
        // here lets the bundled tier render the photo and the
        // caption must NOT appear.
        //
        // We drive this path through EditFoodScreen with the bundled
        // `chicken_breast` food so the bundled tier is reached and a
        // declared photo resolves. Tier 3 (no foodId) would always
        // show the caption; that case is covered by S-008.
        final fakeBundle = FakeAssetBundle({
          'assets/images/food_chicken_breast.webp':
              TestImageHelper.testWebp1x1Red,
        });

        final repo = await _freshRepo();
        final foodLibraryState = FoodLibraryState(repo);
        await foodLibraryState.loadCatalogFoods();
        final chicken = foodLibraryState.catalogFoods.firstWhere(
          (f) => f.id == 'chicken_breast',
        );

        await tester.pumpWidget(
          DefaultAssetBundle(
            bundle: fakeBundle,
            child: MaterialApp(
              home: EditFoodScreen(
                food: chicken,
                foodLibraryState: foodLibraryState,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // The image tile is present.
        expect(find.byKey(const Key('food_form_image_tile')), findsOneWidget);
        // No "Add photo" caption — the bundled photo is rendering,
        // not the placeholder.
        expect(
          find.text('Add photo'),
          findsNothing,
          reason:
              'a photo is rendering in the form — the caption '
              'belongs only to the empty placeholder',
        );
        // The bundled tier's Image.asset is present and rendered
        // (non-zero size).
        final imageRenderBox = tester.renderObject<RenderBox>(
          find.byType(Image),
        );
        expect(
          imageRenderBox.size.width,
          greaterThan(0),
          reason: 'bundled photo must render with non-zero width',
        );
      },
    );

    testWidgets(
      'FoodForm shows "Add photo" caption for an existing food with no photo '
      '(edit mode, empty edit state)',
      (WidgetTester tester) async {
        // Tall surface so the full form (image tile + name field)
        // is visible without scrolling.
        await tester.binding.setSurfaceSize(const Size(800, 1800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final repo = await _freshRepo();
        final foodLibraryState = FoodLibraryState(repo);
        await foodLibraryState.loadCatalogFoods();
        // Custom food (no bundled photo resolves for this id).
        await foodLibraryState.createCatalogFood(
          const FoodDraft(
            name: 'Custom Without Photo',
            groupId: null,
            unitType: FoodUnitType.grams,
            referenceAmount: 100,
            referenceLabel: 'g',
            protein: 10,
            carbs: 5,
            fiber: 0,
            fat: 2,
            sodium: null,
            notes: null,
            imagePath: null,
          ),
        );
        await foodLibraryState.loadCatalogFoods();
        final food = foodLibraryState.catalogFoods.firstWhere(
          (f) => f.name == 'Custom Without Photo',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: EditFoodScreen(
              food: food,
              foodLibraryState: foodLibraryState,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Image tile is rendered.
        expect(find.byKey(const Key('food_form_image_tile')), findsOneWidget);
        // "Add photo" caption is shown for the empty edit state.
        // The custom food has no bundled photo asset; the bundled
        // tier's errorBuilder falls through to the placeholder
        // body, and the form opts into the caption.
        expect(
          find.text('Add photo'),
          findsOneWidget,
          reason:
              'edit-mode empty photo state must surface the '
              '"Add photo" caption',
        );
      },
    );

    testWidgets(
      'LogFoodRow thumbnail (list-row context) does NOT show "Add photo" '
      'caption when the food has no photo',
      (WidgetTester tester) async {
        // The "Add photo" caption must be opt-in by the food form
        // only. List-row thumbnails (library rows, log rows, and
        // any other small thumbnail consumer) must NOT inherit the
        // caption. This test locks that scoping down so a future
        // refactor that lifts the caption into FoodThumbnail
        // unconditionally is caught immediately.
        final repo = await _freshRepo();
        final nutrition = NutritionState(repo);
        final foodLib = FoodLibraryState(repo);
        await nutrition.loadConsumedToday();
        await foodLib.loadFoodGroups();
        await foodLib.loadFoods();

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: LogFoodRow(
                key: const Key('row_no_image_caption'),
                food: const Food(
                  id: 'f-no-image-caption',
                  name: 'No-image list food',
                  unitType: FoodUnitType.grams,
                  referenceAmount: 100.0,
                  referenceLabel: 'g',
                  protein: 0,
                  carbs: 0,
                  fat: 0,
                  createdAtMs: 1,
                  updatedAtMs: 1,
                ),
                nutritionState: nutrition,
                foodLibraryState: foodLib,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Placeholder icon is rendered (no image was set).
        expect(
          find.descendant(
            of: find.byKey(const Key('log_food_thumb_f-no-image-caption')),
            matching: find.byIcon(Icons.restaurant_outlined),
          ),
          findsOneWidget,
          reason: 'placeholder icon must render when no image is set',
        );
        // "Add photo" caption is NOT rendered in list-row context.
        expect(
          find.text('Add photo'),
          findsNothing,
          reason: 'list-row thumbnail must not surface the form caption',
        );
      },
    );

    testWidgets('FoodForm no longer renders an inline save button (S-010)', (
      WidgetTester tester,
    ) async {
      // The save CTA is no longer a child of the form body — it
      // is rendered by the host scaffold's bottomNavigationBar.
      // When FoodForm is mounted without a host scaffold CTA
      // (the test harness), the food_form_save key is absent.

      // Tall surface, as in the sibling EditFoodScreen test below. The form
      // body is a lazy `ListView`, so at the default 600pt surface the macro
      // rows below the fold are never built and the assertions below read as
      // "the field is missing" when it is only off-screen. This test is about
      // which widgets the form body contains, not which ones fit.
      await tester.binding.setSurfaceSize(const Size(800, 1800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final repo = await _freshRepo();
      final foodLibraryState = FoodLibraryState(repo);
      await foodLibraryState.loadCatalogFoods();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FoodForm(
              initial: null,
              foodLibraryState: foodLibraryState,
              onSave: (_) async => true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // The form body does not contain the save button.
      expect(find.byKey(const Key('food_form_save')), findsNothing);
      // The form body still has all the macro fields.
      expect(find.byKey(const Key('food_form_name')), findsOneWidget);
      expect(find.byKey(const Key('food_form_protein')), findsOneWidget);
      expect(find.byKey(const Key('food_form_carbs')), findsOneWidget);
      expect(find.byKey(const Key('food_form_fat')), findsOneWidget);
    });

    testWidgets(
      'EditFoodScreen renders FoodForm with Save label and pre-fills name',
      (WidgetTester tester) async {
        // Tall surface so the full form (image tile + name field)
        // is visible without scrolling.
        await tester.binding.setSurfaceSize(const Size(800, 1800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final repo = await _freshRepo();
        final foodLibraryState = FoodLibraryState(repo);
        await foodLibraryState.loadCatalogFoods();
        await foodLibraryState.createCatalogFood(
          const FoodDraft(
            name: 'Edit Screen Test',
            groupId: null,
            unitType: FoodUnitType.grams,
            referenceAmount: 100,
            referenceLabel: 'g',
            protein: 31,
            carbs: 0,
            fiber: 0,
            fat: 4,
            sodium: null,
            notes: null,
            imagePath: null,
          ),
        );
        await foodLibraryState.loadCatalogFoods();
        final food = foodLibraryState.catalogFoods.firstWhere(
          (f) => f.name == 'Edit Screen Test',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: EditFoodScreen(
              food: food,
              foodLibraryState: foodLibraryState,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // AppBar title.
        expect(find.text('Edit Food'), findsOneWidget);
        // Image tile is rendered.
        expect(find.byKey(const Key('food_form_image_tile')), findsOneWidget);
        // Name field is pre-populated with the food's name.
        // (The TextField renders the controller's text — we look
        // for the field by its key and check the controller text.)
        final nameField = tester.widget<TextFormField>(
          find.byKey(const Key('food_form_name')),
        );
        expect(nameField.controller?.text, 'Edit Screen Test');
      },
    );

    testWidgets(
      'Catalog row on the Library tab shows a FoodThumbnail slot (S-006)',
      (WidgetTester tester) async {
        // Pre-fix: this test pumped AddFoodScreen with a food whose
        // `imagePath` pointed at a non-existent file, then asserted
        // only that the thumbnail slot was in the widget tree. The
        // image could not decode (the file did not exist), the
        // tier-1 `Image.file` errorBuilder fell through to the
        // placeholder, and the assertion passed — confirming only
        // that the code path was entered, not that the photo
        // rendered. The helper fix lets us test the bundled-photo
        // tier directly: render `FoodThumbnail` with a
        // `foodId` that resolves to a declared bundled asset,
        // pump it inside a `DefaultAssetBundle` so `Image.asset`
        // can read the manifest, and assert on what is actually
        // drawn.
        final fakeBundle = FakeAssetBundle({
          'assets/images/food_chicken_breast.webp':
              TestImageHelper.testWebp1x1Red,
        });

        await tester.pumpWidget(
          DefaultAssetBundle(
            bundle: fakeBundle,
            child: MaterialApp(
              home: Scaffold(
                body: Center(
                  child: SizedBox(
                    width: 40,
                    height: 40,
                    child: FoodThumbnail(
                      key: const Key('food_catalog_thumb_chicken_breast'),
                      // No user photo (imagePath null) → tier 1
                      // skipped, tier 2 (bundled) reached.
                      imagePath: null,
                      foodId: 'chicken_breast',
                      catalogId: 'chicken_breast',
                      // No caption — the catalog list row must
                      // not show the form's "Add photo" caption.
                      placeholderCaption: null,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // The slot is present.
        expect(
          find.byKey(const Key('food_catalog_thumb_chicken_breast')),
          findsOneWidget,
        );

        // The bundled photo must render with non-zero size — a
        // genuine image, not the placeholder.
        final imageFinder = find.descendant(
          of: find.byKey(const Key('food_catalog_thumb_chicken_breast')),
          matching: find.byType(Image),
        );
        expect(
          imageFinder,
          findsOneWidget,
          reason: 'bundled-photo Image must be in the slot tree',
        );
        final imageRenderBox = tester.renderObject<RenderBox>(imageFinder);
        expect(
          imageRenderBox.size.width,
          greaterThan(0),
          reason: 'bundled photo must render with non-zero width',
        );
        expect(
          imageRenderBox.size.height,
          greaterThan(0),
          reason: 'bundled photo must render with non-zero height',
        );

        // No icon-only placeholder visible — the photo is real,
        // not the fallback.
        expect(
          find.descendant(
            of: find.byKey(const Key('food_catalog_thumb_chicken_breast')),
            matching: find.byIcon(Icons.restaurant_outlined),
          ),
          findsNothing,
          reason:
              'icon-only fallback must NOT be visible when '
              'the bundled photo rendered',
        );

        // No "Add photo" caption — the catalog row must not
        // inherit the form's caption opt-in.
        expect(
          find.text('Add photo'),
          findsNothing,
          reason:
              'list-row thumbnail must not surface the '
              'form\'s caption',
        );
      },
    );

    testWidgets(
      'Library row tap adds the food; its pencil opens EditFoodScreen (S-001)',
      (WidgetTester tester) async {
        // Tall surface to provide room for the expanded catalog
        // (150 foods). The "Chicken breast, skinless" row is
        // scrolled into view before tapping.
        await tester.binding.setSurfaceSize(const Size(800, 1800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final repo = await _freshRepo();
        final foodLibraryState = FoodLibraryState(repo);
        final nutritionState = NutritionState(repo);
        // AddFoodScreen.initState loads catalog + foods but NOT
        // groups. The EditFoodScreen's FoodForm DropdownButton
        // needs the groups loaded so the catalog food's
        // groupId ("food-group-proteins") has a matching item.
        await foodLibraryState.loadFoodGroups();
        await foodLibraryState.loadCatalogFoods();
        await foodLibraryState.loadFoods();

        await tester.pumpWidget(
          MaterialApp(
            home: AddFoodScreen(
              foodLibraryState: foodLibraryState,
              nutritionState: nutritionState,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // The bundled catalog ships a "Chicken breast, skinless"
        // row. The list is lazily built, so scroll until the row is
        // constructed, then tap its name — the row tap is now the
        // add toggle, so the food is added and NO editor opens.
        await tester.scrollUntilVisible(
          find.text('Chicken breast, skinless'),
          200,
          scrollable: _verticalScrollable,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Chicken breast, skinless'));
        await tester.pumpAndSettle();

        // No editor opened; the food was added to the library.
        expect(find.text('Edit Food'), findsNothing);
        await foodLibraryState.loadFoods();
        expect(
          foodLibraryState.libraryIdFor('chicken_breast'),
          isNotNull,
          reason: 'row tap adds the food to the library',
        );

        // The pencil on the in-list row opens the Edit Food screen.
        await tester.scrollUntilVisible(
          find.byKey(const Key('edit_catalog_food_chicken_breast')),
          200,
          scrollable: _verticalScrollable,
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('edit_catalog_food_chicken_breast')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Edit Food'), findsOneWidget);
      },
    );

    // ── Navigation route alignment (Add Food) ─────────────────────
    //
    // The two Add Food sub-screens pushed from the host — the
    // new-food entry form (via the header "+" `New Food`) and
    // the legacy library edit shim (via a row tap on a
    // pre-D-2 custom in the Library list) — must route through
    // `OmniNavigator.push` so the `OmniRoute` `opaque = true` +
    // `OmniGradientBackground` wrapper applies. Raw
    // `MaterialPageRoute` pushes leave the outgoing and
    // incoming screens stacked during the slide (the
    // "two screens overlapping" frame).
    //
    // The two tests below drive the production code path and
    // capture the actual pushed `Route` via a `NavigatorObserver`
    // so the assertion is on the route object the production
    // code pushed — not on a test-only harness. The
    // `test/nutrition_test.dart` "fills the form, saves, and
    // the new food is rendered in the library" test exercises
    // the same production path but only asserts on the saved
    // food, not the route type, so it is non-coverage for this
    // alignment (see plan file S-N3).

    testWidgets(
      'header + New Food pushes the new-food form via OmniRoute (S-N1, S-9162)',
      (WidgetTester tester) async {
        // Tall surface so the full-screen form's bottom CTA is
        // reachable without scrolling.
        await tester.binding.setSurfaceSize(const Size(800, 1800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final repo = await _freshRepo();
        final foodLibraryState = FoodLibraryState(repo);
        final nutritionState = NutritionState(repo);
        await foodLibraryState.loadFoodGroups();
        await foodLibraryState.loadFoods();

        // Capture every route pushed from this MaterialApp so the
        // assertion targets the production route object, not a
        // test-only harness.
        final observer = _RouteTypeRecorder();

        await tester.pumpWidget(
          MaterialApp(
            navigatorObservers: [observer],
            home: AddFoodScreen(
              foodLibraryState: foodLibraryState,
              nutritionState: nutritionState,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // The Library tab is the default, so the header "+" is
        // New Food (plan 91, S-9162).

        // Tap the header "+". The production
        // code path is `_AddFoodScreenState._openNewFoodForm` which
        // must route through `OmniNavigator.push`.
        await tester.tap(find.byKey(const Key('new_food_button')));
        await tester.pumpAndSettle();

        // The new-food form is on the navigator.
        expect(find.text('New Food'), findsOneWidget);

        // The pushed route is the app's standard `OmniRoute`,
        // not a raw `MaterialPageRoute`. This is the
        // production-path assertion for S-N1.
        expect(
          observer.lastPushed,
          isA<OmniRoute<void>>(),
          reason:
              'New Food must route through OmniNavigator.push '
              'so the OmniRoute opaque + OmniGradientBackground '
              'wrapper applies (no overlap frame).',
        );
        expect(
          observer.lastPushed,
          isNot(isA<MaterialPageRoute<void>>()),
          reason:
              'raw MaterialPageRoute bypasses the OmniRoute '
              'wrapper and produces the overlap frame.',
        );
      },
    );

    testWidgets(
      'Legacy library-only custom food row tap pushes the legacy edit '
      'shim via OmniRoute (S-N2)',
      (WidgetTester tester) async {
        // Tall surface so the full-screen form is reachable
        // without scrolling.
        await tester.binding.setSurfaceSize(const Size(800, 1800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        const now = 1700000000000;
        final repo = await _freshRepo();
        // Seed a legacy (pre-D-2) library-only custom food
        // directly via the repository: `isCatalog = false`,
        // no matching catalog row, so the Library list
        // surfaces it and the row tap routes through the
        // legacy edit shim branch.
        await repo.createFoodGroup(
          const FoodGroup(
            id: 'g-legacy',
            name: 'Legacy',
            createdAtMs: now,
            updatedAtMs: now,
          ),
        );
        await repo.createFood(
          const Food(
            id: 'f-legacy-custom',
            name: 'Legacy Custom',
            unitType: FoodUnitType.grams,
            groupId: 'g-legacy',
            referenceAmount: 100,
            referenceLabel: 'g',
            protein: 10,
            carbs: 5,
            fat: 2,
            isCatalog: false,
            createdAtMs: now,
            updatedAtMs: now,
          ),
        );

        final foodLibraryState = FoodLibraryState(repo);
        final nutritionState = NutritionState(repo);
        await foodLibraryState.loadFoodGroups();
        await foodLibraryState.loadFoods();

        // Capture every route pushed from this MaterialApp so the
        // assertion targets the production route object, not a
        // test-only harness.
        final observer = _RouteTypeRecorder();

        await tester.pumpWidget(
          MaterialApp(
            navigatorObservers: [observer],
            home: AddFoodScreen(
              foodLibraryState: foodLibraryState,
              nutritionState: nutritionState,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // The Library list is lazy: bring the legacy row into
        // view via the search field.
        await tester.enterText(
          find.byKey(const Key('catalog_search_field')),
          'Legacy Custom',
        );
        await tester.pumpAndSettle();

        // The legacy row is rendered (no catalog twin — the
        // Library list's `catalogIdFor(f) == null` filter keeps
        // it on the legacy branch). The row title is scoped to
        // the list because the search field's EditableText
        // carries the same text.
        final legacyRow = find.descendant(
          of: find.byType(ListView),
          matching: find.text('Legacy Custom'),
        );
        expect(legacyRow, findsOneWidget);

        // Tap the row surface (not the trailing delete button).
        // The production code path is
        // `_UserFoodRowState._openEdit`'s `else` branch (legacy
        // shim), which must route through `OmniNavigator.push`.
        await tester.tap(legacyRow);
        await tester.pumpAndSettle();

        // The legacy edit shim is on the navigator (it reuses
        // the Edit Food app bar title).
        expect(find.text('Edit Food'), findsOneWidget);

        // The pushed route is the app's standard `OmniRoute`,
        // not a raw `MaterialPageRoute`. This is the
        // production-path assertion for S-N2.
        expect(
          observer.lastPushed,
          isA<OmniRoute<void>>(),
          reason:
              'the legacy edit shim push from the Library row '
              'tap must route through OmniNavigator.push so the '
              'OmniRoute opaque + OmniGradientBackground wrapper '
              'applies (no overlap frame).',
        );
        expect(
          observer.lastPushed,
          isNot(isA<MaterialPageRoute<void>>()),
          reason:
              'raw MaterialPageRoute bypasses the OmniRoute '
              'wrapper and produces the overlap frame.',
        );
      },
    );
  });
}
