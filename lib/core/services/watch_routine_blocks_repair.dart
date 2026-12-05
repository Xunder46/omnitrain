import '../../data/models/models.dart';
import '../../data/repositories/workout_repository.dart';
import 'watch_routine_blocks.dart';

/// ONE-OFF (plan 347) — retire after launch.
///
/// Gives the routine's blocks to routine sessions the watch brought to the
/// phone before plan 346: a session with `intent == 'routine'`, a routine that
/// still exists and no block at all. The wrist's slot id of each effort is read
/// back from the effort's stored id (the adoption bridge stores the slot id
/// itself; the importer stores `effort-\<sessionId\>-\<slotId\>-\<exerciseId\>-
/// \<effortKind\>`), then [WatchRoutineBlocks.apply] builds the blocks exactly as
/// it does for a new session. A phone-made effort id matches neither form and
/// stays loose; a session that already has a block is never touched, so a
/// second run changes nothing.
///
/// Runs as data-migration step 22 (`repairWatchRoutineBlocks`). A throw
/// propagates so `DataMigrationService` does not advance `data_version` and
/// the next launch re-runs the step.
///
/// Retirement procedure: replace the step's `run` body with a no-op keeping
/// its version and name, delete this service and its test file, and update
/// `docs/db_integration.md`; never renumber or remove a version.
class WatchRoutineBlocksRepair {
  WatchRoutineBlocksRepair(this._repository);

  final WorkoutRepository _repository;

  Future<void> run() async {
    for (final session in await _repository.getAllSessions()) {
      if (session.intent != 'routine') continue;
      final templateId = session.routineTemplateId;
      if (templateId == null || templateId.isEmpty) continue;
      if ((await _repository.getSessionBlocks(session.id)).isNotEmpty) continue;

      final held = <SegmentEffort>[];
      for (final segment in await _repository.getSessionSegments(session.id)) {
        held.addAll(await _repository.getSegmentEfforts(segment.id));
      }
      final efforts = <WatchSlotEffort>[];
      for (final effort in held) {
        final slotId = slotIdOf(session.id, effort);
        if (slotId == null) continue;
        efforts.add(WatchSlotEffort(effortId: effort.id, slotId: slotId));
      }
      await WatchRoutineBlocks(_repository).apply(
        sessionId: session.id,
        templateId: templateId,
        efforts: efforts,
        atMs: session.startedAtMs,
      );
    }
  }

  /// The wrist slot id [effort] was written for, or null when its id is
  /// neither the bridge's form (the slot id itself) nor the importer's.
  static String? slotIdOf(String sessionId, SegmentEffort effort) {
    final id = effort.id;
    if (id.startsWith('sx-')) return id;
    final prefix = 'effort-$sessionId-';
    final suffix = '-${effort.exerciseId}-${effort.effortKind}';
    if (!id.startsWith(prefix) || !id.endsWith(suffix)) return null;
    if (id.length <= prefix.length + suffix.length) return null;
    return id.substring(prefix.length, id.length - suffix.length);
  }
}
