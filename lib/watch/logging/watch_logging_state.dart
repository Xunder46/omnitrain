/// The value screen's state: the effort the session is on, the values the user
/// has dialled in, and the observation that comes out of confirming them.
///
/// Plan: `docs/plans/2026-07-13-07-a2-watch-wrist-logging-surfaces-plan.md`,
/// scenarios S-001 to S-006 and S-008.
///
/// Everything the screen shows is derived — from the slot the engine is on, the
/// observations already logged against it, and the timers it is running. The
/// only thing held in memory is an edit the user has made but not yet
/// confirmed, which is not data yet: a kill mid-turn costs a turn, never an
/// entry. The event this builds is the protocol's `observations_up` event
/// verbatim, so confirming goes straight to the engine's `appendObservation`
/// with nothing translated in between.
library;

import 'dart:math' as math;

import 'package:uuid/uuid.dart';

import '../../core/constants/capability.dart';
import '../../core/constants/effort_defaults.dart';
import '../../core/constants/metric_ids.dart';
import '../../core/constants/modality_config.dart';
import '../../core/constants/modality_display.dart';
import '../../core/services/diagnostics_log.dart';
import '../../core/utils/date_utils.dart';
import '../../core/utils/unit_formatter.dart';
import '../sensors/watch_sensor_notice_copy.dart';
import '../sensors/watch_sensor_recording.dart';
import '../session/watch_records.dart';
import '../session/watch_sensor_summaries.dart';
import '../session/watch_session_engine.dart';
import '../session/watch_timer_math.dart';
import '../start/watch_routine_catalog.dart';
import 'watch_metric_stepping.dart';
import 'watch_personal_bests.dart';
import 'watch_rest_alarm.dart';
import 'watch_rest_labels.dart';
import 'watch_timer_haptics.dart';

/// The effort kinds a value screen can be, in the protocol's vocabulary. A hold
/// is a `drill` to the data layer and a `hold` on the wire, which is why both
/// names appear here.
abstract final class WatchEffortKind {
  static const String set = 'set';
  static const String timed = 'timed';
  static const String round = 'round';
  static const String drill = 'drill';

  /// Every kind a slot may declare, so a value that is not one of them is not
  /// mistaken for the routine's intent.
  static const List<String> declared = [set, timed, round, drill];

  /// The `observations_up` event a surface of this kind emits.
  static String eventKind(String effortKind) =>
      effortKind == drill ? 'hold' : effortKind;

  /// The kind a session's modality logs as: the phone's own table
  /// (`ModalityConfig.effortKind`). Null for no modality or a key the table
  /// does not name, so such a slot resolves from its capabilities as before
  /// (plan 314, the Apple `WatchEffortKind.forModality`).
  static String? forModality(String? modality) => switch (modality) {
    'cardio_endurance' => timed,
    'resistance_lifting' => set,
    'isometric_stretching' => drill,
    'sports' => round,
    _ => null,
  };

  /// The capability order that decides a slot's kind when it declares none: the
  /// phone's own precedence (moved here from `WatchLoggingState`, plan 316).
  static const List<String> kindPrecedence = [
    ExerciseCapability.hold,
    ExerciseCapability.rounds,
    ExerciseCapability.reps,
    ExerciseCapability.sets,
    ExerciseCapability.load,
    ExerciseCapability.time,
    ExerciseCapability.distance,
  ];

  /// The kind a slot is: the kind it declares when that is a valid one, else the
  /// kind its capabilities resolve to, else a set. One resolver for the logging
  /// surface and the rest labels, so the two cannot drift (plan 316, D-31602).
  static String ofSlot(Map<String, Object?>? slot) {
    final declared = slot?['effortKind'];
    if (declared is String && WatchEffortKind.declared.contains(declared)) {
      return declared;
    }
    final capabilities = ((slot?['capabilities'] as List?) ?? const [])
        .whereType<String>()
        .toList();
    for (final capability in kindPrecedence) {
      if (capabilities.contains(capability)) {
        return ModalityConfig.effortKindFromMetric(capability);
      }
    }
    return set;
  }
}

/// One adjustable value on a logging surface. [value] is canonical — the unit
/// the protocol and the store speak — while [displayValue] is what the wrist
/// prints, already converted through `UnitFormatter`.
class WatchMetricField {
  const WatchMetricField({
    required this.metricKey,
    required this.label,
    required this.value,
    required this.displayValue,
    required this.step,
    required this.unitLabel,
    this.isMeasured = false,
  });

  /// One of [WatchMetricKey].
  final String metricKey;

  /// The phone's word for it, so the wrist never invents a synonym.
  final String label;

  final double value;
  final String displayValue;

  /// Canonical change per rotary detent.
  final double step;

  final String unitLabel;

  /// Whether a sensor is keeping this value, rather than the user.
  ///
  /// A measured value is not dial-able: the row shows what the sensor read, and
  /// the surface leaves its controls inert so a stray turn cannot replace a
  /// measurement with a guess (S-002).
  final bool isMeasured;

  @override
  String toString() => 'WatchMetricField($metricKey: $displayValue $unitLabel)';
}

/// The pace floor: below this, a first fix a few metres from the start would
/// print a number that is not a pace at all.
///
/// The value is not the wrist's to choose — `watch/contract/watch_sensor_contract.json`
/// carries it and both clients' suites assert against it, so the two cannot
/// disagree about when a pace appears.
abstract final class WatchSensorPace {
  static const double minDistanceMeters = 50;
}

/// What the sensors are reading, as the wrist prints it: the beat, the distance
/// in the saved unit, and the pace it is being covered at.
///
/// Three strings ready to render, not measurements — the raw values are
/// [WatchSensorReadings], which the sensors layer owns.
class WatchSensorLabels {
  const WatchSensorLabels({
    this.heartRate,
    this.distance,
    this.pace,
    this.activeEnergy,
  });

  /// Nothing to show — what a session with no sensors stays at.
  static const WatchSensorLabels none = WatchSensorLabels();

  /// Beats per minute, without a unit: the label beside it says what it is.
  final String? heartRate;

  /// Distance in the saved display unit.
  final String? distance;

  /// Minutes per display unit of distance.
  final String? pace;

  /// The burned total as the rest screen prints it (`96 kcal burned`), only once
  /// at least half a kilocalorie has been measured (plan 305, D-30506).
  final String? activeEnergy;
}

/// The wrist's own preset for a period's length when neither the wrist nor the
/// phone set one (Apple `WatchLoggingDefaults`, plan 330 D-33003).
abstract final class WatchLoggingDefaults {
  static const int roundDurationSeconds = 180;
}

/// The value screen for the effort the session is currently on.
class WatchLoggingState {
  WatchLoggingState({
    required WatchSessionEngine engine,
    DateTime Function()? clock,
    String Function()? idFactory,
    WatchUnitPreferences units = const WatchUnitPreferences(),
    WatchUnitPreferences Function()? unitsProvider,
    WatchSensorRecorder? sensors,
    WatchPersonalBests? bests,
    bool Function()? workoutNotice,
    DiagnosticsLog? diagnostics,
    int? roundPresetMs,
  }) : _engine = engine,
       _clock = clock ?? _utcNow,
       _newId = idFactory ?? _uuid,
       _fixedUnits = units,
       _unitsProvider = unitsProvider,
       _sensors = sensors,
       _bests = bests,
       _diagnostics = diagnostics,
       _workoutNotice = workoutNotice ?? _never,
       _presetRoundMs = roundPresetMs ?? WatchLoggingDefaults.roundDurationSeconds * 1000;

  static const Uuid _uuidV4 = Uuid();

  static DateTime _utcNow() => DateTime.now().toUtc();

  static String _uuid() => _uuidV4.v4();

  /// Values the user has dialled in but not confirmed, by exercise slot and
  /// then metric key. Cleared on confirm, at which point the values come back
  /// from the logged observation (for a set) or start fresh (for measured
  /// work).
  ///
  /// The slot is part of the key so an unconfirmed value belongs to the
  /// exercise it was dialled on, not to whichever exercise the session moves to
  /// next (D-5).
  final Map<String, Map<String, double>> _dialled = {};

  final WatchSessionEngine _engine;
  final DateTime Function() _clock;
  final String Function() _newId;

  /// The wrist's own preset for a period's length, when neither the wrist nor
  /// the phone set one (plan 330, D-33003).
  final int _presetRoundMs;

  /// The period lengths dialled on this wrist, by `sessionExerciseId`, in whole
  /// seconds; kept per slot so a length carries to the slot's next period and
  /// never to another; a Log clears `_dialled` so the length cannot live there
  /// (plan 330, D-33003).
  final Map<String, int> _roundLengthOverrideSecs = {};

  /// The session's live sensors, when the surface is wired to them. A surface
  /// with none behaves exactly as before: every value is the user's to dial.
  final WatchSensorRecorder? _sensors;

  /// The phone's standing bests, when the shell holds them (plan 288). With none
  /// no log is ever a record.
  final WatchPersonalBests? _bests;

  /// Whether the platform workout failed to start for this session (plan 319,
  /// D-31905): the shell hands in the question, so a surface with no workout
  /// behind it never reports one.
  final bool Function() _workoutNotice;

  static bool _never() => false;

  /// The wrist's diagnostics log (plan 321, D-32101), when the shell holds one.
  /// With none, the two notes below do nothing.
  final DiagnosticsLog? _diagnostics;

  /// Writes one `rest_ping` line for a ping the rest screen is about to play
  /// (plan 321, D-32102): the multiple of the interval it stands for, the rest's
  /// elapsed whole seconds as of now, and how late that was. Nothing without a
  /// log; the log's own `note` never throws.
  void noteRestPing({required int boundarySeconds}) {
    final log = _diagnostics;
    if (log == null) return;
    final elapsed = restElapsedSeconds() ?? boundarySeconds;
    log.note(
      'rest_ping',
      session: _engine.session?.sessionId,
      detail:
          'boundary=${boundarySeconds}s elapsed=${elapsed}s '
          'late=${elapsed - boundarySeconds}s',
    );
  }

  /// Writes one `countdown_alert` line for a countdown tap the logging screen is
  /// about to play (plan 321, D-32103): the timer's kind and how many whole
  /// milliseconds after the countdown's completion instant the tap is played,
  /// never negative.
  void noteCountdownAlert(WatchTimerMilestone milestone) {
    final log = _diagnostics;
    if (log == null) return;
    final late = _clock().difference(milestone.at).inMilliseconds;
    log.note(
      'countdown_alert',
      session: _engine.session?.sessionId,
      detail: 'timer=${milestone.kind} late=${late < 0 ? 0 : late}ms',
    );
  }

  /// Writes one `rest_ping` line for a ping the native scheduler played while
  /// the screen was not ticking (plan 336, D-33604): the multiple it stands for
  /// and how many milliseconds after its due instant it played. The screen's own
  /// lines carry no `path` word.
  void noteNativeRestPing(WatchNativePing ping) {
    _diagnostics?.note(
      'rest_ping',
      session: _engine.session?.sessionId,
      detail:
          'boundary=${ping.boundarySeconds}s late=${ping.lateMs}ms path=native',
    );
  }

  /// How long the "New PR" banner stays up (plan 289, D-28901); the banner's
  /// copy class reads the same number.
  static const Duration personalRecordWindow = Duration(seconds: 4);

  bool _lastLogWasPersonalRecord = false;
  DateTime? _personalRecordBannerUntil;

  /// Whether the last log beat the standing best: what the record's tap reads.
  bool get lastLogWasPersonalRecord => _lastLogWasPersonalRecord;

  /// When the banner's window ends, or null before the first record. A second
  /// record restarts it.
  DateTime? get personalRecordBannerUntil => _personalRecordBannerUntil;

  /// Whether the "New PR" banner is still up at [instant]: strictly before the
  /// expiry, so it is visible just short of the window and gone exactly at its
  /// end. The screens read it on their own once-a-second tick.
  bool isPersonalRecordBannerVisible(DateTime instant) {
    final until = _personalRecordBannerUntil;
    return until != null && instant.isBefore(until);
  }

  final WatchUnitPreferences _fixedUnits;
  final WatchUnitPreferences Function()? _unitsProvider;

  /// The saved unit preferences the wrist reads in. When the surface is wired
  /// to the phone's settings the provider is asked on every read, so a unit the
  /// phone changed shows on the next repaint (plan 283a, D-28304); without one
  /// the units are the fixed ones the state was built with.
  WatchUnitPreferences get units => _unitsProvider?.call() ?? _fixedUnits;

  // ---------------------------------------------------------------------------
  // What the screen is showing
  // ---------------------------------------------------------------------------

  /// Whether there is an exercise in progress to log against. A session that is
  /// over — ended here or by the phone — is not a surface to log into (D-55).
  bool get canLog =>
      _engine.session?.status == WatchSessionStatus.active && _slot != null;

  /// The modality the session was started in, or null for free training.
  String? get modality => _engine.session?.modality;

  /// The engine this surface logs through.
  WatchSessionEngine get engine => _engine;

  /// The name of the exercise being logged, when there is one.
  String? get exerciseName => _slot?['name'] as String?;

  /// The newest timer of [kind], which is the one that applies.
  WatchTimerRecord? timerFor(String kind) => _engine.timerFor(kind);

  /// D-161: a rest is running and the workout is live — the watch shows its
  /// rest screen.
  bool get isResting {
    final rest = _engine.timerFor(WatchTimerKind.rest);
    return _engine.session?.status == WatchSessionStatus.active &&
        rest != null &&
        rest.state != WatchTimerState.stopped;
  }

  /// Ends the running rest at this instant (the rest screen's Next, D-161).
  ///
  /// [at] is the ending instant the caller already has — the instant the frame
  /// it is about to send reports (D-223) — and defaults to this state's clock.
  Future<void> endRest({DateTime? at}) async {
    await _engine.stopTimer(kind: WatchTimerKind.rest, at: at);
  }

  /// What the rest screen says besides the clock: the effort just done and what
  /// is next (plan 316, D-31603). Derived on every read from the ladder and the
  /// entries, so a set the phone logged during the rest is counted.
  WatchRestLabels get restLabels {
    final session = _engine.session;
    if (session == null) {
      return WatchRestLabels(
        now: exerciseName ?? WatchRestLabelCopy.noExercise,
        next: WatchRestLabelCopy.nothingNext,
      );
    }
    final kind = effortKind;
    final singular = roundsLabel.endsWith('s')
        ? roundsLabel.substring(0, roundsLabel.length - 1)
        : roundsLabel;
    return deriveRestLabels(
      sessionExercises: session.exercises,
      entries: _engine.entries,
      currentIndex: session.currentExerciseIndex,
      effortKind: kind,
      // An unplanned round stays; a planned round is counted by the pure rule
      // and moves on when its plan is met.
      nextRound: kind == WatchEffortKind.round && !_slotPlansEfforts
          ? '$singular $nextRoundNumber'
          : null,
      roundNoun: singular,
    );
  }

  /// Whether the current slot plans efforts of its own kind (a non-set slot with
  /// a whole `plannedEfforts` of one or more).
  bool get _slotPlansEfforts {
    if (effortKind == WatchEffortKind.set) return false;
    final planned = _slot?['plannedEfforts'];
    return planned is num && planned == planned.truncate() && planned >= 1;
  }

  /// The rest screen's Next (D-31604): ends the rest and, when the next line
  /// names an exercise, moves the session there through [advance] (the menu's
  /// jump). The session moves FIRST and the rest ends after it: the shell swaps
  /// the rest screen for the logger the instant the rest is over, and a logger
  /// built between the two would be built on the exercise the user just left.
  /// Returns the slot id the session was moved to, or null when it stayed.
  Future<String?> leaveRest({
    required Future<bool> Function(String slotId) advance,
  }) async {
    final target = restLabels.nextSlotId;
    String? moved;
    if (target != null && await advance(target)) moved = target;
    await endRest();
    return moved;
  }

  /// The running rest's elapsed time in whole seconds as of now, or null when
  /// none is running.
  int? restElapsedSeconds() {
    final rest = _engine.timerFor(WatchTimerKind.rest);
    if (!isResting || rest == null) return null;
    return activeElapsedMs(rest, _clock()) ~/ 1000;
  }

  /// What the always-on rest screen shows instead of the m:ss clock: whole
  /// minutes only (Apple's `dimmedRestClock`, plan 336b).
  static String dimmedRestClock(int seconds) =>
      '${math.max(0, seconds) ~/ 60} min';

  /// What the native rest scheduler should hold (plan 336, D-33602): the running
  /// rest's row, its effective start (`startedAt` plus the pauses already taken,
  /// in epoch milliseconds) and the phone's Rest Ping interval. Null when no
  /// rest runs, the rest is paused, the interval is Off (0) or the session is not
  /// active.
  WatchRestAlarmPlan? restAlarmPlan() {
    final rest = _engine.timerFor(WatchTimerKind.rest);
    final interval = units.restPingSeconds;
    if (!isResting ||
        rest == null ||
        rest.state != WatchTimerState.running ||
        interval <= 0) {
      return null;
    }
    return (
      restId: rest.recordId,
      startedAtMs:
          rest.startedAt.millisecondsSinceEpoch + rest.accumulatedPauseMs,
      intervalSeconds: interval,
    );
  }

  // ---------------------------------------------------------------------------
  // The work clock (plan 330, D-33001)
  // ---------------------------------------------------------------------------

  /// Whether the current effort is timed work rather than a set.
  bool get isTimedWork => effortKind != WatchEffortKind.set;

  /// The stored timer kind the current effort's clock is, or null for a set.
  String? get workTimerKind => switch (effortKind) {
    WatchEffortKind.timed => WatchTimerKind.elapsed,
    WatchEffortKind.drill => WatchTimerKind.hold,
    WatchEffortKind.round => WatchTimerKind.round,
    _ => null,
  };

  /// The running work clock, or null when none runs, a phone message put it on
  /// another slot, or the session is not one to log into. Derived from the
  /// stored timer rows, never counted here, so a state built after a relaunch
  /// reads the same clock. A clock the wrist started stays the running one
  /// across a jump to another exercise; one a phone message wrote is the clock
  /// of the slot it names only.
  WatchTimerRecord? get workTimer {
    final kind = workTimerKind;
    if (!canLog || kind == null) return null;
    final timer = _engine.timerFor(kind);
    if (timer == null || timer.state == WatchTimerState.stopped) return null;
    final slotId = timer.sessionExerciseId;
    if (_engine.isTimerFromMessage(timer) &&
        slotId != null &&
        slotId != _slot?['sessionExerciseId']) {
      return null;
    }
    return timer;
  }

  /// Whether the effort's clock is running: exactly when the one button reads
  /// Log rather than Start.
  bool get isWorkRunning => workTimer != null;

  /// How long the effort has been running as of [now] (default: this state's
  /// clock), in whole seconds; 0 with no clock.
  int workElapsedSeconds({DateTime? now}) {
    final timer = workTimer;
    if (timer == null) return 0;
    return activeElapsedMs(timer, now ?? _clock()) ~/ 1000;
  }

  /// What is left of a period's countdown as of [now], or its preset before it
  /// starts; null for the kinds that count up.
  int? workRemainingSeconds({DateTime? now}) {
    if (effortKind != WatchEffortKind.round) return null;
    final timer = workTimer;
    if (timer == null) return plannedRoundMs ~/ 1000;
    final remaining = remainingMs(timer, now ?? _clock());
    return remaining == null ? null : remaining ~/ 1000;
  }

  /// How long the current period is prescribed to run, in milliseconds: the
  /// length the user dialled for this slot, else the phone's number when the
  /// slot carries one (`roundDurationSecs`, never below a second), else the
  /// wrist's preset.
  int get plannedRoundMs {
    final slotId = _slot?['sessionExerciseId'];
    if (slotId is String) {
      final dialled = _roundLengthOverrideSecs[slotId];
      if (dialled != null) return dialled * 1000;
    }
    final seconds = WatchCatalogExercise.roundSeconds(
      _slot?['roundDurationSecs'],
    );
    if (seconds != null) return seconds * 1000;
    return _presetRoundMs;
  }

  /// Starts the effort's clock: the only way timed work begins, and, like Log,
  /// the way a running rest is left (the rest ends at the Start instant). A
  /// no-op for a set and when the clock already runs. The Apple guard against a
  /// focus ahead of the engine has no twin here: the Dart pager has no focus
  /// (plan 330 D-33008).
  Future<void> startWork() async {
    final kind = workTimerKind;
    if (!canLog || !isTimedWork || kind == null || isWorkRunning) return;
    final startedAt = _clock();
    if (isResting) await endRest(at: startedAt);
    await _engine.startTimer(
      kind,
      plannedDurationMs: kind == WatchTimerKind.round ? plannedRoundMs : null,
      sessionExerciseId: _slot?['sessionExerciseId'] as String?,
    );
  }

  /// Whether the one button still offers Start: timed work whose clock has not
  /// begun. A set is never awaiting a start.
  bool get isAwaitingStart => isTimedWork && !isWorkRunning;

  /// What the one button says: `Start` until the effort's clock runs, then
  /// `Log`; always `Log` for a set.
  String get primaryTitle => isAwaitingStart ? 'Start' : 'Log';

  /// The big readout: null for a set; for the others the period's remaining
  /// time (its preset before Start) or the elapsed time of a count-up, as the
  /// phone prints a clock (`m:ss`, `h:mm:ss` past an hour).
  String? get workReadout {
    if (!isTimedWork) return null;
    final remaining = workRemainingSeconds();
    final seconds = remaining ?? workElapsedSeconds();
    return OmniDateUtils.formatClock(seconds * 1000);
  }

  /// The period the next log will record, in this modality's own word and
  /// singular (`Period 2`), or null for the kinds without periods.
  String? get periodLine {
    if (effortKind != WatchEffortKind.round) return null;
    final label = roundsLabel;
    final singular = label.endsWith('s')
        ? label.substring(0, label.length - 1)
        : label;
    return '$singular $nextRoundNumber';
  }

  /// The current instant, read through this state's clock, so the screen and
  /// the events it logs agree on the time.
  DateTime now() => _clock();

  // ---------------------------------------------------------------------------
  // Live sensors
  // ---------------------------------------------------------------------------

  /// Whether the distance is being measured for the user rather than dialled by
  /// them.
  bool get isMeasuringDistance => _sensors?.isMeasuringDistance ?? false;

  /// What the sensors are reading, resolved once so the whole readout costs one
  /// pass over the session's stored rows.
  WatchSensorReadings get readings =>
      _sensors?.readings ?? WatchSensorReadings.none;

  /// The readout as the wrist prints it, resolved once — one pass over the
  /// stored rows for the beat, the distance and the pace together.
  WatchSensorLabels get sensorLabels {
    final readings = this.readings;
    return WatchSensorLabels(
      heartRate: _heartRateTextFor(readings),
      distance: _distanceLabelFor(readings.distanceMeters),
      pace: _paceLabelFor(readings.distanceMeters),
      activeEnergy: _activeEnergyLabelFor(readings.activeEnergyKcal),
    );
  }

  /// The beat as the wrist prints it: `--` once it is older than
  /// [WatchSensorReadings.heartRateFresh], null when none was stored (plan 355
  /// D-35501, D-35505). Hand-built readings without a stamp, and a stamp in
  /// the future, count as fresh.
  String? _heartRateTextFor(WatchSensorReadings readings) {
    final beats = readings.heartRate;
    if (beats == null) return null;
    final stored = readings.heartRateAt;
    if (stored != null &&
        _clock().difference(stored) > WatchSensorReadings.heartRateFresh) {
      return '--';
    }
    return beats.round().toString();
  }

  /// The burned total, as the wrist prints it, and only once at least half a
  /// kilocalorie has been measured (plan 305, D-30506).
  String? _activeEnergyLabelFor(double? kilocalories) =>
      kilocalories == null || kilocalories < 0.5
      ? null
      : '${kilocalories.round()} kcal burned';

  /// The burned total as the rest screen prints it, or null when nothing worth
  /// showing has been measured.
  String? get activeEnergyLabel => sensorLabels.activeEnergy;

  /// The newest heart rate the sensors stored, or null when none has been.
  double? get heartRate => readings.heartRate;

  /// The distance covered so far, in metres, or null when nothing has measured
  /// any.
  double? get distanceMeters => readings.distanceMeters;

  /// The heart rate as the wrist prints it, without a unit: the label beside it
  /// says what the number is.
  String? get heartRateLabel => sensorLabels.heartRate;

  /// The lines that say why a sensor is silent (plan 319, D-31905): the
  /// workout-start failure first, so it shows even while no recorder is
  /// attached, then the refused location permission, only while the exercise
  /// on screen can cover distance. A refused heart-rate permission is said on
  /// the workout summary, not here. A permission the platform never asked
  /// about, or one the hardware cannot give, says nothing. Derived on every
  /// read, so a jump to a lift removes the distance line and a jump back
  /// restores it.
  List<String> get sensorNotices => [
    if (_workoutNotice()) WatchSensorNoticeCopy.noWorkout,
    if (_sensors?.locationRefusedFor(_capabilities) ?? false)
      WatchSensorNoticeCopy.noDistance,
  ];

  /// The measured distance in the saved unit, or null when nothing has been
  /// measured.
  String? get liveDistanceLabel => sensorLabels.distance;

  /// Minutes per display unit of distance, or null when there is not yet a
  /// distance and an elapsed time to divide it by.
  ///
  /// Pace is derived on read rather than stored: it is a ratio of two things the
  /// watch already keeps — the distance measured and the session's own clock —
  /// and a stored pace would be wrong the moment either moved.
  String? get paceLabel => sensorLabels.pace;

  /// The distance in the saved unit, as the wrist prints it.
  String? _distanceLabelFor(double? metres) => metres == null
      ? null
      : (metres / UnitFormatter.metresPerUnit(units.distanceUnit))
            .toStringAsFixed(1);

  /// The pace [metres] has been covered at, or null when there is not yet a
  /// distance worth dividing and a time to divide it by.
  String? _paceLabelFor(double? metres) {
    final startedAt = _engine.session?.startedAt;
    if (metres == null ||
        metres < WatchSensorPace.minDistanceMeters ||
        startedAt == null) {
      return null;
    }

    final elapsedSeconds = _clock().difference(startedAt).inSeconds;
    if (elapsedSeconds <= 0) return null;

    final unitsCovered =
        metres / UnitFormatter.metresPerUnit(units.distanceUnit);
    final secondsPerUnit = elapsedSeconds / unitsCovered;
    final clock = OmniDateUtils.formatClock((secondsPerUnit * 1000).round());
    return '$clock /${UnitFormatter.distanceLabelForUnit(units.distanceUnit)}';
  }

  /// The effort kind the current exercise is.
  ///
  /// A slot the routine produced says so itself: the routine's declared kind
  /// is what the user set up on the phone, and re-deriving it from capabilities
  /// would render a Plank in an isometric routine as something the routine
  /// never asked for. Only a slot with no declared kind — a free workout, or one
  /// the phone pushed — is resolved from its capabilities, the same way the
  /// phone decides, so the two agree without being told.
  String get effortKind => WatchEffortKind.ofSlot(_slot);

  /// The word this modality uses for a round, exactly as the phone says it
  /// (S-008).
  String get roundsLabel => ModalityDisplay.getRoundsLabel(modality);

  /// The number the next round will carry.
  int get nextRoundNumber {
    var highest = 0;
    for (final observation in _observations) {
      if (observation.payload['kind'] != 'round') continue;
      final number = observation.payload['roundNumber'];
      if (number is int && number > highest) highest = number;
    }
    return highest + 1;
  }

  /// The adjustable values for the current effort, in the order the wrist reads
  /// them. Empty when there is no exercise to log against, and, for a period,
  /// once its countdown runs (its length is what the clock is already counting).
  List<WatchMetricField> get fields {
    if (!canLog) return const [];
    if (effortKind == WatchEffortKind.round && isWorkRunning) return const [];
    return [for (final metricKey in _metricKeys) _field(metricKey)];
  }

  /// The current session's entries for the exercise being shown, with the
  /// phone's corrections folded in — what the wrist shows is the engine's
  /// projection, not the raw log.
  Iterable<WatchObservationRecord> get _observations {
    final slotId = _slot?['sessionExerciseId'];
    return _engine.entries.where(
      (observation) => observation.payload['sessionExerciseId'] == slotId,
    );
  }

  /// The set rows the phone planned for the current slot, in set order — null
  /// unless the effort is a set and the slot carries at least one row (plan 318,
  /// D-31801). The kind gate sits before every read of the key: a slot that
  /// declares another kind, or a hold, interval or round, keeps it unread, so a
  /// routine's timed effort never starts from a numbered set's values.
  List<Map<String, Object?>>? get _plannedSets {
    if (effortKind != WatchEffortKind.set) return null;
    final planned = _slot?['plannedSets'];
    if (planned is! List || planned.isEmpty) return null;
    return [
      for (final row in planned)
        row is Map ? row.cast<String, Object?>() : const <String, Object?>{},
    ];
  }

  /// How many `set` entries the current slot holds: the phone's and the wrist's
  /// own unconfirmed ones alike, which is what makes the next set the one whose
  /// index equals this count (D-31802).
  int get _setsHeld => _observations
      .where((observation) => observation.payload['kind'] == WatchObservationKind.set)
      .length;

  /// The header's `Set k of N` line, for an effort the phone planned the sets
  /// of, or null for every other effort (plan 318, D-31802). k is the set about
  /// to be logged and N the sets the slot holds: the planned rows, or k itself
  /// once the user is past them, so an extra set reads as its own last number.
  String? get setCaption {
    final planned = _plannedSets;
    if (planned == null) return null;
    final next = _setsHeld + 1;
    return 'Set $next of ${planned.length > next ? planned.length : next}';
  }

  Map<String, Object?>? get _slot => _engine.currentExercise;

  /// The slot the dialled values belong to; `""` when there is no exercise.
  String get _dialledKey => _slot?['sessionExerciseId'] as String? ?? '';

  List<String> get _capabilities =>
      ((_slot?['capabilities'] as List?) ?? const [])
          .whereType<String>()
          .toList();

  /// The metrics the effort kind calls for, minus the ones the exercise cannot
  /// fill: a run that covers no distance has no distance row. A set always
  /// offers its weight: on an exercise without `load` (a push-up, an ab wheel)
  /// it is the added weight, or, negative, the assist, as on the Apple wrist and
  /// the phone, which keeps it in the set's extra-weight row (plans 52c, 52d,
  /// 320).
  ///
  /// A timed effort has no length row (its length is its clock), and its one
  /// row is a read-only distance shown only while measured (plan 330). A
  /// period's one row is its length, and a hold keeps only Extra load.
  static const Map<String, List<String>> _metricKeysByKind = {
    WatchEffortKind.set: [WatchMetricKey.reps, WatchMetricKey.weight],
    WatchEffortKind.timed: [WatchMetricKey.distance],
    WatchEffortKind.round: [WatchMetricKey.roundDuration],
    WatchEffortKind.drill: [WatchMetricKey.extraWeight],
  };

  List<String> get _metricKeys {
    final capabilities = _capabilities;
    return [
      for (final metricKey in _metricKeysByKind[effortKind] ?? const <String>[])
        if (!(metricKey == WatchMetricKey.distance && !_isMeasured(metricKey)))
          if (_capabilityFor(metricKey) == null ||
              capabilities.contains(_capabilityFor(metricKey)))
            metricKey,
    ];
  }

  /// The metric id for a metric key.
  static String _metricIdOf(String metricKey) =>
      MetricIds.keyToMetricId[metricKey] ?? metricKey;

  /// The capability a metric depends on, or null when it can always be offered.
  static String? _capabilityFor(String metricKey) {
    switch (metricKey) {
      case WatchMetricKey.distance:
        return ExerciseCapability.distance;
      default:
        return null;
    }
  }

  WatchMetricField _field(String metricKey) {
    final measured = _isMeasured(metricKey);
    final value = measured
        ? _measuredValue(metricKey)
        : _dialled[_dialledKey]?[metricKey] ?? _initialValue(metricKey);
    return WatchMetricField(
      metricKey: metricKey,
      label: _labelFor(metricKey),
      value: value,
      displayValue: _displayValueFor(metricKey, value),
      step: WatchMetricStepping.stepFor(metricKey, units: units),
      unitLabel: _unitLabelFor(metricKey),
      isMeasured: measured,
    );
  }

  /// Whether a sensor, rather than the user, is keeping [metricKey]: the
  /// distance, only while the location subscription runs AND the running
  /// effort's own window has covered something.
  bool _isMeasured(String metricKey) =>
      metricKey == WatchMetricKey.distance &&
      isMeasuringDistance &&
      _windowDistanceMeters() > 0;

  /// The metres the running effort's own window has covered so far, or 0 before
  /// Start: nothing is measured until the effort has a clock to measure inside.
  double _windowDistanceMeters() {
    final timer = workTimer;
    if (timer == null) return 0;
    return _windowMeters(timer.startedAt, _clock());
  }

  /// The metres inside `(start, end]`, added up from the stored `gps` samples in
  /// ascending sequence order from the baseline [_cumulativeMetersAt] `start`
  /// (Swift `windowMeters`): a total smaller than the one before it means the
  /// location subscription restarted, and the new total is the metres since.
  double _windowMeters(DateTime start, DateTime end) {
    var previous = _cumulativeMetersAt(start);
    var total = 0.0;
    final samples = [
      for (final sample in _engine.sensorSamples)
        if (sample.kind == WatchSensorKind.gps &&
            sample.value.isFinite &&
            sample.recordedAt.isAfter(start) &&
            !sample.recordedAt.isAfter(end))
          sample,
    ]..sort((a, b) => a.sequence.compareTo(b.sequence));
    for (final sample in samples) {
      total += sample.value >= previous ? sample.value - previous : sample.value;
      previous = sample.value;
    }
    return total;
  }

  /// The value of the newest stored `gps` sample at or before [instant], or 0:
  /// two samples on one instant resolve to the later stored row.
  double _cumulativeMetersAt(DateTime instant) {
    WatchSensorSampleRecord? newest;
    for (final sample in _engine.sensorSamples) {
      if (sample.kind != WatchSensorKind.gps ||
          !sample.value.isFinite ||
          sample.recordedAt.isAfter(instant)) {
        continue;
      }
      if (newest != null && newest.sequence >= sample.sequence) continue;
      newest = sample;
    }
    return newest?.value ?? 0;
  }

  /// What the sensors have measured for [metricKey]: the distance is the
  /// effort's own metres, not the session total; other metrics measure nothing.
  double _measuredValue(String metricKey) =>
      metricKey == WatchMetricKey.distance ? _windowDistanceMeters() : 0;

  /// Where a value starts: what was logged last for this exercise, or what the
  /// effort kind prescribes when nothing has been.
  double _initialValue(String metricKey) {
    switch (metricKey) {
      case WatchMetricKey.rounds:
        return nextRoundNumber.toDouble();
      case WatchMetricKey.roundDuration:
        // A period's length is the planned one: there is no "last logged"
        // number to read (a round's event carries a window, not a length) and
        // the target is zero, which would print 0:00 (plan 330, D-33003).
        final countdown = _engine.timerFor(WatchTimerKind.round);
        final planned = countdown != null &&
                countdown.state != WatchTimerState.stopped
            ? countdown.plannedDurationMs
            : null;
        return planned == null
            ? plannedRoundMs / Duration.millisecondsPerSecond
            : planned / Duration.millisecondsPerSecond;
      case WatchMetricKey.distance:
        // Measured work starts empty: the next run or ride is timed from zero
        // (S-002). A hold is prescribed rather than measured, so it carries the
        // length of the last one over. A distance the sensors are keeping never
        // reaches here — [WatchLoggingState._field] resolves it first.
        if (effortKind == WatchEffortKind.timed) return 0;
        return _lastLogged(metricKey) ?? _targetFor(metricKey);
      case WatchMetricKey.duration:
        // Measured work starts empty: the next run or ride is timed from zero
        // (S-002). A hold is prescribed rather than measured, so it carries the
        // length of the last one over.
        if (effortKind == WatchEffortKind.timed) return 0;
        return _lastLogged(metricKey) ?? _targetFor(metricKey);
      default:
        // A set the phone planned the rows of starts from the row that set number
        // holds, not from what the last set logged: the prescription is the
        // phone's, and the wrist dials from it (plan 318, D-31803). Past the planned
        // rows, or for a row with no `reps`, the old chain stands; a row with no
        // `loadKg` is a planned load of 0 — never the last logged load.
        final planned = _plannedSets;
        if (planned != null) {
          final held = _setsHeld;
          if (held < planned.length) {
            final row = planned[held];
            if (metricKey == WatchMetricKey.reps) {
              final reps = row['reps'];
              if (reps is num) return reps.toDouble();
            } else if (metricKey == WatchMetricKey.weight) {
              final load = row['loadKg'];
              return load is num ? load.toDouble() : 0;
            }
          }
        }
        return _lastLogged(metricKey) ?? _targetFor(metricKey);
    }
  }

  /// What the previous effort of this kind logged for [metricKey], or null
  /// when this is the first.
  double? _lastLogged(String metricKey) {
    for (final observation in _observations.toList().reversed) {
      if (observation.payload['kind'] != _eventKind) continue;
      final value = _valueIn(observation.payload, metricKey);
      if (value != null) return value;
    }
    return null;
  }

  /// The protocol field [metricKey] lives in, read back as canonical units.
  double? _valueIn(Map<String, Object?> event, String metricKey) {
    final Object? raw;
    if (metricKey == WatchMetricKey.duration) {
      raw = _durationSecondsIn(event);
    } else {
      final field = _protocolFieldFor(metricKey);
      if (field == null) return null;
      raw = event[field];
    }

    switch (raw) {
      case final double value:
        return value;
      case final int value:
        return value.toDouble();
      default:
        return null;
    }
  }

  /// A timed or held entry's length, which the protocol carries as a window
  /// rather than as a number.
  double? _durationSecondsIn(Map<String, Object?> event) {
    final startedAt = event['startedAt'];
    final endedAt = event['endedAt'];
    if (startedAt is! String || endedAt is! String) return null;
    final window = DateTime.parse(
      endedAt,
    ).difference(DateTime.parse(startedAt));
    return window.inMilliseconds / Duration.millisecondsPerSecond;
  }

  /// The starting value `EffortDefaults` prescribes for [metricKey].
  double _targetFor(String metricKey) {
    final target = EffortDefaults.getDefaultTargets(
      effortKind,
    )[_metricIdOf(metricKey)];
    if (target is int) return target.toDouble();
    if (target is double) return target;
    return 0;
  }

  String _labelFor(String metricKey) {
    switch (metricKey) {
      case WatchMetricKey.reps:
        return ExerciseCapability.getDisplayName(ExerciseCapability.reps);
      case WatchMetricKey.weight:
        return 'Load';
      case WatchMetricKey.duration:
        return effortKind == WatchEffortKind.drill
            ? ExerciseCapability.getDisplayName(ExerciseCapability.hold)
            : 'Duration';
      case WatchMetricKey.distance:
        return ExerciseCapability.getDisplayName(ExerciseCapability.distance);
      case WatchMetricKey.rounds:
        return roundsLabel;
      case WatchMetricKey.roundDuration:
        return '${ModalityDisplay.roundNoun(modality)} length';
      case WatchMetricKey.extraWeight:
        return 'Load';
      default:
        return metricKey;
    }
  }

  String _unitLabelFor(String metricKey) {
    switch (metricKey) {
      case WatchMetricKey.reps:
      case WatchMetricKey.rounds:
        return '';
      case WatchMetricKey.weight:
      case WatchMetricKey.extraWeight:
        return UnitFormatter.weightLabelForUnit(units.weightUnit);
      case WatchMetricKey.distance:
        return UnitFormatter.distanceLabelForUnit(units.distanceUnit);
      default:
        return '';
    }
  }

  /// The value as the wrist prints it, in the saved unit.
  String _displayValueFor(String metricKey, double value) {
    switch (metricKey) {
      case WatchMetricKey.reps:
      case WatchMetricKey.rounds:
        return value.round().toString();
      case WatchMetricKey.duration:
      case WatchMetricKey.roundDuration:
        return OmniDateUtils.formatClock((value * 1000).round());
      case WatchMetricKey.weight:
      case WatchMetricKey.extraWeight:
        final converted = UnitFormatter.fromKilograms(value, units.weightUnit);
        // A signed zero is a zero: `-0.0` must not print as "-0.0".
        return (converted == 0 ? 0.0 : converted).toStringAsFixed(1);
      case WatchMetricKey.distance:
        return (value / UnitFormatter.metresPerUnit(units.distanceUnit))
            .toStringAsFixed(1);
      default:
        return value.toString();
    }
  }

  // ---------------------------------------------------------------------------
  // Input
  // ---------------------------------------------------------------------------

  /// Applies [detents] rotary steps to [metricKey] — positive turns the value
  /// up. A rotary turn passes `fine: true` (one fine step per detent); the
  /// minus and plus buttons leave it false and keep the quick step. An unknown
  /// metric, or one the exercise does not carry, does nothing —
  /// and neither does a metric a sensor is keeping: a measurement outranks a
  /// dial, so the row is read-only while it is being measured (S-002).
  ///
  /// Returns whether the value moved, so a rotary turn ticks only when it did.
  bool adjust(String metricKey, double detents, {bool fine = false}) {
    final field = _fieldOrNull(metricKey);
    if (field == null || field.isMeasured) return false;

    (_dialled[_dialledKey] ??= {})[metricKey] = WatchMetricStepping.adjust(
      field.value,
      metricKey: metricKey,
      detents: detents,
      units: units,
      fine: fine,
    );

    // A period's length outlives the Log that clears `_dialled`, so the next
    // period of this slot starts where this one was set (plan 330 D-33003).
    if (metricKey == WatchMetricKey.roundDuration) {
      final slotId = _slot?['sessionExerciseId'];
      final adjusted = _dialled[_dialledKey]![metricKey]!;
      if (slotId is String) {
        _roundLengthOverrideSecs[slotId] = adjusted.round() < 1
            ? 1
            : adjusted.round();
      }
    }
    return true;
  }

  WatchMetricField? _fieldOrNull(String metricKey) {
    for (final field in fields) {
      if (field.metricKey == metricKey) return field;
    }
    return null;
  }

  // ---------------------------------------------------------------------------
  // Logging
  // ---------------------------------------------------------------------------

  /// Confirms the effort: builds the protocol event, hands it to the engine,
  /// and starts whatever countdown the effort kind runs next.
  ///
  /// The event is stored before anything is emitted (the engine's contract), so
  /// a crash between the tap and the phone costs nothing.
  Future<WatchObservationRecord> log({DateTime? now}) async {
    final slot = _slot;
    if (!canLog || slot == null) {
      throw StateError(
        'no exercise is in progress, so there is nothing to log',
      );
    }
    if (isTimedWork && workTimer == null) {
      throw StateError('start the effort first, then log it');
    }

    final loggedAt = now ?? _clock();
    final id = _newId();
    // The slot being confirmed, read once: the awaits below can move the
    // session on, and the clear must reach the exercise this entry belongs to.
    final loggedKey = _dialledKey;
    final event = <String, Object?>{
      'entryId': id,
      'eventId': id,
      'kind': _eventKind,
      'loggedAt': utcIso(loggedAt),
      'sessionExerciseId': slot['sessionExerciseId'],
      'exerciseId': slot['exerciseId'],
      ..._metricPayload(loggedAt),
    };

    // What the wrist measured over the effort's own window, from the readings
    // it has stored, computed now and never again (plan 311, D-31105).
    event.addAll(_sensorSummary(_eventKind, event));

    // D-162: a rest can never outlive the entry that follows it, whichever
    // path logs — a running rest ends at this log's instant.
    if (isResting) await endRest(at: loggedAt);

    final stored = await _engine.appendObservation(event);
    // The verdict is a synchronous in-memory comparison against the frame and
    // the wrist's own bests: it cannot throw, await or change the event, and it
    // runs only on this path, so a set the phone mirrored in never reaches it. A
    // watch with no holder stays silent (plan 289, D-28901).
    final record =
        _bests?.noteLogged(
          kind: event['kind'] as String? ?? '',
          exerciseId: event['exerciseId'] as String? ?? '',
          reps: event['reps'] as int? ?? 0,
          loadKg: (event['loadKg'] as num?)?.toDouble(),
        ) ??
        false;
    _lastLogWasPersonalRecord = record;
    if (record) {
      _personalRecordBannerUntil = _clock().add(personalRecordWindow);
    }
    _dialled.remove(loggedKey);
    final workKind = workTimerKind;
    if (workKind != null) {
      await _engine.stopTimer(kind: workKind, at: loggedAt);
    }
    await _startFollowOnTimer();
    return stored;
  }

  String get _eventKind => WatchEffortKind.eventKind(effortKind);

  /// The metrics of the effort just logged, in the protocol's field names.
  Map<String, Object?> _metricPayload(DateTime loggedAt) {
    switch (effortKind) {
      case WatchEffortKind.round:
        final window = _roundWindow(loggedAt);
        // The time the countdown spent paused, which the round's own duration
        // excludes (plan 311, D-31104). A round with no countdown was never
        // paused, and a pause of nothing is not sent.
        final countdown = _engine.timerFor(WatchTimerKind.round);
        final paused = countdown == null
            ? 0
            : WatchSensorSummaries.pausedMs(
                countdown,
                WatchSensorSummaries.wireInstant(window.startedAt),
                WatchSensorSummaries.wireInstant(window.endedAt),
              );
        return {
          'startedAt': utcIso(window.startedAt),
          'endedAt': utcIso(window.endedAt),
          'roundNumber': nextRoundNumber,
          if (paused > 0) 'pausedMs': paused,
        };
      case WatchEffortKind.set:
        final reps = _valueOf(WatchMetricKey.reps) ?? 1;
        final load = _valueOf(WatchMetricKey.weight);
        // Unloaded work leaves `loadKg` off rather than sending a zero. The
        // phone sends 0.0 for the same case and the two are indistinguishable
        // once logged, so this is a choice, not an oversight: the field is
        // optional and a wrist log of bodyweight reps makes no load claim. A
        // negative load is a band assist and is emitted with its sign (D-61).
        return {
          'reps': reps.round() < 1 ? 1 : reps.round(),
          if (load != null && load != 0) 'loadKg': load,
        };
      case WatchEffortKind.timed:
        return _windowPayload(loggedAt, coversDistance: true);
      default:
        // A drill: a held window, with the extra load the hold carried.
        final extraLoad = _valueOf(WatchMetricKey.extraWeight);
        return {
          ..._windowPayload(loggedAt),
          if (extraLoad != null && extraLoad != 0) 'extraLoadKg': extraLoad,
        };
    }
  }

  /// The heart rate the wrist measured over [event]'s own window (plan 311,
  /// D-31105) and, for timed work, the steps it counted there (plan 340,
  /// D-34004): for timed work and holds over the whole window, for a round
  /// leaving out the time its countdown was paused. A set has no window of its
  /// own, so it carries nothing; a window with no qualifying reading adds
  /// nothing.
  Map<String, Object?> _sensorSummary(String kind, Map<String, Object?> event) {
    if (kind != WatchObservationKind.timed &&
        kind != WatchObservationKind.round &&
        kind != WatchObservationKind.hold) {
      return const {};
    }
    final startedAt = event['startedAt'];
    final endedAt = event['endedAt'];
    if (startedAt is! String || endedAt is! String) return const {};
    final DateTime start;
    final DateTime end;
    try {
      start = parseUtcIso(startedAt);
      end = parseUtcIso(endedAt);
    } on Object {
      return const {};
    }
    final pauses = kind == WatchObservationKind.round
        ? WatchSensorSummaries.pauses(
            _engine.timerRows(WatchTimerKind.round),
            start,
            end,
          )
        : const <WatchPauseInterval>[];
    final pair = WatchSensorSummaries.heartRate(
      _engine.sensorSamples,
      start,
      end,
      excluding: pauses,
    );
    // The step total rides a timed entry only: the wire accepts `steps` for no
    // other kind (plan 340, D-34004; Apple `summary["steps"]`).
    final steps = kind == WatchObservationKind.timed
        ? WatchSensorSummaries.steps(_engine.sensorSamples, start, end)
        : null;
    return {...?pair?.fields, 'steps': ?steps};
  }

  /// The window timed work or a hold was logged over: the work clock's own
  /// start to the log instant (plan 330, D-33002). A distance is saved only
  /// when the wrist's sensors measured movement in that window, and it always
  /// travels with its source, never alone.
  Map<String, Object?> _windowPayload(
    DateTime loggedAt, {
    bool coversDistance = false,
  }) {
    final startedAt = workTimer?.startedAt ?? loggedAt;
    final covered = coversDistance && isMeasuringDistance
        ? _windowMeters(startedAt, loggedAt)
        : 0.0;
    return {
      'startedAt': utcIso(startedAt),
      'endedAt': utcIso(loggedAt),
      if (covered > 0) 'distanceMeters': covered,
      if (covered > 0) 'distanceSource': 'gps',
    };
  }

  /// A round's window. The countdown is the round's clock: while one is
  /// running, the round started with it and — if it reached zero — ended with
  /// it, however long the user took to look down. Without a countdown the
  /// window is empty: `log()` refuses a timed kind with no running clock, so
  /// this branch cannot carry a dialled length (plan 330, D-33002).
  ({DateTime startedAt, DateTime endedAt}) _roundWindow(DateTime loggedAt) {
    final countdown = _engine.timerFor(WatchTimerKind.round);
    if (countdown == null) {
      return (startedAt: loggedAt, endedAt: loggedAt);
    }

    return (
      startedAt: countdown.startedAt,
      endedAt: remainingMs(countdown, loggedAt) == 0
          ? (completionInstant(countdown) ?? loggedAt)
          : loggedAt,
    );
  }

  double? _valueOf(String metricKey) => _fieldOrNull(metricKey)?.value;

  /// The timer the effort kind runs next: every effort, a set, a timed entry, a
  /// hold or a period, starts a count-up rest with no length, and the screen
  /// returns to logging only through the user's own Next (plan 330 D-33004;
  /// nothing here opens a next effort's clock).
  Future<void> _startFollowOnTimer() async {
    await _engine.startTimer(WatchTimerKind.rest);
  }

  /// The protocol field a metric key travels in. Values the protocol carries as
  /// a window rather than a field have none.
  static String? _protocolFieldFor(String metricKey) {
    switch (metricKey) {
      case WatchMetricKey.reps:
        return 'reps';
      case WatchMetricKey.weight:
        return 'loadKg';
      case WatchMetricKey.extraWeight:
        return 'extraLoadKg';
      case WatchMetricKey.distance:
        return 'distanceMeters';
      case WatchMetricKey.rounds:
        return 'roundNumber';
      default:
        return null;
    }
  }
}
