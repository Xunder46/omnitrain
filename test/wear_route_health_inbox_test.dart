// The watch session inbox hands the stored route on to the health sync
// (plan 329).
//
// Plan: `docs/plans/2026-11-27-329-wear-route-health-connect-plan/2026-11-27-329-wear-route-health-connect-plan.md`
//   S-32906 an imported pass that stored the route calls `onRouteAttached`
//           after the energy hook; a pass without a route calls nothing; the
//           same end twice calls it once; and the inbox's wiring is guarded
//           as source text
//
// The capture delivery and helpers are copied from
// `test/watch_session_import_test.dart`; the spy replaces the health sync the
// way its `_RewriteSpy` does.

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
}

/// The capture's `session_end` with the wrist's route on it, and the energy
/// added or the heart rate taken off where a wrist end would carry them.
Map<String, Object?> _endWith({
  required Map<String, Object?> end,
  bool energy = false,
  bool heartRate = true,
}) {
  final result = {...end};
  if (!heartRate) {
    result
      ..remove('avgHeartRateBpm')
      ..remove('maxHeartRateBpm')
      ..remove('setBlockHeartRates');
  }
  if (energy) result['activeEnergyKcal'] = 412.6;
  result['route'] = [
    {'tMs': 5000, 'lat': 51.5, 'lon': -0.1},
    {'tMs': 15000, 'lat': 51.50018, 'lon': -0.1},
    {'tMs': 25000, 'lat': 51.50036, 'lon': -0.09965},
  ];
  return result;
}

/// The capture's events with [end] in the end's place.
List<Map<String, Object?>> _eventsWithEnd(
  Map<String, Object?> end,
) => [
  for (final event in captureEvents('full'))
    if (event['kind'] == 'session_end') end else event,
];

void main() {
  Map<String, Object?> fullEnd() => captureEvents(
    'full',
  ).singleWhere((e) => e['kind'] == 'session_end');

  group('S-32906 the inbox hands the route on', () {
    test('a pass with summary and route calls the energy hook first', () async {
      final repository = await _repository();
      final spy = _HealthSpy(repository);
      final inbox = _inbox(repository, CaptureTransport(), healthSync: spy);

      await _deliverEach(inbox, _capId, _eventsWithEnd(_endWith(end: fullEnd(), energy: true)));

      expect(spy.log, ['energy', 'route']);
      expect(spy.energySessions.single, _capId);
      expect(spy.routeSessions.single, _capId);
    });

    test('a pass with the route alone calls only the route hook', () async {
      final repository = await _repository();
      final spy = _HealthSpy(repository);
      final inbox = _inbox(repository, CaptureTransport(), healthSync: spy);

      await _deliverEach(
        inbox,
        _capId,
        _eventsWithEnd(_endWith(end: fullEnd(), heartRate: false)),
      );

      expect(spy.log, ['route']);
      expect(spy.routeSessions.single, _capId);
      expect(spy.energySessions, isEmpty);
    });

    test('the unmodified capture calls no route hook', () async {
      final repository = await _repository();
      final spy = _HealthSpy(repository);
      final inbox = _inbox(repository, CaptureTransport(), healthSync: spy);

      await _deliverEach(inbox, _capId, captureEvents('full'));

      expect(spy.log.contains('route'), isFalse);
      expect(spy.routeSessions, isEmpty);
    });

    test('the same end twice hands the route on once', () async {
      final repository = await _repository();
      final spy = _HealthSpy(repository);
      final inbox = _inbox(repository, CaptureTransport(), healthSync: spy);

      await _deliverEach(inbox, _capId, _eventsWithEnd(_endWith(end: fullEnd(), energy: true)), tag: 'first');
      final afterFirst = spy.log.length;
      await _deliverEach(
        inbox,
        _capId,
        _eventsWithEnd(_endWith(end: fullEnd(), energy: true)),
        tag: 'again',
      );

      expect(spy.log.length, afterFirst);
      expect(spy.log.where((e) => e == 'route'), hasLength(1));
    });
  });

  test('S-32906 the inbox wires the route hook after the energy one', () {
    final source = File(
      'lib/state/watch/watch_session_inbox.dart',
    ).readAsStringSync().replaceAll('\r\n', '\n');
    final energyCall = source.indexOf('await _sendEnergyToHealth(sessionId);');
    final routeIf = source.indexOf('if (pass.routeAttached) {');
    final routeCall = source.indexOf('await _sendRouteToHealth(sessionId);');
    final onRoute = source.indexOf(
      'if (session != null) await healthSync.onRouteAttached(session);',
    );
    expect(energyCall, greaterThanOrEqualTo(0));
    expect(routeIf, greaterThanOrEqualTo(0));
    expect(routeCall, greaterThan(energyCall));
    expect(onRoute, greaterThanOrEqualTo(0));
    expect(routeIf, greaterThan(energyCall));
  });
}
