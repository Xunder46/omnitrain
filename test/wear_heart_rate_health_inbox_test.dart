// The watch session inbox hands the stored heart-rate series on to the health
// sync (plan 350).
//
// Plan: `docs/plans/2026-11-29-350-wear-heart-rate-health-connect-plan/2026-11-29-350-wear-heart-rate-health-connect-plan.md`
//   S-35006 an imported pass that stored the series calls `onHeartRateAttached`
//           once, without the inbox waiting for the write; an end carrying
//           energy, route and series asks in that order; a pass without a
//           series calls nothing; and the inbox's wiring is guarded as source
//           text
//
// The capture delivery and helpers are copied from
// `test/wear_route_health_inbox_test.dart`; the spy replaces the health sync
// the way that file's `_HealthSpy` does.

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/core/services/health_platform_service.dart';
import 'package:omnitrain/core/services/health_sync_service.dart';
import 'package:omnitrain/data/models/models.dart';
import 'package:omnitrain/data/repositories/mock_workout_repository.dart';
import 'package:omnitrain/data/repositories/workout_repository.dart';
import 'package:omnitrain/state/watch/watch_session_inbox.dart';

import 'helpers/sync_protocol_harness.dart';
import 'helpers/watch_capture_import_harness.dart';

const String _capId = 's-cap-1';

/// The phone's clock: fixed, so every stamp the inbox writes is the same in
/// every arrival order.
final DateTime _phoneNow = DateTime.utc(2026, 9, 25, 11);

/// The series a plan 349 end carries: four valid points.
const List<Map<String, Object?>> _fixtureSeries = [
  {'tMs': 5000, 'bpm': 96},
  {'tMs': 15000, 'bpm': 118.5},
  {'tMs': 25000, 'bpm': 131},
  {'tMs': 35000, 'bpm': 127.5},
];

Future<MockWorkoutRepository> _repository() async {
  final repository = MockWorkoutRepository();
  await repository.initialize();
  await seedCaptureCatalog(repository);
  return repository;
}

WatchSessionInbox _inbox(
  WorkoutRepository repository,
  CaptureTransport transport, {
  HealthSyncService? healthSync,
}) {
  var ids = 0;
  return WatchSessionInbox(
    repository: repository,
    transport: transport,
    validator: loadProtocolValidator(),
    clock: () => _phoneNow,
    idFactory: () => 'msg-phone-${++ids}',
    healthSync: healthSync,
    // A failure inside the inbox fails the test where it happened.
    onFailure: Error.throwWithStackTrace,
  );
}

/// Delivers [events] one envelope each, the way S-261 delivers F-CAP.
Future<List<WatchInboxResult>> _deliverEach(
  WatchSessionInbox inbox,
  String sessionId,
  List<Map<String, Object?>> events, {
  String tag = 'a',
}) async => [
  for (var i = 0; i < events.length; i++)
    await inbox.receive(
      observationsUp(sessionId, [events[i]], messageId: 'msg-$tag-$i'),
    ),
];

/// Records which hooks the inbox asks the health sync for, in order.
class _HealthSpy extends HealthSyncService {
  _HealthSpy(MockWorkoutRepository repository)
    : super(
        platform: const UnavailableHealthPlatformService(),
        repository: repository,
        isWriteEnabled: () => true,
        isReadEnabled: () => false,
      );

  final List<String> log = [];
  final List<String> energySessions = [];
  final List<String> routeSessions = [];
  final List<String> heartRateSessions = [];

  /// When set, `onHeartRateAttached` parks on it and is never completed: the
  /// no-wait test lets it stay in flight for good.
  Completer<void>? holdHeartRate;

  @override
  Future<void> onEnergyAttached(TrainingSession session) async {
    log.add('energy');
    energySessions.add(session.id);
  }

  @override
  Future<void> onRouteAttached(TrainingSession session) async {
    log.add('route');
    routeSessions.add(session.id);
  }

  @override
  Future<void> onHeartRateAttached(TrainingSession session) async {
    log.add('heartRate');
    heartRateSessions.add(session.id);
    final gate = holdHeartRate;
    if (gate != null) await gate.future;
  }
}

/// The capture's `session_end` with the wrist's route on it, the energy added,
/// the summary taken off and the heart-rate series added where a wrist end
/// would carry them.
Map<String, Object?> _endWith({
  required Map<String, Object?> end,
  bool energy = false,
  bool summary = true,
  bool route = true,
  bool series = false,
}) {
  final result = {...end};
  if (!summary) {
    result
      ..remove('avgHeartRateBpm')
      ..remove('maxHeartRateBpm')
      ..remove('setBlockHeartRates');
  }
  if (energy) result['activeEnergyKcal'] = 412.6;
  if (route) {
    result['route'] = [
      {'tMs': 5000, 'lat': 51.5, 'lon': -0.1},
      {'tMs': 15000, 'lat': 51.50018, 'lon': -0.1},
      {'tMs': 25000, 'lat': 51.50036, 'lon': -0.09965},
    ];
  }
  if (series) result['heartRate'] = _fixtureSeries;
  return result;
}

/// The capture's events with [end] in the end's place.
List<Map<String, Object?>> _eventsWithEnd(Map<String, Object?> end) => [
  for (final event in captureEvents('full'))
    if (event['kind'] == 'session_end') end else event,
];

void main() {
  Map<String, Object?> fullEnd() =>
      captureEvents('full').singleWhere((e) => e['kind'] == 'session_end');

  group('S-35006 the inbox hands the series on', () {
    test(
      'a pass that stored a series calls onHeartRateAttached once',
      () async {
        final repository = await _repository();
        final spy = _HealthSpy(repository);
        final inbox = _inbox(repository, CaptureTransport(), healthSync: spy);

        await _deliverEach(
          inbox,
          _capId,
          _eventsWithEnd(
            _endWith(
              end: fullEnd(),
              summary: false,
              route: false,
              series: true,
            ),
          ),
        );

        expect(spy.log, ['heartRate']);
        expect(spy.heartRateSessions.single, _capId);
      },
    );

    test('the same end delivered twice calls it once', () async {
      final repository = await _repository();
      final spy = _HealthSpy(repository);
      final inbox = _inbox(repository, CaptureTransport(), healthSync: spy);
      final events = _eventsWithEnd(_endWith(end: fullEnd(), series: true));

      await _deliverEach(inbox, _capId, events, tag: 'first');
      final afterFirst = spy.heartRateSessions.length;
      await _deliverEach(inbox, _capId, events, tag: 'again');

      expect(afterFirst, 1);
      expect(spy.heartRateSessions, hasLength(1));
    });

    test('a pass without a series calls nothing', () async {
      final repository = await _repository();
      final spy = _HealthSpy(repository);
      final inbox = _inbox(repository, CaptureTransport(), healthSync: spy);

      await _deliverEach(
        inbox,
        _capId,
        _eventsWithEnd(_endWith(end: fullEnd(), energy: true)),
      );

      expect(spy.log.contains('heartRate'), isFalse);
      expect(spy.heartRateSessions, isEmpty);
    });

    test(
      'an end carrying energy, route and series asks in that order',
      () async {
        final repository = await _repository();
        final spy = _HealthSpy(repository);
        final inbox = _inbox(repository, CaptureTransport(), healthSync: spy);

        await _deliverEach(
          inbox,
          _capId,
          _eventsWithEnd(_endWith(end: fullEnd(), energy: true, series: true)),
        );

        expect(spy.log, ['energy', 'route', 'heartRate']);
        expect(spy.energySessions.single, _capId);
        expect(spy.routeSessions.single, _capId);
        expect(spy.heartRateSessions.single, _capId);
      },
    );

    test('the inbox does not wait for the write', () async {
      final repository = await _repository();
      final spy = _HealthSpy(repository);
      final inbox = _inbox(repository, CaptureTransport(), healthSync: spy);
      spy.holdHeartRate = Completer<void>();

      // The .timeout is a guard against the test itself hanging; the proof is
      // that the awaited delivery arrives while the write is still parked.
      await _deliverEach(
        inbox,
        _capId,
        _eventsWithEnd(
          _endWith(end: fullEnd(), summary: false, route: false, series: true),
        ),
      ).timeout(const Duration(seconds: 5));

      for (var i = 0; i < 50 && spy.heartRateSessions.isEmpty; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(
        spy.heartRateSessions.single,
        _capId,
        reason: 'the pass finished while the write was still in flight',
      );
    });
  });

  test('S-35006 the wiring is guarded as source text', () {
    final source = File(
      'lib/state/watch/watch_session_inbox.dart',
    ).readAsStringSync().replaceAll('\r\n', '\n');
    final routeIf = source.indexOf('if (pass.routeAttached) {');
    final routeCall = source.indexOf('await _sendRouteToHealth(sessionId);');
    final routeBlockEnd = source.indexOf('}', routeCall);
    final hrIf = source.indexOf('if (pass.heartRateAttached) {');
    final hrCall = source.indexOf(
      'unawaited(_sendHeartRateToHealth(sessionId));',
    );
    expect(routeIf, greaterThanOrEqualTo(0));
    expect(routeCall, greaterThan(routeIf));
    expect(routeBlockEnd, greaterThan(routeCall));
    expect(hrIf, greaterThanOrEqualTo(0));
    expect(hrCall, greaterThan(0));
    expect(
      hrIf,
      greaterThan(routeBlockEnd),
      reason: 'the heart-rate hand-off sits after the route block',
    );
    expect(
      hrCall,
      greaterThan(hrIf),
      reason: 'the unawaited hand-off sits inside the heart-rate block',
    );
    expect(
      source.contains('await _sendHeartRateToHealth('),
      isFalse,
      reason: 'the inbox never waits for the write (plan 350 D-35006)',
    );
  });
}
