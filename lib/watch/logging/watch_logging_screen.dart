/// The Wear OS logging surface: one effort, its values, one confirm.
///
/// Plan: `docs/plans/2026-07-13-07-a2-watch-wrist-logging-surfaces-plan.md`.
///
/// The four effort kinds are one screen varying by the fields the session hands
/// it (S-001 to S-004), because the wrist should not make the user learn four
/// layouts to log four kinds of work. Rotary input is primary — a turn arrives
/// as a scroll or a drag, both of which land in the same accumulation — and the
/// value row's own controls are the touch fallback. Nothing here counts down:
/// the readout is derived from stored timestamps on every tick, so a screen that
/// was off comes back showing the truth.
library;

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/constants/omni_theme.dart';
import '../../core/utils/date_utils.dart';
import '../../core/utils/unit_formatter.dart';
import '../session/watch_records.dart';
import '../session/watch_timer_math.dart';
import '../widgets/watch_controls.dart';
import '../widgets/watch_personal_record_banner.dart';
import '../widgets/watch_spoken_text.dart';
import 'watch_logging_state.dart';
import 'watch_timer_haptics.dart';

/// How the wrist is told a countdown ended, a rest pinged, and an effort, a
/// Next or a Finish happened (plan 337; Apple `WatchHaptics`). The ping is its
/// own entry point, not a [WatchTimerMilestone]: a rest has no length, so
/// nothing about it ends (D-251).
abstract interface class WatchHaptics {
  /// A countdown ended: the kind chooses the cue ([WatchTimerHaptics.cue]).
  void play(WatchTimerMilestone milestone);

  /// The rest's ping: a repeating nudge at each multiple of the phone's Rest
  /// Ping interval while a rest is open. A tap, and never a sound.
  void playRestPing();

  /// The tap a set that beat the standing best is owed (plan 289, D-28905): one
  /// tap of its own, distinct from a countdown's and from the rest ping.
  void playPersonalRecord();

  /// A log the wrist recorded (an effort or a food): the one cue a normal log
  /// is owed. A record plays [playPersonalRecord] instead, never both.
  void playLogged();

  /// Next on the rest screen: lighter than the log's tap.
  void playNext();

  /// The session's Finish tap, played when the Finish question is confirmed.
  void playFinished();

  /// One tick for a rotary turn that completed a detent on a value row or the
  /// food portion (Apple's Crown clicks, plan 340 D-34003).
  void playDetent();
}

/// One tap of a pattern: [effect] fires [afterMs] after the pattern began.
class _Tap {
  const _Tap(this.afterMs, this.effect);

  final int afterMs;
  final Future<void> Function() effect;
}

/// The platform haptic channel, which Flutter already exposes on Wear OS: no
/// plugin, and the same call works on the phone during development. Wear has no
/// named system effects like watchOS's, so each cue is a short pattern of the
/// impacts Flutter exposes (plan 337, D-33703); a native `VibrationEffect` step
/// is open if the owner finds them too faint (owner check 55).
class SystemWatchHaptics implements WatchHaptics {
  const SystemWatchHaptics();

  /// The rest ping's burst: seven light taps, 0.1 s apart (Apple
  /// `restPingTaps` / `restPingSpacing`).
  static const int restPingTaps = 7;
  static const int restPingSpacingMs = 100;

  /// Fires every tap of a pattern at its offset from now. Not awaited: a cue is
  /// a side effect and never holds the screen.
  static void _play(List<_Tap> taps) {
    for (final tap in taps) {
      if (tap.afterMs <= 0) {
        tap.effect();
      } else {
        Timer(Duration(milliseconds: tap.afterMs), tap.effect);
      }
    }
  }

  @override
  void play(WatchTimerMilestone milestone) {
    switch (WatchTimerHaptics.cue(milestone.kind)) {
      case WatchHapticCue.roundEnd:
        // Three medium taps, 150 ms apart.
        _play([
          _Tap(0, HapticFeedback.mediumImpact),
          _Tap(150, HapticFeedback.mediumImpact),
          _Tap(300, HapticFeedback.mediumImpact),
        ]);
      case WatchHapticCue.holdEnd:
        // Two heavy taps, 200 ms apart.
        _play([
          _Tap(0, HapticFeedback.heavyImpact),
          _Tap(200, HapticFeedback.heavyImpact),
        ]);
      case WatchHapticCue.targetReached:
        // One long vibration.
        _play([_Tap(0, HapticFeedback.vibrate)]);
      case null:
        _play([_Tap(0, HapticFeedback.mediumImpact)]);
    }
  }

  @override
  void playRestPing() {
    _play([
      for (var tap = 0; tap < restPingTaps; tap++)
        _Tap(tap * restPingSpacingMs, HapticFeedback.lightImpact),
    ]);
  }

  @override
  void playPersonalRecord() {
    // A long vibration, then a heavy tap: unlike the log's and every countdown's.
    _play([
      _Tap(0, HapticFeedback.vibrate),
      _Tap(120, HapticFeedback.heavyImpact),
    ]);
  }

  @override
  void playLogged() {
    // One heavy tap, then a light one.
    _play([
      _Tap(0, HapticFeedback.heavyImpact),
      _Tap(80, HapticFeedback.lightImpact),
    ]);
  }

  @override
  void playNext() {
    _play([_Tap(0, HapticFeedback.selectionClick)]);
  }

  @override
  void playFinished() {
    // Two heavy taps, 100 ms apart.
    _play([
      _Tap(0, HapticFeedback.heavyImpact),
      _Tap(100, HapticFeedback.heavyImpact),
    ]);
  }

  @override
  void playDetent() {
    _play([_Tap(0, HapticFeedback.selectionClick)]);
  }
}

class WatchLoggingScreen extends StatefulWidget {
  const WatchLoggingScreen({
    super.key,
    required this.state,
    this.haptics = const SystemWatchHaptics(),
    this.pageLabel,
  });

  final WatchLoggingState state;
  final WatchHaptics haptics;

  /// The `n/N` counter the pager shows beside the exercise name (plan 287,
  /// D-28706); null with one exercise or outside the pager.
  final String? pageLabel;

  /// Points of turn that count as one detent, as [WatchRotaryTurn] counts them.
  static const double pointsPerDetent = WatchRotaryTurn.defaultPointsPerDetent;

  /// Wrist-scale layout. The phone's spacing tokens are sized for a full-width
  /// screen, so the watch carries its own two values rather than scaling a phone
  /// token down.
  static const double surfaceInset = 8;
  static const double surfaceInsetCompact = 4;

  /// The compact header's room above it, and the widest its two lines may be,
  /// so both start inside the visible circle of a round watch (plan 301).
  static const double compactTopInset = 22;
  static const double compactNameMaxWidth = 112;
  static const double compactSensorMaxWidth = 144;

  @override
  State<WatchLoggingScreen> createState() => _WatchLoggingScreenState();
}

class _WatchLoggingScreenState extends State<WatchLoggingScreen>
    with WidgetsBindingObserver {
  /// One second is enough to watch a countdown move without a rebuild storm.
  static const Duration _tick = Duration(seconds: 1);

  /// Turn accumulated per field, waiting to add up to a whole detent.
  final Map<String, WatchRotaryTurn> _turn = {};

  Timer? _ticker;
  late WatchTimerHaptics _haptics;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _haptics = WatchTimerHaptics(widget.state.engine);
    _ticker = Timer.periodic(_tick, (_) => _refresh());
  }

  @override
  void dispose() {
    _ticker?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// The poll after a suspension is the one that matters: the countdown kept
  /// running while the screen did not, and it fires at the instant it was due.
  @override
  void didChangeAppLifecycleState(AppLifecycleState lifecycle) {
    if (lifecycle == AppLifecycleState.resumed) _refresh();
  }

  void _refresh() {
    for (final milestone in _haptics.poll(widget.state.now())) {
      widget.state.noteCountdownAlert(milestone);
      widget.haptics.play(milestone);
    }
    if (mounted) setState(() {});
  }

  /// A turn of the rotary input: [travel] is signed movement in points, and a
  /// turn away from the wrist raises the value. Travel short of a detent is
  /// carried to the next event rather than rounding the value off its step.
  void _turnField(WatchMetricField field, double travel) {
    final detents = (_turn[field.metricKey] ??= WatchRotaryTurn()).detentsFor(
      travel,
    );
    if (detents == 0) return;

    // A row a sensor started keeping since the last rebuild refuses the turn:
    // it neither moves nor ticks.
    final moved = widget.state.adjust(
      field.metricKey,
      detents.toDouble(),
      fine: true,
    );
    if (moved) widget.haptics.playDetent();
    setState(() {});
  }

  Future<void> _log() async {
    await widget.state.log();
    // The one cue a recorded log is owed: the record's own tap when the set
    // beat the standing best, the logged tap otherwise, never both (plan 337,
    // D-33702; Apple plan 87b D-6).
    if (widget.state.lastLogWasPersonalRecord) {
      widget.haptics.playPersonalRecord();
    } else {
      widget.haptics.playLogged();
    }
    _refresh();
  }

  /// The one big button (plan 330, D-33006): Start for timed work whose clock
  /// has not begun, otherwise Log. Starting is silent: the clock is the
  /// feedback, and a haptic is reserved for a countdown's end.
  Future<void> _primary() async {
    if (widget.state.isAwaitingStart) {
      await widget.state.startWork();
      _refresh();
      return;
    }
    await _log();
  }

  /// The big readout's text, or null for a set and when there is no exercise.
  String? get _readout => widget.state.canLog ? widget.state.workReadout : null;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final compact = WatchLayout.isCompact(context);

    return Scaffold(
      backgroundColor: scheme.surface,
      body: SafeArea(
        child: Stack(
          fit: StackFit.expand,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(
                WatchLoggingScreen.surfaceInset,
                compact
                    ? WatchLoggingScreen.compactTopInset
                    : WatchLoggingScreen.surfaceInsetCompact,
                WatchLoggingScreen.surfaceInset,
                compact ? 2 : WatchLoggingScreen.surfaceInsetCompact,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _header(context, compact: compact),
                  Expanded(
                    child: compact
                        ? _compactRows(context)
                        : Column(
                            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                            children: [
                              if (_readout case final readout?)
                                _readoutText(context, readout, compact: false),
                              for (final field in widget.state.fields)
                                _row(context, field, compact: false),
                            ],
                          ),
                  ),
                  // Inside the circle on a round watch (plan 353b).
                  WatchRoundInset(
                    alreadyInset: WatchLoggingScreen.surfaceInset,
                    child: _logButton(context, compact: compact),
                  ),
                ],
              ),
            ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: Center(
                child: WatchPersonalRecordBanner(state: widget.state),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// The compact value rows (D-28202): never taller than the space they are
  /// given. If the rows are still too tall for it, they scale down; a scroll
  /// view would fight the rows' own drag and the crown.
  Widget _compactRows(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) => FittedBox(
        fit: BoxFit.scaleDown,
        child: SizedBox(
          width: box.maxWidth,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_readout case final readout?)
                _readoutText(context, readout, compact: true),
              for (final field in widget.state.fields)
                _row(context, field, compact: true),
            ],
          ),
        ),
      ),
    );
  }

  /// The work clock's readout (plan 330, D-33006): one large tabular-figure
  /// line that replaces the value rows of a run, a hold and a period. Derived
  /// from the stored timer on every tick, like everything else here.
  Widget _readoutText(
    BuildContext context,
    String readout, {
    required bool compact,
  }) {
    final styles = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      label: readout,
      excludeSemantics: true,
      child: Text(
        readout,
        textAlign: TextAlign.center,
        maxLines: 1,
        style: (compact ? styles.headlineMedium : styles.displaySmall)
            ?.copyWith(
              fontWeight: FontWeight.w700,
              color: scheme.onSurface,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
      ),
    );
  }

  Widget _header(BuildContext context, {required bool compact}) {
    final styles = Theme.of(context).textTheme;
    final slot = widget.state.exerciseName;

    // Compact (D-28204): the countdown and the sensor line share one line.
    // The small "left" line goes once the big readout is up (plan 330,
    // D-33006): a set has no readout and keeps it for a countdown still
    // running from another exercise.
    final countdown = _readout == null ? _countdown() : null;
    final period = widget.state.canLog ? widget.state.periodLine : null;
    final sensors = _sensorLine();
    final caption = widget.state.setCaption;
    final notices = widget.state.sensorNotices;
    // The set caption joins the readings on ONE status line, as the Apple
    // wrist's does: two short captions cost a whole row on a small screen (plan
    // 318, D-31805). A set effort has no countdown of its own; a round countdown
    // still running from another exercise would sit between the caption and the
    // readings, which the ellipsis then cuts from the end (readings first).
    final status = [?caption, ?sensors].join('  ·  ');
    final merged = [
      ?period,
      ?caption,
      if (countdown != null) '${OmniDateUtils.formatClock(countdown)} left',
      ?sensors,
    ].join('  ·  ');

    final nameRow = Row(
      mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
      children: [
        Flexible(
          child: Text(
            slot ?? 'No exercise',
            style: compact ? styles.labelMedium : styles.labelLarge,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (widget.pageLabel case final label?) ...[
          const SizedBox(width: WatchLoggingScreen.surfaceInsetCompact),
          Semantics(
            label: WatchSpokenText.page(label) ?? label,
            excludeSemantics: true,
            child: Text(label, style: styles.labelSmall),
          ),
        ],
      ],
    );

    return Column(
      // On a round face the header is centred and kept narrow (plan 301): a
      // left-aligned line at the top sits outside the visible circle.
      crossAxisAlignment: compact
          ? CrossAxisAlignment.center
          : CrossAxisAlignment.start,
      children: [
        if (compact)
          ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: WatchLoggingScreen.compactNameMaxWidth,
            ),
            child: nameRow,
          )
        else
          nameRow,
        if (compact) ...[
          if (merged.isNotEmpty)
            ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: WatchLoggingScreen.compactSensorMaxWidth,
              ),
              child: Text(
                merged,
                style: styles.bodySmall,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          // At most the first notice on a round screen (plan 319, D-31906): each
          // extra line takes a row from the scaled-down value rows.
          if (notices.isNotEmpty)
            ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: WatchLoggingScreen.compactSensorMaxWidth,
              ),
              child: Text(
                notices.first,
                style: styles.bodySmall,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ] else ...[
          if (period != null) Text(period, style: styles.bodySmall),
          if (countdown != null)
            Text(
              '${OmniDateUtils.formatClock(countdown)} left',
              style: styles.bodySmall,
            ),
          if (status.isNotEmpty)
            Text(
              status,
              style: styles.bodySmall,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          for (final notice in notices)
            Text(
              notice,
              style: styles.bodySmall,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
        ],
      ],
    );
  }

  /// What the sensors are reading, as one line: the heart rate, the distance,
  /// and the pace it is being covered at. Absent pieces are left out rather than
  /// shown as zero — a session with no reading has nothing to report, and the
  /// line disappears entirely when there is nothing at all.
  String? _sensorLine() {
    final readout = widget.state.sensorLabels;
    final units = widget.state.units;

    final parts = [
      if (readout.heartRate case final beats?) '$beats bpm',
      if (readout.distance case final distance?)
        '$distance ${UnitFormatter.distanceLabelForUnit(units.distanceUnit)}',
      ?readout.pace,
    ];

    return parts.isEmpty ? null : parts.join('  ·  ');
  }

  /// What is left of the running round countdown, or null when none is running.
  /// A rest is a count-up and has no remaining time (D-160), so it never
  /// produces the "left" line.
  int? _countdown() {
    final running = widget.state.timerFor(WatchTimerKind.round);
    if (running == null || running.state == WatchTimerState.stopped) {
      return null;
    }
    return remainingMs(running, widget.state.now());
  }

  /// One value: the label, the numerals, and both ways to move it.
  /// One value: the label, the numerals, and both ways to move it. The crown
  /// drives whichever row carries focus, which is the row the user last
  /// touched.
  ///
  /// A row a sensor is keeping has neither: its controls are inert and its
  /// rotary handler is not attached, so a turn aimed at the row does nothing
  /// rather than replacing a measurement with a guess.
  Widget _row(
    BuildContext context,
    WatchMetricField field, {
    required bool compact,
  }) {
    final styles = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final dialable = !field.isMeasured;

    return Listener(
      onPointerSignal: dialable
          ? (event) {
              if (event is PointerScrollEvent) {
                _turnField(field, event.scrollDelta.dy);
              }
            }
          : null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onVerticalDragUpdate: dialable
            ? (details) => _turnField(field, details.delta.dy)
            : null,
        child: Row(
          children: [
            WatchStepButton(
              icon: Icons.remove,
              compact: compact,
              label: 'Less ${field.label}',
              onPressed: dialable
                  ? () {
                      widget.state.adjust(field.metricKey, -1);
                      setState(() {});
                    }
                  : null,
            ),
            Expanded(
              child: Semantics(
                label: '${field.label} ${field.displayValue} ${field.unitLabel}'
                    .trim(),
                excludeSemantics: true,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      compact && field.unitLabel.isNotEmpty
                          ? '${field.label} · ${field.unitLabel}'
                          : field.label,
                      style: styles.labelSmall,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      field.displayValue,
                      style:
                          (compact ? styles.titleLarge : styles.headlineMedium)
                              ?.copyWith(
                                fontWeight: FontWeight.w700,
                                color: scheme.onSurface,
                              ),
                    ),
                    if (!compact && field.unitLabel.isNotEmpty)
                      Text(field.unitLabel, style: styles.labelSmall),
                  ],
                ),
              ),
            ),
            WatchStepButton(
              icon: Icons.add,
              compact: compact,
              label: 'More ${field.label}',
              onPressed: dialable
                  ? () {
                      widget.state.adjust(field.metricKey, 1);
                      setState(() {});
                    }
                  : null,
            ),
          ],
        ),
      ),
    );
  }

  /// The primary action, Start or Log, and the largest thing on the screen: a
  /// wrist log is one glance and one confirm. The height comes from the token as a minimum
  /// rather than from a wrapping `SizedBox`, because the button already fills a
  /// stretching column and an extra wrapper would change nothing but the depth.
  Widget _logButton(BuildContext context, {required bool compact}) {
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
      onPressed: widget.state.canLog ? _primary : null,
      child: Text(widget.state.primaryTitle),
    );
  }
}
