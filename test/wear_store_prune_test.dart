// The Wear store's settled-session prune and the readings prune (plan 338).
//
// Scenario mapping:
//   S-33801  the newest 20 settled sessions stay, the rest retire with their rows
//   S-33802  an unacknowledged session, an active one and an abandoned one
//   S-33803  the receipt holds the readings until the end is acknowledged
//   S-33804  raw readings of a session the phone never took outlast 13 days,
//            drop at exactly 14
//   S-33805  a launch over 25 settled sessions keeps the newest 20
//   S-33806  the Hive prune and the in-memory prune agree (parity)
//   S-33807  the launch wiring holds the prunes in Apple's order
//   S-33808  the wrist-end hold, one test per arm
//   S-33809  owed kinds keep the session; water and food rows do not
//
// Every store-level and engine-level scenario runs under the in-memory store
// and under Hive in a temp directory (`_scenarios`); only S-33805 is a
// `testWidgets`, and only over the in-memory store, because a Hive open inside
// `testWidgets` never returns. Mock-first.
//
// No real-clock thresholds: the engine gets an injected clock, and every
// instant in the fixtures is a fixed past date.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:omnitrain_watch_link/omnitrain_watch_link.dart';

import 'package:omnitrain/core/sync_protocol/message_validator.dart';
import 'package:omnitrain/watch/app/wear_app.dart';
import 'package:omnitrain/watch/app/wear_watch_transport.dart';
import 'package:omnitrain/watch/nutrition/watch_nutrition_state.dart';
import 'package:omnitrain/watch/session/hive_watch_session_store.dart';
import 'package:omnitrain/watch/session/in_memory_watch_session_store.dart';
import 'package:omnitrain/watch/session/watch_records.dart';
import 'package:omnitrain/watch/session/watch_session_engine.dart';
import 'package:omnitrain/watch/session/watch_session_store.dart';
import 'package:omnitrain/watch/start/watch_session_start_paths.dart';
import 'package:omnitrain/watch/start/watch_sync_orchestrator.dart';
import 'package:omnitrain/watch/start/watch_sync_progress.dart';

const MethodChannel _methods = MethodChannel('omnitrain/watch_link/methods');
const EventChannel _events = EventChannel('omnitrain/watch_link/events');

TestDefaultBinaryMessenger get _messenger =>
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

/// The clock the launch catch-up's sync window reads (plan 322): `_open` moves
/// it past the 20 s cap so the Start screen shows its Sync button.
DateTime _syncNow = DateTime.utc(2026, 11, 25, 9);

/// The fixture's base instant. Every row's `recordedAt` and every clock value
/// in this file is this instant or a fixed offset from it — nothing reads a
/// real clock.
final DateTime _now = DateTime.utc(2026, 11, 20, 9);

/// Deterministic clock, moved by hand (as `watch_sensor_recording_test.dart`).
class _Clock {
  _Clock(this.now);

  DateTime now;

  DateTime call() => now;

  void advance(Duration delta) => now = now.add(delta);
}

List<String> _ids(int count, [String prefix = 's']) => [
  for (var i = 1; i <= count; i++) '$prefix${i.toString().padLeft(2, '0')}',
];

WatchObservationRecord _observation(
  String sessionId,
  String id,
  String kind, {
  Map<String, Object?> extra = const {},
}) => WatchObservationRecord(
  recordId: id,
  sessionId: sessionId,
  recordedAt: _now,
  kind: kind,
  payload: {
    'entryId': id,
    'eventId': id,
    'kind': kind,
    'loggedAt': utcIso(_now),
    ...extra,
  },
);

WatchConfirmationRecord _confirmation(
  String receiptId,
  String sessionId,
  List<String> observationIds,
) => WatchConfirmationRecord(
  recordId: receiptId,
  sessionId: sessionId,
  recordedAt: _now,
  observationIds: observationIds,
);

WatchObservationRecord _waterTap(String id, String sessionId) => _observation(
  sessionId,
  id,
  WatchObservationKind.waterGlass,
  extra: {'glassChange': 'add'},
);

WatchSensorSampleRecord _sample(String sessionId) => WatchSensorSampleRecord(
  recordId: 'sen-$sessionId',
  sessionId: sessionId,
  recordedAt: _now,
  kind: WatchSensorKind.heartRate,
  value: 61,
);

WatchTimerRecord _timer(String sessionId) => WatchTimerRecord(
  recordId: 't-$sessionId',
  sessionId: sessionId,
  recordedAt: _now,
  kind: WatchTimerKind.rest,
  startedAt: _now,
);

WatchRatingPromptRecord _ratingPrompt(String sessionId) =>
    WatchRatingPromptRecord(
      recordId: WatchRatingPromptRecord.recordIdFor(sessionId),
      sessionId: sessionId,
      recordedAt: _now,
    );

Future<WatchSessionRecord> _sessionRow(
  WatchSessionStore store,
  String id, {
  String source = 'phone',
  String status = WatchSessionStatus.completed,
}) => store.append(
  WatchSessionRecord(
    recordId: 'sess-$id',
    sessionId: id,
    recordedAt: _now,
    startedAt: _now.subtract(const Duration(hours: 1)),
    modality: null,
    source: source,
    status: status,
    currentExerciseIndex: 0,
  ),
);

/// One fully settled session, oldest rows first: the session row, one `set`
/// observation with its receipt, a reading, a timer and a rating prompt. A
/// wrist-created session also carries its `end-<id>` observation and, when
/// acknowledged, its receipt.
Future<void> _settled(
  WatchSessionStore store,
  String id, {
  String source = 'phone',
  bool acknowledged = true,
}) async {
  await _sessionRow(store, id, source: source);
  await store.append(_observation(id, 'o-$id', WatchObservationKind.set));
  if (acknowledged) {
    await store.append(_confirmation('c-$id', id, ['o-$id']));
  }
  await store.append(_sample(id));
  await store.append(_timer(id));
  await store.append(_ratingPrompt(id));
  if (source == 'watch') {
    await store.append(
      _observation(id, 'end-$id', WatchObservationKind.sessionEnd),
    );
    if (acknowledged) {
      await store.append(_confirmation('c-end-$id', id, ['end-$id']));
    }
  }
}

/// Every session id seen in session rows, sorted.
List<String> _idsOf(WatchStoreContents contents) =>
    [...contents.sessions.map((row) => row.sessionId)]..sort();

/// A wrist-created session that is settled except for the one owed kind
/// [owedKind]: every other owed observation and its `end-<id>` carry a
/// receipt, [owedKind] carries none.
Future<void> _watchSessionHeldByKind(
  WatchSessionStore store,
  String id,
  String owedKind,
) async {
  await _sessionRow(store, id, source: 'watch');
  await store.append(_observation(id, 'o-$id', owedKind));
  for (final kind in const [
    WatchObservationKind.set,
    WatchObservationKind.rest,
    WatchObservationKind.effortRating,
  ]) {
    if (kind == owedKind) continue;
    final rowId = 'o-$kind-$id';
    await store.append(_observation(id, rowId, kind));
    await store.append(_confirmation('c-$rowId', id, [rowId]));
  }
  await store.append(_sample(id));
  await store.append(_timer(id));
  await store.append(_ratingPrompt(id));
  await store.append(
    _observation(id, 'end-$id', WatchObservationKind.sessionEnd),
  );
  await store.append(_confirmation('c-end-$id', id, ['end-$id']));
}

/// One receipt frame, the shape the phone's own bridge writes
/// (`lib/state/watch/watch_nutrition_log_bridge.dart`). The engine under test
/// carries no validator, so the envelope needs no `sessionId`.
Map<String, Object?> _receiptFrame(String messageId, List<String> entryIds) =>
    <String, Object?>{
      'protocolVersion': SyncProtocolValidator.protocolVersion,
      'messageId': messageId,
      'type': 'receipt',
      'origin': 'phone',
      'sentAt': '2026-09-02T09:18:30Z',
      'payload': <String, Object?>{'entryIds': entryIds},
    };

/// A wrist-created cardio session with one timed entry, one reading and its
/// end, logged through the engine.
Future<WatchSessionEngine> _wristCardio(WatchSessionStore store) async {
  final clock = _Clock(_now);
  final engine = WatchSessionEngine(store, clock: clock.call);
  await engine.createSession(modality: 'cardio');
  await engine.appendObservation({
    'entryId': 'e-1',
    'eventId': 'e-1',
    'kind': 'timed',
    'loggedAt': utcIso(clock.now),
    'sessionExerciseId': 'sx-run',
    'startedAt': utcIso(clock.now),
    'endedAt': utcIso(clock.now),
  });
  await engine.appendSensorSample(kind: WatchSensorKind.heartRate, value: 72);
  await engine.finishSession();
  return engine;
}

/// A wrist-created ended session with one unacknowledged entry and one
/// reading; the clock sits at the end instant.
Future<(WatchSessionEngine, _Clock, String)> _wristEnded(
  WatchSessionStore store,
) async {
  final clock = _Clock(_now);
  final engine = WatchSessionEngine(store, clock: clock.call);
  final session = await engine.createSession(modality: 'cardio');
  await engine.appendObservation({
    'entryId': 'e-1',
    'eventId': 'e-1',
    'kind': 'timed',
    'loggedAt': utcIso(clock.now),
    'sessionExerciseId': 'sx-run',
    'startedAt': utcIso(clock.now),
    'endedAt': utcIso(clock.now),
  });
  await engine.appendSensorSample(kind: WatchSensorKind.heartRate, value: 67);
  await engine.finishSession();
  return (engine, clock, session.sessionId);
}

/// The shell's graph, built the way `wear_app_test.dart` builds it but over an
/// in-memory store and a fake radio.
class _Harness {
  _Harness()
    : store = InMemoryWatchSessionStore(),
      transport = WearWatchTransport(link: WatchLink()) {
    engine = WatchSessionEngine(store, onEmit: transport.send);
    paths = WatchSessionStartPaths(engine: engine, store: store);
    nutrition = WatchNutritionState(engine: engine, store: store);
    orchestrator = WatchSyncOrchestrator(
      transport: transport,
      paths: paths,
      engine: engine,
      nutrition: nutrition,
      progress: WatchSyncProgress(clock: () => _syncNow),
    );
  }

  final InMemoryWatchSessionStore store;
  final WearWatchTransport transport;
  late final WatchSessionEngine engine;
  late final WatchSessionStartPaths paths;
  late final WatchNutritionState nutrition;
  late final WatchSyncOrchestrator orchestrator;

  Widget app() => WearApp(
    engine: engine,
    paths: paths,
    nutrition: nutrition,
    orchestrator: orchestrator,
    transport: transport,
  );
}

Future<void> _open(WidgetTester tester, _Harness harness) async {
  await tester.pumpWidget(harness.app());
  // Restore, the status read and the first frame: all microtasks, no clock.
  for (var i = 0; i < 8; i++) {
    await tester.pump();
  }
  // The launch catch-up's sync window (plan 322b): let it end, so the Start
  // screen shows its Sync button and no spinner keeps `pumpAndSettle` busy.
  _syncNow = _syncNow.add(const Duration(seconds: 25));
  await tester.pump(const Duration(milliseconds: 500));
}

void _mockChannels() {
  _messenger.setMockMethodCallHandler(_methods, (call) async {
    return switch (call.method) {
      'status' => <String, Object?>{
        'supported': true,
        'paired': true,
        'appInstalled': true,
        'activated': true,
        'reachable': true,
      },
      _ => null,
    };
  });
  _messenger.setMockStreamHandler(
    _events,
    MockStreamHandler.inline(
      onListen: (arguments, events) {},
      onCancel: (arguments) {},
    ),
  );
}

void _scenarios(WatchSessionStore Function() newStore) {
  test(
    'S-33801 the newest 20 settled sessions stay, the rest retire with their rows',
    () async {
      final store = newStore();
      final all = _ids(25);
      for (final id in all) {
        await _settled(store, id);
      }

      final dropped = await store.pruneSettledSessions(keepingNewest: 20);
      final left = await store.readAll();

      expect(
        dropped,
        unorderedEquals([
          for (final id in all.take(5)) ...[
            'sess-$id',
            'o-$id',
            'c-$id',
            'sen-$id',
            't-$id',
            'prompt-$id',
          ],
        ]),
      );
      expect(_idsOf(left), all.skip(5).toList());
      const retired = {'s01', 's02', 's03', 's04', 's05'};
      final kept = all.skip(5).toSet();
      expect(
        left.sessions.where((row) => retired.contains(row.sessionId)),
        isEmpty,
      );
      expect(
        left.observations.where((row) => retired.contains(row.sessionId)),
        isEmpty,
      );
      expect(
        left.confirmations.where((row) => retired.contains(row.sessionId)),
        isEmpty,
      );
      expect(
        left.sensorSamples.where((row) => retired.contains(row.sessionId)),
        isEmpty,
      );
      expect(
        left.timers.where((row) => retired.contains(row.sessionId)),
        isEmpty,
      );
      expect(
        left.ratingPrompts.where((row) => retired.contains(row.sessionId)),
        isEmpty,
        reason:
            'no session, observation, confirmation, sensor, timer or rating row of the retired five is left',
      );
      expect(
        left.observations.where((row) => kept.contains(row.sessionId)),
        hasLength(20),
      );
      expect(
        left.confirmations.where((row) => kept.contains(row.sessionId)),
        hasLength(20),
      );
      expect(
        left.sensorSamples.where((row) => kept.contains(row.sessionId)),
        hasLength(20),
      );
      expect(
        left.timers.where((row) => kept.contains(row.sessionId)),
        hasLength(20),
      );
      expect(
        left.ratingPrompts.where((row) => kept.contains(row.sessionId)),
        hasLength(20),
      );

      final countsBefore = [
        left.sessions.length,
        left.observations.length,
        left.confirmations.length,
        left.sensorSamples.length,
        left.timers.length,
        left.ratingPrompts.length,
      ];
      final droppedAgain = await store.pruneSettledSessions(keepingNewest: 20);
      final again = await store.readAll();

      expect(droppedAgain, isEmpty);
      expect(
        [
          again.sessions.length,
          again.observations.length,
          again.confirmations.length,
          again.sensorSamples.length,
          again.timers.length,
          again.ratingPrompts.length,
        ],
        countsBefore,
        reason: 'a second prune changes nothing',
      );
    },
  );

  test('S-33801 with only 20 settled sessions nothing is retired', () async {
    final store = newStore();
    final all = _ids(20);
    for (final id in all) {
      await _settled(store, id);
    }

    final dropped = await store.pruneSettledSessions(keepingNewest: 20);

    expect(dropped, isEmpty);
    final left = await store.readAll();
    expect(_idsOf(left), all);
    expect(left.observations, hasLength(20));
    expect(left.sensorSamples, hasLength(20));
  });

  test('S-33802a an unacknowledged session is held whatever its age', () async {
    final store = newStore();
    await _sessionRow(store, 'u00');
    await store.append(_observation('u00', 'o-u00', WatchObservationKind.set));
    final settled = _ids(22);
    for (final id in settled) {
      await _settled(store, id);
    }

    final dropped = await store.pruneSettledSessions(keepingNewest: 20);
    final left = await store.readAll();

    expect(_idsOf(left), [...settled.skip(2), 'u00']);
    expect(dropped, containsAll(['sess-s01', 'sess-s02']));
    expect(dropped, isNot(contains('sess-u00')));
    expect(
      left.observations.where((row) => row.sessionId == 'u00'),
      hasLength(1),
    );
    expect(
      left.observations
          .singleWhere((row) => row.sessionId == 'u00')
          .confirmedAt,
      isNull,
      reason: 'the unacknowledged set is untouched',
    );
  });

  test('S-33802b an active session is held whatever its age', () async {
    final store = newStore();
    await _sessionRow(store, 'u00', status: WatchSessionStatus.active);
    await store.append(_observation('u00', 'o-u00', WatchObservationKind.set));
    await store.append(_confirmation('c-u00', 'u00', ['o-u00']));
    final settled = _ids(22);
    for (final id in settled) {
      await _settled(store, id);
    }

    final dropped = await store.pruneSettledSessions(keepingNewest: 20);
    final left = await store.readAll();

    expect(_idsOf(left), contains('u00'));
    expect(_idsOf(left), isNot(contains('s01')));
    expect(dropped, containsAll(['sess-s01', 'sess-s02']));
    expect(dropped, isNot(contains('sess-u00')));
    expect(
      left.observations.where((row) => row.sessionId == 'u00'),
      hasLength(1),
    );
  });

  test(
    'S-33802c a session whose newest row is abandoned retires like a completed one',
    () async {
      final store = newStore();
      await _sessionRow(store, 'u00');
      await store.append(
        _observation('u00', 'o-u00', WatchObservationKind.set),
      );
      await store.append(_confirmation('c-u00', 'u00', ['o-u00']));
      // The newest session row decides: append the abandoned row after the
      // completed one, same instant, newer sequence, its own record id (the
      // store's append is idempotent on the record id).
      await store.append(
        WatchSessionRecord(
          recordId: 'sess-u00-end',
          sessionId: 'u00',
          recordedAt: _now,
          startedAt: _now.subtract(const Duration(hours: 1)),
          modality: null,
          source: 'phone',
          status: WatchSessionStatus.abandoned,
          currentExerciseIndex: 0,
        ),
      );
      final settled = _ids(21);
      for (final id in settled) {
        await _settled(store, id);
      }

      final dropped = await store.pruneSettledSessions(keepingNewest: 20);
      final left = await store.readAll();

      expect(_idsOf(left), settled.skip(1).toList());
      expect(dropped, contains('sess-u00-end'));
      expect(left.observations.where((row) => row.sessionId == 'u00'), isEmpty);
    },
  );

  test(
    'S-33803 the receipt of the entries holds the readings until the end is acknowledged',
    () async {
      final store = newStore();
      final engine = await _wristCardio(store);
      final endId = 'end-${engine.session!.sessionId}';
      expect(engine.observations.map((row) => row.entryId), contains(endId));

      await engine.applyMessage(_receiptFrame('msg-receipt-338-a', ['e-1']));

      expect(
        engine.sensorSamples,
        hasLength(1),
        reason: 'the end is still owed',
      );

      await engine.applyMessage(_receiptFrame('msg-receipt-338-b', [endId]));

      expect(engine.sensorSamples, isEmpty);
      final restored = WatchSessionEngine(store, clock: () => _now);
      await restored.restore();
      expect(restored.sensorSamples, isEmpty);
      expect(
        restored.observations.map((row) => row.entryId),
        containsAll(['e-1', endId]),
        reason: 'the observation rows stay',
      );
    },
  );

  test(
    'S-33804 raw readings of an unacknowledged ended session outlast 13 days and drop at exactly 14',
    () async {
      final store = newStore();
      // The clock is injected; T, the end instant, is the fixture's fixed past
      // date `_now`. Every step advances the injected clock from T.
      final (engine, clock, sessionId) = await _wristEnded(store);

      clock.advance(const Duration(days: 13));
      expect(await engine.pruneSettledSensorSamples(), isEmpty);
      expect(engine.sensorSamples, hasLength(1));

      clock.advance(const Duration(days: 1) - const Duration(milliseconds: 1));
      expect(await engine.pruneSettledSensorSamples(), isEmpty);
      expect(engine.sensorSamples, hasLength(1));

      clock.advance(const Duration(milliseconds: 1));
      final dropped = await engine.pruneSettledSensorSamples();
      expect(dropped, hasLength(1));
      expect(engine.sensorSamples, isEmpty);

      // A running session of the same age never loses its readings: create one,
      // give it a reading, and move the clock so its age is 14 days too.
      await engine.createSession(modality: 'cardio');
      await engine.appendSensorSample(
        kind: WatchSensorKind.heartRate,
        value: 74,
      );
      clock.advance(const Duration(days: 14));
      expect(await engine.pruneSettledSensorSamples(), isEmpty);
      final left = await store.readAll();
      expect(left.sensorSamples, hasLength(1));
      expect(left.sensorSamples.single.sessionId, isNot(sessionId));
    },
  );

  test('S-33808a readings stay while a wrist-created end is owed', () async {
    final store = newStore();
    final (engine, _, sessionId) = await _wristEnded(store);
    await engine.confirmObservations(['e-1']);

    expect(await engine.pruneSettledSensorSamples(), isEmpty);
    expect(engine.sensorSamples, hasLength(1));
    expect(
      engine.observations.map((row) => row.entryId),
      contains('end-$sessionId'),
    );
  });

  test('S-33808b acknowledging the end releases the readings', () async {
    final store = newStore();
    final (engine, _, sessionId) = await _wristEnded(store);
    await engine.confirmObservations(['e-1']);

    await engine.confirmObservations(['end-$sessionId']);

    final dropped = await engine.pruneSettledSensorSamples();
    expect(dropped, hasLength(1));
    expect(engine.sensorSamples, isEmpty);
    expect((await store.readAll()).sensorSamples, isEmpty);
  });

  test(
    'S-33808c a phone-created session needs no end: acknowledged entries release its readings',
    () async {
      final store = newStore();
      // A session the phone created, seeded straight into the store and read
      // back by a fresh engine, as the existing tests do.
      await _sessionRow(store, 'p1', source: 'phone');
      await store.append(_observation('p1', 'o-p1', WatchObservationKind.set));
      await store.append(_sample('p1'));
      final engine = WatchSessionEngine(store, clock: () => _now);
      await engine.restore();
      expect(engine.sensorSamples, hasLength(1));

      await engine.confirmObservations(['o-p1']);

      final dropped = await engine.pruneSettledSensorSamples();
      expect(dropped, ['sen-p1']);
      expect(engine.sensorSamples, isEmpty);
      expect((await store.readAll()).sensorSamples, isEmpty);
    },
  );

  test(
    'S-33808d a wrist-created session whose end was never stored keeps its readings',
    () async {
      final store = newStore();
      // Every stored entry is acknowledged, but the session carries no
      // `end-<id>` observation at all: nothing is awaiting a receipt, so only
      // the end hold itself keeps the readings (lead addition after the
      // mutation pass: the `awaiting` set cannot see an end that was never
      // stored).
      await _sessionRow(store, 'w9', source: 'watch');
      await store.append(_observation('w9', 'o-w9', WatchObservationKind.set));
      await store.append(_confirmation('c-w9', 'w9', ['o-w9']));
      await store.append(_sample('w9'));
      final engine = WatchSessionEngine(store, clock: () => _now);
      await engine.restore();
      expect(engine.sensorSamples, hasLength(1));

      expect(await engine.pruneSettledSensorSamples(), isEmpty);
      expect(engine.sensorSamples, hasLength(1));
      expect((await store.readAll()).sensorSamples, hasLength(1));
    },
  );

  test('S-33809a an owed set keeps the whole wrist-created session', () async {
    final store = newStore();
    await _watchSessionHeldByKind(store, 'w0', WatchObservationKind.set);
    final settled = _ids(21, 'a');
    for (final id in settled) {
      await _settled(store, id);
    }

    final dropped = await store.pruneSettledSessions(keepingNewest: 20);
    final left = await store.readAll();

    expect(dropped, contains('sess-a01'));
    expect(dropped, isNot(contains('sess-w0')));
    expect(_idsOf(left), contains('w0'));
    expect(
      left.observations
          .where((row) => row.sessionId == 'w0')
          .map((row) => row.recordId),
      unorderedEquals(['o-w0', 'o-rest-w0', 'o-effort_rating-w0', 'end-w0']),
    );
    expect(
      left.sensorSamples.where((row) => row.sessionId == 'w0'),
      hasLength(1),
    );
    expect(left.timers.where((row) => row.sessionId == 'w0'), hasLength(1));
    expect(
      left.ratingPrompts.where((row) => row.sessionId == 'w0'),
      hasLength(1),
    );
  });

  test('S-33809b an owed rest keeps the whole wrist-created session', () async {
    final store = newStore();
    await _watchSessionHeldByKind(store, 'w0', WatchObservationKind.rest);
    final settled = _ids(21, 'b');
    for (final id in settled) {
      await _settled(store, id);
    }

    final dropped = await store.pruneSettledSessions(keepingNewest: 20);
    final left = await store.readAll();

    expect(dropped, contains('sess-b01'));
    expect(dropped, isNot(contains('sess-w0')));
    expect(_idsOf(left), contains('w0'));
    expect(
      left.observations
          .where((row) => row.sessionId == 'w0')
          .map((row) => row.recordId),
      unorderedEquals(['o-w0', 'o-set-w0', 'o-effort_rating-w0', 'end-w0']),
    );
  });

  test(
    'S-33809c an owed effort rating keeps the whole wrist-created session',
    () async {
      final store = newStore();
      await _watchSessionHeldByKind(
        store,
        'w0',
        WatchObservationKind.effortRating,
      );
      final settled = _ids(21, 'c');
      for (final id in settled) {
        await _settled(store, id);
      }

      final dropped = await store.pruneSettledSessions(keepingNewest: 20);
      final left = await store.readAll();

      expect(dropped, contains('sess-c01'));
      expect(dropped, isNot(contains('sess-w0')));
      expect(_idsOf(left), contains('w0'));
      expect(
        left.observations
            .where((row) => row.sessionId == 'w0')
            .map((row) => row.recordId),
        unorderedEquals(['o-w0', 'o-set-w0', 'o-rest-w0', 'end-w0']),
      );
    },
  );

  test(
    'S-33809d unconfirmed water and food rows do not block a retirement and stay in the store',
    () async {
      final store = newStore();
      await _settled(store, 'r1');
      await store.append(_waterTap('wg-r1', 'r1'));
      await store.append(
        _observation('r1', 'nq-r1', WatchObservationKind.nutritionQuickLog),
      );
      final settled = _ids(21, 'd');
      for (final id in settled) {
        await _settled(store, id);
      }

      final dropped = await store.pruneSettledSessions(keepingNewest: 20);
      final left = await store.readAll();

      expect(dropped, contains('sess-r1'));
      expect(_idsOf(left), isNot(contains('r1')));
      expect(
        left.observations
            .where((row) => row.sessionId == 'r1')
            .map((row) => row.recordId),
        unorderedEquals(['wg-r1', 'nq-r1']),
        reason: 'the unconfirmed water tap and quick-log stay',
      );
    },
  );

  test(
    'S-33809e a confirmation naming a kept water tap stays; one naming only dropped rows goes',
    () async {
      final store = newStore();
      await _sessionRow(store, 'r2');
      await store.append(
        _observation('r2', 'o-r2-a', WatchObservationKind.set),
      );
      await store.append(
        _observation('r2', 'o-r2-b', WatchObservationKind.set),
      );
      await store.append(_waterTap('wg-r2', 'r2'));
      await store.append(_confirmation('c-r2-mix', 'r2', ['o-r2-a', 'wg-r2']));
      await store.append(_confirmation('c-r2-only', 'r2', ['o-r2-b']));
      final settled = _ids(21, 'e');
      for (final id in settled) {
        await _settled(store, id);
      }

      final dropped = await store.pruneSettledSessions(keepingNewest: 20);
      final left = await store.readAll();

      expect(dropped, contains('sess-r2'));
      expect(
        left.confirmations.map((row) => row.recordId),
        contains('c-r2-mix'),
      );
      expect(
        left.confirmations.map((row) => row.recordId),
        isNot(contains('c-r2-only')),
      );
      expect(left.observations.map((row) => row.recordId), contains('wg-r2'));
    },
  );

  test(
    'S-33809f a wrist-created session with no end observation is never retired',
    () async {
      final store = newStore();
      await _sessionRow(store, 'w1', source: 'watch');
      await store.append(_observation('w1', 'o-w1', WatchObservationKind.set));
      await store.append(_confirmation('c-w1', 'w1', ['o-w1']));
      final settled = _ids(21, 'f');
      for (final id in settled) {
        await _settled(store, id);
      }

      final dropped = await store.pruneSettledSessions(keepingNewest: 20);
      final left = await store.readAll();

      expect(_idsOf(left), contains('w1'));
      expect(_idsOf(left), isNot(contains('f01')));
      expect(dropped, contains('sess-f01'));
      expect(dropped, isNot(contains('sess-w1')));
    },
  );

  // The three owed kinds the arms above do not cover: each one on its own
  // holds a wrist-created session, so a kind dropped from the owed list fails
  // here by name (lead addition after the mutation pass).
  for (final kind in const [
    WatchObservationKind.hold,
    WatchObservationKind.timed,
    WatchObservationKind.round,
  ]) {
    test('S-33809g an owed $kind keeps the whole session', () async {
      final store = newStore();
      await _watchSessionHeldByKind(store, 'w0', kind);
      for (final id in _ids(21, 'g')) {
        await _settled(store, id);
      }

      final dropped = await store.pruneSettledSessions(keepingNewest: 20);
      final left = await store.readAll();

      expect(dropped, contains('sess-g01'));
      expect(dropped, isNot(contains('sess-w0')));
      expect(_idsOf(left), contains('w0'));
      expect(
        left.observations.where((row) => row.recordId == 'o-w0'),
        hasLength(1),
      );
    });
  }

  /// A later row of an existing session (a snapshot or a lifecycle change).
  Future<void> laterRow(
    WatchSessionStore store,
    String id,
    String rowId, {
    required String status,
    String source = 'phone',
  }) => store.append(
    WatchSessionRecord(
      recordId: rowId,
      sessionId: id,
      recordedAt: _now,
      startedAt: _now.subtract(const Duration(hours: 1)),
      modality: null,
      source: source,
      status: status,
      currentExerciseIndex: 0,
    ),
  );

  test(
    'S-33802d the newest session row decides: active then completed retires',
    () async {
      final store = newStore();
      await _sessionRow(store, 'm1', status: WatchSessionStatus.active);
      await laterRow(
        store,
        'm1',
        'sess-m1-end',
        status: WatchSessionStatus.completed,
      );
      for (final id in _ids(20, 'd')) {
        await _settled(store, id);
      }

      final dropped = await store.pruneSettledSessions(keepingNewest: 20);
      final left = await store.readAll();

      expect(dropped, containsAll(['sess-m1', 'sess-m1-end']));
      expect(_idsOf(left), isNot(contains('m1')));
    },
  );

  test(
    'S-33802e the newest session row decides: completed then active stays',
    () async {
      final store = newStore();
      await _sessionRow(store, 'r1');
      await laterRow(
        store,
        'r1',
        'sess-r1-again',
        status: WatchSessionStatus.active,
      );
      for (final id in _ids(21, 'e')) {
        await _settled(store, id);
      }

      final dropped = await store.pruneSettledSessions(keepingNewest: 20);
      final left = await store.readAll();

      expect(_idsOf(left), contains('r1'));
      expect(dropped, isNot(contains('sess-r1')));
      expect(dropped, contains('sess-e01'));
    },
  );

  test(
    'S-33802f recency is the newest row: an old session with a late row stays',
    () async {
      final store = newStore();
      final all = _ids(21, 'h');
      for (final id in all) {
        await _settled(store, id);
      }
      // h01 was created first but its newest row is the latest of all.
      await laterRow(
        store,
        'h01',
        'sess-h01-late',
        status: WatchSessionStatus.completed,
      );

      final dropped = await store.pruneSettledSessions(keepingNewest: 20);
      final left = await store.readAll();

      expect(dropped, contains('sess-h02'));
      expect(dropped, isNot(contains('sess-h01')));
      expect(_idsOf(left), contains('h01'));
      expect(_idsOf(left), isNot(contains('h02')));
    },
  );

  test(
    'S-33809h the creation row decides who must have an end: a session the wrist '
    'created is held even when a later row says phone',
    () async {
      final store = newStore();
      await _sessionRow(store, 'c1', source: 'watch');
      await laterRow(
        store,
        'c1',
        'sess-c1-snap',
        status: WatchSessionStatus.completed,
        source: 'phone',
      );
      await store.append(_observation('c1', 'o-c1', WatchObservationKind.set));
      await store.append(_confirmation('c-c1', 'c1', ['o-c1']));
      for (final id in _ids(21, 'k')) {
        await _settled(store, id);
      }

      final dropped = await store.pruneSettledSessions(keepingNewest: 20);
      final left = await store.readAll();

      expect(_idsOf(left), contains('c1'));
      expect(dropped, isNot(contains('sess-c1')));
      expect(dropped, contains('sess-k01'));
    },
  );
}

void main() {
  group('Mock', () {
    _scenarios(InMemoryWatchSessionStore.new);

    testWidgets(
      'S-33805 the launch prune keeps the newest 20 settled sessions',
      (tester) async {
        _mockChannels();
        final harness = _Harness();
        final all = _ids(25);
        for (final id in all) {
          await _settled(harness.store, id);
        }
        final sessionsBefore = (await harness.store.readAll()).sessions.length;
        expect(sessionsBefore, 25);

        await _open(tester, harness);

        final left = await harness.store.readAll();
        expect(_idsOf(left), all.skip(5).toList());
        final counts = [
          left.sessions.length,
          left.observations.length,
          left.sensorSamples.length,
        ];

        // A real relaunch: the shell goes away, then a new one boots over the
        // same store (a second pumpWidget of the same widget would not boot).
        await tester.pumpWidget(const SizedBox.shrink());
        await _open(tester, harness);

        final again = await harness.store.readAll();
        expect(_idsOf(again), all.skip(5).toList());
        expect(
          [
            again.sessions.length,
            again.observations.length,
            again.sensorSamples.length,
          ],
          counts,
          reason: 'a relaunch over the same store changes nothing',
        );
      },
    );
  });

  group('Hive', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('wear_store_prune_');
      Hive.init(tempDir.path);
    });

    tearDown(() async {
      await Hive.close();
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    _scenarios(HiveWatchSessionStore.new);

    test('S-33806 the Hive prune and the in-memory prune agree', () async {
      final all = _ids(25);
      final hive = HiveWatchSessionStore();
      final mock = InMemoryWatchSessionStore();
      for (final id in all) {
        await _settled(hive, id);
        await _settled(mock, id);
      }

      final droppedHive = await hive.pruneSettledSessions(keepingNewest: 20);
      final droppedMock = await mock.pruneSettledSessions(keepingNewest: 20);

      expect(droppedHive.toSet(), droppedMock.toSet());
      final leftHive = _idsOf(await hive.readAll());
      final leftMock = _idsOf(await mock.readAll());
      expect(leftHive, leftMock);
      expect(leftHive, all.skip(5).toList());
    });
  });

  test('S-33807 the launch wiring holds the prunes in Apples order', () {
    final appSource = File(
      '${Directory.current.path}/lib/watch/app/wear_app.dart',
    ).readAsStringSync().replaceAll(RegExp(r'\s+'), ' ');
    final boot = appSource.substring(
      appSource.indexOf('Future<void> _boot() async {'),
      appSource.indexOf('Future<void> _pruneAtLaunch'),
    );
    const sessionsPrune =
        'await _pruneAtLaunch(widget.engine.pruneSettledSessions);';
    const restore = 'await widget.engine.restore();';
    const readingsPrune =
        'await _pruneAtLaunch(widget.engine.pruneSettledSensorSamples);';
    expect(boot, contains(sessionsPrune));
    expect(boot, contains(restore));
    expect(boot, contains(readingsPrune));
    expect(
      boot.indexOf(sessionsPrune),
      lessThan(boot.indexOf(restore)),
      reason: 'the sessions prune comes before restore',
    );
    expect(
      boot.indexOf(restore),
      lessThan(boot.indexOf(readingsPrune)),
      reason: 'the readings prune comes after restore',
    );

    final engineSource = File(
      '${Directory.current.path}/lib/watch/session/watch_session_engine.dart',
    ).readAsStringSync().replaceAll(RegExp(r'\s+'), ' ');
    const release = 'if (acknowledged) await pruneSettledSensorSamples();';
    expect(engineSource, contains(release));
  });
}
