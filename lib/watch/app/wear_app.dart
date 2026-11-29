/// The Wear OS shell: the app the wrist actually launches.
///
/// Plan: `docs/plans/2026-11-20-280-wear-os-shell-plan/2026-11-20-280-wear-os-shell-plan.md`
/// (D-28007). The Dart counterpart of the watchOS `ContentView`: it hosts the
/// surfaces that already exist in `lib/watch/` — start, logging, rest, nutrition
/// — over the real engine, and it is the only thing that owns navigation, the
/// app's lifecycle and the radio.
///
/// Everything is injected, so a desktop test builds this app with an in-memory
/// store and a fake link instead of reaching for Hive and a paired watch.
///
/// What this shell does **not** host yet is recorded in the plan's Open items. Its
/// `Menu` button opens the exercise menu (plan 281). The shell
/// wears the phone's accent colour
/// (plan 286) and swipes between exercises on the logging surface (plan 287);
/// a set that beats the phone's best shows a `New PR` banner (plan 289), and
/// the Nutrition screen shows the day's water bar (plan 291); a workout the
/// wrist ends shows a short summary (plan 292); the Start screen offers a
/// Diagnostics screen in debug and profile builds (plan 293).
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/constants/diagnostics_entry.dart';
import '../../core/constants/omni_theme.dart';
import '../../core/platform/watch_request_frames.dart';
import '../../core/services/diagnostics_log.dart';
import '../ambient/watch_ambient.dart';
import '../diagnostics/watch_diagnostics_screen.dart';
import '../logging/watch_effort_rating_screen.dart';
import '../logging/watch_effort_rating_state.dart';
import '../logging/watch_logging_pager.dart';
import '../logging/watch_logging_state.dart';
import '../logging/watch_menu_screen.dart';
import '../logging/watch_menu_state.dart';
import '../logging/watch_metric_stepping.dart';
import '../logging/watch_personal_bests.dart';
import '../logging/watch_rest_alarm.dart';
import '../logging/watch_rest_screen.dart';
import '../logging/watch_workout_summary.dart';
import '../logging/watch_workout_summary_screen.dart';
import '../nutrition/watch_nutrition_screen.dart';
import '../nutrition/watch_nutrition_state.dart';
import '../nutrition/watch_water_state.dart';
import '../sensors/watch_sensor_recording.dart';
import '../session/watch_session_engine.dart';
import '../session/watch_records.dart';
import '../start/watch_session_start_paths.dart';
import '../start/watch_phone_preferences.dart';
import '../start/watch_phone_status.dart';
import '../start/watch_start_screen.dart';
import '../start/watch_sync_notice.dart';
import '../start/watch_sync_orchestrator.dart';
import '../start/watch_sync_progress.dart';
import '../widgets/watch_accent.dart';
import '../widgets/watch_controls.dart';
import 'wear_watch_transport.dart';

class WearApp extends StatefulWidget {
  const WearApp({
    super.key,
    required this.engine,
    required this.paths,
    required this.nutrition,
    required this.orchestrator,
    required this.transport,
    this.navigatorKey,
    this.units = const WatchUnitPreferences(),
    this.preferences,
    this.rating,
    this.bests,
    this.water,
    this.diagnostics,
    this.sensors,
    this.restAlarm,
    this.ambient,
    this.clock,
  });

  final WatchSessionEngine engine;
  final WatchSessionStartPaths paths;
  final WatchNutritionState nutrition;
  final WatchSyncOrchestrator orchestrator;
  final WearWatchTransport transport;

  /// The shell's navigator. Left null the shell makes its own; the desktop QA
  /// harness passes one so it can offer a Back button and Esc where a watch has
  /// the system swipe-back (plan 281).
  final GlobalKey<NavigatorState>? navigatorKey;

  /// The saved unit preferences the wrist reads in, as the phone wrote them.
  final WatchUnitPreferences units;

  /// The phone's synced settings. When given, the logging surface reads its
  /// units and the rest ping from them (plan 283a); left null it reads
  /// [units] as before.
  final WatchPhonePreferences? preferences;

  /// The effort-rating state (plan 285). When given, a workout ended from the
  /// menu may owe the rating, and the shell shows the question alone while one
  /// is owed; left null the shell never asks.
  final WatchEffortRatingState? rating;

  /// The phone's standing bests (plan 288). When given, the shell restores them
  /// at launch so a `bests_down` frame and the sets the wrist holds are known
  /// before the first set is logged; left null the shell holds none.
  final WatchPersonalBests? bests;

  /// The day's water (plan 290). When given, the shell restores it at launch so
  /// the phone's count and the wrist's own taps are known before the bar exists;
  /// left null the shell holds none.
  final WatchWaterState? water;

  /// The wrist's diagnostics log (plan 293). When given, the shell records the
  /// app's lifecycle and the phone's reachability in it, and (in debug and
  /// profile builds) the Start screen offers the Diagnostics screen; left null
  /// the shell records nothing.
  final DiagnosticsLog? diagnostics;

  /// The session's sensors and platform workout (plan 297). When given, the
  /// shell starts them when a session becomes active and stops them when none
  /// is; left null the wrist has no sensors, as before.
  final WatchSessionSensors? sensors;

  /// The native rest scheduler's channel (plan 336). When given, the shell keeps
  /// it in step with the running rest so the ping plays with the wrist down; left
  /// null the rest screen pings from its own tick, as before.
  final WatchRestAlarmChannel? restAlarm;

  /// The always-on display's state (plan 336b); null never dims.
  final WatchAmbientSource? ambient;

  /// The clock the Start screen's entries-waiting line reads (plan 322,
  /// D-32207); left null it is the real UTC time. A test hands the clock its
  /// engine uses.
  final DateTime Function()? clock;

  /// The copy the wrist shows while it restores what it holds.
  static const String loadingLabel = 'OmniTrain';

  /// The bottom button that opens the exercise menu (plan 281, D-28101).
  static const String menuLabel = WatchMenuCopy.menuLabel;

  @override
  State<WearApp> createState() => WearAppState();
}

/// Public so a test can drive the shell the way the platform does.
class WearAppState extends State<WearApp> with WidgetsBindingObserver {
  static const Duration _tick = Duration(seconds: 1);

  /// How long one sensor start or stop may take before the lane moves on: a
  /// native call that never answers must not keep every later session's sensors
  /// from starting (plan 297 D-29704).
  static const Duration _sensorStepTimeout = Duration(seconds: 5);

  late final WatchLoggingState _logging = WatchLoggingState(
    engine: widget.engine,
    units: widget.units,
    unitsProvider: widget.preferences == null
        ? null
        : () => widget.preferences!.units,
    bests: widget.bests,
    sensors: widget.sensors?.recorder,
    workoutNotice: () => widget.sensors?.workoutOpenFailed ?? false,
    diagnostics: widget.diagnostics,
  );

  late final WatchMenuState _menu = WatchMenuState(
    engine: widget.engine,
    paths: widget.paths,
    rating: widget.rating,
    logging: _logging,
  );

  /// Keeps the native rest scheduler in step with the running rest (plan 336).
  late final WatchRestAlarm? _restAlarm = widget.restAlarm == null
      ? null
      : WatchRestAlarm(widget.restAlarm!, onFire: _logging.noteNativeRestPing);

  /// The ambient flag the rest screen dims by (plan 336b): null when the shell
  /// was built without a source, so the rest never dims.
  late final WatchAmbientState? _ambient = widget.ambient == null
      ? null
      : WatchAmbientState(widget.ambient!);

  /// The summary a workout the wrist ended owes (plan 292): noted on every
  /// surface build, shown after the effort question.
  late final WatchWorkoutSummaryState _summary = WatchWorkoutSummaryState(
    engine: widget.engine,
    heartRateOff: () =>
        widget.sensors?.recorder.heartRateAccess ==
        WatchSensorPermission.denied,
    workoutFailed: () => widget.sensors?.workoutOpenFailed ?? false,
  );

  /// The shell's own navigator: the shell is above the `MaterialApp` it builds,
  /// so its `context` has no navigator (the nutrition push needed this too).
  late final GlobalKey<NavigatorState> _navigator =
      widget.navigatorKey ?? GlobalKey<NavigatorState>();

  Timer? _ticker;
  bool _ready = false;

  /// Bumped after every arrival from the phone; the Start screen clears its
  /// missing-routine sentence when it changes (plan 340, D-34006).
  int _arrivals = 0;

  /// Whether the up-front Health questions were put this run (plan 339): once
  /// per launch, whatever number of times the shell boots.
  bool _askedHealthAccess = false;

  /// The id of the session the sensors were started for, or null when they are
  /// stopped (plan 297 D-29704): a session is started once, whatever number of
  /// times the shell asks.
  String? _sensedSession;

  /// The end of the last sensor start or stop: the next one runs after it, so a
  /// stop never overtakes the start it follows.
  Future<void> _sensorLane = Future<void>.value();

  /// The last reachability the shell wrote to the log, so a change is one line
  /// and a steady answer is none.
  bool? _lastReachable;

  /// The last link-problem answer written to the log (plan 335, D-33503).
  bool? _lastLinkProblem;

  /// The sync window the Start screen follows (plan 322, D-32206): the tick
  /// runs only while a sync is active (at most the 20 s cap), so an idle Start
  /// surface still runs no timer.
  Timer? _syncWatch;
  bool _isSyncing = false;
  bool _manualSyncPending = false;
  bool _syncNoAnswer = false;
  static const Duration _syncWatchTick = Duration(milliseconds: 500);

  /// The one-shot timer for the instant the entries-waiting line starts to show
  /// (plan 322, D-32207): never periodic, so an idle Start surface runs no
  /// ticker.
  Timer? _noticeTimer;

  DateTime _now() => (widget.clock ?? () => DateTime.now().toUtc())();

  /// The entries-waiting line for this build, or null.
  String? get _syncNotice => deriveSyncNotice(
    pending: widget.engine.unconfirmedObservations,
    reachability: widget.transport.reachability,
    now: _now(),
  );

  /// Sets (or clears) the one-shot timer for the next instant the line changes
  /// on its own: when the oldest waiting entry reaches the grace. Called where
  /// the pending set or the reachability can change.
  void _scheduleNoticeCheck() {
    _noticeTimer?.cancel();
    _noticeTimer = null;
    final deadline = syncNoticeDeadline(
      pending: widget.engine.unconfirmedObservations,
      reachability: widget.transport.reachability,
    );
    if (deadline == null) return;
    final wait = deadline.difference(_now());
    if (wait <= Duration.zero) return;
    _noticeTimer = Timer(wait, () {
      _noticeTimer = null;
      if (mounted) setState(() {});
    });
  }

  /// Whether the shell's once-a-second rebuild is running: true while a session
  /// is active, false on an idle start surface (plan 281: a test reads it).
  @visibleForTesting
  bool get isTicking => _ticker != null;

  /// Whether the 500 ms sync-window tick is running (plan 322, D-32206): true
  /// only while a sync waits for the phone's replies, never on an idle Start
  /// surface.
  @visibleForTesting
  bool get isFollowingSync => _syncWatch != null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.rating?.addListener(_ratingChanged);
    widget.transport.onIncoming(_onFrame);
    widget.transport.onReachabilityChanged = _reachabilityChanged;
    unawaited(_boot());
    unawaited(_ambient?.start());
  }

  @override
  void dispose() {
    _ambient?.dispose();
    _ticker?.cancel();
    _syncWatch?.cancel();
    _noticeTimer?.cancel();
    _restAlarm?.sync(null);
    final sensors = widget.sensors;
    if (sensors != null && _sensedSession != null) {
      _sensedSession = null;
      _inSensorLane(sensors.stop);
    }
    WidgetsBinding.instance.removeObserver(this);
    widget.transport.onReachabilityChanged = null;
    unawaited(widget.transport.close());
    widget.rating?.removeListener(_ratingChanged);
    super.dispose();
  }

  /// D-28006: the resumed app catches the wrist up, the trigger the Apple shell
  /// maps from its own scene phase.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    widget.diagnostics?.note(
      'scene',
      detail: switch (state) {
        AppLifecycleState.resumed => 'active',
        AppLifecycleState.inactive => 'inactive',
        _ => 'background',
      },
    );
    if (state == AppLifecycleState.resumed) {
      unawaited(_restAlarm?.collect() ?? Future<void>.value());
      widget.paths.phoneReachable = widget.transport.isPhoneReachable;
      unawaited(_catchUp());
    }
  }

  /// The launch sequence: restore, then take whatever the phone already sent.
  Future<void> _boot() async {
    try {
      await widget.sensors?.recoverInProgress(
        storedSession: widget.engine.peekStoredSession,
      );
      // Plan 338 (Apple plan 207): a workout that is over and fully synced,
      // beyond the newest 20, leaves the store before the engine reads it.
      await _pruneAtLaunch(widget.engine.pruneSettledSessions);
      await widget.engine.restore();
      // The launch prune of raw readings the phone has taken in full (Apple
      // D-15601); the receipt handler does the same as receipts arrive.
      await _pruneAtLaunch(widget.engine.pruneSettledSensorSamples);
      await widget.paths.restore();
      await widget.nutrition.restore();
      await widget.preferences?.restore();
      await widget.rating?.restore();
      await widget.bests?.restore();
      await widget.water?.restore();
    } on Object catch (error, stack) {
      debugPrint('OmniTrain wrist restore failed: $error\n$stack');
    } finally {
      if (mounted) {
        setState(() {
          _ready = true;
          // The restored session may already be active: bring the shell's
          // once-a-second rebuild up with it.
          _syncTicker();
        });
      }
    }
    unawaited(_askHealthAccess());
    await widget.transport.start();
    if (!mounted) return;
    _trackReachability();
    widget.paths.phoneReachable = widget.transport.isPhoneReachable;
    setState(() {});
    await _catchUp();
  }

  /// One launch prune; a failed one is logged and never keeps the wrist from
  /// opening (plan 338).
  Future<void> _pruneAtLaunch(Future<List<String>> Function() prune) async {
    try {
      await prune();
    } on Object catch (error, stack) {
      debugPrint('OmniTrain wrist prune failed: $error\n$stack');
    }
  }

  /// Asks heart rate, then physical activity, when the app first opens (plan
  /// 339, D-33901; Apple `ContentView` asks when the Start screen first shows).
  /// Not awaited by the launch: the user may take as long as they like to
  /// answer. A workout restored as still running asked when it started, so a
  /// launch with one asks nothing. Notifications and location keep their own
  /// moments (D-33903, D-33904).
  Future<void> _askHealthAccess() async {
    final sensors = widget.sensors;
    if (sensors == null || _askedHealthAccess || !mounted) return;
    _askedHealthAccess = true;
    if (widget.engine.session?.status == WatchSessionStatus.active) return;
    try {
      await sensors.askHealthAccess();
    } on Object catch (error) {
      debugPrint('OmniTrain wrist health access: $error');
    }
    if (mounted) setState(() {});
  }

  Future<void> _onFrame(Map<String, Object?> frame) async {
    if (WatchTransportRequest.nameOf(frame) == WatchTransportRequest.snapshot) {
      await widget.orchestrator.answerSnapshotRequest();
      return;
    }
    final type = frame['type'];
    if (type is String && WatchSyncProgressCopy.replyTypes.contains(type)) {
      _syncNoAnswer = false;
    }
    await widget.orchestrator.receive(frame);
    _arrivals++;
    if (mounted) setState(_syncTicker);
  }

  /// The surfaces follow the engine, as they do on the Apple wrist: while a
  /// session runs, one rebuild a second keeps the countdown and the rest screen
  /// honest. With nothing running there is nothing to tick.
  void _syncTicker() {
    _restAlarm?.sync(_logging.restAlarmPlan());
    _scheduleNoticeCheck();
    _syncSensors();
    final active = widget.engine.session?.status == WatchSessionStatus.active;
    if (active && _ticker == null) {
      _ticker = Timer.periodic(_tick, (_) => _refresh());
    } else if (!active && _ticker != null) {
      _ticker!.cancel();
      _ticker = null;
    }
  }

  /// Starts the sensors for a session that just became active and stops them
  /// when none is (plan 297 D-29704). Every path that changes the active session
  /// passes through [_syncTicker], so this is the one place it is decided.
  void _syncSensors() {
    final sensors = widget.sensors;
    if (sensors == null) return;
    final session = widget.engine.session;
    if (session != null && session.status == WatchSessionStatus.active) {
      if (_sensedSession == session.sessionId) {
        // Already running: the user may have reached an exercise that calls for
        // location (plan 319, D-31909). The step reads the engine's session when
        // it runs, so a lane that was waiting sees where the user is NOW; the
        // recorder's latch makes the repeated calls cost two field reads.
        _inSensorLane(() async {
          final current = widget.engine.session;
          if (current != null &&
              current.status == WatchSessionStatus.active &&
              current.sessionId == _sensedSession) {
            await sensors.sessionChanged(current);
          }
        });
        return;
      }
      _sensedSession = session.sessionId;
      _inSensorLane(() => sensors.start(session));
    } else if (_sensedSession != null) {
      _sensedSession = null;
      _inSensorLane(sensors.stop);
    }
  }

  /// One start or stop at a time, in order. A failure is reported and never
  /// thrown: logging never depends on a sensor.
  void _inSensorLane(Future<void> Function() step) {
    _sensorLane = _sensorLane
        .then((_) => step().timeout(_sensorStepTimeout))
        .catchError((Object error, StackTrace stack) {
          debugPrint('OmniTrain wrist sensors: $error');
        });
  }

  /// The platform's answer about the phone changed: redraw (an idle Start
  /// surface has no ticker). `_refresh` also writes the `reachability` log line
  /// and keeps `paths.phoneReachable` in step. A phone back in reach catches the
  /// wrist up by itself (plan 335, D-33501; Apple `ContentView.swift` 283-293):
  /// not awaited, and the gate and the in-flight guard live in the
  /// orchestrator's `catchUp`.
  void _reachabilityChanged() {
    if (mounted) {
      final wasReachable = _lastReachable == true;
      setState(_refresh);
      _scheduleNoticeCheck();
      // Only the edge to reachable catches up: a change of the link problem
      // alone, with the phone already in reach, does not.
      if (widget.transport.isPhoneReachable && !wasReachable) {
        unawaited(_catchUp());
      }
    }
  }

  void _refresh() {
    _restAlarm?.sync(_logging.restAlarmPlan());
    _trackReachability();
    final reachable = widget.transport.isPhoneReachable;
    if (widget.paths.phoneReachable != reachable) {
      widget.paths.phoneReachable = reachable;
    }
    if (!mounted) return;
    // In the always-on display the rest shows whole minutes, so the per-second
    // rebuild waits for the minute to move (plan 336b, D-33611).
    if (_ambient?.value == true && _logging.isResting) {
      final minute = (_logging.restElapsedSeconds() ?? 0) ~/ 60;
      if (_ambientMinute == minute) return;
      _ambientMinute = minute;
    } else {
      _ambientMinute = null;
    }
    setState(() {});
  }

  /// The whole minute the shell last rebuilt for while dimmed; null when not dimmed.
  int? _ambientMinute;

  Future<void> _endRest() async {
    await _logging.endRest();
    if (!mounted) return;
    setState(_syncTicker);
  }

  /// Done on the summary: it is taken away and the shell redraws.
  void _dismissSummary() {
    if (mounted) setState(_summary.dismissPending);
  }

  /// What the menu did that the surfaces must follow: a jump, an add, an End or
  /// a Discard (the session may now be over, so the ticker re-reads it).
  void _menuChanged() {
    if (mounted) setState(_syncTicker);
  }

  /// The owed question changed (an End owed one, an answer, a Skip): the shell
  /// redraws, and re-reads whether anything still ticks.
  void _ratingChanged() {
    if (mounted) setState(_syncTicker);
  }

  void _openMenu() {
    _navigator.currentState?.push(
      MaterialPageRoute<void>(
        builder: (context) =>
            WatchMenuScreen(state: _menu, onChanged: _menuChanged),
      ),
    );
  }

  /// Starts following the orchestrator's sync window: the spinner stays while
  /// it is active; the tick ends itself with the window, and at the end of a
  /// manual sync records whether the phone never answered.
  void _followSync() {
    _syncWatch?.cancel();
    _syncWatch = null;
    if (!mounted) return;
    final progress = widget.orchestrator.progress;
    _isSyncing = progress.isActive();
    if (!_isSyncing) return;
    _syncWatch = Timer.periodic(_syncWatchTick, (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (progress.isActive()) return;
      timer.cancel();
      _syncWatch = null;
      setState(() {
        _isSyncing = false;
        if (_manualSyncPending) {
          _manualSyncPending = false;
          _syncNoAnswer = progress.endedWithoutAnswer();
        }
      });
    });
  }

  /// A catch-up (launch, resume): the window opens inside the orchestrator's
  /// `sync` when the phone is reachable, so the spinner follows it.
  Future<void> _catchUp() async {
    final running = widget.orchestrator.catchUp(
      reachable: widget.transport.isPhoneReachable,
    );
    _followSync();
    if (mounted) setState(() {});
    await running;
  }

  Future<void> _requestSync() async {
    _manualSyncPending = true;
    _syncNoAnswer = false;
    // The button asks for everything, so it is the way out when the phone's
    // "nothing changed" answer is wrong; the automatic catch-ups keep asking
    // for what changed (plan 335, D-33502; Apple plan 62).
    final syncing = widget.orchestrator.sync(reconnect: false);
    _followSync();
    if (mounted) setState(() {});
    await syncing;
    if (mounted) setState(_refresh);
  }

  void _openNutrition() {
    _navigator.currentState?.push(
      MaterialPageRoute<void>(
        builder: (context) => Scaffold(
          body: SafeArea(
            child: WatchNutritionScreen(
              state: widget.nutrition,
              water: widget.water,
            ),
          ),
        ),
      ),
    );
  }

  /// The debugging screen, offered only in debug and profile builds (plan 177's
  /// rule): the log itself records in every build.
  void _openDiagnostics() {
    final log = widget.diagnostics;
    if (log == null) return;
    _navigator.currentState?.push(
      MaterialPageRoute<void>(
        builder: (context) => WatchDiagnosticsScreen(
          log: log,
          onSend: () => widget.transport.sendDiagnostics(log.rawText()),
        ),
      ),
    );
  }

  /// Writes the phone's reachability to the log when it differs from the last
  /// answer written.
  void _trackReachability() {
    final reachable = widget.transport.isPhoneReachable;
    if (_lastReachable != reachable) {
      _lastReachable = reachable;
      widget.diagnostics?.note(
        'reachability',
        detail: reachable ? 'reachable' : 'unreachable',
      );
    }
    final problem = widget.transport.isLinkUnavailable;
    if (_lastLinkProblem != problem) {
      _lastLinkProblem = problem;
      widget.diagnostics?.note('link_problem', detail: problem ? 'true' : 'false');
    }
  }

  void _started(WatchSessionRecord session) {
    setState(_syncTicker);
  }

  /// The Start screen gave up an empty session (the picker was closed without
  /// a pick): the shell stops showing it (plan 314 D-31410).
  void _sessionCancelled() {
    if (!mounted) return;
    setState(_syncTicker);
  }

  /// The theme the shell wears, cached by the accent string it was built from:
  /// the shell rebuilds every second while a session runs, and a new theme per
  /// tick would re-theme the whole tree each second (plan 286, D-28602).
  String? _themeHex;
  ThemeData? _theme;

  ThemeData _themeFor(String? hex) {
    final cached = _theme;
    if (cached != null && _themeHex == hex) return cached;
    final accent = WatchAccent.worn(hex);
    final scheme = ThemeData(
      brightness: Brightness.dark,
    ).colorScheme.copyWith(primary: accent.color, onPrimary: accent.labelColor);
    final built = ThemeData(useMaterial3: true, colorScheme: scheme);
    _themeHex = hex;
    _theme = built;
    return built;
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: _navigator,
      title: WearApp.loadingLabel,
      debugShowCheckedModeBanner: false,
      theme: _themeFor(widget.preferences?.accentColorHex),
      home: Builder(
        builder: (context) =>
            Scaffold(body: SafeArea(child: _surface(context))),
      ),
    );
  }

  Widget _surface(BuildContext context) {
    // While the wrist restores what it holds it paints the Start screen at once,
    // as the Apple wrist does, and ignores taps until the restore ends (plan 340,
    // D-34006).
    if (!_ready) return IgnorePointer(child: _startScreen());

    // The summary reads the engine's session on every build (plan 292): a
    // workout this process saw active and the wrist then ended owes one.
    _summary.note(widget.engine.session);

    final rating = widget.rating;
    if (rating != null && rating.isPromptOwed) {
      return WatchEffortRatingScreen(state: rating);
    }

    final summary = _summary.pending;
    if (summary != null) {
      return WatchWorkoutSummaryScreen(
        summary: summary,
        onDone: _dismissSummary,
        note: _summary.pendingNote,
      );
    }

    final session = widget.engine.session;
    if (session != null && session.status == WatchSessionStatus.active) {
      final surface = _logging.isResting
          ? WatchRestScreen(
              state: _logging,
              advance: _menu.jump,
              onNext: _endRest,
              pingArmed: () => _restAlarm?.isArmed ?? false,
              ambient: _ambient,
            )
          : WatchLoggingPager(
              menu: _menu,
              logging: _logging,
              onMoved: _menuChanged,
            );
      return Column(
        children: [
          Expanded(child: surface),
          TextButton(
            style: ButtonStyle(
              shape: WidgetStateProperty.all(
                RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(
                    OmniTheme.buttonUtilityRadius,
                  ),
                ),
              ),
              minimumSize: WatchLayout.isCompact(context)
                  ? WidgetStateProperty.all(
                      const Size.fromHeight(WatchLayout.compactMenuHeight),
                    )
                  : null,
              padding: WatchLayout.isCompact(context)
                  ? WidgetStateProperty.all(EdgeInsets.zero)
                  : null,
              tapTargetSize: WatchLayout.isCompact(context)
                  ? MaterialTapTargetSize.shrinkWrap
                  : null,
            ),
            onPressed: _openMenu,
            child: const Text(WearApp.menuLabel),
          ),
        ],
      );
    }

    return _startScreen();
  }

  Widget _startScreen() {
    return WatchStartScreen(
      paths: widget.paths,
      revision: _arrivals,
      onSessionStarted: _started,
      onSessionCancelled: _sessionCancelled,
      onOpenNutrition: _openNutrition,
      onRequestSync: _requestSync,
      phoneStatus: WatchPhoneStatus(widget.transport.reachability),
      isSyncing: _isSyncing,
      phoneProblem: widget.transport.isLinkUnavailable
          ? WatchStartConnectionCopy.linkUnavailableLabel
          : _syncNoAnswer
          ? WatchStartConnectionCopy.syncNoAnswerLabel
          : null,
      syncNotice: _syncNotice,
      healthAccessOff: widget.sensors?.healthAccessOff ?? false,
      onOpenDiagnostics: widget.diagnostics != null && kDiagnosticsEntryVisible
          ? _openDiagnostics
          : null,
    );
  }
}
