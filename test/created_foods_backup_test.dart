// Plan 354 — the foods the user created survive a backup, and a food whose
// original was lost by an older backup gets it back.
//
// S-35401 export carries created foods only        S-35405 orphan copy with a catalogId
// S-35402 import restores original + copy          S-35406 legacy copy, no catalogId
// S-35403 older export leaves created foods alone  S-35407 copies that keep as they are
// S-35404 a shipped id in the snapshot is skipped  S-35408 second run writes nothing
// S-35409 Library tab: imported food has Add/edit/check, not just a trash icon

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/core/constants/bundled_food_ids.dart';
import 'package:omnitrain/core/models/food_draft.dart';
import 'package:omnitrain/core/services/orphan_food_copies_promotion.dart';
import 'package:omnitrain/data/models/backup_snapshot.dart';
import 'package:omnitrain/data/models/models.dart';
import 'package:omnitrain/data/repositories/mock_workout_repository.dart';
import 'package:omnitrain/data/repositories/workout_repository.dart';
import 'package:omnitrain/features/nutrition/add_food_screen.dart';
import 'package:omnitrain/state/food_library_state.dart';
import 'package:omnitrain/state/nutrition_state.dart';

import 'helpers/repository_harness.dart';

FoodDraft _draft(String name) => FoodDraft(
  name: name,
  groupId: null,
  unitType: FoodUnitType.grams,
  referenceAmount: 50,
  referenceLabel: 'g',
  protein: 5,
  carbs: 6,
  fiber: 1,
  fat: 7,
  sodium: 2,
  notes: null,
  imagePath: null,
);

Future<FoodLibraryState> _loaded(WorkoutRepository repo) async {
  final state = FoodLibraryState(repo);
  await state.loadFoodGroups();
  await state.loadFoods();
  await state.loadCatalogFoods();
  return state;
}

/// A created food on [repo]: its catalog original and its library copy.
Future<({String originalId, String copyId})> _createFood(
  WorkoutRepository repo,
  String name,
) async {
  final state = await _loaded(repo);
  final originalId = await state.createCatalogFood(_draft(name));
  final copyId = await state.addCatalogFoodToLibrary(originalId);
  return (originalId: originalId, copyId: copyId);
}

/// The snapshot a build from before plan 354 wrote: no created foods.
BackupSnapshot _withoutCreatedFoods(BackupSnapshot s) => BackupSnapshot(
  collections: {
    for (final e in s.collections.entries)
      if (e.key != createdFoodsCollection) e.key: e.value,
  },
  lists: s.lists,
  meta: s.meta,
  dataVersion: s.dataVersion,
  catalogVersion: s.catalogVersion,
);

void main() {
  for (final factory in harnessFactories) {
    final storeName = factory().name;

    group('Created foods in a backup ($storeName)', () {
      late RepositoryHarness source;
      late RepositoryHarness target;

      setUp(() {
        source = factory();
        target = factory();
      });

      tearDown(() async {
        await source.close();
        await target.close();
      });

      test('S-35401 the export carries created foods and no shipped food', () async {
        final repo = await source.open();
        final ids = await _createFood(repo, 'Zed Bar');

        final snapshot = await repo.exportSnapshot();
        final created = snapshot.collections[createdFoodsCollection]!;

        expect(created.keys, [ids.originalId]);
        expect(
          created.keys.any(bundledCatalogFoodIds.contains),
          isFalse,
        );
        expect(snapshot.collections['foods']!.keys, contains(ids.copyId));
      });

      test('S-35402 an import restores the original beside its copy', () async {
        final repo = await source.open();
        final ids = await _createFood(repo, 'Zed Bar');
        final snapshot = await repo.exportSnapshot();
        await source.close();

        final fresh = await target.open();
        await fresh.importSnapshot(snapshot);

        final original = await fresh.getCatalogFoodById(ids.originalId);
        expect(original, isNotNull);
        expect(original!.isCatalog, isTrue);
        expect(original.name, 'Zed Bar');
        // The shipped catalog is untouched.
        expect(await fresh.getCatalogFoodById('chicken_breast'), isNotNull);

        final state = await _loaded(fresh);
        final copy = state.foods.singleWhere((f) => f.name == 'Zed Bar');
        expect(state.catalogIdFor(copy), ids.originalId);
        expect(state.isBundledCatalogFood(ids.originalId), isFalse);
      });

      test('S-35403 an older export leaves the device\'s created foods', () async {
        final repo = await source.open();
        await _createFood(repo, 'Iphone Bar');
        final old = _withoutCreatedFoods(await repo.exportSnapshot());
        await source.close();

        final fresh = await target.open();
        final own = await _createFood(fresh, 'Android Bar');
        await fresh.importSnapshot(old);

        expect(await fresh.getCatalogFoodById(own.originalId), isNotNull);
      });

      test('S-35404 a shipped id in the snapshot never overwrites a shipped row',
          () async {
        final fresh = await target.open();
        final before = (await fresh.getCatalogFoodById('chicken_breast'))!;
        final base = await fresh.exportSnapshot();
        final hostile = BackupSnapshot(
          collections: {
            ...base.collections,
            createdFoodsCollection: {
              'chicken_breast': before.copyWith(name: 'Hacked').toMap(),
            },
          },
          lists: base.lists,
          meta: base.meta,
          dataVersion: base.dataVersion,
          catalogVersion: base.catalogVersion,
        );

        await fresh.importSnapshot(hostile);

        expect((await fresh.getCatalogFoodById('chicken_breast'))!.name,
            before.name);
      });
    });

    group('Orphan food copies promotion ($storeName)', () {
      late RepositoryHarness harness;

      setUp(() => harness = factory());
      tearDown(() => harness.close());

      Future<String> addCopy(
        WorkoutRepository repo,
        String name, {
        String? catalogId,
        double protein = 5,
      }) async {
        final id = 'copy-$name';
        await repo.createFood(
          Food(
            id: id,
            name: name,
            unitType: FoodUnitType.grams,
            referenceAmount: 50,
            referenceLabel: 'g',
            catalogId: catalogId,
            protein: protein,
            carbs: 6,
            fiber: 1,
            fat: 7,
            sodium: 2,
            createdAtMs: 1,
            updatedAtMs: 1,
          ),
        );
        return id;
      }

      test('S-35405 a copy whose original is missing gets one under its id',
          () async {
        final repo = await harness.open();
        final id = await addCopy(repo, 'Zed Bar', catalogId: 'food-lost-1');

        await OrphanFoodCopiesPromotion(repo).run();

        final original = await repo.getCatalogFoodById('food-lost-1');
        expect(original, isNotNull);
        expect(original!.isCatalog, isTrue);
        expect(original.name, 'Zed Bar');
        expect(original.protein, 5);
        final state = await _loaded(repo);
        final copy = state.foods.singleWhere((f) => f.id == id);
        expect(copy.catalogId, 'food-lost-1');
        expect(state.catalogIdFor(copy), 'food-lost-1');
        expect(state.isBundledCatalogFood('food-lost-1'), isFalse);
      });

      test('S-35406 a library-only copy with no catalogId gets a new original',
          () async {
        final repo = await harness.open();
        final id = await addCopy(repo, 'Old Stew');

        await OrphanFoodCopiesPromotion(repo).run();

        final state = await _loaded(repo);
        final copy = state.foods.singleWhere((f) => f.id == id);
        expect(copy.catalogId, isNotNull);
        final original = await repo.getCatalogFoodById(copy.catalogId!);
        expect(original, isNotNull);
        expect(original!.name, 'Old Stew');
        expect(original.isCatalog, isTrue);
      });

      test('S-35407 copies that already have an original keep as they are',
          () async {
        final repo = await harness.open();
        final catalogBefore = (await repo.getCatalogFoods(
          includeArchived: true,
        )).length;
        final mine = await _createFood(repo, 'Mine'); // live original
        // A copy of a shipped food (its catalogId is a shipped id).
        final shipped = await addCopy(
          repo,
          'Chicken copy',
          catalogId: 'chicken_breast',
        );
        // A copy with a shipped id this build does not carry.
        final unknownShipped = await addCopy(
          repo,
          'Future food',
          catalogId: bundledCatalogFoodIds.first,
          protein: 9,
        );
        final foodsBefore = {
          for (final f in await repo.getFoods()) f.id: f.toMap(),
        };

        await OrphanFoodCopiesPromotion(repo).run();

        expect((await repo.getCatalogFoods(includeArchived: true)).length,
            catalogBefore + 1, // only `Mine`'s own original
            reason: 'nothing was added');
        for (final f in await repo.getFoods()) {
          expect(f.toMap(), foodsBefore[f.id], reason: f.name);
        }
        expect({mine.copyId, shipped, unknownShipped}.length, 3);
      });

      test('S-35408 a second run writes nothing', () async {
        final repo = await harness.open();
        await addCopy(repo, 'Zed Bar', catalogId: 'food-lost-1');
        await addCopy(repo, 'Old Stew');
        await OrphanFoodCopiesPromotion(repo).run();
        final catalog = {
          for (final f in await repo.getCatalogFoods(includeArchived: true))
            f.id: f.toMap(),
        };
        final foods = {for (final f in await repo.getFoods()) f.id: f.toMap()};

        await OrphanFoodCopiesPromotion(repo).run();

        expect({
          for (final f in await repo.getCatalogFoods(includeArchived: true))
            f.id: f.toMap(),
        }, catalog);
        expect({for (final f in await repo.getFoods()) f.id: f.toMap()}, foods);
      });
    });
  }

  testWidgets(
    'S-35409 an imported created food shows Add, edit and check in the Library',
    (tester) async {
      final a = MockWorkoutRepository();
      await a.initialize();
      final ids = await _createFood(a, 'Zed Bar');
      // What an older build exported: the copy without its original.
      final old = _withoutCreatedFoods(await a.exportSnapshot());

      final b = MockWorkoutRepository();
      await b.initialize();
      await b.importSnapshot(old);
      // The one-off step runs at the next launch.
      await OrphanFoodCopiesPromotion(b).run();

      final state = await _loaded(b);
      final nutrition = NutritionState(b);
      await nutrition.loadConsumedToday();
      await nutrition.loadNutritionTarget();
      await tester.pumpWidget(
        MaterialApp(
          home: AddFoodScreen(
            foodLibraryState: state,
            nutritionState: nutrition,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('catalog_search_field')),
        'Zed Bar',
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(Key('delete_user_food_${ids.copyId}')),
        findsNothing,
        reason: 'not the trash-only row any more',
      );
      final original = state.foods.singleWhere((f) => f.name == 'Zed Bar');
      expect(state.catalogIdFor(original), isNotNull);
      expect(
        find.byKey(Key('edit_catalog_food_${original.catalogId}')),
        findsOneWidget,
      );
      expect(
        find.byKey(Key('remove_catalog_food_${original.catalogId}')),
        findsOneWidget,
      );
    },
  );
}
