/// The exercise picker for a modality start, a free plan's first exercise and
/// the menu's Add Exercise: the phone's whole list, A to Z (plan 312b), with
/// the exercises of the synced routines and the ones used recently in it. When
/// the button or the workout has a modality the list is two groups,
/// `Recommended` then `Other`, each A to Z, and one plain run when either
/// group is empty (plan 315).
///
/// Plan: `docs/plans/2026-07-13-08-b-watch-session-start-paths-plan.md`,
/// S-002 and S-005. When the phone is reachable, the screen says where a search
/// lives and waits for the push. Under 260 dp (a small round watch) the rows are
/// compact and the whole screen is one scrolling list, the hint last (plan
/// 312b, the Start screen's rule from plan 296).
library;

import 'package:flutter/material.dart';

import '../logging/watch_menu_state.dart';
import '../session/watch_records.dart';
import '../widgets/watch_controls.dart';
import 'watch_exercise_groups.dart';
import 'watch_routine_catalog.dart';
import 'watch_session_start_paths.dart';
import 'watch_start_screen.dart';

/// The Start picker lists the workout's own exercises first when there are
/// some.
class WatchExercisePickerScreen extends StatefulWidget {
  const WatchExercisePickerScreen({
    super.key,
    required this.paths,
    this.onExerciseAdded,
    this.keepPosition = false,
    this.startModality,
  });

  final WatchSessionStartPaths paths;

  /// Handed the session once the added exercise is the one to log. Left null,
  /// the exercise is still added.
  final void Function(WatchSessionRecord session)? onExerciseAdded;

  /// Plan 281 D-28108: when true a pick is appended at the END of the session
  /// and the user stays on the exercise they were on (the Wear menu's Add
  /// Exercise). The default keeps the start screen's behaviour: the session
  /// follows the pick.
  final bool keepPosition;

  /// Plan 314 D-31409: the modality a grid tap remembered. A pick with it set
  /// STARTS the session, carrying that modality, instead of adding to one.
  final String? startModality;

  @override
  State<WatchExercisePickerScreen> createState() =>
      _WatchExercisePickerScreenState();
}

class _WatchExercisePickerScreenState extends State<WatchExercisePickerScreen> {
  /// A second tap inside the same frame must not add a second exercise
  /// (plan 281 S-28134): the list is on its way out once a pick lands.
  bool _adding = false;

  @override
  Widget build(BuildContext context) {
    // The Start picker shows the workout's own ladder first and the list minus
    // what the ladder holds (plan 340 D-34008); the menu's Add list
    // (`keepPosition`) offers the whole list so a superset can be built.
    final leading = widget.keepPosition
        ? const <({String slotId, WatchCatalogExercise exercise})>[]
        : widget.paths.inSessionRows;
    final exercises = widget.keepPosition
        ? widget.paths.addableExercises
        : widget.paths.availablePickerExercises;
    final nothing = leading.isEmpty && exercises.isEmpty;
    final groups = deriveExerciseGroups(
      exercises,
      modality: widget.paths.listModality,
    );

    // A back gesture while a pick is being stored would race the Start
    // screen's cancel of an empty session and leave a pick that nobody was told
    // about (plan 314 review): the list stays until the pick has landed.
    return PopScope(
      canPop: !_adding,
      child: Scaffold(
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: WatchStartScreen.surfaceInset,
              vertical: WatchStartScreen.surfaceInsetCompact,
            ),
            child: WatchLayout.isCompact(context) && !nothing
                ? _compactList(context, leading, groups)
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: nothing
                            ? _nothingToOffer(context)
                            : _exerciseList(context, leading, groups),
                      ),
                      if (widget.paths.phoneReachable) ...[
                        const SizedBox(height: WatchStartScreen.rowGap),
                        const SearchOnPhoneHint(),
                      ],
                    ],
                  ),
          ),
        ),
      ),
    );
  }

  /// Offline with nothing synced yet: the one thing that helps is the phone.
  /// The list the menu opens (`keepPosition` is true only there) says to sync,
  /// as Apple's Add list does; the Start picker says to search on the phone
  /// (plan 340, D-34007).
  Widget _nothingToOffer(BuildContext context) {
    return Center(
      child: Text(
        widget.keepPosition
            ? WatchMenuCopy.addExerciseEmpty
            : 'No exercises yet. Search on the phone and send one over.',
        style: Theme.of(context).textTheme.bodySmall,
        textAlign: TextAlign.center,
      ),
    );
  }

  /// The rows: the workout's own exercises first, prominent (a tap moves to
  /// the slot), then one header item before each titled group (plan 315
  /// D-31505).
  List<Widget> _items(
    BuildContext context,
    List<({String slotId, WatchCatalogExercise exercise})> leading,
    List<WatchExerciseGroup> groups, {
    required bool compact,
  }) => [
    for (final row in leading)
      WatchPrimaryButton(
        label: row.exercise.name,
        compact: compact,
        onPressed: () => _select(context, row.slotId),
      ),
    for (final group in groups) ...[
      if (group.title != null) _GroupHeader(group.title!),
      for (final exercise in group.exercises)
        WatchUtilityButton(
          label: exercise.name,
          compact: compact,
          onPressed: () => _add(context, exercise),
        ),
    ],
  ];

  Widget _exerciseList(
    BuildContext context,
    List<({String slotId, WatchCatalogExercise exercise})> leading,
    List<WatchExerciseGroup> groups,
  ) {
    final items = _items(context, leading, groups, compact: false);
    return ListView.separated(
      itemCount: items.length,
      separatorBuilder: (context, index) =>
          const SizedBox(height: WatchStartScreen.rowGap),
      itemBuilder: (context, index) => items[index],
    );
  }

  /// Under [WatchLayout.compactBelow] the pinned hint left the list almost no
  /// height (plan 312b): one scrolling list at the compact row height, the hint
  /// last, with room above the first row and below the last for the round
  /// bezel (the Start screen's rule, plan 296).
  Widget _compactList(
    BuildContext context,
    List<({String slotId, WatchCatalogExercise exercise})> leading,
    List<WatchExerciseGroup> groups,
  ) {
    final items = <Widget>[
      ..._items(context, leading, groups, compact: true),
      if (widget.paths.phoneReachable) const SearchOnPhoneHint(),
    ];
    return ListView.separated(
      padding: const EdgeInsets.symmetric(
        vertical: WatchStartScreen.compactEdgeInset,
      ),
      itemCount: items.length,
      separatorBuilder: (context, index) =>
          const SizedBox(height: WatchStartScreen.rowGap),
      itemBuilder: (context, index) => items[index],
    );
  }

  /// Picking an exercise *is* the request: the list dismisses itself and hands
  /// the session over, so the user lands on the logging surface. Adding another
  /// later is the same flow again — the wrist never makes a pick feel like a
  /// half-finished form.
  Future<void> _add(BuildContext context, WatchCatalogExercise exercise) async {
    if (_adding) return;
    setState(() => _adding = true);
    final WatchSessionRecord session;
    try {
      session = widget.startModality != null
          ? await widget.paths.startModalityWorkout(
              widget.startModality!,
              exercise,
            )
          : widget.keepPosition
          ? await widget.paths.addExerciseToEnd(exercise)
          : await widget.paths.addExerciseToSession(exercise);
    } on Object {
      if (mounted) setState(() => _adding = false);
      rethrow;
    }
    if (!context.mounted) return;
    Navigator.of(context).pop();
    widget.onExerciseAdded?.call(session);
  }

  /// A tap on one of the workout's own rows moves the workout to that slot and
  /// hands the session back, exactly as a pick does, but adds nothing. A slot
  /// that is gone by the time the tap lands changes nothing and keeps the list.
  Future<void> _select(BuildContext context, String slotId) async {
    if (_adding) return;
    setState(() => _adding = true);
    final WatchSessionRecord? session;
    try {
      session = await widget.paths.selectExercise(slotId);
    } on Object {
      if (mounted) setState(() => _adding = false);
      rethrow;
    }
    if (session == null) {
      if (mounted) setState(() => _adding = false);
      return;
    }
    if (!context.mounted) return;
    Navigator.of(context).pop();
    widget.onExerciseAdded?.call(session);
  }
}

/// A group's title: a centred small heading over its rows, spoken as a
/// header (the planned picker's title style, plan 315 D-31505).
class _GroupHeader extends StatelessWidget {
  const _GroupHeader(this.title);

  final String title;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: Text(
      title,
      style: Theme.of(context).textTheme.titleSmall,
      textAlign: TextAlign.center,
    ),
  );
}
