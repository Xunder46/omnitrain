/// What the Wear rest screen says besides the clock: the effort just done, and
/// what comes next (plan 316; the Apple twin is `WatchRestLabels.swift`, plans
/// 51b, 79, 149 and 243).
///
/// A pure function over the session's ladder and entries, so a rule test needs
/// no screen: a slot is "done" when the efforts of its own kind reach its own
/// plan (the planned sets for a set, the planned efforts for a hold, interval
/// or round) or, with no plan, when anything is logged; Next goes on to the
/// following exercise in the list's own order, the last being followed by the
/// first, done or not.
library;

import '../session/watch_records.dart';
import 'watch_logging_state.dart';

/// The two lines the rest screen shows around the clock.
class WatchRestLabels {
  const WatchRestLabels({
    required this.now,
    required this.next,
    this.nextSlotId,
  });

  /// The exercise just done, with its set number when it is a set effort that
  /// has logged one: `Bench Press · Set 2 done`.
  final String now;

  /// What comes next: `Next set: Set 3 of 3` while Next stays on this
  /// exercise, `Next exercise: Back Squat · Set 1 of 2` when it moves, or the
  /// words that say nothing is planned.
  final String next;

  /// The slot the next line announces when it names an exercise (the id the
  /// menu's jump accepts); null for a set count, a period and the
  /// nothing-planned words.
  final String? nextSlotId;

  @override
  bool operator ==(Object other) =>
      other is WatchRestLabels &&
      other.now == now &&
      other.next == next &&
      other.nextSlotId == nextSlotId;

  @override
  int get hashCode => Object.hash(now, next, nextSlotId);

  @override
  String toString() => 'WatchRestLabels($now | $next | $nextSlotId)';
}

/// The rest screen's fixed words (the Apple wrist's, verbatim).
abstract final class WatchRestLabelCopy {
  static const String nextSetPrefix = 'Next set: ';
  static const String nextExercisePrefix = 'Next exercise: ';
  static const String nothingNext = 'Nothing planned next';
  static const String noExercise = 'No exercise';
}

/// One valid slot of the ladder, as the rule reads it.
class _RestLabelSlot {
  _RestLabelSlot({
    required this.name,
    required this.slotId,
    required this.kind,
    required this.sets,
    required this.holds,
    required this.timed,
    required this.rounds,
    required this.efforts,
    required this.planned,
    required this.plannedEfforts,
  });

  final String name;
  final String slotId;
  final String kind;
  final int sets;
  final int holds;
  final int timed;
  final int rounds;
  final int efforts;

  /// The set rows the phone planned, read only for a set slot (else 0).
  final int planned;

  /// The efforts of its own kind the phone planned, read only for a non-set
  /// slot (else 0), so the two plan keys never both apply.
  final int plannedEfforts;

  int get ownKindCount => switch (kind) {
    WatchEffortKind.drill => holds,
    WatchEffortKind.timed => timed,
    WatchEffortKind.round => rounds,
    _ => sets,
  };

  bool get isDone {
    if (plannedEfforts > 0) return ownKindCount >= plannedEfforts;
    return planned > 0 ? sets >= planned : efforts > 0;
  }

  /// The word the rest screen uses for the slot's own kind, null for a set.
  String? kindWord(String? roundNoun) => switch (kind) {
    WatchEffortKind.drill => 'Hold',
    WatchEffortKind.timed => 'Interval',
    WatchEffortKind.round => roundNoun ?? 'Round',
    _ => null,
  };

  /// `k of N` for the slot's next effort: N never falls below k, so an extra
  /// effort logged past the plan reads as its own last number.
  String get kOfN {
    final next = ownKindCount + 1;
    return '$next of ${plannedEfforts > next ? plannedEfforts : next}';
  }

  /// The slot as the next line names it: its name, and its next set or its
  /// next effort of its own kind when the phone planned either.
  String nextLabel(String? roundNoun) {
    final word = kindWord(roundNoun);
    if (plannedEfforts > 0 && word != null) return '$name · $word $kOfN';
    return planned > 0 ? '$name · Set ${sets + 1} of $planned' : name;
  }
}

/// The integer plan a slot carries under [key], or 0: anything but a whole
/// number of one or more is the key's absence.
int _wholePlan(Object? value) =>
    value is num && value == value.truncate() && value >= 1 ? value.toInt() : 0;

/// The two labels for a rest that follows an effort of [effortKind] on the
/// ladder's current slot. [nextRound] is the word-and-number of the next
/// period (`Period 2`) for a round effort with no plan, null otherwise.
/// [roundNoun] is the modality's singular word for a round, used for a planned
/// round's count.
WatchRestLabels deriveRestLabels({
  required List<Map<String, Object?>> sessionExercises,
  required List<WatchObservationRecord> entries,
  required int currentIndex,
  required String effortKind,
  String? nextRound,
  String? roundNoun,
}) {
  final clamped = sessionExercises.isEmpty
      ? 0
      : currentIndex.clamp(0, sessionExercises.length - 1);
  final slots = <_RestLabelSlot>[];
  int? position;

  for (var index = 0; index < sessionExercises.length; index++) {
    final slot = sessionExercises[index];
    final exerciseId = slot['exerciseId'];
    final name = slot['name'];
    if (exerciseId is! String || name is! String) continue;
    final slotId = (slot['sessionExerciseId'] as String?) ?? 'sx-$exerciseId';
    final kind = WatchEffortKind.ofSlot(slot);
    final mine = [
      for (final entry in entries)
        if (entry.payload['sessionExerciseId'] == slotId) entry,
    ];
    int count(String kindName) =>
        mine.where((entry) => entry.kind == kindName).length;
    if (index == clamped) position = slots.length;
    final plannedSets = slot['plannedSets'];
    slots.add(
      _RestLabelSlot(
        name: name,
        slotId: slotId,
        kind: kind,
        sets: count(WatchObservationKind.set),
        holds: count(WatchObservationKind.hold),
        timed: count(WatchObservationKind.timed),
        rounds: count(WatchObservationKind.round),
        efforts: mine
            .where((entry) => WatchObservationKind.efforts.contains(entry.kind))
            .length,
        planned: kind == WatchEffortKind.set && plannedSets is List
            ? plannedSets.length
            : 0,
        plannedEfforts: kind == WatchEffortKind.set
            ? 0
            : _wholePlan(slot['plannedEfforts']),
      ),
    );
  }

  final here = position;
  if (here == null) {
    return const WatchRestLabels(
      now: WatchRestLabelCopy.noExercise,
      next: WatchRestLabelCopy.nothingNext,
    );
  }
  final me = slots[here];
  const stay = WatchRestLabelCopy.nextSetPrefix;
  const move = WatchRestLabelCopy.nextExercisePrefix;

  final now = effortKind == WatchEffortKind.set && me.sets > 0
      ? '${me.name} · Set ${me.sets} done'
      : me.name;

  if (me.plannedEfforts > 0) {
    // A planned non-set slot stays until its own kind's count reaches its
    // plan, whatever period the caller offered.
    final word = me.kindWord(roundNoun);
    if (me.ownKindCount < me.plannedEfforts && word != null) {
      return WatchRestLabels(now: now, next: '$stay$word ${me.kOfN}');
    }
  } else if (effortKind == WatchEffortKind.set) {
    if (me.planned == 0) {
      return WatchRestLabels(now: now, next: '${stay}Set ${me.sets + 1}');
    }
    if (me.sets < me.planned) {
      return WatchRestLabels(
        now: now,
        next: '${stay}Set ${me.sets + 1} of ${me.planned}',
      );
    }
  } else if (effortKind == WatchEffortKind.round && nextRound != null) {
    return WatchRestLabels(now: now, next: '$stay$nextRound');
  }

  // Next goes on to the following exercise in the list's own order (the last
  // is followed by the first), done or not; a one-exercise ladder has nowhere
  // to go. An exercise short of its plan keeps its count in the line; a done
  // one is named by its name alone.
  if (slots.length > 1) {
    final following = slots[(here + 1) % slots.length];
    final line = following.isDone
        ? following.name
        : following.nextLabel(roundNoun);
    return WatchRestLabels(
      now: now,
      next: '$move$line',
      nextSlotId: following.slotId,
    );
  }
  return WatchRestLabels(now: now, next: WatchRestLabelCopy.nothingNext);
}
