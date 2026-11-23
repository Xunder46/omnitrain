/// The groups an exercise list is read in, for the wrist's exercise picker
/// (plan 315): a plain list is one run, and a modality splits it into the
/// exercises the phone recommends for that modality and the rest.
library;

import 'watch_routine_catalog.dart';

/// One group of the picker's list. The [title] is shown only when the list has
/// two groups; the concatenation of a list's groups is that list.
class WatchExerciseGroup {
  const WatchExerciseGroup({this.title, required this.exercises});

  final String? title;
  final List<WatchCatalogExercise> exercises;
}

/// The phone picker's own words, `lib/features/exercise/exercise_picker_screen.dart`.
abstract final class WatchExerciseCopy {
  static const String recommendedGroupTitle = 'Recommended';
  static const String otherGroupTitle = 'Other';
}

/// Pure and in order, a stable partition, nothing dropped, repeated or
/// reordered; unknown keys are kept and never match; titled only when both
/// groups are non-empty.
List<WatchExerciseGroup> deriveExerciseGroups(
  List<WatchCatalogExercise> exercises, {
  String? modality,
}) {
  if (exercises.isEmpty) return const [];
  if (modality == null) {
    return [WatchExerciseGroup(exercises: exercises)];
  }
  final recommended = [
    for (final exercise in exercises)
      if (exercise.recommendedFor.contains(modality)) exercise,
  ];
  final others = [
    for (final exercise in exercises)
      if (!exercise.recommendedFor.contains(modality)) exercise,
  ];
  if (recommended.isEmpty || others.isEmpty) {
    return [WatchExerciseGroup(exercises: exercises)];
  }
  return [
    WatchExerciseGroup(
      title: WatchExerciseCopy.recommendedGroupTitle,
      exercises: recommended,
    ),
    WatchExerciseGroup(
      title: WatchExerciseCopy.otherGroupTitle,
      exercises: others,
    ),
  ];
}
