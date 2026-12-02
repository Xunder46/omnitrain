import '../../data/models/models.dart';
import '../../data/repositories/workout_repository.dart';
import '../constants/bundled_food_ids.dart';

/// ONE-OFF (plan 354) — retire after launch.
///
/// Gives a food of the user's own a catalog original again when it lost it.
/// A food the user created is a catalog row plus a personal-library copy
/// that points at it by `catalogId`. A backup made before plan 354 carried
/// only the copies, so on the device that restored it the copy has no
/// original: the Library tab lists it as an old-style row with a trash icon
/// and nothing else. Old library-only customs (no `catalogId`, no catalog
/// twin) look the same.
///
/// Rule — every active library food (`getFoods()`, `isCatalog == false`)
/// that has no original is promoted: a catalog row with the same values is
/// created (`createCatalogFood`) and the copy's `catalogId` is set to it.
/// A copy has no original when none of these holds:
///   * its `catalogId` names a catalog row that exists;
///   * its `catalogId` is a shipped id (`bundledCatalogFoodIds`) — a
///     shipped food this build does not carry stays as it is;
///   * a catalog row has the same name, unit, reference and macros (the
///     identity rule `FoodLibraryState.catalogIdFor` falls back to), which
///     the Library already shows as one row.
/// The new original keeps the copy's `catalogId` as its id when it has one
/// (so a later restore of a backup that does carry the original lands on
/// the same row), else gets a generated id; it takes the copy's name, unit,
/// reference, macros, calories, category, notes and photo, and has no
/// remembered amount.
///
/// Writes are awaited with no try/catch: a throw propagates so
/// `DataMigrationService` does not advance `data_version` and the next
/// launch re-runs the step. After one run no copy matches the rule, so a
/// second run writes nothing — idempotent and resumable. A device whose
/// copies all have originals (a fresh install, or foods created on this
/// device) is a no-op.
///
/// Runs as data-migration step 23 (`promoteOrphanFoodCopies`).
///
/// Retirement procedure: replace the step's `run` body with a no-op keeping
/// its version and name, delete this service and its test file, and update
/// `docs/db_integration.md` and `docs/constants_reference.md`; never
/// renumber or remove a version.
class OrphanFoodCopiesPromotion {
  OrphanFoodCopiesPromotion(this._repository);

  final WorkoutRepository _repository;

  Future<void> run() async {
    final catalog = await _repository.getCatalogFoods(includeArchived: true);
    final catalogIds = {for (final food in catalog) food.id};
    final live = catalog.where((food) => !food.isArchived).toList();

    for (final copy in await _repository.getFoods()) {
      if (copy.isCatalog || copy.isArchived) continue;

      final linked = copy.catalogId;
      if (linked != null &&
          (catalogIds.contains(linked) ||
              bundledCatalogFoodIds.contains(linked))) {
        continue;
      }
      if (live.any((original) => _sameFood(original, copy))) continue;

      final now = DateTime.now().millisecondsSinceEpoch;
      final originalId = await _repository.createCatalogFood(
        Food(
          id: linked ?? '',
          name: copy.name,
          groupId: copy.groupId,
          unitType: copy.unitType,
          referenceAmount: copy.referenceAmount,
          referenceLabel: copy.referenceLabel,
          isCatalog: true,
          protein: copy.protein,
          carbs: copy.carbs,
          fiber: copy.fiber,
          fat: copy.fat,
          sodium: copy.sodium,
          caloriesOverride: copy.caloriesOverride,
          notes: copy.notes,
          imagePath: copy.imagePath,
          createdAtMs: copy.createdAtMs,
          updatedAtMs: now,
        ),
      );
      catalogIds.add(originalId);
      await _repository.updateFood(
        copy.copyWith(catalogId: originalId, updatedAtMs: now),
      );
    }
  }

  /// The identity rule of `FoodLibraryState.catalogIdFor`'s fallback.
  static bool _sameFood(Food a, Food b) =>
      a.unitType == b.unitType &&
      a.referenceAmount == b.referenceAmount &&
      a.referenceLabel == b.referenceLabel &&
      a.protein == b.protein &&
      a.carbs == b.carbs &&
      a.fat == b.fat &&
      a.fiber == b.fiber &&
      a.sodium == b.sodium &&
      a.name.toLowerCase() == b.name.toLowerCase();
}
