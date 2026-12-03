/// Sensor recording: what the watch listens to while a session runs.
///
/// Plan: `docs/plans/2026-07-13-11-d-watch-sensor-recording-plan.md`,
/// scenarios S-002, S-003, S-004 and S-006.
///
/// Two rules shape this layer:
///
/// 1. **A reading is stored, not held.** Every sample goes into the same
///    append-only store as everything else, and the live readout is derived from
///    the newest stored row rather than from a field kept in memory. A kill
///    mid-run therefore costs the user nothing: what was measured is on disk.
/// 2. **Denial is not failure.** A permission the user refused, or hardware the
///    device does not have, skips the subscription and nothing else. Logging is
///    the primary action of the watch and never depends on a sensor (S-006).
///
/// The GPS decision is not made here either: [WatchGpsPolicy] reads the
/// capabilities of the exercise the session is on, so a lift never wakes the
/// radio and a run always does (plan 205).
library;

import 'dart:async';

import '../session/watch_records.dart';
import '../session/watch_session_engine.dart';
import 'watch_distance_tracker.dart';
import 'watch_platform_workout.dart';
import 'watch_route_keeper.dart';

/// What the platform says about one sensor.
enum WatchSensorPermission {
  /// The user has allowed it, and the hardware is there.
  granted,

  /// The user said no. Asking again is the platform's business, not the watch's.
  denied,

  /// There is nothing to ask: no radio, no sensor, no watch face for it.
  unavailable,
}

/// One location fix. The Wear platform sends the fix itself (latitude,
/// longitude, accuracy, time) and the wrist measures the distance from it (plan
/// 334, D-33402): the same raw fixes feed the distance tracker and the route
/// keeper (plan 326a), as on the Apple wrist.
///
/// A source that already knows the running total (a test, a debug surface) may
/// send only [distanceMeters]; the recorder then stores that total as it is.
class WatchLocationFix {
  const WatchLocationFix({
    this.distanceMeters,
    this.latitude,
    this.longitude,
    this.accuracyMeters,
    this.at,
  });

  /// Metres covered since the session started, cumulative, when the source
  /// already computed it; null for a raw fix.
  final double? distanceMeters;

  /// Degrees; null when the source sent only the total.
  final double? latitude;

  /// Degrees; null when the source sent only the total.
  final double? longitude;

  /// The fix's horizontal accuracy in metres; null when not sent.
  final double? accuracyMeters;

  /// When the fix was taken (UTC wall clock); null when not sent.
  final DateTime? at;

  /// The raw fix as a point: null unless all four of latitude, longitude,
  /// accuracy and time came with it.
  WatchRoutePoint? get routePoint {
    final latitude = this.latitude;
    final longitude = this.longitude;
    final accuracy = accuracyMeters;
    final at = this.at;
    if (latitude == null || longitude == null || accuracy == null || at == null) {
      return null;
    }
    return WatchRoutePoint(
      latitude: latitude,
      longitude: longitude,
      accuracyMeters: accuracy,
      at: at,
    );
  }
}

/// The device's sensors, behind the one interface the watch is allowed to see.
///
/// The native clients satisfy this with HealthKit and CoreLocation on watchOS
/// and Health Services plus the fused location provider on Wear OS; tests
/// satisfy it with a pair of streams they drive by hand.
abstract interface class WatchSensorSource {
  Future<WatchSensorPermission> heartRatePermission();

  Future<WatchSensorPermission> locationPermission();

  /// Beats per minute, as the sensor reports them.
  Stream<double> heartRate();

  /// Location fixes, whenever the platform produces one.
  Stream<WatchLocationFix> location();
}

/// The platform's active-energy counter, as an optional addition to a
/// [WatchSensorSource] (plan 305, D-30501): a source that also implements this
/// is asked for energy, and one that does not is simply a wrist without a
/// calorie count. A separate interface rather than two more members of the
/// source, so every existing source and test double stays as it is.
abstract interface class WatchEnergySource {
  Future<WatchSensorPermission> activeEnergyPermission();

  /// The workout's active energy since it began, in kilocalories, cumulative.
  Stream<double> activeEnergy();
}

/// The platform's step counter, as an optional addition to a
/// [WatchSensorSource] (plan 340, D-34004), separate from the source for the
/// same reason [WatchEnergySource] is: a source that also implements this is
/// asked for steps, and one that does not is simply a wrist without a step
/// count.
abstract interface class WatchStepsSource {
  Future<WatchSensorPermission> stepsPermission();

  /// The workout's step count since it began, cumulative.
  Stream<double> steps();
}

/// The notification permission, as an optional addition to a
/// [WatchSensorSource] (plan 309): the watch-face chip of a running workout is
/// tied to a posted notification, which the system blocks without it. A separate
/// interface for the same reason [WatchEnergySource] is one.
abstract interface class WatchNotificationSource {
  Future<WatchSensorPermission> notificationPermission();
}

/// What the sensors are reading right now, resolved together because a readout
/// shows them together.
class WatchSensorReadings {
  const WatchSensorReadings({
    this.heartRate,
    this.heartRateAt,
    this.distanceMeters,
    this.activeEnergyKcal,
  });

  /// Nothing measured yet: the state a session starts in, and the state a
  /// surface with no sensors at all stays in.
  static const WatchSensorReadings none = WatchSensorReadings();

  /// A beat older than this is shown as `--` (plan 355 D-35501).
  static const Duration heartRateFresh = Duration(seconds: 15);

  /// The newest stored beat, or null when none has been recorded.
  final double? heartRate;

  /// When the newest beat was stored, or null when none has been or the
  /// readings were built without one.
  final DateTime? heartRateAt;

  /// Metres covered: the settled total once recording has stopped, and the
  /// latest fix while it runs.
  final double? distanceMeters;

  /// The platform workout's active energy so far, in kilocalories: the newest
  /// stored cumulative count, or null when none has been recorded.
  final double? activeEnergyKcal;
}

/// The sensors of a running session, writing what they read into the session's
/// own storage.
class WatchSensorRecorder {
  WatchSensorRecorder({
    required WatchSessionEngine engine,
    required WatchSensorSource source,
    DateTime Function()? clock,
    WatchRouteKeeper? routeKeeper,
  }) : _engine = engine,
       _source = source,
       _clock = clock ?? _utcNow,
       _route = routeKeeper ?? WatchRouteKeeper();

  static DateTime _utcNow() => DateTime.now().toUtc();

  final WatchSessionEngine _engine;
  final WatchSensorSource _source;
  final DateTime Function() _clock;
  final WatchRouteKeeper _route;

  /// The route the last measured session saved, until [takeRoute] hands it on
  /// (plan 326a, D-32606). Held in memory only: a process kill mid-run loses it
  /// and the workout still saves, with no map.
  List<WatchRoutePoint>? _savedRoute;

  /// The session the keeper was opened for, so [routeFor] answers only for it
  /// (plan 327, D-32704).
  String? _routeSessionId;

  /// Measures the distance from raw fixes (plan 334); one per measured session.
  WatchDistanceTracker _tracker = WatchDistanceTracker();

  StreamSubscription<double>? _beats;
  StreamSubscription<WatchLocationFix>? _fixes;
  StreamSubscription<double>? _energy;
  StreamSubscription<double>? _steps;

  bool _measuringDistance = false;

  /// True once the location permission has been asked for this session (plan
  /// 319, D-31909): a refusal is asked once, and measuring never asks again.
  /// Set before the question is put, so two overlapping calls ask once.
  bool _locationAnswered = false;

  /// Whether a location subscription is live. False for work that has no
  /// distance, and false when the user refused permission.
  bool get isMeasuringDistance => _measuringDistance;

  WatchSensorPermission? _heartRateAccess;
  WatchSensorPermission? _locationAccess;

  /// What the platform answered when this session, or the app's launch
  /// question (plan 339), asked for heart rate: null until it was asked (plan
  /// 319, D-31901). Kept after [stop] until the next
  /// [start], because the workout summary is built after the session ends.
  WatchSensorPermission? get heartRateAccess => _heartRateAccess;

  /// The same for location, asked only for a session whose exercise can cover
  /// distance, so a lift leaves it null. Cleared by [stop].
  WatchSensorPermission? get locationAccess => _locationAccess;

  /// Whether the location permission was refused AND the exercise with these
  /// capabilities can cover distance: the one fact the logging header's distance
  /// notice rests on (plan 319, D-31905). A permission never asked about, one the
  /// hardware cannot give, and an exercise with no distance all read false.
  bool locationRefusedFor(Iterable<String> capabilities) =>
      _locationAccess == WatchSensorPermission.denied &&
      WatchGpsPolicy.coversDistance(capabilities);

  /// What the sensors are reading, as one resolution of stored rows.
  WatchSensorReadings get readings {
    final newest = _engine.newestSensorSamples();
    return WatchSensorReadings(
      heartRate: newest[WatchSensorKind.heartRate]?.value,
      heartRateAt: newest[WatchSensorKind.heartRate]?.recordedAt,
      distanceMeters:
          newest[WatchSensorKind.distance]?.value ??
          newest[WatchSensorKind.gps]?.value,
      activeEnergyKcal: newest[WatchSensorKind.activeEnergy]?.value,
    );
  }

  /// The two Health questions, asked up front (plan 339, D-33901; Apple
  /// `askHealthAccess`): heart rate, then physical activity (the calories), one
  /// after the other, so a workout's own start finds both decided. Heart rate's
  /// answer is [heartRateAccess], which the Start screen's Health line reads; a
  /// refusal of activity only skips the calories. Never throws: a question that
  /// failed reads as unavailable and logging never depends on a sensor.
  Future<void> askHealthAccess() async {
    try {
      _heartRateAccess = await _source.heartRatePermission();
    } on Object {
      _heartRateAccess = WatchSensorPermission.unavailable;
    }
    // Tested as an Object: the two interfaces are unrelated.
    final Object source = _source;
    if (source is! WatchEnergySource) return;
    try {
      await source.activeEnergyPermission();
    } on Object {
      // A workout without calories is still a workout.
    }
  }

  /// Starts listening to what the exercise [session] is on calls for.
  ///
  /// Heart rate is recorded for every session that has a sensor to record it
  /// with. Location is recorded only when the exercise the session is on
  /// carries `distance`, so a lift or a jump rope does not drain the battery
  /// warming up a radio it will never use (S-001, S-002; plan 205). Location
  /// is asked later too, when the user reaches an exercise that calls for it
  /// ([sessionChanged]).
  Future<void> start(WatchSessionRecord session) async {
    _savedRoute = null;
    _routeSessionId = null;
    _heartRateAccess = null;
    _locationAccess = null;
    _locationAnswered = false;
    await _startHeartRate();
    await _startActiveEnergy();
    await _startSteps();
    await _startLocationIfNeeded(session);
  }

  /// Called when the session changes under the sensors: the user reached
  /// another exercise, which may be the first one that calls for distance (plan
  /// 319, D-31909). A latch, as on the Apple wrist: once distance is being
  /// measured a later exercise that cannot cover it changes nothing, and a
  /// permission that was answered is not asked again this session.
  Future<void> sessionChanged(WatchSessionRecord session) =>
      _startLocationIfNeeded(session);

  Future<void> _startLocationIfNeeded(WatchSessionRecord session) async {
    if (_measuringDistance || _locationAnswered) return;
    final capabilities = <String>[
      for (final capability
          in (session.currentExercise?['capabilities'] as List?) ?? const [])
        if (capability is String) capability,
    ];
    if (!WatchGpsPolicy.coversDistance(capabilities)) return;
    _locationAnswered = true;
    final answer = await _source.locationPermission();
    _locationAccess = answer;
    if (answer != WatchSensorPermission.granted) return;

    _measuringDistance = true;
    _tracker = WatchDistanceTracker();
    _route.open(session.startedAt);
    _routeSessionId = session.sessionId;
    _fixes = _source.location().listen(_onFix);
  }

  /// Stops listening, and settles the session's distance.
  ///
  /// The settled total is written as a `distance` sample rather than left as the
  /// last fix: "what the session measured" is then one row the phone can read
  /// without replaying the GPS log, and a fix that arrived a metre before the
  /// user pressed finish does not have to be treated as the final answer.
  Future<void> stop() async {
    await _beats?.cancel();
    await _fixes?.cancel();
    await _energy?.cancel();
    await _steps?.cancel();
    _beats = null;
    _fixes = null;
    _energy = null;
    _steps = null;
    _locationAccess = null;
    _locationAnswered = false;

    if (!_measuringDistance) return;
    _measuringDistance = false;

    // The route is decided once, when measuring stops (plan 326a): a route that
    // qualifies waits for [takeRoute]; anything else is dropped.
    final route = _route.close();
    _savedRoute = route.verdict == WatchRouteVerdict.save ? route.points : null;

    final measured = _engine.newestSensorSample(WatchSensorKind.gps)?.value;
    if (measured == null) return;

    await _engine.appendSensorSample(
      kind: WatchSensorKind.distance,
      value: measured,
    );
  }

  Future<void> _startHeartRate() async {
    final answer = await _source.heartRatePermission();
    _heartRateAccess = answer;
    if (answer != WatchSensorPermission.granted) return;
    _beats = _source.heartRate().listen(_onBeat);
  }

  /// Active energy is counted for every session the user allows it for,
  /// whatever its modality, and stored like heart rate (plan 305, D-30502).
  Future<void> _startActiveEnergy() async {
    // Tested as an Object: the two interfaces are unrelated, so the source
    // itself does not promote to both.
    final Object source = _source;
    if (source is! WatchEnergySource) return;
    if (await source.activeEnergyPermission() !=
        WatchSensorPermission.granted) {
      return;
    }
    await _energy?.cancel();
    _energy = source.activeEnergy().listen(_onEnergy);
  }

  /// Steps are counted for every session the user allows it for, whatever its
  /// modality: a timed effort can happen in any session, and a timed entry is
  /// what carries a step total (plan 340, D-34004; Apple `startSteps`). They
  /// feed no readout and no live frame.
  Future<void> _startSteps() async {
    final Object source = _source;
    if (source is! WatchStepsSource) return;
    if (await source.stepsPermission() != WatchSensorPermission.granted) {
      return;
    }
    await _steps?.cancel();
    _steps = source.steps().listen(_onSteps);
  }

  /// Stores each count at the instant it arrived; a failure to store never
  /// reaches the sensor stream.
  void _onSteps(double count) => _record(WatchSensorKind.steps, count);

  /// Stores the count at the instant it arrived, then announces the same
  /// reading with that instant, so the frame the phone gets is stamped with the
  /// row it sits beside. A failure to store never reaches the sensor stream.
  void _onEnergy(double kilocalories) {
    final instant = _clock();
    unawaited(_storeAndAnnounce(kilocalories, instant));
  }

  Future<void> _storeAndAnnounce(double kilocalories, DateTime instant) async {
    try {
      await _engine.appendSensorSample(
        kind: WatchSensorKind.activeEnergy,
        value: kilocalories,
        recordedAt: instant,
      );
      _engine.announceEnergy(kilocalories: kilocalories, at: instant);
    } on Object {
      // Logging never depends on a sensor: the next reading tries again.
    }
  }

  void _onBeat(double beatsPerMinute) =>
      _record(WatchSensorKind.heartRate, beatsPerMinute);

  void _onFix(WatchLocationFix fix) {
    final point = fix.routePoint;
    if (point != null) {
      // A raw fix: the route keeper and the distance tracker each judge it by
      // their own rules (the route keeps fixes up to 50 m accuracy, the
      // distance up to 30 m), and the recorded total is the tracker's, so a fix
      // it refuses stores nothing (plan 334, D-33402).
      _route.accept(point);
      final total = _tracker.accept(point);
      if (total != null) _record(WatchSensorKind.gps, total);
      return;
    }
    final total = fix.distanceMeters;
    if (total != null) _record(WatchSensorKind.gps, total);
  }

  /// The route the last measured session saved, once: a second call, and a
  /// session whose route did not qualify (a treadmill, no fix, a standing
  /// workout), answer null. Read it after [stop].
  List<WatchRoutePoint>? takeRoute() {
    final route = _savedRoute;
    _savedRoute = null;
    return route;
  }

  /// The route [sessionId] has so far, for the session end the engine captures
  /// (plan 327, D-32704): while distance is being measured, the keeper's points
  /// if they qualify (nothing is closed, a later fix still counts); after
  /// [stop], the route [stop] saved. Null for any other session, a route that
  /// does not qualify, and after [takeRoute] took it.
  List<WatchRoutePoint>? routeFor(String sessionId) {
    if (sessionId != _routeSessionId) return null;
    if (_measuringDistance) {
      final peeked = _route.peek();
      return peeked.verdict == WatchRouteVerdict.save ? peeked.points : null;
    }
    return _savedRoute;
  }

  /// Stores one reading. Deliberately not awaited: the subscription must not
  /// queue behind storage, and the append is idempotent, so a reading the store
  /// is still writing cannot be lost or doubled.
  void _record(String kind, double value) {
    unawaited(
      _engine.appendSensorSample(
        kind: kind,
        value: value,
        recordedAt: _clock(),
      ),
    );
  }
}

/// Everything a session has running on the platform: its workout registration
/// and its sensors, started and stopped together.
///
/// One object rather than two so that no caller can remember to start the
/// sensors and forget the workout — the pairing is the behaviour.
class WatchSessionSensors {
  WatchSessionSensors({
    required WatchPlatformWorkout platform,
    required WatchSensorRecorder recorder,
  }) : _platform = platform,
       _recorder = recorder;

  final WatchPlatformWorkout _platform;
  final WatchSensorRecorder _recorder;

  /// The recorder behind this session: what the live readout reads, and what
  /// [stop] settles the distance through.
  WatchSensorRecorder get recorder => _recorder;

  /// Whether the platform workout failed to start for the session now or last
  /// running (plan 319, D-31903).
  bool get workoutOpenFailed => _platform.openFailed;

  /// Asks the Health questions up front (plan 339): heart rate, then physical
  /// activity. See [WatchSensorRecorder.askHealthAccess].
  Future<void> askHealthAccess() => _recorder.askHealthAccess();

  /// Whether heart rate access is off: the one fact the Start screen's Health
  /// line rests on (plan 339, D-33902). False until a question was answered,
  /// and false for hardware that cannot give it ("unavailable" is not a refusal).
  bool get healthAccessOff =>
      _recorder.heartRateAccess == WatchSensorPermission.denied;

  /// Registers the session with the platform and starts its sensors.
  Future<void> start(WatchSessionRecord session) async {
    await _platform.start(session);
    await _recorder.start(session);
  }

  /// The session changed under the sensors (the user reached another exercise):
  /// lets the recorder start what the new exercise calls for (plan 319, D-31909).
  Future<void> sessionChanged(WatchSessionRecord session) =>
      _recorder.sessionChanged(session);

  /// Stops the sensors and closes the platform workout.
  Future<void> stop() async {
    await _recorder.stop();
    await _platform.end();
  }

  /// Ends any workout a previous process left open. Call at launch, before
  /// anything starts. Given the stored session it continues a workout the
  /// session still owns (plan 331).
  Future<List<String>> recoverInProgress({
    Future<WatchSessionRecord?> Function()? storedSession,
  }) => _platform.recoverInProgress(storedSession: storedSession);
}
