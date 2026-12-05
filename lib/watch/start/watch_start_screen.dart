/// Where a session begins on the wrist: a modality from the grid, a synced
/// routine, or a free plan.
///
/// Plans: `docs/plans/2026-07-13-08-b-watch-session-start-paths-plan.md`
/// (the paths) and `docs/plans/2026-09-21-13-watch-integration-shipping.md`
/// (the start surface's copy).
///
/// Everything on this screen is already on the watch. The routine list is read
/// from local storage, so it renders with the phone off, in airplane mode, or
/// before the wrist has ever seen a radio.
library;

import 'package:flutter/material.dart';

import '../../core/constants/omni_theme.dart';
import '../sensors/watch_sensor_notice_copy.dart';
import '../session/watch_records.dart';
import '../widgets/watch_controls.dart';
import 'watch_exercise_picker.dart';
import 'watch_modality_grid.dart';
import 'watch_modality_start.dart';
import 'watch_phone_status.dart';
import 'watch_planned_catalog.dart';
import 'watch_planned_picker.dart';
import 'watch_session_start_paths.dart';

class WatchStartScreen extends StatefulWidget {
  const WatchStartScreen({
    super.key,
    required this.paths,
    this.onSessionStarted,
    this.onSessionCancelled,
    this.onOpenNutrition,
    this.onRequestSync,
    this.onOpenDiagnostics,
    this.phoneStatus,
    this.isSyncing = false,
    this.phoneProblem,
    this.syncNotice,
    this.healthAccessOff = false,
    this.revision = 0,
  });

  final WatchSessionStartPaths paths;

  /// Handed the session that is ready to log. Left null, the session still
  /// starts — the watch app owns navigation, not this widget.
  final void Function(WatchSessionRecord session)? onSessionStarted;

  /// Told when the Start screen gave up an empty session because the user
  /// closed the exercise picker without a pick (plan 314 D-31410). The shell
  /// stops showing the abandoned session. Left null, the session is still
  /// given up.
  final VoidCallback? onSessionCancelled;

  /// Opens the quick-log surface. Left null, the tile is not offered.
  ///
  /// Nutrition logging is independent of training sessions, so this sits on the
  /// home surface rather than behind a workout (S-006).
  final VoidCallback? onOpenNutrition;

  /// Asks the phone for the routines. Left null, the wrist cannot ask — the app
  /// owns the transport, not this widget.
  final VoidCallback? onRequestSync;

  /// Opens the Diagnostics screen (plan 293, D-29306). Left null, the button is
  /// not offered: the shell passes it only in debug and profile builds.
  final VoidCallback? onOpenDiagnostics;

  /// What the wrist has observed about the phone, for the one status line (plan
  /// 322, D-32204). Left null, or unknown, no line is shown.
  final WatchPhoneStatus? phoneStatus;

  /// Whether a sync is waiting for the phone's replies: a `Syncing…` row takes
  /// the Sync button's place (plan 322, D-32204).
  final bool isSyncing;

  /// The one phone-link problem to show, or null (the no-answer sentence).
  final String? phoneProblem;

  /// The "N entries waiting for your phone" line, or null (plan 322, D-32207).
  final String? syncNotice;

  /// Whether heart rate access is off: the screen says so, as the Apple Start
  /// screen does (plan 339, D-33902). False hides the line.
  final bool healthAccessOff;

  /// Bumped by the shell on every arrival from the phone. A change clears the
  /// missing-routine sentence, as the Apple Start screen does when anything
  /// arrives (plan 340, D-34006).
  final int revision;

  static const Key syncingKey = Key('wear-start-syncing');
  static const Key phoneProblemKey = Key('wear-start-phone-problem');
  static const Key syncNoticeKey = Key('wear-start-sync-notice');
  static const Key healthAccessKey = Key('wear-start-health-access');

  /// The divider above Sync (plan 340, D-34005), for tests.
  static const Key syncDividerKey = Key('wear-start-sync-divider');

  /// The key of the status line, for tests.
  static const Key phoneStatusKey = Key('wear-start-phone-status');

  /// Wrist-scale layout: the phone's spacing tokens are sized for a full-width
  /// screen, so the watch carries its own two values rather than scaling a
  /// phone token down.
  static const double surfaceInset = 8;
  static const double surfaceInsetCompact = 4;
  static const double rowGap = 4;

  /// Room above the first and below the last item of the compact list, for the
  /// round bezel (plan 296).
  static const double compactEdgeInset = 16;

  /// The home surface's way into the quick-log, which is reachable with no
  /// workout running.
  static const String logFoodLabel = 'Nutrition';

  /// The user's explicit action — recovering a device that was out of reach
  /// and refreshing the routine list.
  static const String syncLabel = 'Sync';

  /// The debugging tool's way in (plan 177's rule: debug and profile builds).
  static const String diagnosticsLabel = 'Diagnostics';

  /// The empty state, shared by both layouts.
  static const String nothingSyncedLabel =
      'No routines yet. Sync with your phone to get them.';

  /// The button that opens today's planned workouts when more than one is
  /// startable; with one, the button carries that plan's own name (plan 313,
  /// the Apple `plannedLabel`).
  static const String plannedLabel = 'Planned';

  /// Said when a start finds its routine or plan gone from the watch between
  /// the screen drawing and the tap (plan 313 D-31308; the Apple
  /// `routineMissingLabel`).
  static const String routineMissingLabel =
      'That routine is no longer on the watch. Tap Sync.';

  @override
  State<WatchStartScreen> createState() => _WatchStartScreenState();
}

class _WatchStartScreenState extends State<WatchStartScreen> {
  /// The one line the screen can say about a start that found nothing to start.
  String? _notice;

  WatchSessionStartPaths get _paths => widget.paths;

  @override
  void didUpdateWidget(WatchStartScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.revision != widget.revision) _notice = null;
  }

  /// The status line, or nothing: one centred secondary line at the end of the
  /// scrolling list (plan 322, D-32204).
  Widget? _statusLine(BuildContext context) {
    final sentence = widget.phoneStatus?.sentence;
    if (sentence == null) return null;
    return Text(
      sentence,
      key: WatchStartScreen.phoneStatusKey,
      style: Theme.of(context).textTheme.bodySmall,
      textAlign: TextAlign.center,
    );
  }

  /// The Sync button, or the Syncing row while a sync waits (plan 322, D-32204):
  /// a row, not a button, because the wrist has already asked and a second tap
  /// would start nothing new. One `Semantics` label, children excluded.
  Widget _syncControl(BuildContext context, {bool compact = false}) {
    if (!widget.isSyncing) {
      return WatchUtilityButton(
        label: WatchStartScreen.syncLabel,
        compact: compact,
        onPressed: widget.onRequestSync!,
      );
    }
    return Semantics(
      key: WatchStartScreen.syncingKey,
      label: 'Syncing',
      excludeSemantics: true,
      child: SizedBox(
        height: compact
            ? WatchLayout.compactButtonHeight
            : OmniTheme.buttonPrimaryHeight,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: WatchStartScreen.surfaceInset),
            Text(
              WatchStartConnectionCopy.syncingLabel,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }

  /// The phone-link problem, one centred secondary line at the end of the list
  /// beside the status line, or nothing.
  Widget? _problemLine(BuildContext context) {
    final problem = widget.phoneProblem;
    if (problem == null) return null;
    return Text(
      problem,
      key: WatchStartScreen.phoneProblemKey,
      style: Theme.of(context).textTheme.bodySmall,
      textAlign: TextAlign.center,
    );
  }

  /// The entries-waiting line, one centred secondary line at the end of the
  /// list after the problem line, or nothing.
  Widget? _syncNoticeLine(BuildContext context) {
    final notice = widget.syncNotice;
    if (notice == null) return null;
    return Text(
      notice,
      key: WatchStartScreen.syncNoticeKey,
      style: Theme.of(context).textTheme.bodySmall,
      textAlign: TextAlign.center,
    );
  }

  /// The Health line, one centred secondary line at the end of the list after
  /// the entries-waiting line, or nothing (plan 339).
  Widget? _healthAccessLine(BuildContext context) {
    if (!widget.healthAccessOff) return null;
    return Text(
      WatchSensorNoticeCopy.healthAccessOff,
      key: WatchStartScreen.healthAccessKey,
      style: Theme.of(context).textTheme.bodySmall,
      textAlign: TextAlign.center,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: WatchStartScreen.surfaceInset,
            vertical: WatchStartScreen.surfaceInsetCompact,
          ),
          child: _list(context, compact: WatchLayout.isCompact(context)),
        ),
      ),
    );
  }

  /// The whole screen is one scrolling list, in the order the Apple Start screen
  /// shows (`WatchStartView.body`, plan 340 D-34005): the modality grid, the
  /// planned button, the routines (or the empty sentence), the missing-routine
  /// sentence, Nutrition, a divider and Sync, the status lines, Diagnostics, and
  /// last Wear's own `Search on phone` hint. Nothing is pinned under it. Compact
  /// screens keep the 40 dp heights and the bezel room (plan 296).
  Widget _list(BuildContext context, {required bool compact}) {
    final plans = _paths.startablePlannedSessions;
    final offersSync = widget.onRequestSync != null;
    final items = <Widget>[
      WatchModalityStartGrid(onPick: _startModality),
      if (plans.isNotEmpty) _plannedButton(context, plans, compact: compact),
      if (_paths.routines.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(
            vertical: WatchStartScreen.surfaceInset,
          ),
          child: Text(
            WatchStartScreen.nothingSyncedLabel,
            style: Theme.of(context).textTheme.bodySmall,
            textAlign: TextAlign.center,
          ),
        )
      else
        for (final routine in _paths.routines)
          WatchPrimaryButton(
            label: routine.name,
            compact: compact,
            onPressed: () => _startFromRoutine(context, routine.routineId),
          ),
      if (_notice != null) _noticeLine(context),
      if (widget.onOpenNutrition != null)
        WatchUtilityButton(
          label: WatchStartScreen.logFoodLabel,
          compact: compact,
          onPressed: widget.onOpenNutrition!,
        ),
      if (offersSync) const Divider(key: WatchStartScreen.syncDividerKey),
      if (offersSync) _syncControl(context, compact: compact),
      ?_statusLine(context),
      ?_problemLine(context),
      ?_syncNoticeLine(context),
      ?_healthAccessLine(context),
      if (widget.onOpenDiagnostics != null)
        WatchUtilityButton(
          label: WatchStartScreen.diagnosticsLabel,
          compact: compact,
          onPressed: widget.onOpenDiagnostics!,
        ),
      if (_paths.phoneReachable) const SearchOnPhoneHint(),
    ];
    return ListView.separated(
      // The round bezel clips the corners of whatever sits at the very top or
      // bottom: a compact screen leaves room so the first and last items start
      // inside the circle.
      padding: compact
          ? const EdgeInsets.symmetric(
              vertical: WatchStartScreen.compactEdgeInset,
            )
          : EdgeInsets.zero,
      itemCount: items.length,
      separatorBuilder: (context, index) =>
          const SizedBox(height: WatchStartScreen.rowGap),
      itemBuilder: (context, index) => items[index],
    );
  }

  Widget _noticeLine(BuildContext context) => Text(
    _notice!,
    style: Theme.of(context).textTheme.bodySmall,
    textAlign: TextAlign.center,
  );

  /// The quiet bordered button first among the routines: the plan's own name
  /// when one plan is startable, [WatchStartScreen.plannedLabel] when several
  /// are (plan 313, D-31309).
  Widget _plannedButton(
    BuildContext context,
    List<WatchPlannedSession> plans, {
    bool compact = false,
  }) => WatchUtilityButton(
    label: plans.length > 1 ? WatchStartScreen.plannedLabel : plans.first.name,
    compact: compact,
    onPressed: () => _openPlanned(context),
  );

  /// One startable plan starts at once, several ask which first. The plans are
  /// read again at the tap, not taken from the build that drew the button.
  Future<void> _openPlanned(BuildContext context) async {
    final navigator = Navigator.of(context);
    setState(() => _notice = null);
    final plans = _paths.startablePlannedSessions;
    if (plans.isEmpty) return;
    final WatchPlannedSession? plan;
    if (plans.length == 1) {
      plan = plans.first;
    } else {
      plan = await navigator.push<WatchPlannedSession>(
        MaterialPageRoute<WatchPlannedSession>(
          builder: (context) => WatchPlannedPickerScreen(plans: plans),
        ),
      );
    }
    if (plan == null || !mounted) return;
    await _startPlanned(plan);
  }

  /// A plan's tap starts it through the paths, which report the start to the
  /// phone. A plan that left the watch since the screen drew says so. A start
  /// that leaves the session empty (a free plan) goes on to the exercise
  /// picker, through the same picker a modality tap opens, and backing out of
  /// it gives the empty session up (plan 314 D-31410).
  Future<void> _startPlanned(WatchPlannedSession plan) async {
    final navigator = Navigator.of(context);
    try {
      final session = await _paths.startPlanned(plan.plannedSessionId);
      if (!mounted) return;
      if (session.exercises.isEmpty) {
        await _pushExercisePicker(navigator);
      } else {
        widget.onSessionStarted?.call(session);
      }
    } on StateError {
      if (mounted) {
        setState(() => _notice = WatchStartScreen.routineMissingLabel);
      }
    }
  }

  /// Path 1: the routine's template becomes the session, and the first exercise
  /// is what the logging surface shows. A routine that left the watch since the
  /// screen drew says so (plan 313 D-31308).
  Future<void> _startFromRoutine(BuildContext context, String routineId) async {
    setState(() => _notice = null);
    try {
      final session = await _paths.startFromRoutine(routineId);
      widget.onSessionStarted?.call(session);
    } on StateError {
      if (mounted) {
        setState(() => _notice = WatchStartScreen.routineMissingLabel);
      }
    }
  }

  /// A grid tap creates nothing: it remembers the modality and opens the
  /// picker, and the pick is what starts the session (plan 314 D-31408).
  Future<void> _startModality(WatchModalityCell cell) async {
    final navigator = Navigator.of(context);
    setState(() => _notice = null);
    _paths.beginModalityStart(cell.key);
    await _pushExercisePicker(navigator, startModality: cell.key);
  }

  /// Opens the exercise picker and, once it is closed, gives up what it left
  /// running: a modality's start mode (which created nothing) and an empty
  /// free-plan session. After a pick the session holds an exercise and the
  /// paths leave it alone (plan 314 D-31410). No `context` or `setState` after
  /// the await: the shell may already have swapped this screen out.
  Future<void> _pushExercisePicker(
    NavigatorState navigator, {
    String? startModality,
  }) async {
    // Read before the await: this State may be displaced by then.
    final paths = _paths;
    final onCancelled = widget.onSessionCancelled;
    await navigator.push(
      MaterialPageRoute<void>(
        builder: (context) => WatchExercisePickerScreen(
          paths: paths,
          startModality: startModality,
          onExerciseAdded: widget.onSessionStarted,
        ),
      ),
    );
    paths.cancelModalityStart();
    if (await paths.cancelEmptyFreeWorkout()) {
      onCancelled?.call();
    }
  }
}

/// The wrist's primary action: full width, at the token height, with an
/// explicit shape rather than whatever Material 3 defaults to.
class WatchPrimaryButton extends StatelessWidget {
  const WatchPrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.compact = false,
  });

  final String label;
  final VoidCallback onPressed;

  /// Compact height for a small screen (plan 296 D-29602).
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return FilledButton(
      style: ButtonStyle(
        shape: WidgetStateProperty.all(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(OmniTheme.buttonBorderRadius),
          ),
        ),
        minimumSize: WidgetStateProperty.all(
          Size.fromHeight(
            compact
                ? WatchLayout.compactButtonHeight
                : OmniTheme.buttonPrimaryHeight,
          ),
        ),
        tapTargetSize: compact ? MaterialTapTargetSize.shrinkWrap : null,
      ),
      onPressed: onPressed,
      child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
    );
  }
}

/// The secondary action, at the same height so the two never look like a
/// hierarchy the wrist does not have room to explain.
class WatchUtilityButton extends StatelessWidget {
  const WatchUtilityButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.compact = false,
  });

  final String label;
  final VoidCallback onPressed;

  /// Compact height for a small screen (plan 296 D-29602).
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton(
      style: ButtonStyle(
        shape: WidgetStateProperty.all(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(OmniTheme.buttonUtilityRadius),
          ),
        ),
        minimumSize: WidgetStateProperty.all(
          Size.fromHeight(
            compact
                ? WatchLayout.compactButtonHeight
                : OmniTheme.buttonPrimaryHeight,
          ),
        ),
        tapTargetSize: compact ? MaterialTapTargetSize.shrinkWrap : null,
      ),
      onPressed: onPressed,
      child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
    );
  }
}

/// A quiet line of small print under the wrist's actions: an icon and a
/// sentence. Both hints on this surface are one of these, so they stay the same
/// weight as each other.
class WatchHintRow extends StatelessWidget {
  const WatchHintRow({super.key, required this.icon, required this.label});

  final IconData icon;
  final String label;

  static const double iconSize = 14;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: iconSize),
        const SizedBox(width: WatchStartScreen.rowGap),
        Expanded(
          child: Text(
            label,
            style: Theme.of(context).textTheme.labelSmall,
            maxLines: 2,
          ),
        ),
      ],
    );
  }
}

/// "The full catalog is a phone away" — shown only while the phone can actually
/// be reached, because it is a promise about a radio.
class SearchOnPhoneHint extends StatelessWidget {
  const SearchOnPhoneHint({super.key});

  static const String label = 'Search on phone';

  @override
  Widget build(BuildContext context) {
    return const WatchHintRow(icon: Icons.phone_iphone, label: label);
  }
}
