/// Gives a session the watch brought to the phone the routine's blocks (plan 346).
///
/// The phone's own routine start builds one block per routine block
/// (`SessionCore.populateSessionFromManifest`). A session the phone creates
/// from a wrist run (an import, or the adoption of a live snapshot) is tagged
/// as the routine but was written with its efforts loose; this builds the same
/// blocks over those efforts. Idempotent: a session that already has any block
/// is left exactly as it is.
library;

import '../../data/models/models.dart';
import '../../data/repositories/workout_repository.dart';
import 'watch_routine_matcher.dart';

/// One effort of the session and the wrist slot id it was written for.
class WatchSlotEffort {
  const WatchSlotEffort({required this.effortId, required this.slotId});

  /// The id of the phone's effort row.
  final String effortId;

  /// The wrist's slot id (`sx-<routine effort id>` plus an optional `~token`).
  final String slotId;
}

class WatchRoutineBlocks {
  WatchRoutineBlocks(this._repository);

  final WorkoutRepository _repository;

  /// Builds the blocks of [templateId] over [efforts] for [sessionId]; returns
  /// how many it made. One block per routine segment that has at least one of
  /// the efforts, named as the segment (or `Block n`, n counting the blocks
  /// made), in the routine's order, each effort in the routine's effort order.
  /// An effort no routine effort claims stays loose, placed after the blocks.
  Future<int> apply({
    required String sessionId,
    required String templateId,
    required List<WatchSlotEffort> efforts,
    required int atMs,
  }) async {
    if (efforts.isEmpty) return 0;
    if ((await _repository.getSessionBlocks(sessionId)).isNotEmpty) return 0;

    final byRoutineEffort = <String, List<String>>{};
    for (final effort in efforts) {
      final routineEffortId = WatchRoutineMatcher.effortIdOf(effort.slotId);
      if (routineEffortId == null) continue;
      (byRoutineEffort[routineEffortId] ??= <String>[]).add(effort.effortId);
    }
    if (byRoutineEffort.isEmpty) return 0;

    // Both stores return a routine's segments and efforts in the routine's order.
    final segments = await _repository.getTemplateSegments(templateId);
    var made = 0;
    for (final segment in segments) {
      final routineEfforts = await _repository.getTemplateEfforts(segment.id);
      final members = <String>[
        for (final routineEffort in routineEfforts)
          ...?byRoutineEffort[routineEffort.id],
      ];
      if (members.isEmpty) continue;
      made += 1;
      final blockId = 'block-$sessionId-$made';
      await _repository.createSessionBlock(
        SessionBlock(
          id: blockId,
          sessionId: sessionId,
          name: segment.name ?? 'Block $made',
          orderIndex: made - 1,
          topLevelOrderIndex: made - 1,
          createdAtMs: atMs,
          updatedAtMs: atMs,
        ),
      );
      for (final effortId in members) {
        await _repository.assignEffortToBlock(effortId, blockId);
      }
    }
    if (made == 0) return 0;

    // What no routine effort claimed stays loose, after the blocks.
    final loose = <SegmentEffort>[];
    for (final segment in await _repository.getSessionSegments(sessionId)) {
      for (final effort in await _repository.getSegmentEfforts(segment.id)) {
        if (effort.blockId == null) loose.add(effort);
      }
    }
    loose.sort(
      (a, b) => (a.topLevelOrderIndex ?? a.orderIndex).compareTo(
        b.topLevelOrderIndex ?? b.orderIndex,
      ),
    );
    for (var i = 0; i < loose.length; i++) {
      final place = made + i;
      final effort = loose[i];
      if (effort.topLevelOrderIndex == place && effort.orderIndex == place) {
        continue;
      }
      await _repository.updateEffort(
        SegmentEffort.fromMap({
          ...effort.toMap(),
          'order_index': place,
          'top_level_order_index': place,
        }),
      );
    }
    return made;
  }
}
