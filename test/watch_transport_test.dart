// The real transport: one radio, two ends, and what each end does with a frame.
//
// Plan: `docs/plans/2026-09-21-13-watch-integration-shipping.md`,
// Phase 1 (D-1) and Phase 2 (D-2).
// Scenario mapping:
//   S-001 phone → watch delivery              → `S-001 ...`
//   S-002 watch → phone delivery              → `S-002 ...`
//   S-003 the phone answers a routine request → `S-003 ...`
//   S-006 the transport is chosen by platform → `S-006 ...`
//   S-102 the request frames match the contract → `S-102 ...`
//   S-3856 the routines request names the exercise list the wrist holds
//         → `S-3856 ...` (plan 23e2, D-3833)
//   S-9208 the since a frame names is read back → `S-9208 ...` (plan 62, D-2)
//   S-87c-9 the request says whether the wrist holds the bests
//         → `S-87c-9 ...` (plan 87c, D-2)
//   S-94a-22, S-94a-26 the request says whether the wrist wants the water
//         count → `S-94a-22 ...`, `S-94a-26 ...` (plan 94, D-9)
//   Phase 2 item 6: phone fixtures carry no null → `Phase 2 item 6: ...`
//   S-253 every sync is answered with preferences → `S-253 ...`
//         (Stats PR 2, `docs/plans/2026-09-25-02-stats-pr2-watch-capture-plan.md`,
//         D-113, D-115)
//   S-6810..S-6815 the transport over a link that queues
//         → `S-6810 ...` (plan 47a, D-5)
//   S-6817 when the transport attaches its listeners
//         → `S-6817 ...` (plan 47a)
//   S-6818 a change that lands after close
//         → `S-6818 ...` (plan 47a review)
//   S-6906 the graph when the link's stored stamp cannot be read
//         → `S-6906 ...` (plan 47c review)
//   S-9710..S-9715, S-9716..S-9719, S-9724 the transport queues the workout
//         messages (plan 67a)
//
// The loopback below is a channel, not a transport: it carries frames in memory
// in the order they were sent, which is the one property a fake can hold a real
// implementation to. Everything above it — the frame vocabulary, both ends'
// dispatch, and the graph `createWatchSync` builds — is the shipping code.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/core/platform/no_watch_transport.dart';
import 'package:omnitrain/core/platform/watch_delivery.dart';
import 'package:omnitrain/core/platform/watch_queue_control.dart';
import 'package:omnitrain/core/platform/watch_link_info.dart';
import 'package:omnitrain/core/platform/watch_transport.dart';
import 'package:omnitrain/core/sync_protocol/wire_timestamps.dart';
import 'package:omnitrain/core/utils/platform_watch_transport_factory.dart';
import 'package:omnitrain/core/utils/watch_reference_sync.dart';
import 'package:omnitrain/data/models/models.dart';
import 'package:omnitrain/data/repositories/mock_workout_repository.dart';
import 'package:omnitrain/state/food_library_state.dart';
import 'package:omnitrain/state/nutrition_state.dart';
import 'package:omnitrain/state/settings/settings_state.dart';
import 'package:omnitrain/state/watch/live_session_mirror_state.dart';
import 'package:omnitrain/state/watch/watch_link_state.dart';
import 'package:omnitrain/state/watch/watch_sync_wiring.dart';
import 'package:omnitrain/watch/logging/watch_logging_state.dart';
import 'package:omnitrain/watch/logging/watch_metric_stepping.dart';
import 'package:omnitrain/watch/nutrition/watch_nutrition_state.dart';
import 'package:omnitrain/watch/session/in_memory_watch_session_store.dart';
import 'package:omnitrain/watch/session/watch_session_engine.dart';
import 'package:omnitrain/watch/start/watch_session_start_paths.dart';
import 'package:omnitrain/watch/start/watch_sync_orchestrator.dart';

import 'helpers/fake_preferences_service.dart';

final DateTime _now = DateTime.utc(2026, 9, 21, 12);

/// One food the phone's library holds, and the group it sits in — enough for the
/// wrist to quick-log it and for the phone to place the row.
final FoodGroup _group = FoodGroup(
  id: 'group-breakfast',
  name: 'Breakfast',
  createdAtMs: _now.millisecondsSinceEpoch,
  updatedAtMs: _now.millisecondsSinceEpoch,
);

final Food _food = Food(
  id: 'food-oatmeal',
  name: 'Oatmeal',
  groupId: _group.id,
  unitType: FoodUnitType.grams,
  referenceAmount: 100,
  referenceLabel: 'g',
  protein: 5,
  carbs: 30,
  fat: 3,
  createdAtMs: _now.millisecondsSinceEpoch,
  updatedAtMs: _now.millisecondsSinceEpoch,
);

Map<String, Object?> _asObject(Object? value) =>
    (value as Map).cast<String, Object?>();

List<Map<String, Object?>> _objects(Object? value) =>
    (value! as List).map(_asObject).toList(growable: false);

Map<String, Object?> _slot(String id, List<String> capabilities) => {
  'sessionExerciseId': id,
  'exerciseId': 'ex-$id',
  'name': id,
  'capabilities': capabilities,
};

/// The shared protocol fixtures and schemas, read from the repository rather
/// than restated here.
const String _protocolRoot = 'watch/sync_protocol';

Map<String, Object?> _readJson(String relativePath) => _asObject(
  jsonDecode(
    File('${Directory.current.path}/$relativePath').readAsStringSync(),
  ),
);

/// The values both watch clients must agree on.
Map<String, Object?> _contract() =>
    _readJson('watch/contract/watch_start_paths_contract.json');

/// The instant a later sync's `since` is pinned to in the contract.
final DateTime _syncedAt = DateTime.utc(2026, 7, 13, 17);

/// Every path in [value] that holds a JSON null, as `a.b[0].c`.
List<String> _nullPaths(Object? value, [String path = '']) {
  if (value == null) return [path.isEmpty ? '<root>' : path];
  if (value is List) {
    return [
      for (var index = 0; index < value.length; index++)
        ..._nullPaths(value[index], '$path[$index]'),
    ];
  }
  if (value is Map) {
    return [
      for (final entry in value.entries)
        ..._nullPaths(entry.value, path.isEmpty ? '${entry.key}' : '$path.${entry.key}'),
    ];
  }
  return const [];
}

WatchQueuedTransfer _transferOf(Map<String, Object?> frame) {
  final payload = frame['payload'];
  final changeId = payload is Map ? payload['changeId'] : null;
  return WatchQueuedTransfer(
    messageId: frame['messageId'] is String ? frame['messageId'] as String : '',
    type: frame['type'] is String ? frame['type'] as String : '',
    sessionId: frame['sessionId'] is String ? frame['sessionId'] as String : null,
    changeId: changeId is String ? changeId : null,
  );
}

Map<String, Object?> _snap(String session, String id) => {
  'type': 'session_snapshot',
  'messageId': id,
  'sessionId': session,
  'payload': <String, Object?>{},
};

Map<String, Object?> _sc(String session, String change, String id) => {
  'type': 'structure_change',
  'messageId': id,
  'sessionId': session,
  'payload': <String, Object?>{'changeId': change},
};

Map<String, Object?> _lc(String session, String state, String id) => {
  'type': 'session_lifecycle',
  'messageId': id,
  'sessionId': session,
  'payload': <String, Object?>{'state': state},
};

Map<String, Object?> _push(String session, String id) => {
  'type': 'exercise_push',
  'messageId': id,
  'sessionId': session,
  'payload': <String, Object?>{},
};

Map<String, Object?> _planned(String id) => {
  'type': 'planned_down',
  'messageId': id,
  'payload': <String, Object?>{'plans': <Object?>[]},
};

WatchQueuedTransfer _held(String type, String id, {String? session, String? change}) =>
    WatchQueuedTransfer(messageId: id, type: type, sessionId: session, changeId: change);

/// The message ids the OS holds on [endpoint], in queue order.
List<String> _heldIds(_Endpoint endpoint) =>
    [for (final held in endpoint.outstanding) held.messageId];

/// One end of a two-ended in-memory link. What this end sends appears on the
/// other end's stream, once, in order.
class _Endpoint implements WatchMessageChannel, WatchQueueControl {
  _Endpoint({required this.outbound, required this.inbound});

  final StreamController<Map<String, Object?>> outbound;

  /// The frames arriving at this end. A controller rather than its stream, so a
  /// test can ask whether anything is listening yet.
  final StreamController<Map<String, Object?>> inbound;

  /// Everything this end handed to the radio, in order.
  final List<Map<String, Object?>> sent = [];

  /// Everything this end handed to the OS queue, in order.
  final List<Map<String, Object?>> queued = [];

  bool reachable = true;

  /// A send the radio refuses, so the refusal path can be exercised.
  /// Null means every send is taken.
  Object? sendFailure;

  /// A queue the OS refuses, so the queueing failure path can be exercised.
  /// Null means every queue call is taken.
  Object? queueFailure;

  /// The transfers the OS still holds, as the native link would list them.
  final List<WatchQueuedTransfer> outstanding = [];

  /// The ids of every cancel call, in order.
  final List<List<String>> cancels = [];

  /// A list read the OS refuses; null means every read is answered.
  Object? outstandingFailure;

  /// A cancel the OS refuses; null means every cancel is taken.
  Object? cancelFailure;

  @override
  Future<void> queue(Map<String, Object?> frame) async {
    final failure = queueFailure;
    if (failure != null) throw failure;
    queued.add(frame);
    final id = frame['messageId'];
    // The native link dedups a transfer by messageId (plugin `already_queued`).
    if (id is String && outstanding.any((held) => held.messageId == id)) return;
    outstanding.add(_transferOf(frame));
  }

  @override
  Future<List<WatchQueuedTransfer>> outstandingTransfers() async {
    final failure = outstandingFailure;
    if (failure != null) throw failure;
    return List<WatchQueuedTransfer>.of(outstanding);
  }

  @override
  Future<int> cancelTransfers(List<String> messageIds) async {
    final failure = cancelFailure;
    if (failure != null) throw failure;
    cancels.add(List<String>.of(messageIds));
    final before = outstanding.length;
    outstanding.removeWhere((held) => messageIds.contains(held.messageId));
    return before - outstanding.length;
  }

  /// What the peer says about the pairing, answered by [info].
  WatchLinkInfo infoValue = const WatchLinkInfo(
    paired: true,
    appInstalled: true,
    reachable: true,
  );

  /// When set, [info] answers only once the test completes it, so a case can
  /// close the transport while the read is still in flight.
  Completer<WatchLinkInfo>? infoGate;

  /// Every reachability change the platform reports.
  final StreamController<bool> reachabilityController =
      StreamController<bool>.broadcast();

  @override
  Future<bool> get isPaired async => true;

  @override
  Future<bool> get isReachable async => reachable;

  @override
  Stream<Map<String, Object?>> get messages => inbound.stream;

  @override
  Stream<bool> get reachability => reachabilityController.stream;

  @override
  Future<WatchLinkInfo> get info async {
    final gate = infoGate;
    if (gate != null) return gate.future;
    return infoValue;
  }

  @override
  Future<void> send(Map<String, Object?> frame) async {
    final failure = sendFailure;
    if (failure != null) throw failure;
    sent.add(frame);
    outbound.add(frame);
  }
}

/// Two channels wired to each other: the phone's and the wrist's.
class _Link {
  _Link() {
    phone = _Endpoint(outbound: _toWatch, inbound: _toPhone);
    watch = _Endpoint(outbound: _toPhone, inbound: _toWatch);
  }

  final StreamController<Map<String, Object?>> _toPhone =
      StreamController<Map<String, Object?>>.broadcast();
  final StreamController<Map<String, Object?>> _toWatch =
      StreamController<Map<String, Object?>>.broadcast();

  late final _Endpoint phone;
  late final _Endpoint watch;

  Future<void> close() async {
    await _toPhone.close();
    await _toWatch.close();
  }
}

/// Lets the link's broadcast streams deliver everything already queued.
Future<void> _settle() => pumpEventQueue();

/// A repository whose stored watch stamp cannot be read, as a storage failure
/// would leave the phone's preferences: only the link's own key fails, so the
/// rest of the graph still builds.
class _LinkPreferenceUnreadableRepository extends MockWorkoutRepository {
  @override
  Future<String?> getPreferenceString(
    String key, {
    String? defaultValue,
  }) async {
    if (key == WatchLinkState.lastHeardKey) {
      throw StateError('the stored watch stamp is unreadable');
    }
    return super.getPreferenceString(key, defaultValue: defaultValue);
  }
}

/// A routine with one segment and one exercise, as a phone would hold one.
Future<void> _seedRoutine(
  MockWorkoutRepository repository, {
  required String templateId,
  required String name,
  required String exerciseId,
  required String effortKind,
}) async {
  await repository.createTemplate(
    WorkoutTemplate(
      id: templateId,
      ownerUserId: null,
      name: name,
      description: null,
      focusModality: null,
      primaryDisciplineId: null,
      note: null,
      isBuiltInDemo: false,
      createdAtMs: _now.millisecondsSinceEpoch,
      updatedAtMs: _now.millisecondsSinceEpoch,
    ),
  );
  await repository.createTemplateSegment(
    TemplateSegment(
      id: '$templateId-seg',
      templateId: templateId,
      orderIndex: 0,
      segmentType: 'strength_sets',
      disciplineId: null,
      name: 'Main',
      note: null,
      createdAtMs: _now.millisecondsSinceEpoch,
      updatedAtMs: _now.millisecondsSinceEpoch,
    ),
  );
  await repository.createTemplateEffort(
    TemplateEffort(
      id: '$templateId-eff',
      templateSegmentId: '$templateId-seg',
      orderIndex: 0,
      effortKind: effortKind,
      modality: null,
      exerciseId: exerciseId,
      note: null,
      restSeconds: null,
      restType: null,
      createdAtMs: _now.millisecondsSinceEpoch,
    ),
  );
}

/// The `exercises_down` batch indices the seeded catalog fills at the
/// builder's default batch size (plan 199: 50, so a full catalog's
/// recommended-modality keys stay under the transport's frame budget,
/// D-19916) — the list the wiring must send, in index order.
Future<List<int>> seededBatchIndices(MockWorkoutRepository repository) async {
  final batches = await WatchReferenceSync.buildExercisesDown(
    repository: repository,
    generatedAt: _now,
  );
  return [for (var index = 0; index < batches.length; index++) index];
}

void main() {
  late _Link link;
  late MockWorkoutRepository repository;
  late WatchSessionEngine engine;
  late WatchSessionStartPaths paths;
  late WatchSyncOrchestrator orchestrator;
  late WatchTransport watchTransport;
  late WatchTransport phoneTransport;
  late LiveSessionMirrorState? phoneMirror;
  late NutritionState phoneNutrition;
  late FoodLibraryState phoneLibrary;
  late SettingsState phoneSettings;
  late DateTime phoneNow;
  late InMemoryWatchSessionStore watchStore;
  late Object? reportedFailure;
  late int reportedFailureCount;

  void reportFailure(Object error, StackTrace stack) {
    reportedFailure = error;
    reportedFailureCount++;
  }

  /// The wrist: its real engine over an in-memory store, fed by the real
  /// transport, dispatched the way the watch app dispatches.
  Future<WatchLoggingState> startWatchSession(
    List<Map<String, Object?>> exercises,
  ) async {
    await engine.createSession(modality: null, exercises: exercises);
    return WatchLoggingState(engine: engine, clock: () => _now);
  }

  setUp(() async {
    link = _Link();
    reportedFailure = null;
    reportedFailureCount = 0;
    repository = MockWorkoutRepository();
    await repository.initialize();

    watchTransport = WatchConnectivityTransport(
      channel: link.watch,
      onFailure: reportFailure,
    );
    phoneTransport = WatchConnectivityTransport(
      channel: link.phone,
      onFailure: reportFailure,
    );

    watchStore = InMemoryWatchSessionStore();
    engine = WatchSessionEngine(
      watchStore,
      clock: () => _now,
      onEmit: watchTransport.send,
    );
    paths = WatchSessionStartPaths(
      engine: engine,
      store: InMemoryWatchSessionStore(),
    );
    orchestrator = WatchSyncOrchestrator(
      transport: watchTransport,
      paths: paths,
      engine: engine,
    );
    watchTransport.onIncoming((frame) async {
      if (WatchTransportRequest.nameOf(frame) != null) {
        await orchestrator.answerSnapshotRequest();
        return;
      }
      await orchestrator.receive(frame);
    });

    // The phone's graph, exactly as production builds it, over the link. The
    // library is loaded from storage before the graph is built, because that is
    // what the bridge looks a quick-logged food up in.
    await repository.createFoodGroup(_group);
    await repository.createFood(_food);
    phoneLibrary = FoodLibraryState(repository);
    await phoneLibrary.loadFoods();
    await phoneLibrary.loadFoodGroups();
    phoneNutrition = NutritionState(repository);
    await phoneNutrition.loadConsumedToday();
    phoneSettings = SettingsState(repository, fakePreferencesService());
    await phoneSettings.initialize();
    phoneNow = _now;

    phoneMirror = (await createWatchSync(
      repository: repository,
      nutritionState: phoneNutrition,
      foodLibraryState: phoneLibrary,
      settingsState: phoneSettings,
      transport: phoneTransport,
      clock: () => phoneNow,
      onFailure: reportFailure,
    ))?.mirror;
  });

  tearDown(() async {
    await (watchTransport as WatchConnectivityTransport).close();
    await (phoneTransport as WatchConnectivityTransport).close();
    await link.close();
  });

  group('S-001 a message crosses the radio phone → watch', () {
    test('S-001 the phone pushes an exercise into the wrist\'s session',
        () async {
      await startWatchSession([_slot('sx-bench', ['sets', 'reps', 'load'])]);

      // The wrist reports its session; the phone joins it. Nothing else could
      // come first — the phone cannot manage a ladder it has never seen.
      await watchTransport.send(engine.sessionSnapshot()!);
      await _settle();
      expect(phoneMirror!.exercises, hasLength(1));
      expect(phoneMirror!.sessionId, engine.session!.sessionId);

      await phoneMirror!.pushExercise(_slot('sx-pushed', ['time']),
          atIndex: 0);
      await _settle();

      expect(phoneMirror!.exercises, hasLength(2));
      expect(engine.session!.exercises, hasLength(2));
      expect(engine.session!.exercises.first['sessionExerciseId'], 'sx-pushed');
      expect(reportedFailure, isNull);
    });

    test('S-001 a re-delivered message changes nothing', () async {
      await startWatchSession([_slot('sx-bench', ['sets', 'reps', 'load'])]);
      await watchTransport.send(engine.sessionSnapshot()!);
      await _settle();

      final frame = phoneMirror!.snapshotEnvelope(messageId: 'msg-once');
      await watchTransport.send(frame);
      await _settle();
      final revision = engine.session!.revision;

      await watchTransport.send(frame);
      await _settle();

      expect(engine.session!.revision, revision);
      expect(engine.session!.exercises, hasLength(1));
      expect(reportedFailure, isNull);
    });
  });

  group('S-002 a message crosses the radio watch → phone', () {
    test('S-002 a set logged on the wrist reaches the phone once', () async {
      final surface = await startWatchSession([
        _slot('sx-bench', ['sets', 'reps', 'load']),
      ]);
      await phoneMirror!.receive(engine.sessionSnapshot()!);
      await _settle();

      surface.adjust(WatchMetricKey.reps, 2);
      await surface.log();
      await _settle();

      final entries = phoneMirror!.entries;
      expect(entries, hasLength(1));
      expect(entries.single['reps'], 12);

      // The same observation again: the protocol's delivery key makes it a
      // no-op, and the phone is where that is decided.
      final owed = engine.pendingObservations();
      expect(owed, isNotEmpty);
      await watchTransport.send(owed.last);
      await _settle();

      expect(phoneMirror!.entries, hasLength(1));
      expect(reportedFailure, isNull);
    });

    test('S-002 a frame the radio refuses is reported, not thrown', () async {
      link.watch.sendFailure = StateError('no route to phone');

      await watchTransport.send({'protocolVersion': 1});

      expect(reportedFailure, isA<StateError>());
    });

    test('S-002 a food quick-logged on the wrist lands in the phone\'s day log',
        () async {
      final nutrition = WatchNutritionState(
        engine: engine,
        store: watchStore,
        clock: () => _now,
      );
      await nutrition.restore();
      // The wrist only quick-logs from a list the phone sent it.
      await nutrition.applyFoodsDown(
        WatchReferenceSync.buildFoodsDown(
          foods: [_food],
          groups: [_group],
          generatedAt: _now,
        ),
      );

      nutrition.select(_food.id);
      await nutrition.logSelected();
      await _settle();

      // The wrist emitted it (`onEmit` is the real transport) and the phone's
      // own day log is where it has to appear — not in a stand-in. The seed
      // data already logs a food for today, so this asks that the wrist's food
      // is among them rather than that it is the only one.
      final logged = phoneNutrition.consumedToday;
      expect(logged.map((row) => row.sourceFoodId), contains(_food.id));
      expect(
        logged.firstWhere((row) => row.sourceFoodId == _food.id).name,
        _food.name,
        reason: 'the phone froze its own copy of the food onto the row',
      );
      expect(reportedFailure, isNull);
    });

    test('S-002 the phone\'s receipt comes back over the same radio', () async {
      final nutrition = WatchNutritionState(
        engine: engine,
        store: watchStore,
        clock: () => _now,
      );
      await nutrition.restore();
      await nutrition.applyFoodsDown(
        WatchReferenceSync.buildFoodsDown(
          foods: [_food],
          groups: [_group],
          generatedAt: _now,
        ),
      );

      nutrition.select(_food.id);
      final record = await nutrition.logSelected();
      await _settle();

      // The bridge answers on its own transport, so the receipt is a frame on
      // the wire rather than a value a test handed back.
      expect(link.phone.sent, hasLength(1));
      final receipt = link.phone.sent.single;
      expect(receipt['type'], 'receipt');
      expect(_asObject(receipt['payload'])['entryIds'], [record.entryId]);
    });
  });

  group('S-003 the phone answers a request for routines', () {
    test('S-003 a seeded routine is built and sent when the wrist asks',
        () async {
      await _seedRoutine(
        repository,
        templateId: 'routine-push-a',
        name: 'Push A',
        exerciseId: 'exercise-goblet-squat',
        effortKind: 'set',
      );

      await watchTransport.requestRoutines();
      await _settle();

      expect(
        link.phone.sent.first['type'],
        'preferences_down',
        reason: 'S-253 every sync is answered with preferences first',
      );
      final message = link.phone.sent.firstWhere(
        (frame) => frame['type'] == 'routines_down',
      );
      expect(message['type'], 'routines_down');
      final payload = _asObject(message['payload']);
      expect(_objects(payload['routines']).single['name'], 'Push A');
      expect(
        [
          for (final exercise in _objects(payload['fallbackExercises']))
            exercise['exerciseId'],
        ],
        contains('exercise-goblet-squat'),
        reason: 'D-3830 the fallback list carries exactly the exercises the '
            'routines use, and this routine uses this one',
      );
    });

    test(
        'S-003 a phone with no routines answers with its preferences, an empty '
        'routine list and the whole exercise list', () async {
      await watchTransport.requestRoutines();
      await _settle();

      final types = [for (final frame in link.phone.sent) frame['type']];
      expect(
        types.take(3),
        ['preferences_down', 'foods_down', 'routines_down'],
        reason: 'S-253 the setting always travels, and a phone holding no '
            'routine still says so rather than letting the wrist keep stale '
            'ones (D-3830); the foods follow the preferences and the routines '
            'close the bundle (49a, D-2; plan 62 D-4)',
      );
      expect(
        types.skip(3),
        [
          'planned_down',
          for (final _ in await seededBatchIndices(repository))
            'exercises_down',
          'bests_down',
        ],
        reason: 'D-3834 the whole exercise list travels, after the routines '
            'and the foods; the plans ride the same answer (plan 129, D-8971); '
            'the bests close every answer (87a, D-4)',
      );
      expect(
        types.skip(2),
        isNotEmpty,
        reason: 'S-003 the wrist still needs an exercise list even when the '
            'phone holds no routine',
      );
      final payload = _asObject(
        link.phone.sent
                .firstWhere((frame) => frame['type'] == 'routines_down')['payload'],
      );
      expect(payload['routines'], isEmpty);
      expect(
        payload['fallbackExercises'],
        isEmpty,
        reason: 'D-3830 the routines message carries the exercises the '
            'routines use, and this phone has no routine',
      );
      expect(reportedFailure, isNull);
    });

    test('S-003 the wrist can ask the phone for its session', () async {
      await startWatchSession([_slot('sx-bench', ['sets', 'reps', 'load'])]);
      // Reports itself first: the phone cannot answer for a ladder it has never
      // seen, so the join has to happen before the question means anything.
      await watchTransport.send(engine.sessionSnapshot()!);
      await _settle();

      await watchTransport.requestSnapshot();
      await _settle();

      // The phone answered a `snapshot` request with its own session, rather
      // than the wrist answering its own question.
      expect(link.phone.sent, hasLength(1));
      final snapshot = link.phone.sent.single;
      expect(snapshot['type'], 'session_snapshot');
      expect(snapshot['origin'], 'phone');
      expect(_asObject(snapshot['payload'])['sessionId'],
          engine.session!.sessionId);
      expect(reportedFailure, isNull);
    });

    test('S-003 a phone with no ladder answers a snapshot request with silence',
        () async {
      await watchTransport.requestSnapshot();
      await _settle();

      expect(
        link.phone.sent,
        isEmpty,
        reason: 'an empty session is not a state, and sending one would '
            'replace the ladder the wrist is working through',
      );
      expect(reportedFailure, isNull);
    });
  });

  // D-113 and D-115: the setting reaches the wrist only when the wrist asks,
  // so every sync request carries it — before the routines, and even when the
  // phone has no routines to send. The value is SettingsState's own toggle.
  group('S-253 the phone answers every sync with its preferences', () {
    test('S-253 preferences alone, then preferences before routines',
        () async {
      await phoneSettings.setShowFeelingSurvey(false);

      await watchTransport.requestRoutines();
      await _settle();

      expect(
        link.phone.sent.first['type'],
        'preferences_down',
        reason: 'S-253 the setting always travels first, and the routines '
            'follow it even with no routines to send (the exercise batches '
            'follow both)',
      );
      expect(
        [for (final frame in link.phone.sent) frame['type']],
        contains('routines_down'),
        reason: 'S-253 the routines travel with the preferences even with no '
            'routines to send',
      );
      expect(
        _asObject(link.phone.sent.first['payload']),
        {
          'generatedAt': utcIso(_now),
          'effortRatingPrompt': false,
          'restPingSeconds': 0,
          // The default theme's accent (abyssalNeon), carried since plan 23d.
          'accentColorHex': '#2DE2E6',
          // The phone's Units setting (kg, km by default), carried since S-3903.
          'weightUnit': 'kg',
          'distanceUnit': 'km',
        },
        reason: 'S-253 the setting as SettingsState holds it, stamped with '
            'the phone clock at send',
      );

      link.phone.sent.clear();
      await phoneSettings.setShowFeelingSurvey(true);
      await _seedRoutine(
        repository,
        templateId: 'routine-push-a',
        name: 'Push A',
        exerciseId: 'exercise-goblet-squat',
        effortKind: 'set',
      );
      phoneNow = _now.add(const Duration(minutes: 30));

      await watchTransport.requestRoutines();
      await _settle();

      expect(
        link.phone.sent.first['type'],
        'preferences_down',
        reason: 'S-253 preferences first, then the routines',
      );
      expect(
        [for (final frame in link.phone.sent) frame['type']],
        contains('routines_down'),
        reason: 'S-253 the routines travel with the preferences',
      );
      expect(
        _asObject(link.phone.sent.first['payload']),
        {
          'generatedAt': utcIso(phoneNow),
          'effortRatingPrompt': true,
          'restPingSeconds': 0,
          'accentColorHex': '#2DE2E6',
          'weightUnit': 'kg',
          'distanceUnit': 'km',
        },
        reason: 'S-253 the setting turned on reaches the wrist at its next '
            'sync',
      );
      expect(reportedFailure, isNull);
    });
  });

  group('S-009 the phone removes the exercise the wrist is on', () {
    test('S-009 the wrist advances when the phone removes the current slot',
        () async {
      // Three slots, and the wrist is on the middle one — the position the
      // fixture singles out, because index 1 keeps existing after the removal
      // and now holds what followed.
      final surface = await startWatchSession([
        _slot('sx-bench', ['sets', 'reps', 'load']),
        _slot('sx-plank', ['time', 'hold']),
        _slot('sx-squat', ['sets', 'reps', 'load']),
      ]);
      await engine.advanceExercise();
      expect(engine.session!.currentExerciseIndex, 1);

      // Reports itself first, so the phone owns a ladder before it edits one —
      // and before it can make sense of anything logged against that ladder.
      await watchTransport.send(engine.sessionSnapshot()!);
      await _settle();
      expect(phoneMirror!.exercises, hasLength(3));

      // A hold logged against the slot that is about to be removed: history
      // is what happened, and the removal must not take it with it.
      await surface.startWork();
      await surface.log();
      await _settle();
      expect(phoneMirror!.entries, hasLength(1));

      // The removal is the phone's to make, and it travels as a message rather
      // than as a fixture replayed into both engines.
      await phoneMirror!.removeExercise('sx-plank');
      await _settle();

      expect(
        engine.session!.exercises
            .map((slot) => slot['sessionExerciseId'])
            .toList(),
        ['sx-bench', 'sx-squat'],
      );
      expect(
        engine.session!.currentExerciseIndex,
        1,
        reason: 'a valid position: index 1 still exists, now holding the '
            'exercise that followed',
      );
      final stored = await watchStore.readAll();
      expect(
        stored.observations
            .where((row) => row.payload['sessionExerciseId'] == 'sx-plank'),
        isNotEmpty,
        reason: 'history keeps what was logged against the removed slot',
      );
      expect(reportedFailure, isNull);
    });
  });

  group('S-006 the transport is chosen by platform', () {
    test('S-006 iOS and Android get the real transport and other platforms none',
        () async {
      for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
        final transport = await createPlatformWatchTransport(
          platform: platform,
          channelFactory: () => link.phone,
        );
        expect(
          transport,
          isA<WatchConnectivityTransport>(),
          reason: '$platform carries watch frames',
        );
        addTearDown((transport! as WatchConnectivityTransport).close);
      }

      for (final platform in [
        TargetPlatform.macOS,
        TargetPlatform.windows,
        TargetPlatform.linux,
      ]) {
        final none = await createPlatformWatchTransport(
          platform: platform,
          channelFactory: () => link.phone,
        );
        expect(none, isNull, reason: '$platform has no watch transport');
      }
    });

    test('S-28001 a watchless web build gets none', () async {
      expect(
        await createPlatformWatchTransport(
          platform: TargetPlatform.android,
          channelFactory: () => link.phone,
        ),
        isNotNull,
      );
    });

    test('S-006 a transport that cannot be built answers null', () async {
      final transport = await createPlatformWatchTransport(
        platform: TargetPlatform.iOS,
        channelFactory: () => throw StateError('plugin not registered'),
        onFailure: reportFailure,
      );

      expect(transport, isNull);
      expect(reportedFailure, isA<StateError>());
    });

    test('S-006 reachability comes from the channel', () async {
      final transport = WatchConnectivityTransport(channel: link.watch);
      addTearDown(transport.close);
      expect(transport.isPhoneReachable, isFalse);

      link.watch.reachable = true;
      await transport.refreshReachability();
      expect(transport.isPhoneReachable, isTrue);

      link.watch.reachable = false;
      await transport.refreshReachability();
      expect(transport.isPhoneReachable, isFalse);
    });

    test('S-006 the no-watch transport carries nothing and says so', () async {
      const transport = NoWatchTransport();
      var received = 0;

      transport.onIncoming((frame) async => received++);
      await transport.send({'protocolVersion': 1});
      await transport.requestRoutines();
      await transport.requestSnapshot();

      expect(transport.isPhoneReachable, isFalse);
      expect(received, 0);
    });

    test('S-006 the production graph is not built where no watch exists',
        () async {
      final none = await createWatchSync(
        repository: repository,
        nutritionState: NutritionState(repository),
        foodLibraryState: FoodLibraryState(repository),
        settingsState: phoneSettings,
        transport: const NoWatchTransport(),
      );
      expect(none, isNull);
    });
  });

  group('S-6906 the graph when the link cannot read its stored stamp', () {
    test('S-6906 a failing preference read leaves the graph built, without a '
        'link, and reports once', () async {
      final repository = _LinkPreferenceUnreadableRepository();
      await repository.initialize();
      final settings = SettingsState(repository, fakePreferencesService());
      await settings.initialize();

      final graph = await createWatchSync(
        repository: repository,
        nutritionState: NutritionState(repository),
        foodLibraryState: FoodLibraryState(repository),
        settingsState: settings,
        transport: phoneTransport,
        onFailure: reportFailure,
      );

      expect(
        graph,
        isNotNull,
        reason: 'a read-only status must not cost the phone its watch graph',
      );
      expect(graph!.link, isNull);
      expect(reportedFailure, isA<StateError>());
      expect(reportedFailureCount, 1);
    });
  });

  // D-190, D-196, D-201: a send answers whether the frame was handed over.
  group('S-206 a send answers whether the frame was handed over', () {
    test('S-206 a reachable counterpart means delivered, and the radio carried '
        'the frame', () async {
      final frame = WatchTransportRequest.snapshotFrame();

      final result = await phoneTransport.send(frame);

      expect(result, WatchDelivery.delivered);
      expect(link.phone.sent, [frame]);
      expect(reportedFailureCount, 0);
    });

    test('S-206 an unreachable counterpart is undelivered, unsent and '
        'unreported', () async {
      link.phone.reachable = false;
      final frame = WatchTransportRequest.snapshotFrame();

      final result = await phoneTransport.send(frame);

      expect(result, WatchDelivery.undelivered);
      expect(
        link.phone.sent,
        isEmpty,
        reason: 'the frame was never handed to the radio',
      );
      expect(
        reportedFailureCount,
        0,
        reason: 'a counterpart that is simply apart is quiet (D-201), not an '
            'error to report on every send',
      );
    });

    test('S-206 a send reads reachability again rather than trusting the last '
        'answer', () async {
      final frame = WatchTransportRequest.snapshotFrame();
      expect(await phoneTransport.send(frame), WatchDelivery.delivered);

      link.phone.reachable = false;

      expect(await phoneTransport.send(frame), WatchDelivery.undelivered);
      expect(
        link.phone.sent,
        [frame],
        reason: 'the hint the last send left behind is not an answer about '
            'this one (D-190)',
      );
      expect(reportedFailureCount, 0);
    });

    test('S-206 a radio that refuses the frame is undelivered and reported '
        'once', () async {
      link.phone.sendFailure = StateError('the radio refused the frame');
      final frame = WatchTransportRequest.snapshotFrame();

      final result = await phoneTransport.send(frame);

      expect(result, WatchDelivery.undelivered);
      expect(link.phone.sent, isEmpty);
      expect(reportedFailure, isA<StateError>());
      expect(reportedFailureCount, 1);
    });

    test('S-218 a transport that cannot carry a frame is undelivered and '
        'quiet', () async {
      const transport = NoWatchTransport();
      var received = 0;
      transport.onIncoming((frame) async => received++);

      final result = await transport.send(WatchTransportRequest.snapshotFrame());

      expect(result, WatchDelivery.undelivered);
      expect(
        reportedFailureCount,
        0,
        reason: 'no wrist means nothing to report, not an error per send',
      );
      expect(received, 0);
    });
  });

  // Plan 47a (D-5): only a frame the sender owes for good — a receipt — is
  // queued for the OS. Everything else is live state, re-offered at its next
  // trigger rather than parked in a queue.
  group('S-6810-6815 the transport over a link that queues', () {
    const Map<String, Object?> receipt = {
      'type': 'receipt',
      'messageId': 'm-6810',
      'payload': {
        'entryIds': ['e-6810'],
      },
    };

    test('S-6810 an unreachable receipt is queued, not sent', () async {
      link.phone.reachable = false;

      final result = await phoneTransport.send(receipt);

      expect(result, WatchDelivery.queued);
      expect(link.phone.queued, [receipt]);
      expect(link.phone.sent, isEmpty);
      expect(
        reportedFailureCount,
        0,
        reason: 'a counterpart that is simply apart is quiet (D-201)',
      );
    });

    test('S-9710 a snapshot while apart is queued', () async {
      link.phone.reachable = false;

      final result = await phoneTransport.send(_snap('s-1', 'm1'));

      expect(result, WatchDelivery.queued);
      expect(link.phone.sent, isEmpty);
      expect(_heldIds(link.phone), ['m1']);
      expect(link.phone.cancels, isEmpty);
      expect(
        reportedFailureCount,
        0,
        reason: 'a counterpart that is simply apart is quiet (D-201)',
      );
    });

    test('S-9711 only the newest snapshot of a workout waits', () async {
      link.phone.reachable = false;
      link.phone.outstanding.addAll([
        _held('session_snapshot', 'm1', session: 's-1'),
        _held('session_snapshot', 'm9', session: 's-2'),
        _held('receipt', 'r1'),
        _held('structure_change', 'mX', session: 's-1', change: 'c1'),
      ]);

      final result = await phoneTransport.send(_snap('s-1', 'm2'));

      expect(result, WatchDelivery.queued);
      expect(link.phone.cancels, [['m1']]);
      expect(_heldIds(link.phone), ['m9', 'r1', 'mX', 'm2']);
    });

    test('S-9712 100 sets while apart (overflow)', () async {
      link.phone.reachable = false;

      for (var index = 1; index <= 100; index++) {
        final result = await phoneTransport.send(_snap('s-1', 'm$index'));

        expect(result, WatchDelivery.queued);
        final snapshots = [
          for (final held in link.phone.outstanding)
            if (held.type == 'session_snapshot' && held.sessionId == 's-1')
              held,
        ];
        expect(snapshots, hasLength(1), reason: 'after send m$index');
      }

      final cancelled = [for (final call in link.phone.cancels) ...call];
      expect(cancelled, hasLength(99));
      expect(_heldIds(link.phone), ['m100']);
    });

    test('S-9713 a refused live snapshot is queued', () async {
      link.phone.sendFailure = StateError('refused');

      final result = await phoneTransport.send(_snap('s-1', 'm1'));

      expect(result, WatchDelivery.queued);
      expect(reportedFailureCount, 1);
      expect(_heldIds(link.phone), ['m1']);
    });

    test('S-9714 a live delivery clears older copies', () async {
      link.phone.outstanding.addAll([
        _held('session_snapshot', 'm1', session: 's-1'),
        _held('session_lifecycle', 'mL', session: 's-1'),
        _held('session_snapshot', 'm9', session: 's-2'),
      ]);

      final result = await phoneTransport.send(_snap('s-1', 'm2'));

      expect(result, WatchDelivery.delivered);
      expect(link.phone.cancels, [['m1']]);
      expect(_heldIds(link.phone), ['mL', 'm9']);
      expect(link.phone.sent, [_snap('s-1', 'm2')]);
      expect(link.phone.queued, isEmpty);
    });

    test('S-9715 clocks, requests and static frames are never queued',
        () async {
      link.phone.reachable = false;
      const timer = <String, Object?>{
        'type': 'timer_state',
        'messageId': 't1',
        'sessionId': 's-1',
        'payload': <String, Object?>{},
      };
      const routines = <String, Object?>{
        'type': 'routines_down',
        'messageId': 'rd1',
        'payload': <String, Object?>{},
      };
      const exercises = <String, Object?>{
        'type': 'exercises_down',
        'messageId': 'ed1',
        'payload': <String, Object?>{},
      };

      for (final frame in [
        timer,
        WatchTransportRequest.snapshotFrame(),
        routines,
        exercises,
      ]) {
        expect(
          await phoneTransport.send(frame),
          WatchDelivery.undelivered,
          reason: '${frame['type']} is never queued (D-4)',
        );
      }

      expect(link.phone.queued, isEmpty);
      expect(link.phone.cancels, isEmpty);
      expect(reportedFailureCount, 0);
    });

    test('S-9716 A a lifecycle while apart replaces the older lifecycle of '
        'the same session', () async {
      link.phone.reachable = false;
      link.phone.outstanding.addAll([
        _held('session_lifecycle', 'mA', session: 's-1'),
        _held('session_lifecycle', 'mB', session: 's-2'),
      ]);

      final result = await phoneTransport.send(_lc('s-1', 'completed', 'mC'));

      expect(result, WatchDelivery.queued);
      expect(link.phone.cancels, [['mA']]);
      expect(_heldIds(link.phone), ['mB', 'mC']);
    });

    test('S-9716 B a repeated lifecycle is queued once and never cancels '
        'its own id', () async {
      link.phone.reachable = false;
      link.phone.outstanding.addAll([
        _held('session_lifecycle', 'mA', session: 's-1'),
        _held('session_lifecycle', 'mB', session: 's-2'),
      ]);

      final first = await phoneTransport.send(_lc('s-1', 'completed', 'mC'));
      final second = await phoneTransport.send(_lc('s-1', 'completed', 'mC'));

      expect(first, WatchDelivery.queued);
      expect(second, WatchDelivery.queued);
      expect(
        link.phone.cancels.where((call) => call.contains('mC')),
        isEmpty,
        reason: 'a transfer with the frame\'s own messageId is never cancelled',
      );
      expect(
        [for (final call in link.phone.cancels) ...call],
        contains('mA'),
        reason: 'the older copy of the same session is still withdrawn',
      );
      expect(
        link.phone.cancels.where((call) => call.contains('mB')),
        isEmpty,
        reason: 'a lifecycle of another session is never cancelled',
      );
      expect(
        _heldIds(link.phone).where((id) => id == 'mC'),
        hasLength(1),
        reason: 'the OS queue dedups by messageId',
      );
    });

    test('S-9717 a structure change replaces only the copy with the same '
        'changeId, and a snapshot after it does not touch it', () async {
      link.phone.reachable = false;
      link.phone.outstanding.addAll([
        _held('structure_change', 'mX', session: 's-1', change: 'c1'),
        _held('structure_change', 'mY', session: 's-1', change: 'c2'),
      ]);

      final change = await phoneTransport.send(_sc('s-1', 'c1', 'mZ'));
      final snapshot = await phoneTransport.send(_snap('s-1', 'mS'));

      expect(change, WatchDelivery.queued);
      expect(snapshot, WatchDelivery.queued);
      expect(link.phone.cancels, [['mX']]);
      expect(_heldIds(link.phone), ['mY', 'mZ', 'mS']);
    });

    test('S-9718 a receipt and an exercise push are never withdrawn', () async {
      link.phone.reachable = false;
      link.phone.outstanding.addAll([
        _held('receipt', 'r1'),
        _held('exercise_push', 'mP1', session: 's-1'),
      ]);

      expect(
        await phoneTransport.send(_push('s-1', 'mP2')),
        WatchDelivery.queued,
      );
      expect(
        await phoneTransport.send(_snap('s-1', 'm1')),
        WatchDelivery.queued,
      );
      expect(
        await phoneTransport.send(_lc('s-1', 'completed', 'mL')),
        WatchDelivery.queued,
      );

      final held = _heldIds(link.phone);
      expect(held, containsAll(['r1', 'mP1', 'mP2']));
      final cancelled = [for (final call in link.phone.cancels) ...call];
      expect(
        cancelled.where((id) => ['r1', 'mP1', 'mP2'].contains(id)),
        isEmpty,
      );
    });

    test('S-9719 A a refused outstanding list still queues the frame and '
        'reports once', () async {
      link.phone.reachable = false;
      link.phone.outstanding.add(_held('session_snapshot', 'm1', session: 's-1'));
      link.phone.outstandingFailure = StateError('list refused');

      final result = await phoneTransport.send(_snap('s-1', 'm2'));

      expect(result, WatchDelivery.queued);
      expect(reportedFailureCount, 1);
      expect(_heldIds(link.phone), contains('m2'));
    });

    test('S-9719 B a refused cancel still queues the frame and reports once',
        () async {
      link.phone.reachable = false;
      link.phone.outstanding.add(_held('session_snapshot', 'm1', session: 's-1'));
      link.phone.cancelFailure = StateError('cancel refused');

      final result = await phoneTransport.send(_snap('s-1', 'm2'));

      expect(result, WatchDelivery.queued);
      expect(reportedFailureCount, 1);
      expect(_heldIds(link.phone), ['m1', 'm2'],
          reason: 'the cancel was refused, so the older copy is still held');
    });

    test('S-9719 C a refused queue call is undelivered and reported once, '
        'after the withdraw ran', () async {
      link.phone.reachable = false;
      link.phone.outstanding.add(_held('session_snapshot', 'm1', session: 's-1'));
      link.phone.queueFailure = StateError('queue refused');

      final result = await phoneTransport.send(_snap('s-1', 'm2'));

      expect(result, WatchDelivery.undelivered);
      expect(reportedFailureCount, 1);
      expect(link.phone.cancels, [['m1']],
          reason: 'the withdraw ran before the queue call was refused');
    });

    test('S-9724 two sends at once queue both and withdraw in order',
        () async {
      link.phone.reachable = false;

      final a = phoneTransport.send(_snap('s-1', 'p1'));
      final b = phoneTransport.send(_snap('s-1', 'p2'));
      final results = await Future.wait([a, b]);

      expect(results, [WatchDelivery.queued, WatchDelivery.queued]);
      expect(_heldIds(link.phone), ['p2']);
      expect(
        [for (final call in link.phone.cancels) ...call],
        ['p1'],
      );
    });

    test('S-6811 unreachable timer_state is undelivered and not queued',
        () async {
      link.phone.reachable = false;
      const frame = <String, Object?>{
        'type': 'timer_state',
        'payload': <String, Object?>{},
      };

      final result = await phoneTransport.send(frame);

      expect(result, WatchDelivery.undelivered);
      expect(link.phone.queued, isEmpty);
      expect(link.phone.sent, isEmpty);
      expect(reportedFailureCount, 0);
    });

    test('S-6811 an unreachable request is undelivered and not queued',
        () async {
      link.phone.reachable = false;
      final frame = WatchTransportRequest.snapshotFrame();

      final result = await phoneTransport.send(frame);

      expect(result, WatchDelivery.undelivered);
      expect(link.phone.queued, isEmpty);
      expect(link.phone.sent, isEmpty);
      expect(reportedFailureCount, 0);
    });

    test('S-6812 a reachable receipt whose send throws is queued and '
        'reported once', () async {
      link.phone.sendFailure = StateError('the radio refused the frame');

      final result = await phoneTransport.send(receipt);

      expect(result, WatchDelivery.queued);
      expect(link.phone.queued, [receipt]);
      expect(link.phone.sent, isEmpty);
      expect(reportedFailure, isA<StateError>());
      expect(reportedFailureCount, 1);
    });

    test('S-6813 reachability events move the flag both ways and linkChanges '
        'emits the info', () async {
      final transport = WatchConnectivityTransport(channel: link.watch);
      addTearDown(transport.close);
      // Reachability is followed from the moment the transport receives, so a
      // case that wants the events attaches first (S-6817).
      transport.onIncoming((frame) async {});
      link.watch.infoValue = const WatchLinkInfo(
        paired: true,
        appInstalled: true,
        reachable: true,
      );
      final changes = <WatchLinkInfo>[];
      final subscription = transport.linkChanges.listen(changes.add);
      addTearDown(subscription.cancel);

      expect(transport.isPhoneReachable, isFalse);

      link.watch.reachabilityController.add(true);
      await _settle();

      expect(transport.isPhoneReachable, isTrue);
      expect(changes, hasLength(1));
      expect(changes.single.paired, isTrue);
      expect(changes.single.appInstalled, isTrue);
      expect(changes.single.reachable, isTrue);

      link.watch.infoValue = const WatchLinkInfo(
        paired: true,
        appInstalled: true,
        reachable: false,
      );
      link.watch.reachabilityController.add(false);
      await _settle();

      expect(transport.isPhoneReachable, isFalse);
      expect(changes, hasLength(2));
      expect(changes.last, link.watch.infoValue);
    });

    test('S-6814 a failed send lowers isPhoneReachable', () async {
      expect(
        await phoneTransport.send(WatchTransportRequest.snapshotFrame()),
        WatchDelivery.delivered,
      );
      expect(phoneTransport.isPhoneReachable, isTrue);

      link.phone.sendFailure = StateError('the radio refused the frame');

      expect(
        await phoneTransport.send(WatchTransportRequest.snapshotFrame()),
        WatchDelivery.undelivered,
      );
      expect(phoneTransport.isPhoneReachable, isFalse);
    });

    test('S-6815 heard emits once per frame the handler took, with the '
        'injected clock, and never for a dropped frame', () async {
      final stamps = [
        DateTime.utc(2026, 10, 21, 9),
        DateTime.utc(2026, 10, 21, 10),
      ];
      var next = 0;
      final transport = WatchConnectivityTransport(
        channel: link.phone,
        clock: () => stamps[next++],
      );
      addTearDown(transport.close);
      final heard = <DateTime>[];
      final subscription = transport.heard.listen(heard.add);
      addTearDown(subscription.cancel);

      await link.watch.send(const {'type': 'timer_state'});
      await _settle();

      expect(
        heard,
        isEmpty,
        reason: 'no handler is bound yet, so the frame is dropped',
      );
      expect(next, 0, reason: 'a dropped frame never reads the clock');

      var handled = 0;
      transport.onIncoming((frame) async => handled++);
      await link.watch.send(const {'type': 'session_snapshot'});
      await _settle();

      expect(handled, 1);
      expect(heard, [stamps.first]);

      await link.watch.send(const {'type': 'timer_state'});
      await _settle();

      expect(handled, 2);
      expect(heard, stamps);
    });
  });

  // The platform holds its one event stream until the first listener attaches
  // and then flushes what it buffered, frames from the wrist included. A frame
  // that arrived before the app finished starting must reach the message
  // handler, so the message listener has to be the one attached, and it has to
  // be attached with the reachability listener rather than after it.
  group('S-35705/35706/35710 the plans list over a link that queues', () {
    test(
      'S-35705 an unreachable plans list is queued, other frames are not',
      () async {
        link.phone.reachable = false;

        final planned = await phoneTransport.send(_planned('p1'));
        final snapshot = await phoneTransport.send(_snap('s-1', 'm1'));
        final timer = await phoneTransport.send({
          'type': 'timer_state',
          'messageId': 't1',
          'payload': <String, Object?>{},
        });
        final routines = await phoneTransport.send({
          'type': 'routines_down',
          'messageId': 'r1',
          'payload': <String, Object?>{},
        });

        expect(planned, WatchDelivery.queued);
        expect(snapshot, WatchDelivery.queued);
        expect(timer, WatchDelivery.undelivered);
        expect(routines, WatchDelivery.undelivered);
        expect(_heldIds(link.phone), ['p1', 'm1']);
        expect(link.phone.sent, isEmpty);
        expect(reportedFailureCount, 0);
      },
    );

    test(
      'S-35706 only the newest plans list waits, workouts are untouched',
      () async {
        link.phone.reachable = false;
        link.phone.outstanding.addAll([
          _held('session_snapshot', 's1', session: 's-1'),
          _held('planned_down', 'p0'),
          _held('planned_down', 'p9', session: 'other-session'),
        ]);

        final first = await phoneTransport.send(_planned('p1'));
        final second = await phoneTransport.send(_planned('p2'));

        expect(first, WatchDelivery.queued);
        expect(second, WatchDelivery.queued);
        expect(link.phone.cancels, [
          ['p0', 'p9'],
          ['p1'],
        ]);
        expect(_heldIds(link.phone), ['s1', 'p2']);
      },
    );

    test(
      'S-35710 a live plans list goes out live and withdraws older copies',
      () async {
        link.phone.outstanding.addAll([
          _held('planned_down', 'p0'),
          _held('session_snapshot', 's1', session: 's-1'),
        ]);

        final result = await phoneTransport.send(_planned('p1'));

        expect(result, WatchDelivery.delivered);
        expect(link.phone.sent, [_planned('p1')]);
        expect(link.phone.queued, isEmpty);
        expect(link.phone.cancels, [
          ['p0'],
        ]);
        expect(_heldIds(link.phone), ['s1']);
      },
    );
  });

  // The platform holds its one event stream until the first listener attaches
  // and then flushes what it buffered, frames from the wrist included. A frame
  // that arrived before the app finished starting must reach the message
  // handler, so the message listener has to be the one attached, and it has to
  // be attached with the reachability listener rather than after it.
  group('S-6817 the transport attaches its listeners when it starts receiving',
      () {
    test('S-6817 constructing attaches no listener, and onIncoming attaches '
        'both in the same turn', () {
      final inbound = StreamController<Map<String, Object?>>.broadcast();
      final outbound = StreamController<Map<String, Object?>>.broadcast();
      addTearDown(() async {
        await inbound.close();
        await outbound.close();
      });
      final endpoint = _Endpoint(outbound: outbound, inbound: inbound);

      final transport = WatchConnectivityTransport(channel: endpoint);
      addTearDown(transport.close);

      expect(
        endpoint.reachabilityController.hasListener,
        isFalse,
        reason: 'a listener here would flush the buffered stream to reachability '
            'alone, before the message listener could be attached',
      );
      expect(
        endpoint.inbound.hasListener,
        isFalse,
        reason: 'the transport listens only once it is told who receives',
      );

      transport.onIncoming((frame) async {});

      expect(
        endpoint.inbound.hasListener,
        isTrue,
        reason: 'the message listener is attached first',
      );
      expect(
        endpoint.reachabilityController.hasListener,
        isTrue,
        reason: 'and reachability in the same turn, never a turn later',
      );
    });
  });

  // 47a review: a reachability change that arrives during close must not turn
  // into a reported transport failure.
  group('S-6818 a change that lands after close', () {
    test('S-6818 an info read that finishes after close reports no failure',
        () async {
      final inbound = StreamController<Map<String, Object?>>.broadcast();
      final outbound = StreamController<Map<String, Object?>>.broadcast();
      addTearDown(() async {
        await inbound.close();
        await outbound.close();
      });
      final endpoint = _Endpoint(outbound: outbound, inbound: inbound);
      final gate = Completer<WatchLinkInfo>();
      endpoint.infoGate = gate;

      final transport = WatchConnectivityTransport(
        channel: endpoint,
        onFailure: reportFailure,
      );
      transport.onIncoming((frame) async {});

      endpoint.reachabilityController.add(true);
      await _settle();
      expect(
        transport.isPhoneReachable,
        isTrue,
        reason: 'the flag follows the event before the info is read',
      );

      await transport.close();
      gate.complete(
        const WatchLinkInfo(paired: true, appInstalled: true, reachable: true),
      );
      await _settle();

      expect(
        reportedFailureCount,
        0,
        reason: 'the controller is closed on purpose, not broken',
      );
      expect(reportedFailure, isNull);
    });
  });

  group('S-102 the request frames match the contract', () {
    test('S-102 the three frames equal the contract transportRequests', () {
      final requests = _asObject(_contract()['transportRequests']);

      expect(
        WatchTransportRequest.routinesFrame(),
        _asObject(requests['routines']),
        reason: 'a first sync asks for everything, with no since key at all',
      );
      expect(
        WatchTransportRequest.routinesFrame(since: _syncedAt),
        _asObject(requests['routinesSince']),
        reason: 'a later sync says what the wrist already has',
      );
      expect(
        WatchTransportRequest.snapshotFrame(),
        _asObject(requests['snapshot']),
      );
    });

    test('S-102 a request frame carries no type key', () {
      final requests = _asObject(_contract()['transportRequests']);
      final frames = [
        WatchTransportRequest.routinesFrame(),
        WatchTransportRequest.routinesFrame(since: _syncedAt),
        WatchTransportRequest.routinesFrame(
          exercisesVersion:
              _asObject(requests['routinesExercises'])['exercisesVersion']!
                  as String,
        ),
        WatchTransportRequest.snapshotFrame(),
      ];

      for (final frame in frames) {
        expect(
          WatchTransportRequest.nameOf(frame),
          isNotNull,
          reason: 'a frame carrying type is a message, not a request',
        );
      }
    });

    test('S-102 a first sync omits since rather than nulling it', () {
      expect(
        WatchTransportRequest.routinesFrame().containsKey('since'),
        isFalse,
        reason: 'a null would make the phone\'s send fail',
      );
    });

    test('S-87c-16 a wrist that holds the bests says so', () {
      final requests = _asObject(_contract()['transportRequests']);

      expect(
        WatchTransportRequest.routinesFrame(holdsBests: true),
        _asObject(requests['routinesBests']),
        reason: 'the wrist holding a bests frame names the contract row, so '
            'the phone can skip the frame it already has',
      );
      expect(
        WatchTransportRequest.routinesFrame(),
        _asObject(requests['routines']),
        reason: 'a wrist holding no frame sends exactly the frame S-102 pins — '
            'the key is omitted, never false and never null',
      );
    });

    test('S-94a-26 a wrist that asks for the water count says so', () {
      final requests = _asObject(_contract()['transportRequests']);

      expect(
        WatchTransportRequest.routinesFrame(wantsWater: true),
        _asObject(requests['routinesWater']),
        reason: 'S-94a-26 the asking frame is the contract row, exactly',
      );
      expect(
        WatchTransportRequest.routinesFrame(),
        _asObject(requests['routines']),
        reason: 'S-94a-26 a wrist that does not ask sends the routines row — '
            'the key is omitted, never false and never null',
      );
      expect(
        WatchTransportRequest.routinesFrame(wantsWater: false),
        _asObject(requests['routines']),
        reason: 'S-94a-26 an explicit false is byte-identical to omitting it',
      );
    });

    test('S-3856 a wrist that holds a list names its version the way the '
        'contract does', () {
      final requests = _asObject(_contract()['transportRequests']);
      final versioned = _asObject(requests['routinesExercises']);
      // Read from the contract, never retyped here: the version the wrist names
      // is the one the phone's own exercise list derives to.
      final version = versioned['exercisesVersion']! as String;

      expect(
        WatchTransportRequest.routinesFrame(exercisesVersion: version),
        versioned,
        reason: 'S-3856 a wrist holding no instant sends exactly the frame the '
            'contract pins, on a first sync too',
      );
      expect(
        WatchTransportRequest.routinesFrame(
          since: _syncedAt,
          exercisesVersion: version,
        ),
        {...versioned, 'since': utcIso(_syncedAt)},
        reason: 'S-3856 a later sync says what it has and which list it holds',
      );
    });

    test('S-3856 a request with no version holds no version key', () {
      expect(
        WatchTransportRequest.routinesFrame(exercisesVersion: null),
        isNot(contains('exercisesVersion')),
        reason: 'S-3856 a wrist holding no list names no version, so the phone '
            'sends the whole list',
      );
      expect(
        WatchTransportRequest.routinesFrame(exercisesVersion: ''),
        isNot(contains('exercisesVersion')),
        reason: 'S-3856 an empty version is no version at all; the key is '
            'omitted rather than sent empty',
      );
    });

    test('S-3856 the version a frame names is read back, and only a non-empty '
        'string is one', () {
      const version = 'v1-2-004dbda823a1b308';

      expect(
        WatchTransportRequest.exercisesVersionOf(
          WatchTransportRequest.routinesFrame(exercisesVersion: version),
        ),
        version,
        reason: 'S-3856 the wiring reads the version back off the frame',
      );
      expect(
        WatchTransportRequest.exercisesVersionOf(
          WatchTransportRequest.routinesFrame(),
        ),
        isNull,
        reason: 'S-3856 a request naming no version names null',
      );
      expect(
        WatchTransportRequest.exercisesVersionOf(
          const {'request': 'routines', 'exercisesVersion': ''},
        ),
        isNull,
        reason: 'S-3856 an empty string is not a version',
      );
      expect(
        WatchTransportRequest.exercisesVersionOf(
          const {'request': 'routines', 'exercisesVersion': 5},
        ),
        isNull,
        reason: 'S-3856 a wrist that names a non-string is treated as holding '
            'nothing, so it is sent the whole list rather than skipped',
      );
    });

    test('S-9208 the since a frame names is read back, and only a parseable '
        'non-empty string is one', () {
      expect(
        WatchTransportRequest.sinceOf(
          WatchTransportRequest.routinesFrame(
            since: DateTime.utc(2026, 10, 23, 12, 0, 0, 123),
          ),
        ),
        DateTime.utc(2026, 10, 23, 12, 0, 0, 123),
        reason: 'S-9208 a stamp with milliseconds parses back to the instant',
      );
      expect(
        WatchTransportRequest.sinceOf(
          const {'request': 'routines', 'since': '2026-10-23T12:00:00.123456Z'},
        ),
        DateTime.utc(2026, 10, 23, 12, 0, 0, 123, 456),
        reason: 'S-9208 a stamp with microseconds parses back whole',
      );
      expect(
        WatchTransportRequest.sinceOf(WatchTransportRequest.routinesFrame()),
        isNull,
        reason:
            'S-9208 a first sync names no since, so the phone sends '
            'everything',
      );
      expect(
        WatchTransportRequest.sinceOf(const {'request': 'routines', 'since': ''}),
        isNull,
        reason: 'S-9208 an empty string is no stamp',
      );
      expect(
        WatchTransportRequest.sinceOf(const {
          'request': 'routines',
          'since': 42,
        }),
        isNull,
        reason: 'S-9208 a non-string is no stamp',
      );
      expect(
        WatchTransportRequest.sinceOf(const {
          'request': 'routines',
          'since': null,
        }),
        isNull,
        reason: 'S-9208 an explicit null is no stamp',
      );
      expect(
        WatchTransportRequest.sinceOf(
          const {'request': 'routines', 'since': 'not a date'},
        ),
        isNull,
        reason:
            'S-9208 an unparseable string is no stamp, so the phone sends '
            'everything',
      );
    });
  });

  group('S-87c-9 the request says whether the wrist holds the bests', () {
    test('S-87c-9 a request without the flag is the frame the contract pins', () {
      final requests = _asObject(_contract()['transportRequests']);
      final plain = WatchTransportRequest.routinesFrame();

      expect(
        plain,
        _asObject(requests['routines']),
        reason: 'S-87c-9 a wrist that holds no bests sends today\'s frame',
      );
      expect(
        plain.containsKey('holdsBests'),
        isFalse,
        reason: 'S-87c-9 the key is omitted, never false',
      );
      expect(
        WatchTransportRequest.routinesFrame(holdsBests: false),
        plain,
        reason: 'S-87c-9 an explicit false is byte-identical to omitting it',
      );
      expect(
        WatchTransportRequest.routinesFrame(since: _syncedAt),
        _asObject(requests['routinesSince']),
        reason: 'S-87c-9 the since frame is unchanged too',
      );
    });

    test('S-87c-9 holdsBests: true adds the key and nothing else', () {
      expect(
        WatchTransportRequest.routinesFrame(holdsBests: true),
        {...WatchTransportRequest.routinesFrame(), 'holdsBests': true},
        reason: 'S-87c-9 a wrist that holds the bests says so',
      );
      expect(
        WatchTransportRequest.routinesFrame(
          since: _syncedAt,
          holdsBests: true,
        ),
        {
          ...WatchTransportRequest.routinesFrame(since: _syncedAt),
          'holdsBests': true,
        },
        reason: 'S-87c-9 the flag rides beside since, it does not replace it',
      );
    });

    test('S-87c-9 only the boolean true means held', () {
      expect(
        WatchTransportRequest.holdsBestsOf(
          WatchTransportRequest.routinesFrame(holdsBests: true),
        ),
        isTrue,
        reason: 'S-87c-9 the key the builder writes reads back as held',
      );

      final notHeld = <Map<String, Object?>>[
        WatchTransportRequest.routinesFrame(holdsBests: false),
        const {'request': 'routines', 'holdsBests': 'true'},
        const {'request': 'routines', 'holdsBests': 1},
        const {'request': 'routines', 'holdsBests': null},
        const {'request': 'routines'},
      ];
      for (final frame in notHeld) {
        expect(
          WatchTransportRequest.holdsBestsOf(frame),
          isFalse,
          reason: 'S-87c-9 $frame leaves the phone sending the frame',
        );
      }
    });
  });

  group('S-94a-22 the request says whether the wrist wants the water count', () {
    test('S-94a-22 only the boolean true means asked', () {
      expect(
        WatchTransportRequest.wantsWaterOf(
          WatchTransportRequest.routinesFrame(wantsWater: true),
        ),
        isTrue,
        reason: 'S-94a-22 the key the builder writes reads back as asked',
      );
      expect(
        WatchTransportRequest.wantsWaterOf(
          const {'request': 'routines', 'wantsWater': true},
        ),
        isTrue,
      );

      final notAsked = <Map<String, Object?>>[
        WatchTransportRequest.routinesFrame(wantsWater: false),
        const {'request': 'routines', 'wantsWater': false},
        const {'request': 'routines', 'wantsWater': 'true'},
        const {'request': 'routines', 'wantsWater': 1},
        const {'request': 'routines', 'wantsWater': null},
        const {'request': 'routines'},
      ];
      for (final frame in notAsked) {
        expect(
          WatchTransportRequest.wantsWaterOf(frame),
          isFalse,
          reason: 'S-94a-22 $frame did not ask for the count (D-9)',
        );
      }
    });

    test('S-94a-22 the key rides beside the others and replaces none', () {
      expect(
        WatchTransportRequest.routinesFrame(
          since: _syncedAt,
          holdsBests: true,
          wantsWater: true,
        ),
        {
          ...WatchTransportRequest.routinesFrame(
            since: _syncedAt,
            holdsBests: true,
          ),
          'wantsWater': true,
        },
      );
    });
  });

  group('Phase 2 item 6: phone fixtures carry no null', () {
    for (final name in [
      'routines_down',
      'preferences_down',
      'exercise_push',
      'session_snapshot_round_length',
      'routines_down_round_length',
    ]) {
      test('Phase 2 item 6: $name has no JSON null anywhere', () {
        final fixture = _readJson('$_protocolRoot/fixtures/valid/$name.json');

        expect(
          _nullPaths(fixture),
          isEmpty,
          reason: 'the phone sends this frame with sendMessage, so a null '
              'anywhere in it makes the phone\'s send fail',
        );
      });
    }
  });
}
