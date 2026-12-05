/// The Wear OS rest surface: what was just done and what comes next around the
/// elapsed rest, one Next.
///
/// Plan: `docs/plans/2026-10-08-18b-watch-rest-count-up-plan.md`, D-160 and
/// D-161, and plan 316, D-31605 and D-31606.
///
/// Rest is a count-up from the moment a set is logged; there is no preset
/// length. The elapsed is derived from the persisted timer row on every tick,
/// so a screen that was off comes back showing the truth. The same tick asks the
/// ping rule how far through the phone's Rest Ping interval the rest is, and
/// taps through the injected haptics when one is owed. One control, Next: it
/// ends the rest — moving the session on when the next line names an exercise
/// (D-31605) — and returns to logging (D-161). No End, no picker, no dial, no
/// pause. With the native scheduler armed (plan 336) the tick plays nothing.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../core/constants/omni_theme.dart';
import '../../core/utils/date_utils.dart';
import '../session/watch_records.dart';
import '../widgets/watch_controls.dart';
import '../widgets/watch_personal_record_banner.dart';
import '../widgets/watch_spoken_text.dart';
import 'watch_logging_screen.dart';
import 'watch_logging_state.dart';
import 'watch_rest_ping.dart';

/// What the rest screen's own chrome says (Apple `WatchRestSurfaceCopy`, plan
/// 340 D-34007).
abstract final class WatchRestSurfaceCopy {
  static const String restCaption = 'Rest';
}

class WatchRestScreen extends StatefulWidget {
  const WatchRestScreen({
    super.key,
    required this.state,
    required this.onNext,
    this.advance = _stay,
    this.haptics = const SystemWatchHaptics(),
    this.pingArmed = _never,
    this.ambient,
  });

  final WatchLoggingState state;
  final VoidCallback onNext;

  /// Moves the session to the exercise the next line names (the menu's jump,
  /// plan 316 D-31605). The default never moves, so a screen built without a
  /// shell still ends its rest.
  final Future<bool> Function(String slotId) advance;

  /// Where the rest's ping goes. The default is the platform channel, as the
  /// logging surface defaults it.
  final WatchHaptics haptics;

  /// Whether the native scheduler holds this rest's ping (plan 336, D-33603).
  /// While it does, the screen's own tick plays no tap and writes no line: the
  /// native half plays it, with the screen on or off. The default is "never",
  /// so a screen built without a shell pings as before.
  final bool Function() pingArmed;

  /// Whether the always-on display is showing (plan 336b); null never dims.
  final ValueListenable<bool>? ambient;

  static bool _never() => false;

  /// Wrist-scale layout, as the logging surface carries it.
  static const double surfaceInset = 8;
  static const double surfaceInsetCompact = 4;

  static const Key restCaptionKey = Key('wear-rest-caption');

  static Future<bool> _stay(String slotId) async => false;

  @override
  State<WatchRestScreen> createState() => _WatchRestScreenState();
}

class _WatchRestScreenState extends State<WatchRestScreen> {
  /// One second is enough to watch the count-up move without a rebuild storm.
  static const Duration _tick = Duration(seconds: 1);

  /// The ping rule, held across ticks so `lastPinged` follows the rest row being
  /// walked.
  final WatchRestPing _ping = WatchRestPing();

  Timer? _ticker;

  int? _drawnMinute;

  /// Whether the always-on display is showing right now; no listenable, never
  /// dimmed.
  bool get _dimmed => widget.ambient?.value ?? false;

  int _minute() => (widget.state.restElapsedSeconds() ?? 0) ~/ 60;

  void _onAmbient() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(_tick, (_) {
      _pingIfOwed();
      if (!mounted) return;
      // Dimmed, the screen shows whole minutes: redraw only when the minute
      // moved (D-33611).
      if (_dimmed && _drawnMinute == _minute()) return;
      setState(() {});
    });
    widget.ambient?.addListener(_onAmbient);
  }

  @override
  void didUpdateWidget(WatchRestScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.ambient != widget.ambient) {
      oldWidget.ambient?.removeListener(_onAmbient);
      widget.ambient?.addListener(_onAmbient);
    }
  }

  /// The ping, asked once per tick through the surface's own preferences. The
  /// rule owns whether this second is one the interval names — it is a tap of
  /// its own, never a countdown that ended (D-251).
  void _pingIfOwed() {
    final elapsed = widget.state.restElapsedSeconds();
    final interval = widget.state.units.restPingSeconds;
    final owed = _ping.isOwed(
      restId: widget.state.timerFor(WatchTimerKind.rest)?.recordId,
      elapsed: elapsed,
      interval: interval,
    );
    if (!owed) return;
    // A rest left running pings for its first 30 minutes only, as on the Apple watch
    // (plan 336, D-33607).
    if (elapsed != null && elapsed >= WatchRestPing.maxPingSeconds) return;
    // The rule has advanced its own `lastPinged` above, so a native half that
    // lets go later does not owe this boundary again (D-33603).
    if (widget.pingArmed()) return;
    // The line is written before the tap, so a tap that never arrives still
    // leaves the line (plan 321, D-32102). The rule is owed only with a running
    // rest and an interval above 0, so both are set here.
    if (elapsed != null && interval > 0) {
      widget.state.noteRestPing(
        boundarySeconds: (elapsed ~/ interval) * interval,
      );
    }
    widget.haptics.playRestPing();
  }

  @override
  void dispose() {
    _ticker?.cancel();
    widget.ambient?.removeListener(_onAmbient);
    super.dispose();
  }

  Future<void> _next() async {
    await widget.state.leaveRest(advance: widget.advance);
    // Apple's order: the rest is left, then the tap, then the screen moves on.
    widget.haptics.playNext();
    if (mounted) setState(() {});
    widget.onNext();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final styles = Theme.of(context).textTheme;
    final labels = widget.state.restLabels;
    final compact = WatchLayout.isCompact(context);
    final dim = _dimmed;
    _drawnMinute = _minute();

    return Scaffold(
      backgroundColor: dim ? Colors.black : scheme.surface,
      body: SafeArea(
        child: Stack(
          fit: StackFit.expand,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: WatchRestScreen.surfaceInset,
                vertical: WatchRestScreen.surfaceInsetCompact,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    WatchRestSurfaceCopy.restCaption,
                    key: WatchRestScreen.restCaptionKey,
                    style: styles.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                    textAlign: TextAlign.center,
                    maxLines: 1,
                  ),
                  WatchRoundInset(
                    alreadyInset: WatchRestScreen.surfaceInset,
                    child: Text(
                      labels.now,
                      style: dim
                          ? styles.labelMedium?.copyWith(
                              color: scheme.onSurfaceVariant,
                            )
                          : styles.labelMedium,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Expanded(
                    child: Center(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Semantics(
                              label: 'Rest time',
                              value: WatchSpokenText.duration(
                                seconds: widget.state.restElapsedSeconds() ?? 0,
                              ),
                              excludeSemantics: true,
                              child: Text(
                                _elapsed(),
                                style: styles.headlineMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: dim
                                      ? scheme.onSurfaceVariant
                                      : scheme.onSurface,
                                ),
                              ),
                            ),
                            ..._burned(styles, scheme),
                          ],
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(
                      labels.next,
                      style: styles.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  // Inside the circle on a round watch (plan 353b).
                  WatchRoundInset(
                    alreadyInset: WatchRestScreen.surfaceInset,
                    child: _nextButton(context, labels.next, compact, dim),
                  ),
                ],
              ),
            ),
            // The record banner is an accent-filled pill: a lit fill in the always-on
            // display, so it waits for the wrist to be raised (plan 336b).
            if (!dim)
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

  /// The burned total under the clock (plan 305, D-30506): one small secondary
  /// line, scaled down rather than overflowing, and nothing at all until at
  /// least half a kilocalorie has been measured.
  List<Widget> _burned(TextTheme styles, ColorScheme scheme) {
    final label = widget.state.activeEnergyLabel;
    if (label == null) return const [];
    final kcal = widget.state.readings.activeEnergyKcal?.round() ?? 0;
    return [
      Semantics(
        label: 'Calories burned',
        value: kcal == 1 ? '1 kilocalorie burned' : '$kcal kilocalories burned',
        excludeSemantics: true,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            label,
            maxLines: 1,
            style: styles.labelSmall?.copyWith(
              color: scheme.onSurfaceVariant,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ),
    ];
  }

  /// The rest's elapsed time as "m:ss", read from the persisted row at this
  /// instant rather than counted by the screen; dimmed, whole minutes only
  /// (Apple's `dimmedRestClock`, plan 336b).
  String _elapsed() {
    final seconds = widget.state.restElapsedSeconds() ?? 0;
    if (_dimmed) return WatchLoggingState.dimmedRestClock(seconds);
    return OmniDateUtils.formatClock(seconds * 1000);
  }

  /// The surface's one control: ending the rest and returning to logging. The
  /// shape is set explicitly, as the design system requires of every button;
  /// the next line rides along as the hint (D-31606). Dimmed, an outline
  /// button in the same shape (plan 336b).
  Widget _nextButton(
    BuildContext context,
    String hint,
    bool compact,
    bool dim,
  ) {
    final style = ButtonStyle(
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
    );
    return Semantics(
      hint: hint,
      child: dim
          ? OutlinedButton(
              style: style,
              onPressed: _next,
              child: const Text('Next'),
            )
          : FilledButton(
              style: style,
              onPressed: _next,
              child: const Text('Next'),
            ),
    );
  }
}
