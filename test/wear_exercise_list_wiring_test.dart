// The phone's whole exercise list on the wrist: derivation, routing, and the
// request echo it rides on (plan 312, S-31211, S-31213, S-31214, S-31215,
// S-31217).
//
// Mock-first: an in-memory store, a fake radio, platform-channel mocks for the
// transport, and never a real `Future.delayed` inside `testWidgets`. The Hive
// side of the store is covered by `wear_exercise_list_down_test.dart`.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain_watch_link/omnitrain_watch_link.dart';

import 'package:omnitrain/core/sync_protocol/message_validator.dart';
import 'package:omnitrain/watch/app/wear_watch_transport.dart';
import 'package:omnitrain/watch/session/in_memory_watch_session_store.dart';
import 'package:omnitrain/watch/session/watch_session_engine.dart';
import 'package:omnitrain/watch/start/watch_exercise_picker.dart';
import 'package:omnitrain/watch/start/watch_session_start_paths.dart';
import 'package:omnitrain/watch/start/watch_sync_orchestrator.dart';

const MethodChannel _methods = MethodChannel('omnitrain/watch_link/methods');
const EventChannel _events = EventChannel('omnitrain/watch_link/events');

final List<MethodCall> _calls = <MethodCall>[];

TestDefaultBinaryMessenger get _messenger =>
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

/// The shared schemas, keyed the way `$ref` addresses them
/// (`test/watch_session_start_test.dart` `_validator`).
SyncProtocolValidator _validator() {
  final root = Directory(
    '${Directory.current.path}/watch/sync_protocol/schemas',
  );
  return SyncProtocolValidator({
    for (final file in root.listSync(recursive: true).whereType<File>())
      if (file.path.endsWith('.json'))
        file.path.substring(root.path.length + 1).replaceAll(r'\', '/'): jsonDecode(
          file.readAsStringSync(),
        ),
  });
}

/// A radio that reaches no one: the orchestrator test needs only the routing.
class _NoRadio implements WatchSyncTransport {
  @override
  bool get isPhoneReachable => false;

  @override
  Future<void> requestRoutines({DateTime? since}) async {}

  @override
  Future<void> requestSnapshot() async {}

  @override
  Future<void> send(Map<String, Object?> envelope) async {}
}

Map<Object?, Object?> _lastRoutinesFrame() {
  final sent = _calls.lastWhere((call) => call.method == 'sendMessage');
  return sent.arguments as Map<Object?, Object?>;
}

/// One catalog exercise of the fixtures: `e1 Alpha`, `e2 Bravo`, `e3 Charlie`,
/// and the routines pair `r1`, `r2` — every one loggable as sets/reps/load.
Map<String, Object?> _exercise(String exerciseId, String name) =>
    <String, Object?>{
      'exerciseId': exerciseId,
      'name': name,
      'capabilities': <String>['sets', 'reps', 'load'],
    };

/// One `exercises_down` batch, the shape
/// `watch/sync_protocol/fixtures/valid/exercises_down.json` carries.
Map<String, Object?> _batchEnvelope({
  required String version,
  required int index,
  required int batchCount,
  required int totalCount,
  required String generatedAt,
  required List<Map<String, Object?>> exercises,
}) => <String, Object?>{
  'protocolVersion': 1,
  'messageId': 'msg-exercises-$version-$index',
  'type': 'exercises_down',
  'origin': 'phone',
  'sentAt': generatedAt,
  'payload': <String, Object?>{
    'generatedAt': generatedAt,
    'catalogVersion': version,
    'batchIndex': index,
    'batchCount': batchCount,
    'totalCount': totalCount,
    'exercises': exercises,
  },
};

/// The routines catalog of S-31211: one routine whose single effort is on `r2`,
/// and the phone's own fallback list. The protocol refuses a `routines_down`
/// that does not list every exercise its routines reference, so the list names
/// `r2` as well as `r1`.
Map<String, Object?> _routinesDown() => <String, Object?>{
  'protocolVersion': 1,
  'messageId': 'msg-routines-p2b2',
  'type': 'routines_down',
  'origin': 'phone',
  'sentAt': '2026-01-05T09:00:00Z',
  'payload': <String, Object?>{
    'generatedAt': '2026-01-05T09:00:00Z',
    'routines': <Object?>[
      <String, Object?>{
        'routineId': 'routine-runners',
        'name': 'Runners',
        'updatedAt': '2026-01-05T09:00:00Z',
        'segments': <Object?>[
          <String, Object?>{
            'segmentId': 'seg-runners',
            'name': 'Main',
            'efforts': <Object?>[
              <String, Object?>{
                'effortId': 'eff-r2',
                'exerciseId': 'r2',
                'exerciseName': 'Runner Two',
                'effortKind': 'set',
                'capabilities': <String>['sets', 'reps', 'load'],
                'targets': <String, Object?>{'sets': 3, 'reps': 5},
              },
            ],
          },
        ],
      },
    ],
    'fallbackExercises': <Object?>[
      _exercise('r1', 'Runner One'),
      _exercise('r2', 'Runner Two'),
    ],
  },
};

/// The slot of a past session that used `e3` — what the wrist's recents are
/// read from after a relaunch.
Map<String, Object?> _e3Slot() => <String, Object?>{
  'sessionExerciseId': 'sx-e3~tok',
  'exerciseId': 'e3',
  'name': 'Charlie',
  'capabilities': <String>['sets', 'reps', 'load'],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    _calls.clear();
    _messenger.setMockMethodCallHandler(_methods, (call) async {
      _calls.add(call);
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
  });

  tearDown(() {
    _messenger.setMockMethodCallHandler(_methods, null);
    _messenger.setMockStreamHandler(_events, null);
  });

  test(
    'S-31211 the fallback list is recents, the active list, then the routines',
    () async {
      final store = InMemoryWatchSessionStore();
      final engine = WatchSessionEngine(store);
      final paths = WatchSessionStartPaths(
        engine: engine,
        store: store,
        validator: _validator(),
      );

      // A past session that used e3: the recents come from any stored session
      // row, so no end is needed.
      await engine.createSession(
        modality: null,
        exercises: <Map<String, Object?>>[_e3Slot()],
      );
      expect((await paths.applyRoutinesDown(_routinesDown())).applied, isTrue);

      final first = await paths.applyExercisesDown(
        _batchEnvelope(
          version: 'v-a',
          index: 0,
          batchCount: 2,
          totalCount: 3,
          generatedAt: '2026-01-05T10:00:00Z',
          exercises: [_exercise('e1', 'Alpha'), _exercise('e2', 'Bravo')],
        ),
      );
      expect(first.stored, isTrue);
      expect(
        first.activated,
        isFalse,
        reason: 'one batch of two is not a list',
      );

      final second = await paths.applyExercisesDown(
        _batchEnvelope(
          version: 'v-a',
          index: 1,
          batchCount: 2,
          totalCount: 3,
          generatedAt: '2026-01-05T10:00:00Z',
          exercises: [_exercise('e3', 'Charlie')],
        ),
      );
      expect(second.activated, isTrue);

      await paths.restore();
      expect(
        paths.fallbackExercises.map((exercise) => exercise.exerciseId),
        ['e3', 'e1', 'e2', 'r1', 'r2'],
        reason: 'recents, then the active list, then the routines pair',
      );

      // The same fixture with nothing from exercises_down: no active list.
      final bareStore = InMemoryWatchSessionStore();
      final bareEngine = WatchSessionEngine(bareStore);
      final barePaths = WatchSessionStartPaths(
        engine: bareEngine,
        store: bareStore,
        validator: _validator(),
      );
      await bareEngine.createSession(
        modality: null,
        exercises: <Map<String, Object?>>[_e3Slot()],
      );
      expect(
        (await barePaths.applyRoutinesDown(_routinesDown())).applied,
        isTrue,
      );
      await barePaths.restore();
      expect(
        barePaths.fallbackExercises.map((exercise) => exercise.exerciseId),
        ['e3', 'r1', 'r2'],
        reason: 'without an active list the wrist keeps the list it can derive',
      );
    },
  );

  test(
    'S-31213 the orchestrator stores batches and drops what it must not',
    () async {
      final store = InMemoryWatchSessionStore();
      final engine = WatchSessionEngine(store);
      final paths = WatchSessionStartPaths(
        engine: engine,
        store: store,
        validator: _validator(),
      );
      final orchestrator = WatchSyncOrchestrator(
        transport: _NoRadio(),
        paths: paths,
        engine: engine,
      );

      // A first batch is stored before its version is complete.
      expect(
        await orchestrator.receive(
          _batchEnvelope(
            version: 'v-a',
            index: 0,
            batchCount: 2,
            totalCount: 3,
            generatedAt: '2026-01-05T10:00:00Z',
            exercises: [_exercise('e1', 'Alpha'), _exercise('e2', 'Bravo')],
          ),
        ),
        isTrue,
      );

      // The second batch completes v-a, activated at 10:05.
      expect(
        await orchestrator.receive(
          _batchEnvelope(
            version: 'v-a',
            index: 1,
            batchCount: 2,
            totalCount: 3,
            generatedAt: '2026-01-05T10:05:00Z',
            exercises: [_exercise('e3', 'Charlie')],
          ),
        ),
        isTrue,
      );
      expect(paths.exercisesVersion, 'v-a');

      // A complete version older than the list the wrist holds is understood
      // and dropped: not stored.
      expect(
        await orchestrator.receive(
          _batchEnvelope(
            version: 'v-c',
            index: 0,
            batchCount: 1,
            totalCount: 1,
            generatedAt: '2026-01-05T10:00:00Z',
            exercises: [_exercise('e1', 'Alpha')],
          ),
        ),
        isFalse,
      );

      // A batch whose index is not below its count is refused by the protocol's
      // validator; nothing is written for it.
      expect(
        await orchestrator.receive(
          _batchEnvelope(
            version: 'v-a',
            index: 2,
            batchCount: 2,
            totalCount: 3,
            generatedAt: '2026-01-05T10:00:00Z',
            exercises: [_exercise('e1', 'Alpha')],
          ),
        ),
        isFalse,
      );
      final batches = (await store.readAll()).exerciseBatches;
      expect(batches, hasLength(2));
      expect(batches.where((row) => row.batchIndex == 2), isEmpty);
    },
  );

  group('S-31214 the routines request echoes the exercise-list version', () {
    test('names the version the wrist holds', () async {
      final transport = WearWatchTransport(link: WatchLink());
      addTearDown(transport.close);
      await transport.start();

      transport.exercisesVersion = () => 'v-a';
      _calls.clear();
      await transport.requestRoutines(since: DateTime.utc(2026, 11, 20, 9));
      final frame = _lastRoutinesFrame();
      expect(frame['exercisesVersion'], 'v-a');
      expect(frame['since'], '2026-11-20T09:00:00.000Z');
      expect(frame['request'], 'routines');
    });

    test('omits the key when no callback is wired', () async {
      final transport = WearWatchTransport(link: WatchLink());
      addTearDown(transport.close);
      await transport.start();

      _calls.clear();
      await transport.requestRoutines();
      expect(
        _lastRoutinesFrame().keys.toSet(),
        {'request'},
        reason: 'a wrist holding no list sends the frame it always sent',
      );
    });

    test('reads the callback on every request', () async {
      final transport = WearWatchTransport(link: WatchLink());
      addTearDown(transport.close);
      await transport.start();

      String? held;
      transport.exercisesVersion = () => held;

      _calls.clear();
      await transport.requestRoutines();
      expect(_lastRoutinesFrame().containsKey('exercisesVersion'), isFalse);

      held = '';
      _calls.clear();
      await transport.requestRoutines();
      expect(
        _lastRoutinesFrame().keys.toSet(),
        {'request'},
        reason: 'an empty version names no list, as a null one does not',
      );

      held = 'v-a';
      _calls.clear();
      await transport.requestRoutines();
      expect(_lastRoutinesFrame()['exercisesVersion'], 'v-a');
    });
  });

  test(
    'S-31215 wear_main wires the exercise-list version into the transport',
    () {
      final source = File(
        '${Directory.current.path}/lib/watch/wear_main.dart',
      ).readAsStringSync();

      const statement =
          'transport.exercisesVersion = () => paths.exercisesVersion;';
      expect(
        RegExp(RegExp.escape(statement)).allMatches(source),
        hasLength(1),
        reason: 'the wiring statement, not a substring of some other line',
      );
      expect(
        source.contains('paths: paths,'),
        isTrue,
        reason:
            'the version the transport reads is the paths the orchestrator '
            'is built with',
      );
    },
  );

  testWidgets('S-31217 the picker lists the whole list and adds the pick', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(400, 400);
    addTearDown(tester.view.reset);

    final store = InMemoryWatchSessionStore();
    final engine = WatchSessionEngine(store);
    final paths = WatchSessionStartPaths(
      engine: engine,
      store: store,
      validator: _validator(),
    );
    await engine.restore();
    await paths.restore();

    expect(
      (await paths.applyExercisesDown(
        _batchEnvelope(
          version: 'v-a',
          index: 0,
          batchCount: 2,
          totalCount: 3,
          generatedAt: '2026-01-05T10:00:00Z',
          exercises: [_exercise('e1', 'Alpha'), _exercise('e2', 'Bravo')],
        ),
      )).stored,
      isTrue,
    );
    expect(
      (await paths.applyExercisesDown(
        _batchEnvelope(
          version: 'v-a',
          index: 1,
          batchCount: 2,
          totalCount: 3,
          generatedAt: '2026-01-05T10:00:00Z',
          exercises: [_exercise('e3', 'Charlie')],
        ),
      )).activated,
      isTrue,
    );

    // A free workout: a pick needs a live session to land in.
    await engine.createSession(modality: null);

    await tester.pumpWidget(
      MaterialApp(home: WatchExercisePickerScreen(paths: paths)),
    );
    await tester.pump();

    expect(find.text('Alpha'), findsOneWidget);
    expect(find.text('Bravo'), findsOneWidget);
    expect(find.text('Charlie'), findsOneWidget);

    await tester.tap(find.text('Alpha'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    final exercises = engine.session!.exercises;
    expect(exercises, hasLength(1));
    expect(exercises.single['exerciseId'], 'e1');
  });
}
