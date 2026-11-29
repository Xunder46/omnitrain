// A session the wrist is running becomes the phone's own in-progress session.
//
// Plan: `docs/plans/2026-10-05-15a-watch-session-sync-pr1-plan/2026-10-05-15a-watch-session-sync-pr1-plan.md`,
// Phase 2 — D-2, D-3, D-6, D-7, D-10.
// Scenario mapping:
//   S-1 a wrist-started free session becomes the phone's in-progress session
//       → `S-1 a wrist snapshot ...`, `S-1 Mock and Hive ...`, `S-1 a restart ...`,
//         `S-1 the adopted session survives checkForInProgressSession ...`
//   S-3 an empty wrist session does not surface as active → `S-3 ...`
//   S-6 the phone keeps the session it already has → `S-6 ...`, `S-6 counter-case ...`
//
// Plan: `docs/plans/2026-10-06-17b-watch-auto-sync-pr2-plan/2026-10-06-17b-watch-auto-sync-pr2-plan.md`,
// Phase 1 — D-92, D-93, D-94: a snapshot of the session the phone already holds
// is reconciled add-only. Scenario mapping:
//   S-102 a slot the wrist added to the held session → `S-102 ...`
//   S-104 a snapshot with no new slot changes nothing → `S-104 ...`
//   S-105 a phone-side rename is not undone → `S-105 ...`
//   S-106 the phone's own session is not taken away → `S-106 ...`
//   (S-103 and S-111 need the app's own screen and live in
//    `test/watch_session_adoption_build_notify_test.dart`.)
//
// Plan: `docs/plans/2026-10-06-17c-watch-auto-sync-pr3-plan/2026-10-06-17c-watch-auto-sync-pr3-plan.md`,
// review 1, F4 — D-112: the ids the push holds and the groups the projection
// claims are read in one pass over a slot's stamps.
//   F4 two rows of one slot sharing a stamp hold one id → `F4 ...`
//
// Plan: `docs/plans/2026-10-07-17d-watch-auto-sync-pr4-plan/2026-10-07-17d-watch-auto-sync-pr4-plan.md`,
// Phase 3 item 0 — D-133: a claimed record answers the row whose stamp claimed
// it, whatever position the record holds in its own list.
//   S-144 the ledger holds the row the claim names → `S-144 the ledger holds ...`
//
// Every snapshot arrives through the real `LiveSessionMirrorState` behind the
// real `WatchIncomingRouter`, so the bridge reads the reconciler's own converged
// output and the wiring is part of what these tests prove. Plain `test()`: no
// widget is involved.

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/core/constants/block_types.dart';
import 'package:omnitrain/core/constants/capability.dart';
import 'package:omnitrain/core/constants/metric_ids.dart';
import 'package:omnitrain/core/services/diagnostics_log.dart';
import 'package:omnitrain/core/services/diagnostics_storage.dart';
import 'package:omnitrain/core/services/health_platform_service.dart';
import 'package:omnitrain/core/services/health_sync_service.dart';
import 'package:omnitrain/core/sync_protocol/message_validator.dart';
import 'package:omnitrain/core/utils/logged_entry_rows.dart';
import 'package:omnitrain/data/models/models.dart';
import 'package:omnitrain/data/repositories/mock_workout_repository.dart';
import 'package:omnitrain/data/repositories/workout_repository.dart';
import 'package:omnitrain/state/food_library_state.dart';
import 'package:omnitrain/state/nutrition_state.dart';
import 'package:omnitrain/state/watch/live_session_mirror_state.dart';
import 'package:omnitrain/state/watch/watch_incoming_router.dart';
import 'package:omnitrain/state/watch/watch_nutrition_log_bridge.dart';
import 'package:omnitrain/state/watch/watch_session_adoption_bridge.dart';
import 'package:omnitrain/state/watch/watch_session_inbox.dart';
import 'package:omnitrain/state/watch/watch_sync_wiring.dart';
import 'package:omnitrain/state/workout/workout_state.dart';
import 'package:omnitrain/watch/session/watch_records.dart';

import 'helpers/repository_harness.dart';
import 'helpers/sync_protocol_harness.dart';
import 'helpers/watch_capture_import_harness.dart'
    show
        CaptureTransport,
        importedEfforts,
        importedRows,
        importedSegment,
        observationsUp;

/// The phone's clock, pinned: every row an adoption writes carries the same
/// stamps on both implementations, which is what makes the parity dump compare.
final DateTime _adoptedAt = DateTime.utc(2026, 10, 5, 12);

final SyncProtocolValidator _validator = loadProtocolValidator();

Future<WorkoutRepository> _repository() async {
  final repository = MockWorkoutRepository();
  await repository.initialize();
  await seedExercise(
    repository,
    id: 'ex-bench',
    name: 'Barbell Bench Press',
    capabilities: [
      ExerciseCapability.sets,
      ExerciseCapability.reps,
      ExerciseCapability.load,
    ],
  );
  await seedExercise(
    repository,
    id: 'ex-squat',
    name: 'Barbell Back Squat',
    capabilities: [
      ExerciseCapability.sets,
      ExerciseCapability.reps,
      ExerciseCapability.load,
    ],
  );
  // The harness writes an exercise's capabilities through its constructor, and
  // neither implementation keeps them there: both read them from a store of
  // their own (`_exerciseCapabilities` in the in-memory twin). Set them the way
  // the app does, or every slot this session projects is unrenderable and
  // `projectSession` has no ladder to speak from.
  for (final id in const ['ex-bench', 'ex-squat']) {
    await repository.setExerciseCapabilities(id, const [
      ExerciseCapability.sets,
      ExerciseCapability.reps,
      ExerciseCapability.load,
    ]);
  }
  return repository;
}

/// A repository whose session writes fail: the adoption a wrist snapshot asks
/// for, with a disk that will not take the row. Everything else behaves as the
/// in-memory twin does.
class _UnwritableRepository extends MockWorkoutRepository {
  @override
  Future<String> createSession(TrainingSession session) async {
    throw StateError('the session row cannot be written');
  }
}

/// One phone, wired the way `createWatchSync` wires it: the watch session inbox,
/// the mirror behind the entry-staging transport, the router that drives them,
/// and the bridge bound to a real `WorkoutState`.
class _Phone {
  _Phone({
    required this.router,
    required this.mirror,
    required this.state,
    required this.bridge,
    required this.transport,
    required this.failures,
    required this.skipped,
  });

  final WatchIncomingRouter router;
  final LiveSessionMirrorState mirror;
  final WorkoutState state;
  final WatchSessionAdoptionBridge bridge;

  /// What the phone sent. The mirror's own answers live here too, which is what
  /// tells a frame this phase composes apart from one it does not.
  final CaptureTransport transport;

  /// What the bridge reported as a failure: nothing, in these tests.
  final List<Object> failures;

  /// Every D-10 skip the bridge reported, in order, as the (held, offered)
  /// session ids it acted on.
  final List<({String held, String offered})> skipped;
}

Future<_Phone> _phone(
  WorkoutRepository repository, {
  HealthSyncService? healthSync,
  DateTime Function()? clock,
  DateTime Function()? bridgeClock,
  DiagnosticsLog? diagnostics,
}) async {
  final failures = <Object>[];
  final skipped = <({String held, String offered})>[];
  final transport = CaptureTransport();
  final inbox = WatchSessionInbox(
    repository: repository,
    transport: transport,
    clock: () => _adoptedAt,
    onFailure: (error, stack) => fail('the watch session inbox failed: $error'),
    diagnostics: diagnostics,
  );
  final mirror = LiveSessionMirrorState(
    transport: WatchInboxStagingTransport(inner: transport, inbox: inbox),
    snapshot: watchSessionPlaceholder,
    validator: _validator,
    clock: clock,
  );
  final bridge = WatchSessionAdoptionBridge(
    repository: repository,
    clock: bridgeClock ?? () => _adoptedAt,
    onFailure: (error, stack) => failures.add(error),
    onSkipped: (held, offered) => skipped.add((held: held, offered: offered)),
    diagnostics: diagnostics,
  );
  final state = WorkoutState(repository, healthSync: healthSync);
  bridge.bindWorkoutState(state);

  return _Phone(
    router: WatchIncomingRouter(
      inbox: inbox,
      mirror: mirror,
      nutrition: WatchNutritionLogBridge(
        nutrition: NutritionState(repository),
        library: FoodLibraryState(repository),
        validator: _validator,
        transport: transport,
      ),
      adoption: bridge,
    ),
    mirror: mirror,
    state: state,
    bridge: bridge,
    transport: transport,
    failures: failures,
    skipped: skipped,
  );
}

/// The bridge's own notes (plan 174): what it decided about a wrist session,
/// in the log's fixed vocabulary and nothing else.
void adoptionDiagnosticsTests() {
  group('plan 174 the log records what the bridge decided', () {
    DiagnosticsLog newLog() => DiagnosticsLog(
      storage: InMemoryDiagnosticsStorage(),
      clock: () => _adoptedAt,
    );

    String iso(int ms) =>
        DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).toIso8601String();

    /// The notes of [kind], in the order the log recorded them.
    List<DiagnosticsEvent> notes(DiagnosticsLog log, String kind) => [
      for (final event in log.events())
        if (event.kind == kind) event,
    ];

    /// The detail lines of [kind], in order, so a test can say exactly what
    /// the log holds.
    List<String?> lines(DiagnosticsLog log, String kind) => [
      for (final event in notes(log, kind)) event.detail,
    ];

    /// What the mirror hands the bridge for an active wrist session.
    Map<String, Object?> converged(String sessionId) => {
      'sessionId': sessionId,
      'status': WatchSessionStatus.active,
      'exercises': [_slot('sl-1', 'ex-bench')],
    };

    /// A `session_started` report for [sessionId], stamped [at].
    Map<String, Object?> startReport(
      String sessionId, {
      required String at,
    }) => {
      'protocolVersion': SyncProtocolValidator.protocolVersion,
      'messageId': 'msg-start-$sessionId',
      'sessionId': sessionId,
      'type': 'session_started',
      'origin': 'watch',
      'sentAt': '2026-10-05T10:00:00Z',
      'payload': {'sessionId': sessionId, 'at': at},
    };

    /// A session row that is already history, as an earlier import left it.
    Future<void> historyRow(WorkoutRepository repository, String id) async {
      final atMs = _adoptedAt.millisecondsSinceEpoch;
      await repository.createSession(
        TrainingSession(
          id: id,
          ownerUserId: LoggedEntryRows.ownerUserId,
          startedAtMs: atMs - 3600000,
          endedAtMs: atMs - 1800000,
          createdAtMs: atMs - 3600000,
          updatedAtMs: atMs - 1800000,
        ),
      );
    }

    test('S-17401 a fresh adoption notes its decision and the row it wrote',
        () async {
      final repository = await _repository();
      final log = newLog();
      final phone = await _phone(repository, diagnostics: log);

      await phone.router.receive(_s1Envelope());

      final startMs = phone.state.currentSession!.startedAtMs;
      expect(
        (await repository.getSession('s-w1'))?.startedAtMs,
        startMs,
        reason: 'the fixture: the snapshot path writes the row at once',
      );
      expect(
        notes(log, 'adoption_decision'),
        hasLength(1),
        reason: 'S-17401 one snapshot is one decision',
      );
      expect(
        notes(log, 'adoption_decision').single.session,
        's-w1',
        reason: 'S-17401 the decision names the session it was about',
      );
      expect(lines(log, 'adoption_decision'), [
        'adopted status=active start=${iso(startMs)}',
      ]);
      expect(
        lines(log, 'session_row_created'),
        ['path=snapshot start=${iso(startMs)} end=none'],
        reason: 'S-17401 the start the log names is the row\'s own',
      );
    });

    test('S-17402 a refused adoption is noted once, not fifty times',
        () async {
      final repository = await _repository();
      await _seedPhoneSession(
        repository,
        sessionId: 'session-phone-1',
        efforts: const [('effort-a', 'ex-bench')],
        loggedEffortId: 'effort-a',
      );
      final log = newLog();
      final phone = await _phone(repository, diagnostics: log);
      await phone.state.loadHistoricalSession('session-phone-1');

      for (var i = 0; i < 50; i++) {
        expect(
          await phone.bridge.consider(converged('s-w2')),
          WatchSessionAdoption.refusedConflict,
        );
      }

      expect(
        notes(log, 'adoption_decision'),
        hasLength(1),
        reason: 'S-17402 fifty snapshots of one conflict say one thing',
      );
      expect(notes(log, 'adoption_decision').single.session, 's-w2');
      expect(
        lines(log, 'adoption_decision'),
        ['skipped reason=held_session held=session-phone-1'],
        reason: 'S-17402 fifty snapshots of one conflict say one thing',
      );
    });

    test('S-17403 a snapshot of a session already in history is noted once',
        () async {
      final repository = await _repository();
      await historyRow(repository, 's-w3');
      final log = newLog();
      final phone = await _phone(repository, diagnostics: log);

      for (var i = 0; i < 10; i++) {
        expect(
          await phone.bridge.consider(converged('s-w3')),
          WatchSessionAdoption.alreadyEnded,
        );
      }

      expect(
        notes(log, 'adoption_decision'),
        hasLength(1),
        reason: 'S-17403 ten snapshots of history say one thing',
      );
      expect(notes(log, 'adoption_decision').single.session, 's-w3');
      expect(lines(log, 'adoption_decision'), ['skipped reason=already_history']);
    });

    test('S-17412 a burst of repeats leaves one line per decision', () async {
      final repository = await _repository();
      final log = newLog();
      final phone = await _phone(repository, diagnostics: log);
      await phone.router.receive(_s1Envelope());
      final adoptedMs = phone.state.currentSession!.startedAtMs;

      await _seedPhoneSession(
        repository,
        sessionId: 'session-phone-1',
        efforts: const [('effort-a', 'ex-bench')],
        loggedEffortId: 'effort-a',
      );
      await phone.state.loadHistoricalSession('session-phone-1');
      await historyRow(repository, 's-hist');

      for (var i = 0; i < 150; i++) {
        await phone.bridge.consider(converged('s-w2'));
        await phone.bridge.consider(converged('s-hist'));
      }
      await phone.bridge.onSessionStarted(
        startReport('s-w9', at: '2026-10-05T09:30:00Z'),
      );

      expect(lines(log, 'adoption_decision'), [
        'adopted status=active start=${iso(adoptedMs)}',
        'skipped reason=held_session held=session-phone-1',
        'skipped reason=already_history',
      ]);
      expect(
        lines(log, 'session_row_created'),
        [
          'path=snapshot start=${iso(adoptedMs)} end=none',
          'path=started start=2026-10-05T09:30:00.000Z end=none',
        ],
        reason: 'S-17412 a reported start is a row the log names once',
      );
      expect(
        notes(log, 'session_row_created').last.session,
        's-w9',
        reason: 'S-17412 the report\'s own session is the one named',
      );
    });

    test('S-17404 the row a start report opens is noted with the wrist\'s '
        'start', () async {
      final repository = await _repository();
      final log = newLog();
      final phone = await _phone(repository, diagnostics: log);

      await phone.bridge.onSessionStarted(
        startReport('s-w4', at: '2026-10-05T09:30:00Z'),
      );

      expect(
        lines(log, 'session_row_created'),
        ['path=started start=2026-10-05T09:30:00.000Z end=none'],
      );
      expect(notes(log, 'session_row_created').single.session, 's-w4');
      expect(
        (await repository.getSession('s-w4'))?.startedAtMs,
        DateTime.utc(2026, 10, 5, 9, 30).millisecondsSinceEpoch,
        reason: 'S-17404 the noted start is the stored one',
      );
    });

    test('S-17407 a claimed end beyond the bound is noted as clamped', () async {
      final repository = await _repository();
      final log = newLog();
      var bridgeNow = _adoptedAt;
      final phone = await _phone(
        repository,
        diagnostics: log,
        bridgeClock: () => bridgeNow,
      );
      await phone.router.receive(_s1Envelope());
      final startMs = phone.state.currentSession!.startedAtMs;
      bridgeNow = DateTime.fromMillisecondsSinceEpoch(
        startMs + 3600000,
        isUtc: true,
      );

      final claimedMs = startMs + 6 * 3600000;
      await phone.router.receive(
        _lifecycle(
          's-w1',
          state: WatchLifecycleState.completed,
          atMs: claimedMs,
        ),
      );
      await pumpEventQueue();

      final boundedMs = startMs + 3600000 + 300000;
      expect(
        lines(log, 'end_clamped'),
        ['from=${iso(claimedMs)} to=${iso(boundedMs)} who=lifecycle'],
      );
      expect(
        lines(log, 'end_applied'),
        ['who=end_session instant=${iso(boundedMs)} status=completed'],
      );
      expect(
        (await repository.getSession('s-w1'))?.endedAtMs,
        boundedMs,
        reason: 'S-17407 the noted end is the one the row holds',
      );
    });

    test('S-17409 an applied end is noted with who and its instant', () async {
      final repository = await _repository();
      final log = newLog();
      var bridgeNow = _adoptedAt;
      final phone = await _phone(
        repository,
        diagnostics: log,
        bridgeClock: () => bridgeNow,
      );
      await phone.router.receive(_s1Envelope());
      final startMs = phone.state.currentSession!.startedAtMs;
      bridgeNow = DateTime.fromMillisecondsSinceEpoch(
        startMs + 3600000,
        isUtc: true,
      );

      final endMs = startMs + 1800000;
      await phone.router.receive(
        _lifecycle('s-w1', state: WatchLifecycleState.completed, atMs: endMs),
      );
      await pumpEventQueue();

      expect(
        lines(log, 'end_clamped'),
        isEmpty,
        reason: 'S-17409 an end inside the bound is not a clamp',
      );
      expect(
        lines(log, 'end_applied'),
        ['who=end_session instant=${iso(endMs)} status=completed'],
      );
    });

    test('S-17409b a later end on a finished row is noted as a catch-up',
        () async {
      final repository = await _repository();
      final log = newLog();
      var bridgeNow = _adoptedAt;
      final phone = await _phone(
        repository,
        diagnostics: log,
        bridgeClock: () => bridgeNow,
      );
      await phone.router.receive(_s1Envelope());
      final startMs = phone.state.currentSession!.startedAtMs;
      bridgeNow = DateTime.fromMillisecondsSinceEpoch(
        startMs + 3600000,
        isUtc: true,
      );
      await phone.state.endSession(atMs: startMs + 600000);

      final laterMs = startMs + 1200000;
      await phone.router.receive(
        _lifecycle('s-w1', state: WatchLifecycleState.completed, atMs: laterMs),
      );
      await pumpEventQueue();

      expect(
        lines(log, 'end_applied'),
        ['who=catchup instant=${iso(laterMs)} status=completed'],
        reason: 'S-17409b the phone\'s own finish happened first',
      );
    });

    test('S-17409c a completed frame with no instant is noted as none',
        () async {
      final repository = await _repository();
      final log = newLog();
      final phone = await _phone(repository, diagnostics: log);
      await phone.router.receive(_s1Envelope());

      await phone.router.receive(
        _lifecycle('s-w1', state: WatchLifecycleState.completed),
      );
      await pumpEventQueue();

      expect(
        lines(log, 'end_applied'),
        ['who=end_session instant=none status=completed'],
        reason: 'S-17409c the frame named no instant, and the log says so',
      );
      expect(lines(log, 'end_clamped'), isEmpty);
    });

    test('S-17410 an applied discard is noted with who it was', () async {
      final repository = await _repository();
      final log = newLog();
      var bridgeNow = _adoptedAt;
      final phone = await _phone(
        repository,
        diagnostics: log,
        bridgeClock: () => bridgeNow,
      );
      await phone.router.receive(_s1Envelope());

      await phone.router.receive(
        _lifecycle('s-w1', state: WatchLifecycleState.abandoned),
      );
      await pumpEventQueue();

      expect(lines(log, 'discard_applied'), ['who=held']);
      expect(
        await repository.getSession('s-w1'),
        isNull,
        reason: 'S-17410 the noted discard is the one that happened',
      );
    });

    test('S-17410b a discard earlier than the phone\'s finish is noted as such',
        () async {
      final repository = await _repository();
      final log = newLog();
      var bridgeNow = _adoptedAt;
      final phone = await _phone(
        repository,
        diagnostics: log,
        bridgeClock: () => bridgeNow,
      );
      await phone.router.receive(_s1Envelope());
      final startMs = phone.state.currentSession!.startedAtMs;
      bridgeNow = DateTime.fromMillisecondsSinceEpoch(
        startMs + 3600000,
        isUtc: true,
      );
      final phoneEndMs = startMs + 600000;
      await phone.state.endSession(atMs: phoneEndMs);

      await phone.router.receive(
        _lifecycle(
          's-w1',
          state: WatchLifecycleState.abandoned,
          atMs: phoneEndMs - 5000,
        ),
      );
      await pumpEventQueue();

      expect(
        lines(log, 'discard_applied'),
        ['who=finished'],
        reason: 'S-17410b the earlier ending is the discard that was always '
            'the truth',
      );
      expect(await repository.getSession('s-w1'), isNull);
    });
  });
}

/// One ladder slot as the wrist sends it.
Map<String, Object?> _slot(
  String sessionExerciseId,
  String exerciseId, {
  List<String> capabilities = const [
    ExerciseCapability.sets,
    ExerciseCapability.reps,
    ExerciseCapability.load,
  ],
  String? declaredKind,
}) => {
  'sessionExerciseId': sessionExerciseId,
  'exerciseId': exerciseId,
  'name': exerciseId,
  'capabilities': capabilities,
  'effortKind': ?declaredKind,
};

/// One `session_snapshot` from the wrist.
Map<String, Object?> _snapshot({
  required String sessionId,
  required int revision,
  List<Map<String, Object?>> exercises = const [],
  String status = WatchSessionStatus.active,
  int currentExerciseIndex = 0,
  String messageId = 'msg-snapshot',
}) => {
  'protocolVersion': SyncProtocolValidator.protocolVersion,
  'messageId': messageId,
  'sessionId': sessionId,
  'type': 'session_snapshot',
  'origin': 'watch',
  'sentAt': '2026-10-05T10:00:00Z',
  'payload': {
    'sessionId': sessionId,
    'revision': revision,
    'status': status,
    'currentExerciseIndex': currentExerciseIndex,
    'exercises': [...exercises],
    'entries': <Object?>[],
    'timers': <String, Object?>{},
  },
};

/// S-1's wrist session: `s-w1`, on the second of two set slots, nothing logged.
Map<String, Object?> _s1Envelope() => _snapshot(
  sessionId: 's-w1',
  revision: 3,
  currentExerciseIndex: 1,
  exercises: [_slot('sl-1', 'ex-bench'), _slot('sl-2', 'ex-squat')],
  messageId: 'msg-s1',
);

/// The `session_started` report that opens `s-w1`'s row before any snapshot:
/// a free session, no plan (D-8977).
Map<String, Object?> _report() => {
  'protocolVersion': SyncProtocolValidator.protocolVersion,
  'messageId': 'msg-start-s-w1',
  'sessionId': 's-w1',
  'type': 'session_started',
  'origin': 'watch',
  'sentAt': '2026-10-05T10:00:00Z',
  'payload': {'sessionId': 's-w1', 'at': '2026-10-05T10:00:00Z'},
};

/// The rows a phone session the user is already running has: its own id family,
/// one segment, one effort per exercise — and, for an active one, a logged entry.
Future<void> _seedPhoneSession(
  WorkoutRepository repository, {
  required String sessionId,
  List<(String effortId, String exerciseId)> efforts = const [],
  List<String> kinds = const [],
  String? loggedEffortId,
}) async {
  const at = 1780000000000;
  await repository.createSession(
    TrainingSession(
      id: sessionId,
      ownerUserId: LoggedEntryRows.ownerUserId,
      startedAtMs: at,
      createdAtMs: at,
      updatedAtMs: at,
    ),
  );
  final segmentId = 'segment-$sessionId';
  await repository.createSegment(
    LoggedEntryRows.defaultSegment(
      id: segmentId,
      sessionId: sessionId,
      atMs: at,
    ),
  );
  for (final (index, effort) in efforts.indexed) {
    await repository.createEffort(
      SegmentEffort(
        id: effort.$1,
        segmentId: segmentId,
        orderIndex: index,
        topLevelOrderIndex: index,
        effortKind: kinds.isEmpty ? BlockTypes.set : kinds[index],
        exerciseId: effort.$2,
        createdAtMs: at,
        updatedAtMs: at,
      ),
    );
  }
  if (loggedEffortId != null) {
    await repository.createObservation(repsRow(loggedEffortId, 0, 5, atMs: at));
  }
}

/// Counts the notifications [state] fires from now on.
///
/// A reader over a counter, so a test can hold one and read it before and after
/// a delivery — which is what makes D-94's "exactly one" and D-92's "nothing
/// changed, nothing notified" observable.
int Function() _notifications(WorkoutState state) {
  var count = 0;
  state.addListener(() => count += 1);
  return () => count;
}

/// The ladder one `session_snapshot` the phone sent carries, by slot id.
List<Object?> _sentLadder(Map<String, Object?> envelope) => [
  for (final slot in (envelope['payload'] as Map)['exercises'] as List)
    (slot as Map)['sessionExerciseId'],
];

/// One wrist `session_lifecycle`, with the instant it claims when it claims
/// one.
Map<String, Object?> _lifecycle(
  String sessionId, {
  required String state,
  int? atMs,
  String messageId = 'msg-lifecycle',
}) => {
  'protocolVersion': SyncProtocolValidator.protocolVersion,
  'messageId': messageId,
  'sessionId': sessionId,
  'type': 'session_lifecycle',
  'origin': 'watch',
  'sentAt': '2026-10-05T10:00:00Z',
  'payload': {
    'state': state,
    if (atMs != null)
      'at': DateTime.fromMillisecondsSinceEpoch(atMs, isUtc: true)
          .toIso8601String(),
  },
};

/// A health store that accepts every request and remembers what it was asked
/// to do, so a test can say a workout was written and then deleted.
class _RecordingHealthPlatform implements HealthPlatformService {
  final List<HealthWorkoutDraft> writes = [];
  final List<({DateTime start, DateTime end})> deletes = [];

  @override
  Future<bool> requestWritePermission() async => true;

  @override
  Future<bool> requestReadPermission() async => true;

  @override
  Future<bool> writeWorkout(HealthWorkoutDraft workout) async {
    writes.add(workout);
    return true;
  }

  @override
  Future<bool> deleteWorkouts(DateTime start, DateTime end) async {
    deletes.add((start: start, end: end));
    return true;
  }

  @override
  Future<HealthEffortOutcome> setWorkoutEffort(
    DateTime start,
    DateTime end,
    int score,
  ) async => HealthEffortOutcome.written;

  @override
  Future<bool> clearWorkoutEffort(DateTime start, DateTime end) async => true;

  @override
  Future<List<HealthWeightSample>> readBodyWeightSince(DateTime since) async =>
      const [];
}

/// A [HealthSyncService] that only records the rewrites it is asked for, so a
/// test can say which window a moved end owes (plan 164, D-16407: the clamp
/// report is the bridge's debug line, the rewrite is the service's own).
class _RewriteSpy extends HealthSyncService {
  _RewriteSpy(WorkoutRepository repository)
    : super(
        platform: _RecordingHealthPlatform(),
        repository: repository,
        isWriteEnabled: () => true,
        isReadEnabled: () => false,
      );

  final List<({TrainingSession session, int previousEndedAtMs})> rewrites = [];

  @override
  Future<void> rewriteWorkout(
    TrainingSession session, {
    required int previousEndedAtMs,
  }) async {
    rewrites.add((session: session, previousEndedAtMs: previousEndedAtMs));
  }
}

void main() {
  adoptionDiagnosticsTests();

  test('S-1 a wrist snapshot becomes the phone\'s in-progress session', () async {
    final repository = await _repository();
    final phone = await _phone(repository);

    final receipt = await phone.router.receive(_s1Envelope());

    // The mirror is still the reconciler: the bridge projects its verdict, it
    // does not replace it.
    expect(receipt.session, MirrorOutcome.applied);
    expect([for (final slot in phone.mirror.exercises) slot['exerciseId']], [
      'ex-bench',
      'ex-squat',
    ]);

    final session = await repository.getSession('s-w1');
    expect(session, isNotNull, reason: 'S-1 the wrist session is a real row');
    expect(session!.ownerUserId, LoggedEntryRows.ownerUserId);
    expect(
      session.modality,
      isNull,
      reason: 'D-7 a wrist free session is Free Training',
    );
    expect(session.endedAtMs, isNull, reason: 'D-2 an in-progress session');
    expect(session.isRolling, isFalse);

    final segment = await importedSegment(repository, 's-w1');
    final efforts = await importedEfforts(repository, 's-w1');
    expect(
      [for (final effort in efforts) effort.id],
      ['sl-1', 'sl-2'],
      reason: 'D-3 each effort row id IS its slot id, in ladder order',
    );
    expect(
      [for (final effort in efforts) effort.exerciseId],
      ['ex-bench', 'ex-squat'],
    );
    expect(
      [for (final effort in efforts) effort.effortKind],
      [BlockTypes.set, BlockTypes.set],
    );
    expect([for (final effort in efforts) effort.orderIndex], [0, 1]);
    expect(
      [for (final effort in efforts) effort.segmentId],
      [segment.id, segment.id],
      reason: 'S-1 one default segment holds the whole ladder',
    );

    // What the phone renders: the home's Free Training tile is active, and the
    // regular session screen opens on this ladder.
    expect(phone.state.currentSession?.id, 's-w1');
    expect(phone.state.hasActiveSession, isTrue, reason: 'D-6, AC2');
    expect(phone.state.segments, hasLength(1));
    expect(
      [
        for (final effort in phone.state.getEffortsForSegment(segment.id))
          effort.id,
      ],
      ['sl-1', 'sl-2'],
    );
    expect(phone.failures, isEmpty);
  });

  test('S-1 Mock and Hive adopt the same rows', () async {
    final dumps = <String, Map<String, Object?>>{};

    for (final factory in harnessFactories) {
      final harness = factory();
      final repository = await harness.open();
      try {
        final phone = await _phone(repository);
        await phone.router.receive(_s1Envelope());

        dumps[harness.name] = await importedRows(repository, 's-w1');
        expect(
          phone.state.hasActiveSession,
          isTrue,
          reason: '${harness.name}: the adopted ladder is live state',
        );
      } finally {
        await harness.close();
      }
    }

    expect(dumps['Hive'], dumps['Mock']);
  });

  test('S-8980 the first snapshot fills a report-opened row with the ladder',
      () async {
    final dumps = <String, Map<String, Object?>>{};
    final reference = <String, Map<String, Object?>>{};

    for (final factory in harnessFactories) {
      final harness = factory();
      final repository = await harness.open();
      try {
        final phone = await _phone(repository);

        // 1. The report opens the row: a segment, no effort (D-8977).
        await phone.router.receive(_report());
        expect(
          await repository.getSession('s-w1'),
          isNotNull,
          reason: '${harness.name}: the report opened the row',
        );
        expect(
          await importedEfforts(repository, 's-w1'),
          isEmpty,
          reason: '${harness.name}: D-8977 the report copies no effort',
        );

        // 2. The FIRST snapshot brings the ladder (D-8978).
        await phone.router.receive(_s1Envelope());
        final efforts = await importedEfforts(repository, 's-w1');
        expect(
          [for (final effort in efforts) effort.id],
          ['sl-1', 'sl-2'],
          reason:
              '${harness.name}: the first snapshot brings the ladder',
        );
        expect(
          [for (final effort in efforts) effort.orderIndex],
          [0, 1],
          reason: '${harness.name}: the ladder in the snapshot\'s order',
        );
        final segments = await repository.getSessionSegments('s-w1');
        expect(
          segments,
          hasLength(1),
          reason: '${harness.name}: one segment holds the whole ladder',
        );
        expect(
          [for (final effort in efforts) effort.segmentId],
          [segments.single.id, segments.single.id],
          reason: '${harness.name}: both efforts on the one segment',
        );
        expect(
          phone.state.currentSession?.id,
          's-w1',
          reason: '${harness.name}: the phone holds the session',
        );
        expect(
          phone.state.hasActiveSession,
          isTrue,
          reason: '${harness.name}: the placeholder row is no longer empty',
        );
        expect(phone.failures, isEmpty, reason: '${harness.name}: no failure');

        dumps[harness.name] = await importedRows(repository, 's-w1');

        // 4. A second snapshot writes nothing (D-2: no rewrite, no doubling).
        await phone.router.receive(
          _snapshot(
            sessionId: 's-w1',
            revision: 4,
            currentExerciseIndex: 1,
            exercises: [_slot('sl-1', 'ex-bench'), _slot('sl-2', 'ex-squat')],
            messageId: 'msg-again',
          ),
        );
        expect(
          await importedRows(repository, 's-w1'),
          dumps[harness.name],
          reason: '${harness.name}: a snapshot never rewrites its rows',
        );
        expect(
          [for (final effort in await importedEfforts(repository, 's-w1')) effort.id],
          ['sl-1', 'sl-2'],
          reason: '${harness.name}: no doubled effort',
        );
        expect(
          phone.failures,
          isEmpty,
          reason: '${harness.name}: still no failure',
        );
      } finally {
        await harness.close();
      }
    }

    // 3. The ladder's rows equal an ordinary first adoption's (S-1's): the
    // same efforts, and the same first entries the adoption seeds. Only the
    // efforts and the observations are compared — the session row is the
    // report's own (its stamps and title are D-8977's business) — and the
    // harnesses are compared one at a time, each against its own kind.
    for (final factory in harnessFactories) {
      final harness = factory();
      final referenceRepository = await harness.open();
      try {
        await (await _phone(referenceRepository)).router.receive(_s1Envelope());
        reference[harness.name] = await importedRows(referenceRepository, 's-w1');
      } finally {
        await harness.close();
      }
    }

    expect(
      dumps['Mock']!['efforts'],
      reference['Mock']!['efforts'],
      reason: 'S-8980 the placeholder takes the ladder an adoption writes '
          '(Mock)',
    );
    expect(
      dumps['Mock']!['observations'],
      reference['Mock']!['observations'],
      reason: 'S-8980 the first entries equal an ordinary adoption\'s (Mock)',
    );
    expect(
      dumps['Hive']!['efforts'],
      reference['Hive']!['efforts'],
      reason: 'S-8980 the placeholder takes the ladder an adoption writes '
          '(Hive)',
    );
    expect(
      dumps['Hive']!['observations'],
      reference['Hive']!['observations'],
      reason: 'S-8980 the first entries equal an ordinary adoption\'s (Hive)',
    );

    // 5. The two implementations agree, as S-1's adoption does.
    expect(dumps['Hive'], dumps['Mock']);
  });

  test('S-1 a restart resolves the same session and slot ids', () async {
    for (final factory in harnessFactories) {
      final harness = factory();
      final repository = await harness.open();
      try {
        await (await _phone(repository)).router.receive(_s1Envelope());

        final state = WorkoutState(await harness.restart());
        await state.loadHistoricalSession('s-w1');

        expect(state.currentSession?.id, 's-w1', reason: '${harness.name}: D-3');
        expect(
          state.hasActiveSession,
          isTrue,
          reason:
              '${harness.name}: it is still the phone\'s in-progress session',
        );
        expect(
          [
            for (final effort
                in state.getEffortsForSegment(state.segments.single.id))
              effort.id,
          ],
          ['sl-1', 'sl-2'],
          reason: '${harness.name}: the slot ids survive the restart unchanged',
        );
      } finally {
        await harness.close();
      }
    }
  });

  test('S-8980 a row that already holds an effort is loaded as it is, never '
      'filled from the snapshot', () async {
    // D-8978's other arm: only an effort-less row is a placeholder. A row the
    // phone already structured (here one it trained: one effort and a logged
    // set) is the structure authority (D-2), so a snapshot that names one more
    // slot is not written into it by this first meeting; the phone's own
    // ladder stays as it is.
    for (final factory in harnessFactories) {
      final harness = factory();
      final repository = await harness.open();
      try {
        await _seedPhoneSession(
          repository,
          sessionId: 's-w1',
          efforts: const [('sl-1', 'ex-bench')],
          loggedEffortId: 'sl-1',
        );
        final before = await importedRows(repository, 's-w1');

        final phone = await _phone(repository);
        await phone.router.receive(_s1Envelope());

        expect(
          [
            for (final effort in await importedEfforts(repository, 's-w1'))
              effort.id,
          ],
          ['sl-1'],
          reason: '${harness.name}: the snapshot\'s second slot is not written '
              'into a row that already holds an effort',
        );
        expect(
          await importedRows(repository, 's-w1'),
          before,
          reason: '${harness.name}: the row is loaded, not rewritten',
        );
        expect(phone.failures, isEmpty, reason: '${harness.name}: no failure');
      } finally {
        await harness.close();
      }
    }
  });

  test('S-3 an empty wrist session is adopted but reads "not yet active"',
      () async {
    final repository = await _repository();
    final phone = await _phone(repository);

    await phone.router.receive(
      _snapshot(sessionId: 's-w0', revision: 1, messageId: 'msg-s3'),
    );

    expect((await repository.getSession('s-w0'))?.endedAtMs, isNull);
    final segments = await repository.getSessionSegments('s-w0');
    expect(segments, hasLength(1));
    expect(await repository.getSegmentEfforts(segments.single.id), isEmpty);

    expect(phone.state.currentSession?.id, 's-w0');
    expect(
      phone.state.hasActiveSession,
      isFalse,
      reason:
          'D-6, AC5: zero efforts reads exactly like a just-created phone '
          'session, so nothing offers it as active and nothing navigates',
    );
    expect(phone.failures, isEmpty);
  });

  test('S-6 the phone keeps the session it is already running', () async {
    final repository = await _repository();
    await _seedPhoneSession(
      repository,
      sessionId: 'session-phone-1',
      efforts: const [
        ('effort-a', 'ex-bench'),
        ('effort-b', 'ex-squat'),
      ],
      loggedEffortId: 'effort-a',
    );
    final phone = await _phone(repository);
    await phone.state.loadHistoricalSession('session-phone-1');
    expect(phone.state.hasActiveSession, isTrue);

    final rows = await importedRows(repository, 'session-phone-1');
    final sessions = (await repository.getAllSessions()).length;

    final receipt = await phone.router.receive(
      _snapshot(
        sessionId: 's-w2',
        revision: 1,
        exercises: [_slot('sl-1', 'ex-deadlift')],
        messageId: 'msg-s6',
      ),
    );

    expect(
      receipt.session,
      MirrorOutcome.applied,
      reason: 'D-10 sits above the reconciler: the mirror still switches',
    );
    expect(
      phone.mirror.state['sessionId'],
      's-w2',
      reason: 'the protocol projection follows the wrist',
    );

    expect(
      await repository.getSession('s-w2'),
      isNull,
      reason: 'D-10 the wrist session is not adopted',
    );
    expect(phone.state.currentSession?.id, 'session-phone-1');
    expect(phone.state.hasActiveSession, isTrue);
    expect(
      (await repository.getAllSessions()).length,
      sessions,
      reason: 'S-6 no history row is created',
    );
    expect(
      await importedRows(repository, 'session-phone-1'),
      rows,
      reason: 'S-6 the phone\'s rows, entries and segment are untouched',
    );

    expect(
      phone.skipped,
      [(held: 'session-phone-1', offered: 's-w2')],
      reason: 'D-10 the skipped adoption is reported, not dropped',
    );
    expect(
      phone.failures,
      isEmpty,
      reason:
          'D-10 refusing is the rule working: the skip is not a failure and '
          'carries no stack',
    );

    // The wrist re-sends the snapshot it holds, because it has not converged
    // yet. The same decision again is not a second skip to report.
    expect(
      await phone.bridge.consider(phone.mirror.state),
      WatchSessionAdoption.refusedConflict,
      reason: 'the same pair is refused again',
    );
    expect(
      phone.skipped,
      hasLength(1),
      reason: 'D-10 the skip is reported once per (held, offered) pair',
    );
  });

  test('S-6 counter-case an empty phone session does not block adoption',
      () async {
    final repository = await _repository();
    await _seedPhoneSession(repository, sessionId: 'session-phone-empty');
    final phone = await _phone(repository);
    await phone.state.loadHistoricalSession('session-phone-empty');
    expect(phone.state.hasActiveSession, isFalse);

    await phone.router.receive(
      _snapshot(
        sessionId: 's-w2',
        revision: 1,
        exercises: [_slot('sl-1', 'ex-deadlift')],
        messageId: 'msg-s6-counter',
      ),
    );

    expect(
      await repository.getSession('s-w2'),
      isNotNull,
      reason: 'D-10: an empty session is nothing to protect',
    );
    expect(phone.state.currentSession?.id, 's-w2');
    expect(phone.state.hasActiveSession, isTrue);
    expect(
      [
        for (final effort in await importedEfforts(repository, 's-w2'))
          effort.exerciseId,
      ],
      ['ex-deadlift'],
    );
    expect(phone.failures, isEmpty);
  });

  test('a second snapshot of the session the phone holds does not rewrite it',
      () async {
    final repository = await _repository();
    final phone = await _phone(repository);
    await phone.router.receive(_s1Envelope());
    final rows = await importedRows(repository, 's-w1');

    // The same ladder again: nothing to adopt, and nothing written.
    final again = await phone.router.receive(
      _snapshot(
        sessionId: 's-w1',
        revision: 4,
        currentExerciseIndex: 1,
        exercises: [_slot('sl-1', 'ex-bench'), _slot('sl-2', 'ex-squat')],
        messageId: 'msg-again',
      ),
    );
    expect(again.session, MirrorOutcome.applied);
    expect(await importedRows(repository, 's-w1'), rows);
    expect(
      await phone.bridge.consider(phone.mirror.state),
      WatchSessionAdoption.alreadyHeld,
      reason: 'D-2: the phone holds this session, so there is nothing to adopt',
    );

    // A ladder the wrist rewrote. The row it replaced the ladder with carries a
    // slot the phone has never seen; the phone appends that one and keeps its
    // own two where they are (D-92/D-93). The mirror applies the frame and
    // re-asserts the phone's own, which is its rule and unchanged by this phase.
    final rewritten = await phone.router.receive(
      _snapshot(
        sessionId: 's-w1',
        revision: 9,
        exercises: [_slot('sl-9', 'ex-deadlift')],
        messageId: 'msg-rewritten',
      ),
    );
    expect(rewritten.session, MirrorOutcome.applied);
    expect(
      [for (final effort in await importedEfforts(repository, 's-w1')) effort.id],
      ['sl-1', 'sl-2', 'sl-9'],
      reason: 'D-92 the ladder grows by the unknown slot, add-only',
    );
    expect(
      [
        for (final effort in await importedEfforts(repository, 's-w1'))
          effort.orderIndex,
      ],
      [0, 1, 2],
      reason:
          'the phone\'s own slots keep their places and the new one is last: '
          'nothing is reordered',
    );
    expect(
      (await repository.getSession('s-w1'))!.endedAtMs,
      isNull,
      reason: 'the session is still running after the append',
    );
    expect(phone.state.currentSession?.id, 's-w1');
    expect(phone.failures, isEmpty);
  });

  test('S-102 a slot the wrist added to the held session is appended', () async {
    final repository = await _repository();
    final phone = await _phone(repository);
    await phone.router.receive(_s1Envelope());

    final segment = await importedSegment(repository, 's-w1');
    final before = phone.state.currentSession!;
    final indexBefore = phone.mirror.state['currentExerciseIndex'];
    final notifications = _notifications(phone.state);

    final receipt = await phone.router.receive(
      _snapshot(
        sessionId: 's-w1',
        revision: 4,
        currentExerciseIndex: 1,
        exercises: [
          _slot('sl-1', 'ex-bench'),
          _slot('sl-2', 'ex-squat'),
          _slot('sl-3', 'ex-deadlift'),
        ],
        messageId: 'msg-s102',
      ),
    );

    expect(receipt.session, MirrorOutcome.applied);
    expect(
      [
        for (final effort in phone.state.getEffortsForSegment(segment.id))
          effort.id,
      ],
      ['sl-1', 'sl-2', 'sl-3'],
      reason: 'D-92 the phone\'s ladder grows by the slot the wrist added',
    );
    final efforts = await importedEfforts(repository, 's-w1');
    expect(
      [for (final effort in efforts) effort.id],
      ['sl-1', 'sl-2', 'sl-3'],
      reason: 'D-3 the appended slot is a real row, under its own slot id',
    );
    expect(
      [for (final effort in efforts) effort.orderIndex],
      [0, 1, 2],
      reason: 'appended last, after the two the phone already held',
    );
    expect(
      efforts.last.segmentId,
      segment.id,
      reason: 'the appended effort joins the session\'s existing segment',
    );
    expect(
      efforts.last.exerciseId,
      'ex-deadlift',
      reason: 'the slot\'s own exercise is what the row carries',
    );

    final after = phone.state.currentSession!;
    expect(
      after.updatedAtMs,
      before.updatedAtMs,
      reason:
          'D-92 the session row is not rewritten: its stamps, its start and its '
          'status are the phone\'s',
    );
    expect(after.startedAtMs, before.startedAtMs);
    expect(after.endedAtMs, isNull, reason: 'the session is still running');
    expect(
      phone.mirror.state['currentExerciseIndex'],
      indexBefore,
      reason: 'the position the wrist reports is not moved',
    );
    expect(
      notifications(),
      1,
      reason:
          'D-94 one notify for the one change, not the three a session reload '
          'fires',
    );
    expect(phone.failures, isEmpty);
  });

  test('S-104 a snapshot with no new slot changes nothing', () async {
    final repository = await _repository();
    final phone = await _phone(repository);
    await phone.router.receive(_s1Envelope());
    final rows = await importedRows(repository, 's-w1');
    final notifications = _notifications(phone.state);
    final snapshotsBefore = phone.transport.ofType('session_snapshot').length;

    // The same ladder with a moved revision: a change of the phone's own,
    // echoed back to it.
    final receipt = await phone.router.receive(
      _snapshot(
        sessionId: 's-w1',
        revision: 7,
        currentExerciseIndex: 1,
        exercises: [_slot('sl-1', 'ex-bench'), _slot('sl-2', 'ex-squat')],
        messageId: 'msg-s104',
      ),
    );

    expect(receipt.session, MirrorOutcome.applied);
    expect(
      await importedRows(repository, 's-w1'),
      rows,
      reason: 'nothing is added, removed or reordered: no row is written',
    );
    expect(
      [for (final effort in await importedEfforts(repository, 's-w1')) effort.id],
      ['sl-1', 'sl-2'],
    );
    expect(
      notifications(),
      0,
      reason: 'the reconcile is a no-op, so nothing notifies',
    );
    for (final envelope
        in phone.transport.ofType('session_snapshot').skip(snapshotsBefore)) {
      expect(
        _sentLadder(envelope),
        ['sl-1', 'sl-2'],
        reason:
            'no frame composed by the reconcile is sent: what the phone answers '
            'with is the ladder it already held',
      );
    }
    expect(phone.failures, isEmpty);
  });

  test('S-105 a phone-side rename is not undone by a wrist snapshot', () async {
    final repository = await _repository();
    final phone = await _phone(repository);
    await phone.router.receive(_s1Envelope());

    // The user renames B on the phone. The wrist's ladder still carries the
    // name B had when the session was adopted: a snapshot's slot name is a copy
    // of an exercise row, and the phone owns that row.
    final renamed = (await repository.getExerciseById('ex-squat'))!;
    await repository.updateExercise(
      Exercise(
        id: renamed.id,
        name: 'Back Squat (my bar)',
        createdAtMs: renamed.createdAtMs,
        updatedAtMs: 1788000009999,
      ),
    );
    await phone.state.loadHistoricalSession('s-w1');
    expect(
      phone.state.getExercise('ex-squat')?.name,
      'Back Squat (my bar)',
      reason: 'the phone holds the user\'s name',
    );
    final rows = await importedRows(repository, 's-w1');
    final notifications = _notifications(phone.state);

    await phone.router.receive(
      _snapshot(
        sessionId: 's-w1',
        revision: 5,
        currentExerciseIndex: 1,
        exercises: [_slot('sl-1', 'ex-bench'), _slot('sl-2', 'ex-squat')],
        messageId: 'msg-s105',
      ),
    );

    expect(
      [for (final effort in await importedEfforts(repository, 's-w1')) effort.id],
      ['sl-1', 'sl-2'],
      reason:
          'the slot is known by its sessionExerciseId, so the wrist\'s stale '
          'name is not a second B',
    );
    expect(
      await importedRows(repository, 's-w1'),
      rows,
      reason: 'nothing is written for a ladder the phone has taken',
    );
    final ladder = (await phone.bridge.projectSession(null))!['exercises']! as List;
    expect(
      [for (final slot in ladder) (slot as Map)['name']],
      ['Barbell Bench Press', 'Back Squat (my bar)'],
      reason:
          'the ladder the phone would send names B the way the user renames it, '
          'not the way the wrist\'s stale copy does',
    );
    expect(
      [for (final slot in ladder) (slot as Map)['sessionExerciseId']],
      ['sl-1', 'sl-2'],
      reason: 'and the order is unchanged',
    );
    expect(notifications(), 0, reason: 'nothing changed, so nothing notifies');
    expect(phone.failures, isEmpty);
  });

  test('S-106 the phone\'s own session is not taken away', () async {
    final repository = await _repository();
    await _seedPhoneSession(
      repository,
      sessionId: 'session-phone-1',
      efforts: const [('effort-a', 'ex-bench'), ('effort-b', 'ex-squat')],
      loggedEffortId: 'effort-a',
    );
    final phone = await _phone(repository);
    await phone.state.loadHistoricalSession('session-phone-1');
    final segment = phone.state.segments.single;
    final rows = await importedRows(repository, 'session-phone-1');
    final indexBefore =
        (await phone.bridge.projectSession(null))!['currentExerciseIndex'];
    final notifications = _notifications(phone.state);

    // A different session, with an active status: the wrist started its own.
    final receipt = await phone.router.receive(
      _snapshot(
        sessionId: 's-w2',
        revision: 1,
        exercises: [_slot('sl-9', 'ex-deadlift')],
        messageId: 'msg-s106',
      ),
    );

    expect(receipt.session, MirrorOutcome.applied);
    expect(
      await phone.bridge.consider(phone.mirror.state),
      WatchSessionAdoption.refusedConflict,
      reason: '17a D-10: a session the phone is not in is refused whole',
    );
    expect(
      phone.state.currentSession?.id,
      'session-phone-1',
      reason: 'the phone still holds the session it is running',
    );
    expect(
      [
        for (final effort in phone.state.getEffortsForSegment(segment.id))
          effort.id,
      ],
      ['effort-a', 'effort-b'],
      reason: 'D-92 nothing of the wrist\'s ladder is appended to the phone\'s',
    );
    expect(
      (await phone.bridge.projectSession(null))!['currentExerciseIndex'],
      indexBefore,
      reason: 'and its position is untouched',
    );
    expect(
      await importedRows(repository, 'session-phone-1'),
      rows,
      reason: 'no row of the phone\'s session was written',
    );
    expect(
      await repository.getSession('s-w2'),
      isNull,
      reason: 'the wrist\'s session is not adopted either',
    );
    expect(
      await importedEfforts(repository, 's-w2'),
      isEmpty,
      reason: 'and none of its slots are',
    );
    expect(
      phone.transport.ofType('session_snapshot').map(_sentLadder),
      isEmpty,
      reason:
          'the phone has no ladder for another session to answer with: the '
          'mirror switches without an answer frame',
    );
    expect(notifications(), 0, reason: 'nothing of the phone\'s own was touched');
    expect(
      phone.skipped,
      [(held: 'session-phone-1', offered: 's-w2')],
      reason: 'the skip is reported once, for the pair it acted on',
    );
    expect(phone.failures, isEmpty);
  });

  test('a slot resolves its effort kind from its declaration, then its '
      'capabilities', () async {
    final repository = await _repository();
    final phone = await _phone(repository);

    await phone.router.receive(
      _snapshot(
        sessionId: 's-kind',
        revision: 1,
        exercises: [
          // Declared by the routine that produced the slot: wins over `time`.
          _slot(
            'sl-declared',
            'ex-row',
            capabilities: [ExerciseCapability.time],
            declaredKind: BlockTypes.round,
          ),
          // Nothing declared: `hold` decides, in the order the wrist resolves
          // it by, even though the slot carries `time` as well.
          _slot('sl-hold', 'ex-plank', capabilities: [
            ExerciseCapability.hold,
            ExerciseCapability.time,
          ]),
          // Nothing that decides: the free-session default.
          _slot('sl-bilateral', 'ex-lunge', capabilities: [
            ExerciseCapability.bilateral,
          ]),
        ],
        messageId: 'msg-kind',
      ),
    );

    expect(
      [for (final effort in await importedEfforts(repository, 's-kind')) effort.effortKind],
      [BlockTypes.round, BlockTypes.drill, BlockTypes.set],
    );
  });

  test('a snapshot the wrist has closed is not adopted', () async {
    final repository = await _repository();
    final phone = await _phone(repository);

    await phone.router.receive(
      _snapshot(
        sessionId: 's-w3',
        revision: 1,
        status: WatchSessionStatus.completed,
        exercises: [_slot('sl-1', 'ex-bench')],
        messageId: 'msg-closed',
      ),
    );

    expect(
      await repository.getSession('s-w3'),
      isNull,
      reason: 'D-2 adopts the session the wrist is running, not one it ended',
    );
    expect(phone.state.currentSession, isNull);
    expect(phone.state.hasActiveSession, isFalse);
  });

  test('an unbound bridge writes nothing', () async {
    final repository = await _repository();
    final failures = <Object>[];
    final bridge = WatchSessionAdoptionBridge(
      repository: repository,
      clock: () => _adoptedAt,
      onFailure: (error, stack) => failures.add(error),
    );

    final outcome = await bridge.consider({
      'sessionId': 's-w9',
      'status': WatchSessionStatus.active,
      'revision': 1,
      'currentExerciseIndex': 0,
      'exercises': [_slot('sl-1', 'ex-bench')],
      'entries': <Object?>[],
      'timers': <String, Object?>{},
    });

    expect(outcome, WatchSessionAdoption.unbound);
    expect(await repository.getSession('s-w9'), isNull);
    expect(failures, isEmpty);
  });

  // The one failure the bridge can have that is not the rule working: the
  // adoption itself. D-10 is a skip and reports through `onSkipped`; a row that
  // cannot be written is a failure, and it goes to the graph's hook and still
  // reaches whoever asked for the adoption.
  test('an adoption that cannot be written is reported as a failure', () async {
    final repository = _UnwritableRepository();
    await repository.initialize();
    final failures = <Object>[];
    final bridge = WatchSessionAdoptionBridge(
      repository: repository,
      clock: () => _adoptedAt,
      onFailure: (error, stack) => failures.add(error),
    );
    bridge.bindWorkoutState(WorkoutState(repository));

    await expectLater(
      bridge.consider({
        'sessionId': 's-w9',
        'status': WatchSessionStatus.active,
        'revision': 1,
        'currentExerciseIndex': 0,
        'exercises': [_slot('sl-1', 'ex-bench')],
        'entries': <Object?>[],
        'timers': <String, Object?>{},
      }),
      throwsA(isA<StateError>()),
    );

    expect(failures, hasLength(1));
    expect(await repository.getSession('s-w9'), isNull);
  });

  // The guard the restart path rests on. `checkForInProgressSession` keeps
  // `sessions.first` and deletes the rest, and both repositories sort
  // in-progress rows by `startedAtMs` descending — so an adopted session is
  // only safe if it is the newer row. A same-millisecond tie is accepted: the
  // adapter builds the adopted row from the wrist's own clock while a phone row
  // is stamped by the phone's, and the two are never equal in practice.
  test(
    'S-1 the adopted session survives checkForInProgressSession beside an '
    'empty phone row',
    () async {
      final repository = await _repository();
      await _seedPhoneSession(repository, sessionId: 'session-phone-empty');
      final phone = await _phone(repository);
      await phone.router.receive(_s1Envelope());

      // A restart: a fresh state over the same rows.
      final restarted = WorkoutState(repository);
      final survivor = await restarted.checkForInProgressSession();
      expect(
        survivor?.id,
        's-w1',
        reason: 'the adopted row is the newer in-progress row',
      );
      await restarted.loadHistoricalSession(survivor!.id);

      expect(restarted.currentSession?.id, 's-w1');
      expect(restarted.hasActiveSession, isTrue);
      expect(
        [
          for (final effort
              in restarted.getEffortsForSegment(restarted.segments.single.id))
            effort.id,
        ],
        ['sl-1', 'sl-2'],
        reason: 'D-3 the slot ids survive the restart unchanged',
      );
      expect(
        await repository.getSession('session-phone-empty'),
        isNull,
        reason: 'the older empty row is swept, not the wrist\'s session',
      );
    },
  );

  // F4: one row, one claim. The ids the push's ledger holds and the groups the
  // projection leaves out are two readings of one rule, so a slot whose wrist
  // rows outnumber its groups by a shared stamp must hold as many ids as the
  // projection pairs with groups — never one id per row.
  test(
    'F4 two wrist rows of one slot that share a stamp hold one id — the row the '
    'projection pairs with the slot\'s one group',
    () async {
      const at = 1780000000000;
      const slot = 'sl-1';
      final repository = await _repository();
      await repository.createSession(
        TrainingSession(
          id: 's-1',
          ownerUserId: LoggedEntryRows.ownerUserId,
          startedAtMs: at,
          createdAtMs: at,
          updatedAtMs: at,
        ),
      );
      await repository.createSegment(
        LoggedEntryRows.defaultSegment(
          id: 'segment-s-1',
          sessionId: 's-1',
          atMs: at,
        ),
      );
      await repository.createEffort(
        SegmentEffort(
          id: slot,
          segmentId: 'segment-s-1',
          orderIndex: 0,
          topLevelOrderIndex: 0,
          effortKind: BlockTypes.set,
          exerciseId: 'ex-bench',
          createdAtMs: at,
          updatedAtMs: at,
        ),
      );
      // The slot's one group: the phone's own set, written in the millisecond
      // both of the wrist's rows carry (D-34).
      await repository.createObservation(repsRow(slot, 0, 5, atMs: at));

      final loggedAt = DateTime.fromMillisecondsSinceEpoch(
        at,
        isUtc: true,
      ).toIso8601String();
      final rows = const ['entry-sl-1-0', 'entry-sl-1-1'];
      for (final entryId in rows) {
        await repository.stageWatchInboxEntry(
          WatchInboxEntry(
            entryId: entryId,
            watchSessionId: 's-1',
            kind: WatchInboxEntry.kindSet,
            origin: WatchInboxEntry.originWatch,
            payload: <String, dynamic>{
              'entryId': entryId,
              'eventId': entryId,
              'kind': 'set',
              'loggedAt': loggedAt,
              'sessionExerciseId': slot,
              'exerciseId': 'ex-bench',
              'reps': 5,
              'loadKg': 55.0,
            },
            receivedAtMs: at,
          ),
        );
        await repository.markWatchInboxEntriesApplied([entryId], at);
      }

      final phone = await _phone(repository);
      await phone.state.loadHistoricalSession('s-1');

      final projected = (await phone.bridge.projectSession(null))!;
      expect(
        [
          for (final entry in projected['entries']! as List)
            (entry as Map)['entryId'],
        ],
        isEmpty,
        reason:
            'the fixture: both rows carry the stamp of the slot\'s one group, '
            'and the row that claims it is the wrist\'s, so the projection '
            'pairs that group with a row and leaves none of its own to send '
            '(D-34)',
      );

      expect(
        await phone.bridge.heldWristEntryIds('s-1'),
        {'entry-sl-1-0'},
        reason:
            'F4 the ledger names the one row the claim rule pairs with the '
            'slot\'s one group: asking stamp by stamp instead names both rows, '
            'and the push then reads the second row as a set the phone still '
            'holds and never announces its deletion (D-112, S-122)',
      );
    },
  );

  // 17d Phase 3 item 0: `resolveRecordClaims` answers *record* positions, and
  // the ledger holds one value per wrist row — so a claim must be read back
  // through the row's own index. A phone-logged record can stand before the
  // record the importer wrote for a wrist row: reading the record position as a
  // row index then names the wrong row, or none at all when the wrist holds
  // fewer rows than the phone holds records, and the push never announces the
  // deletion that row needs (S-144).
  test(
    'S-144 the ledger holds the row whose stamp claimed a record, not the '
    'record\'s position in the phone\'s list',
    () async {
      const at = 1780000000000;
      const wristStamp = at + 60000;
      final repository = await _repository();
      await repository.createSession(
        TrainingSession(
          id: 's-1',
          ownerUserId: LoggedEntryRows.ownerUserId,
          startedAtMs: at,
          createdAtMs: at,
          updatedAtMs: at,
        ),
      );
      await repository.createSegment(
        LoggedEntryRows.defaultSegment(
          id: 'segment-s-1',
          sessionId: 's-1',
          atMs: at,
        ),
      );
      Future<void> slot(String id, String kind) => repository.createEffort(
        SegmentEffort(
          id: id,
          segmentId: 'segment-s-1',
          orderIndex: 0,
          topLevelOrderIndex: 0,
          effortKind: kind,
          exerciseId: 'ex-bench',
          createdAtMs: at,
          updatedAtMs: at,
        ),
      );

      // A timed slot: the phone's own record (index 0) stands before the one
      // the wrist's row imported (index 1).
      await slot('sl-timed', BlockTypes.timed);
      await repository.createTimedInstance(
        timedInstance('sl-timed', 0, entryIndex: 0, durationSecs: 60)
            .copyWith(createdAtMs: at),
      );
      await repository.createTimedInstance(
        timedInstance(
          'sl-timed',
          1,
          entryIndex: 1,
          durationSecs: 30,
          startedAtMs: wristStamp,
          finishedAtMs: wristStamp + 30000,
        ).copyWith(createdAtMs: wristStamp),
      );

      // A rounds slot with the same shape.
      await slot('sl-round', BlockTypes.round);
      await repository.createRoundInstance(
        roundInstance('sl-round', 0).copyWith(createdAtMs: at),
      );
      await repository.createRoundInstance(
        roundInstance(
          'sl-round',
          1,
          startedAtMs: wristStamp,
        ).copyWith(createdAtMs: wristStamp),
      );

      // The counter-case: the wrist's record (index 0) stands before the
      // phone's own (index 1).
      await slot('sl-counter', BlockTypes.timed);
      await repository.createTimedInstance(
        timedInstance(
          'sl-counter',
          0,
          entryIndex: 0,
          durationSecs: 60,
          startedAtMs: wristStamp,
          finishedAtMs: wristStamp + 60000,
        ).copyWith(createdAtMs: wristStamp),
      );
      await repository.createTimedInstance(
        timedInstance('sl-counter', 1, entryIndex: 1, durationSecs: 30)
            .copyWith(createdAtMs: at),
      );

      final loggedAt = DateTime.fromMillisecondsSinceEpoch(
        wristStamp,
        isUtc: true,
      ).toIso8601String();
      for (final row in const [
        (
          entryId: 'row-timed',
          slot: 'sl-timed',
          kind: WatchInboxEntry.kindTimed,
        ),
        (
          entryId: 'row-round',
          slot: 'sl-round',
          kind: WatchInboxEntry.kindRound,
        ),
        (
          entryId: 'row-counter',
          slot: 'sl-counter',
          kind: WatchInboxEntry.kindTimed,
        ),
      ]) {
        await repository.stageWatchInboxEntry(
          WatchInboxEntry(
            entryId: row.entryId,
            watchSessionId: 's-1',
            kind: row.kind,
            origin: WatchInboxEntry.originWatch,
            payload: <String, dynamic>{
              'entryId': row.entryId,
              'eventId': row.entryId,
              'kind': row.kind,
              'loggedAt': loggedAt,
              'sessionExerciseId': row.slot,
              'exerciseId': 'ex-bench',
            },
            receivedAtMs: at,
          ),
        );
        await repository.markWatchInboxEntriesApplied([row.entryId], at);
      }

      final phone = await _phone(repository);

      expect(
        await phone.bridge.heldWristEntryIds('s-1'),
        {'row-timed', 'row-round', 'row-counter'},
        reason:
            'S-144 the ledger holds each row whose stamp still claims a record '
            'of its kind: the claim\'s record positions must be read back '
            'through the rows, or the timed slot reads the second record\'s '
            'position as a second row (RangeError) and no deletion of the '
            'three is ever announced',
      );
    },
  );

  // Plan 2026-10-09-21b, Phase 2 (D-1409, D-1410, D-1411). The length a wrist
  // counts a period down from is the number the phone's own round control would
  // count from, and a length-only edit is a changed ladder.
  group('S-1405 the phone sends the number', () {
    /// One slot of a projection, by its id, so a scenario reads a field without
    /// pinning the frame's shape.
    Map<String, Object?> slotOf(Map<String, Object?> projection, String id) =>
        (projection['exercises']! as List)
            .cast<Map<String, Object?>>()
            .firstWhere((slot) => slot['sessionExerciseId'] == id);

    /// The harness catalog plus a round exercise whose period length the phone
    /// knows: Soccer, a 40-minute half. Squat keeps its capabilities but gains
    /// none of the number, which is the exercise-with-no-length case.
    Future<WorkoutRepository> roundRepository() async {
      final repository = await _repository();
      await repository.createExercise(
        Exercise(
          id: 'ex-soccer',
          name: 'Soccer',
          defaultRoundDurationSecs: 2400,
          createdAtMs: _adoptedAt.millisecondsSinceEpoch,
          updatedAtMs: _adoptedAt.millisecondsSinceEpoch,
        ),
      );
      await repository.setExerciseCapabilities('ex-soccer', const [
        ExerciseCapability.time,
        ExerciseCapability.rounds,
      ]);
      await repository.setExerciseCapabilities('ex-squat', const [
        ExerciseCapability.time,
        ExerciseCapability.rounds,
      ]);
      return repository;
    }

    test('S-1405 a round effort carries the exercise default, or its own round',
        () async {
      final repository = await roundRepository();
      await _seedPhoneSession(
        repository,
        sessionId: 'session-round',
        efforts: const [('sx-soccer', 'ex-soccer')],
        kinds: const [BlockTypes.round],
      );
      final phone = await _phone(repository);
      await phone.state.loadHistoricalSession('session-round');

      expect(
        slotOf(
          (await phone.bridge.projectSession(null))!,
          'sx-soccer',
        )['roundDurationSecs'],
        2400,
        reason:
            'S-1405 an effort holding no round yet carries the exercise\'s own '
            'period length, the number the phone would start the first round '
            'from',
      );

      // The user re-times the slot's round: the effort's own number wins over
      // the exercise default.
      await phone.state.addRound('sx-soccer', plannedDurationSecs: 180);
      await phone.state.updateRoundPlannedDuration('sx-soccer', 0, 900);
      expect(
        slotOf(
          (await phone.bridge.projectSession(null))!,
          'sx-soccer',
        )['roundDurationSecs'],
        900,
        reason:
            'S-1405 the effort\'s own round is what the phone counts the next '
            'one from (D-1409)',
      );
    });

    test('S-1405 a timed effort and an exercise with no length send no field',
        () async {
      final repository = await roundRepository();
      await _seedPhoneSession(
        repository,
        sessionId: 'session-mixed',
        efforts: const [
          ('sx-round', 'ex-soccer'),
          ('sx-timed', 'ex-soccer'),
          ('sx-no-length', 'ex-squat'),
          ('sx-set', 'ex-squat'),
        ],
        kinds: const [
          BlockTypes.round,
          BlockTypes.timed,
          BlockTypes.round,
          BlockTypes.set,
        ],
      );
      final phone = await _phone(repository);
      await phone.state.loadHistoricalSession('session-mixed');
      final projection = (await phone.bridge.projectSession(null))!;

      expect(
        slotOf(projection, 'sx-round')['roundDurationSecs'],
        2400,
        reason:
            'the frame carries the field at all, so each absence below is that '
            'slot\'s and not the frame\'s',
      );
      expect(
        slotOf(projection, 'sx-timed').containsKey('roundDurationSecs'),
        isFalse,
        reason:
            'S-1405 a timed effort is not a period: the number is omitted '
            'whatever the exercise knows',
      );
      expect(
        slotOf(projection, 'sx-no-length').containsKey('roundDurationSecs'),
        isFalse,
        reason:
            'S-1405 a round effort on an exercise with no default and no round '
            'has no number to send',
      );
      expect(
        slotOf(projection, 'sx-no-length')['capabilities'],
        isNotEmpty,
        reason: 'the fixture: that slot rides the ladder, so the absence is the '
            'field\'s and not the slot\'s',
      );
      expect(
        slotOf(projection, 'sx-set').containsKey('roundDurationSecs'),
        isFalse,
        reason: 'S-1405 a set effort never carries a period length',
      );
    });

    test('S-1408 a non-round kind never gets the field', () async {
      final repository = await roundRepository();
      await _seedPhoneSession(
        repository,
        sessionId: 'session-amrap',
        efforts: const [
          ('sx-amrap', 'ex-soccer'),
          ('sx-round', 'ex-soccer'),
        ],
        kinds: const [BlockTypes.amrap, BlockTypes.round],
      );
      final phone = await _phone(repository);
      await phone.state.loadHistoricalSession('session-amrap');

      // An AMRAP holds a round record of 900 s, and a receiver still resolves
      // `round` from its capabilities — but the phone's own round control does
      // not count an AMRAP down, so no number travels (D-1409). The round
      // effort beside it, re-timed to the same 900 s, does travel.
      await phone.state.addRound('sx-amrap', plannedDurationSecs: 900);
      await phone.state.addRound('sx-round', plannedDurationSecs: 900);
      final projection = (await phone.bridge.projectSession(null))!;

      expect(
        slotOf(projection, 'sx-round')['roundDurationSecs'],
        900,
        reason: 'the round effort\'s own 900 s is exactly what must travel',
      );
      expect(
        slotOf(projection, 'sx-amrap').containsKey('roundDurationSecs'),
        isFalse,
        reason:
            'S-1408 the kind that decides is the phone\'s own effort kind, and '
            'an AMRAP is not a round',
      );
    });

    test('S-1409 a length-only change moves the revision', () async {
      final repository = await roundRepository();
      await _seedPhoneSession(
        repository,
        sessionId: 'session-retime',
        efforts: const [('sx-soccer', 'ex-soccer')],
        kinds: const [BlockTypes.round],
      );
      final phone = await _phone(repository);
      await phone.state.loadHistoricalSession('session-retime');
      await phone.state.addRound('sx-soccer', plannedDurationSecs: 180);

      final first = (await phone.bridge.projectSession(null))!;
      expect(slotOf(first, 'sx-soccer')['roundDurationSecs'], 180);

      await phone.state.updateRoundPlannedDuration('sx-soccer', 0, 600);

      final second = (await phone.bridge.projectSession(null))!;
      expect(slotOf(second, 'sx-soccer')['roundDurationSecs'], 600);
      expect(
        second['revision'],
        (first['revision']! as int) + 1,
        reason:
            'D-1410 the wrist renders the length, so a length-only edit is a '
            'changed ladder and must state a newer revision',
      );

      final third = (await phone.bridge.projectSession(null))!;
      expect(
        third['revision'],
        second['revision'],
        reason:
            'D-1410 a ladder that has not changed keeps the revision already '
            'stated',
      );
    });

    test('S-1411 the same number twice is the same bytes', () async {
      final repository = await roundRepository();
      await _seedPhoneSession(
        repository,
        sessionId: 'session-twice',
        efforts: const [('sx-soccer', 'ex-soccer')],
        kinds: const [BlockTypes.round],
      );
      final phone = await _phone(repository);
      await phone.state.loadHistoricalSession('session-twice');

      final first = (await phone.bridge.projectSession(null))!;
      final second = (await phone.bridge.projectSession(null))!;

      expect(
        slotOf(second, 'sx-soccer'),
        slotOf(first, 'sx-soccer'),
        reason:
            'S-1411 nothing changed between the two projections, so the slot is '
            'the same map, field for field',
      );
      expect(slotOf(second, 'sx-soccer')['roundDurationSecs'], 2400);
      expect(
        second['revision'],
        first['revision'],
        reason: 'S-1411 and the revision does not move for an unchanged ladder',
      );
    });

    // Plan 2026-10-15-36b, Phase A2 (D-3, A5, I-1): the planned values ride the
    // ladder the wrist dials each set in from, so an edit to one of them is a
    // changed ladder and states a newer revision — the phone's own stated
    // revision must stay monotonic, exactly as a length-only edit keeps it
    // (D-1410).
    test('S-3622 a planned-value edit moves the revision', () async {
      final at = _adoptedAt.millisecondsSinceEpoch;
      final repository = await _repository();
      await _seedPhoneSession(
        repository,
        sessionId: 'session-planned',
        efforts: const [('sx-bench', 'ex-bench')],
        kinds: const [BlockTypes.set],
      );
      // Three planned sets of 10 reps at 40 kg: the phone's rows, none of them
      // logged, which is what a routine started on the phone holds (A1).
      for (var number = 0; number < 3; number++) {
        await repository.createObservation(
          repsRow('sx-bench', number, 10, atMs: at),
        );
        await repository.createObservation(
          weightRow('sx-bench', number, 40.0, atMs: at),
        );
      }

      final phone = await _phone(repository);
      await phone.state.loadHistoricalSession('session-planned');

      final first = (await phone.bridge.projectSession(null))!;
      expect(
        slotOf(first, 'sx-bench')['plannedSets'],
        [
          {'reps': 10, 'loadKg': 40.0},
          {'reps': 10, 'loadKg': 40.0},
          {'reps': 10, 'loadKg': 40.0},
        ],
        reason: 'the fixture: three planned sets, and the projection sends them',
      );

      final unchanged = (await phone.bridge.projectSession(null))!;
      expect(
        unchanged['revision'],
        first['revision'],
        reason:
            'S-3622 nothing changed between the two projections, so the ladder '
            'is the same and the revision already stated stands',
      );

      // The user edits the first planned set's reps in the session screen.
      await phone.state.updateEntryValue('sx-bench', 0, 'reps', 12);

      final second = (await phone.bridge.projectSession(null))!;
      expect(
        slotOf(second, 'sx-bench')['plannedSets'],
        [
          {'reps': 12, 'loadKg': 40.0},
          {'reps': 10, 'loadKg': 40.0},
          {'reps': 10, 'loadKg': 40.0},
        ],
        reason: 'the edit reaches the projection, on the set it was made for',
      );
      expect(
        second['revision'],
        (first['revision']! as int) + 1,
        reason:
            'D-3 the wrist starts set 1 from what the phone sends, so a '
            'planned-value edit is a changed ladder and must state a newer '
            'revision (A5)',
      );
      expect(
        jsonEncode(second),
        isNot(jsonEncode(first)),
        reason: 'S-3622 and the payload the wrist is asked to take differs',
      );

      final third = (await phone.bridge.projectSession(null))!;
      expect(
        third['revision'],
        second['revision'],
        reason:
            'S-3622 a ladder that has not changed again keeps the revision the '
            'edit stated',
      );
    });
  });

  // Plan 167 (D-16703): the `session_started` report carries the instant the
  // wrist started. The row it opens is born with that start, not with the
  // instant the phone heard of it; the row's own stamps and its segment's stay
  // the phone's arrival, which is when the phone learned of the session.
  test('S-16706 the report-opened row is born with the report’s at', () async {
    final repository = (await _repository()) as MockWorkoutRepository;
    final phone = await _phone(repository);

    await phone.bridge.onSessionStarted(_report());

    final row = await repository.getSession('s-w1');
    expect(row, isNotNull, reason: 'S-16706 the report opens the row');
    expect(
      row!.startedAtMs,
      DateTime.parse('2026-10-05T10:00:00Z').millisecondsSinceEpoch,
      reason:
          'S-16706 the row carries the report’s `at`, not the arrival: the '
          'zip began when the wrist started it',
    );
    expect(
      row.createdAtMs,
      _adoptedAt.millisecondsSinceEpoch,
      reason: 'S-16706 the row still records when the phone learned of it',
    );
    expect(
      row.updatedAtMs,
      _adoptedAt.millisecondsSinceEpoch,
      reason: 'S-16706 and its own stamp is the arrival',
    );
    expect(
      row.endedAtMs,
      isNull,
      reason: 'S-16706 the row opens open',
    );
    final segment = (await repository.getSessionSegments('s-w1')).single;
    expect(
      segment.createdAtMs,
      _adoptedAt.millisecondsSinceEpoch,
      reason:
          'S-16706 the segment is the phone’s own row: it is stamped when the '
          'phone wrote it',
    );
    expect(
      segment.updatedAtMs,
      _adoptedAt.millisecondsSinceEpoch,
      reason: 'S-16706 both of its stamps are the arrival',
    );
    expect(
      await repository.getSegmentEfforts(segment.id),
      isEmpty,
      reason: 'S-16706 D-8977’s shape: no effort until the first snapshot',
    );
  });

  test('S-16706 a report whose at cannot parse opens at the phone '
      'clock', () async {
    final repository = (await _repository()) as MockWorkoutRepository;
    final phone = await _phone(repository);

    await phone.bridge.onSessionStarted({
      ..._report(),
      'messageId': 'msg-start-s-w3',
      'sessionId': 's-w3',
      'payload': {'sessionId': 's-w3', 'at': 'not-a-time'},
    });

    final row = await repository.getSession('s-w3');
    expect(row, isNotNull, reason: 'S-16706 a non-conformant report still opens');
    expect(
      row!.startedAtMs,
      _adoptedAt.millisecondsSinceEpoch,
      reason:
          'S-16706 an `at` this build cannot read falls back to the phone’s '
          'clock, as the report opening did before D-16703',
    );
  });

  // Plan 129 (P1b, D-8965/D-8968 + D-8972): a wrist `session_started` report
  // is judged before anything is written. A report that is not a wrist report
  // of a start, or names a plan the calendar cannot start (unknown, already
  // completed or already linked), writes nothing at all and throws nothing.
  // These exercise the bridge directly: the graph tests that prove the wiring
  // and the parity live in `test/watch_session_import_test.dart`.
  group("S-8964 the start report is judged before anything is written", () {
    late MockWorkoutRepository repository;

    setUp(() async {
      repository = (await _repository()) as MockWorkoutRepository;
    });

    Future<void> seedPlan(String id, {required String templateId}) async {
      await repository.createTemplate(
        WorkoutTemplate(
          id: templateId,
          ownerUserId: 'user-129',
          name: 'Push',
          description: null,
          focusModality: null,
          primaryDisciplineId: null,
          note: null,
          isBuiltInDemo: false,
          createdAtMs: _adoptedAt.millisecondsSinceEpoch,
          updatedAtMs: _adoptedAt.millisecondsSinceEpoch,
        ),
      );
      await repository.createPlannedSession(
        PlannedSession(
          id: id,
          ownerUserId: 'user-129',
          scheduledDateMs: DateTime(2026, 10, 5).millisecondsSinceEpoch,
          modality: null,
          title: null,
          note: null,
          isCompleted: false,
          linkedSessionId: null,
          routineTemplateId: templateId,
          createdAtMs: _adoptedAt.millisecondsSinceEpoch,
          updatedAtMs: _adoptedAt.millisecondsSinceEpoch,
        ),
      );
    }

    Map<String, Object?> startReport({
      String type = 'session_started',
      String origin = 'watch',
      String? sessionId = 'w-129',
      String? plannedSessionId = 'p-today',
      String? routineTemplateId = 'tpl-push',
      bool topLevelSessionId = true,
    }) => {
      'protocolVersion': SyncProtocolValidator.protocolVersion,
      'messageId': 'msg-start-129',
      if (topLevelSessionId) 'sessionId': sessionId,
      'type': type,
      'origin': origin,
      'sentAt': '2026-10-05T11:00:00.000Z',
      'payload': {
        if (!topLevelSessionId) 'sessionId': sessionId,
        'routineTemplateId': ?routineTemplateId,
        'plannedSessionId': ?plannedSessionId,
      },
    };

    /// One bridge whose link step is a recorder, so a test can see what the
    /// report linked without the app's calendar along.
    ({WatchSessionAdoptionBridge bridge, List<({String plan, String session})> started,
    List<Object> failures}) bridgeWithRecorder() {
      final started = <({String plan, String session})>[];
      final failures = <Object>[];
      final bridge = WatchSessionAdoptionBridge(
        repository: repository,
        clock: () => _adoptedAt,
        onFailure: (error, stack) => failures.add(error),
        onPlanStarted: (planId, sessionId) async => started.add(
          (plan: planId, session: sessionId),
        ),
      );
      return (
        bridge: bridge,
        started: started,
        failures: failures,
      );
    }

    /// One seed set of three plans: an unknown report names nothing the store
    /// holds, one plan is completed, one plan is linked already.
    Future<void> seedThreePlans() async {
      await seedPlan('p-done', templateId: 'tpl-done');
      await seedPlan('p-linked', templateId: 'tpl-squat');
      final stored = await repository.getPlannedSessions();
      for (final plan in stored) {
        if (plan.id == 'p-done') {
          await repository.updatePlannedSession(
            PlannedSession(
              id: plan.id,
              ownerUserId: plan.ownerUserId,
              scheduledDateMs: plan.scheduledDateMs,
              modality: plan.modality,
              title: plan.title,
              note: plan.note,
              isCompleted: true,
              linkedSessionId: null,
              routineTemplateId: plan.routineTemplateId,
              createdAtMs: plan.createdAtMs,
              updatedAtMs: _adoptedAt.millisecondsSinceEpoch,
            ),
          );
        }
        if (plan.id == 'p-linked') {
          await repository.updatePlannedSession(
            PlannedSession(
              id: plan.id,
              ownerUserId: plan.ownerUserId,
              scheduledDateMs: plan.scheduledDateMs,
              modality: plan.modality,
              title: plan.title,
              note: plan.note,
              isCompleted: false,
              linkedSessionId: 'w-other',
              routineTemplateId: plan.routineTemplateId,
              createdAtMs: plan.createdAtMs,
              updatedAtMs: _adoptedAt.millisecondsSinceEpoch,
            ),
          );
        }
      }
    }

    test('S-8964 a report that is not a session_started type, or a start '
        "reported by this phone, is dropped", () async {
      final good = startReport();
      final recorder = bridgeWithRecorder();
      await recorder.bridge.onSessionStarted({
        ...good,
        'type': 'session_lifecycle',
      });
      await recorder.bridge.onSessionStarted({...good, 'origin': 'phone'});
      expect(await repository.getSession('w-129'), isNull);
      expect(recorder.started, isEmpty);
      expect(recorder.failures, isEmpty,
          reason: 'a dropped report is not a failure: it is not a report');
    });

    test('S-8964 a report that names no session, or an empty id, is dropped',
        () async {
      final recorder = bridgeWithRecorder();
      await recorder.bridge.onSessionStarted(
        startReport(sessionId: null, topLevelSessionId: false),
      );
      await recorder.bridge.onSessionStarted(startReport(sessionId: ''));
      expect((await repository.getPlannedSessions()).length, 0,
          reason: 'nothing planted on the calendar for the dropped reports');
      expect(recorder.started, isEmpty);
      expect(recorder.failures, isEmpty);
    });

    test('S-8972 a missing, a completed and an already-linked plan link '
        'nothing and write nothing (D-8972)', () async {
      await seedThreePlans();
      final before = await repository.getPlannedSessions();
      final recorder = bridgeWithRecorder();

      await recorder.bridge
          .onSessionStarted(startReport(plannedSessionId: 'p-missing'));
      await recorder.bridge.onSessionStarted(startReport(plannedSessionId: 'p-done'));
      await recorder.bridge
          .onSessionStarted(startReport(plannedSessionId: 'p-linked'));

      expect(recorder.started, isEmpty);
      expect(await repository.getSession('w-129'), isNull);
      expect(recorder.failures, isEmpty);
      final after = await repository.getPlannedSessions();
      expect(after.map((plan) => plan.id), before.map((plan) => plan.id));
      for (final plan in before) {
        final next = after.singleWhere((row) => row.id == plan.id);
        expect(next.isCompleted, plan.isCompleted, reason: 'plan ${plan.id}');
        expect(next.linkedSessionId, plan.linkedSessionId,
            reason: 'plan ${plan.id}');
        expect(next.updatedAtMs, plan.updatedAtMs, reason: 'plan ${plan.id}');
      }
      expect(
        after.map((plan) => (plan.isCompleted, plan.linkedSessionId)),
        before.map((plan) => (plan.isCompleted, plan.linkedSessionId)),
        reason: 'S-8972 the completed and the linked plan stay as they were',
      );
    });

    test('S-8963 a startable plan opens the row, no effort, one segment '
        '(D-8977)', () async {
      await seedPlan('p-today', templateId: 'tpl-push');
      final recorder = bridgeWithRecorder();

      await recorder.bridge.onSessionStarted(startReport());

      final session = await repository.getSession('w-129');
      expect(session, isNotNull);
      expect(session!.routineTemplateId, 'tpl-push');
      expect(session.title, 'Push');
      expect(session.intent, 'routine');
      final segments = await repository.getSessionSegments('w-129');
      expect(segments, hasLength(1));
      expect(segments.single.id, 'segment-w-129');
      expect(await repository.getSegmentEfforts(segments.single.id), isEmpty,
          reason: 'D-8977 the wrist lands the ladder with its first snapshot; '
              'the phone does not write the routine\'s structure twice');
      // Plan 130 (D-13030/D-13031): the report remembers the plan; the link
      // happens at the wrist's `completed` lifecycle. This test has a recorder
      // wired, not the app's calendar, so the plan row only shows that the
      // report changed nothing.
      expect(recorder.started, isEmpty,
          reason: 'the report alone does not link');
      expect(recorder.failures, isEmpty);
      var plan = (await repository.getPlannedSessions()).single;
      expect(plan.isCompleted, isFalse,
          reason: 'the report alone leaves the plan planned');
      expect(plan.linkedSessionId, isNull);

      // The wrist finishes the session: the recorded link step runs now.
      await recorder.bridge.onLifecycle(const {
        'protocolVersion': SyncProtocolValidator.protocolVersion,
        'messageId': 'msg-lifecycle-129',
        'sessionId': 'w-129',
        'type': 'session_lifecycle',
        'origin': 'watch',
        'sentAt': '2026-10-05T11:30:00.000Z',
        'payload': {'state': 'completed', 'at': '2026-10-05T11:30:00.000Z'},
      });

      expect(recorder.started.single.plan, 'p-today');
      expect(recorder.started.single.session, 'w-129');
      expect(recorder.failures, isEmpty);
      plan = (await repository.getPlannedSessions()).single;
      expect(plan.isCompleted, isFalse,
          reason: 'the bridge opens the row and calls the callback; this '
              'recorder does not write');
      expect(plan.linkedSessionId, isNull);
    });

    test('S-8964 a row the disk will not take is a recorded failure, not a '
        'throw', () async {
      final unwritable = _UnwritableRepository();
      await unwritable.initialize();
      final started = <({String plan, String session})>[];
      final failures = <Object>[];
      final bridge = WatchSessionAdoptionBridge(
        repository: unwritable,
        clock: () => _adoptedAt,
        onFailure: (error, stack) => failures.add(error),
        onPlanStarted: (planId, sessionId) async =>
            started.add((plan: planId, session: sessionId)),
      );

      await bridge.onSessionStarted(startReport(plannedSessionId: null, routineTemplateId: null));

      expect(failures, hasLength(1),
          reason: 'the failed row write goes to the failure hook');
      expect(started, isEmpty,
          reason: 'nothing to point an unlinked plan at');
      expect(failures.single, isA<StateError>());
    });
  });

  // Plan 149 (PR 1) Phase 3 — D-14906: an adopted routine session holds the
  // plan of every declared kind, not only its sets. The ladder's slot ids are
  // the template's effort ids (`sx-<effortId>`), so the adoption matches the
  // routine and writes each effort's planned rows: set rows for a set, a
  // timed instance or a round per planned index for the rest.
  group('S-14908 the adoption seeds the non-set plan', () {
    const holdSlot = 'sx-eff-hold';
    const roundSlot = 'sx-eff-round';
    const sessionId = 's-routine-149';
    const at = 1780000000000;

    /// The catalog the ladder names: a bodyweight hold, and a pitch session the
    /// phone already holds a default round length for.
    Future<void> seedCatalog(WorkoutRepository repository) async {
      await repository.createExercise(
        Exercise(
          id: 'ex-plank',
          name: 'Plank',
          createdAtMs: at,
          updatedAtMs: at,
        ),
      );
      await repository.setExerciseCapabilities('ex-plank', const [
        ExerciseCapability.hold,
        ExerciseCapability.time,
      ]);
      await repository.createExercise(
        Exercise(
          id: 'ex-soccer',
          name: 'Soccer',
          defaultRoundDurationSecs: 2400,
          createdAtMs: at,
          updatedAtMs: at,
        ),
      );
      await repository.setExerciseCapabilities('ex-soccer', const [
        ExerciseCapability.rounds,
        ExerciseCapability.time,
      ]);
    }

    /// The routine the ladder is a run of: a hold effort and a round effort.
    /// [withTargets] false is S-14909's adversarial half — the same two
    /// efforts, with no per-index `duration` or `round-duration` target at all.
    Future<void> seedRoutine(
      WorkoutRepository repository, {
      bool withTargets = true,
    }) async {
      await repository.createTemplate(
        WorkoutTemplate(
          id: 'tpl-149',
          ownerUserId: null,
          name: 'Core and Pitch',
          description: null,
          focusModality: null,
          primaryDisciplineId: null,
          note: null,
          isBuiltInDemo: false,
          createdAtMs: at,
          updatedAtMs: at,
        ),
      );
      await repository.createTemplateSegment(
        TemplateSegment(
          id: 'tpl-149-seg',
          templateId: 'tpl-149',
          orderIndex: 0,
          segmentType: 'strength_sets',
          disciplineId: null,
          name: 'Main',
          note: null,
          createdAtMs: at,
          updatedAtMs: at,
        ),
      );
      await repository.createTemplateEffort(
        TemplateEffort(
          id: 'eff-hold',
          templateSegmentId: 'tpl-149-seg',
          orderIndex: 0,
          effortKind: BlockTypes.drill,
          modality: null,
          exerciseId: 'ex-plank',
          note: null,
          restSeconds: null,
          restType: null,
          createdAtMs: at,
        ),
      );
      await repository.createTemplateEffort(
        TemplateEffort(
          id: 'eff-round',
          templateSegmentId: 'tpl-149-seg',
          orderIndex: 1,
          effortKind: BlockTypes.round,
          modality: null,
          exerciseId: 'ex-soccer',
          note: null,
          restSeconds: null,
          restType: null,
          createdAtMs: at,
        ),
      );
      if (!withTargets) return;
      for (var index = 0; index < 3; index++) {
        await repository.createTemplateTarget(
          TemplateTarget(
            id: 'tgt-hold-$index',
            templateEffortId: 'eff-hold',
            metricId: MetricIds.duration,
            setIndex: index,
            targetInt: 45,
            createdAtMs: at,
            updatedAtMs: at,
          ),
        );
      }
      for (var index = 0; index < 4; index++) {
        await repository.createTemplateTarget(
          TemplateTarget(
            id: 'tgt-round-$index',
            templateEffortId: 'eff-round',
            metricId: MetricIds.roundDuration,
            setIndex: index,
            targetInt: 180,
            createdAtMs: at,
            updatedAtMs: at,
          ),
        );
      }
    }

    Map<String, Object?> holdLadderSlot() => _slot(
      holdSlot,
      'ex-plank',
      declaredKind: BlockTypes.drill,
      capabilities: const [ExerciseCapability.hold, ExerciseCapability.time],
    );

    Map<String, Object?> roundLadderSlot() => _slot(
      roundSlot,
      'ex-soccer',
      declaredKind: BlockTypes.round,
      capabilities: const [ExerciseCapability.rounds, ExerciseCapability.time],
    );

    /// One slot of the ladder the bridge projects, by slot id.
    Map<String, Object?> slotIn(Map<String, Object?> payload, String id) =>
        (payload['exercises'] as List)
            .cast<Map<String, Object?>>()
            .firstWhere((slot) => slot['sessionExerciseId'] == id);

    Future<_Phone> adopt(WorkoutRepository repository) async {
      final phone = await _phone(repository);
      await phone.router.receive(
        _snapshot(
          sessionId: sessionId,
          revision: 3,
          exercises: [holdLadderSlot(), roundLadderSlot()],
        ),
      );
      await phone.state.loadHistoricalSession(sessionId);
      return phone;
    }

    test('S-14908 an adopted routine session seeds its planned holds and '
        'periods', () async {
      final repository = await _repository();
      await seedCatalog(repository);
      await seedRoutine(repository);

      final phone = await adopt(repository);
      expect(phone.failures, isEmpty,
          reason: 'the adoption writes rows the in-memory store takes');

      final holds = phone.state.getTimedInstancesForEffort(holdSlot);
      expect(holds, hasLength(3),
          reason: 'S-14908 the hold effort holds one planned instance per '
              'index the template plans (D-14906)');
      expect(holds.map((hold) => hold.entryIndex).toList()..sort(), [0, 1, 2]);
      expect(holds.map((hold) => hold.targetDurationSecs).toSet(), {45},
          reason: 'the template\'s own `duration` target per index');

      final rounds = phone.state.getRoundsForEffort(roundSlot);
      expect(rounds, hasLength(4),
          reason: 'S-14908 the round effort holds one planned round per '
              'period the template plans');
      expect(rounds.map((round) => round.roundIndex).toList()..sort(), [
        0,
        1,
        2,
        3,
      ]);
      expect(rounds.map((round) => round.plannedDurationSecs).toSet(), {180},
          reason: 'the template\'s own `round-duration` target per index');

      final projected = (await phone.bridge.projectSession(null))!;
      expect(slotIn(projected, holdSlot)['plannedEfforts'], 3,
          reason: 'the next snapshot carries the plan the adoption wrote');
      expect(slotIn(projected, roundSlot)['plannedEfforts'], 4);
    });

    test('S-34606 an adopted routine session opens with the routine block',
        () async {
      final repository = await _repository();
      await seedCatalog(repository);
      await seedRoutine(repository);

      final phone = await adopt(repository);
      expect(phone.failures, isEmpty,
          reason: 'the adoption writes rows the in-memory store takes');

      final blocks = phone.state.getSessionBlocks();
      expect(blocks, hasLength(1),
          reason: 'S-34606 one block for the routine one segment');
      expect(blocks.single.name, 'Main',
          reason: 'S-34606 the block is the routine segment');

      final efforts = await repository.getSegmentEfforts(
        (await repository.getSessionSegments(sessionId)).single.id,
      );
      final hold =
          efforts.singleWhere((effort) => effort.exerciseId == 'ex-plank');
      final round =
          efforts.singleWhere((effort) => effort.exerciseId == 'ex-soccer');
      expect(hold.blockId, blocks.single.id,
          reason: 'S-34606 the hold effort sits in the block');
      expect(round.blockId, blocks.single.id,
          reason: 'S-34606 the round effort sits in the block');
      expect(hold.blockOrderIndex!, lessThan(round.blockOrderIndex!),
          reason: 'S-34606 the hold is before the round inside the block');
    });

    test('S-14909 a template with no per-index targets still seeds the count',
        () async {
      final repository = await _repository();
      await seedCatalog(repository);
      await seedRoutine(repository, withTargets: false);

      final phone = await adopt(repository);
      expect(phone.failures, isEmpty);

      final holds = phone.state.getTimedInstancesForEffort(holdSlot);
      expect(holds, hasLength(1),
          reason: 'S-14909 the count rule (highest set index + 1, one when the '
              'template holds no targets) still plans one hold');
      expect(holds.single.targetDurationSecs, 0,
          reason: 'an open-ended hold, the phone\'s own default');

      final rounds = phone.state.getRoundsForEffort(roundSlot);
      expect(rounds, hasLength(1));
      expect(rounds.single.plannedDurationSecs, 2400,
          reason: 'the exercise\'s own default round length');

      final projected = (await phone.bridge.projectSession(null))!;
      expect(slotIn(projected, holdSlot)['plannedEfforts'], 1,
          reason: 'a plan of one is still a plan');
      expect(slotIn(projected, roundSlot)['plannedEfforts'], 1);
    });
  });

  // Plan 146c (D-14630, D-14631, D-14632) — when both devices ended the same
  // workout, the EARLIER end decides. A discard that happened before the finish
  // the phone recorded deletes the workout; an instant that is not earlier than
  // that finish changes nothing (D-14601's tie-break keeps `completed`).
  group('O-7 an earlier discard deletes a finished workout', () {
    /// The wrist's own discard, at the instant it happened.
    final t1 = _adoptedAt
        .add(const Duration(minutes: 2))
        .millisecondsSinceEpoch;

    /// The phone's own finish, later than the wrist's discard.
    final t2 = _adoptedAt
        .add(const Duration(minutes: 5))
        .millisecondsSinceEpoch;

    /// One set the wrist logged on the adopted session.
    Map<String, Object?> wristSet(String entryId, String loggedAt) => {
      'entryId': entryId,
      'eventId': entryId,
      'kind': 'set',
      'loggedAt': loggedAt,
      'sessionExerciseId': 'sl-1',
      'exerciseId': 'ex-bench',
      'reps': 8,
      'loadKg': 40,
    };

    /// The lifecycle frames the phone sent after [sentBefore], by session id.
    List<Object?> lifecyclesSince(_Phone phone, int sentBefore) => [
      for (final frame in phone.transport.sent.skip(sentBefore))
        if (frame['type'] == 'session_lifecycle') frame['sessionId'],
    ];

    test(
      "S-14630 the wrist's earlier discard deletes the phone's finished "
      'workout',
      () async {
        final repository = await _repository();
        final health = _RecordingHealthPlatform();
        final phone = await _phone(
          repository,
          healthSync: HealthSyncService(
            platform: health,
            repository: repository,
            isWriteEnabled: () => true,
            isReadEnabled: () => false,
          ),
          clock: () => DateTime.fromMillisecondsSinceEpoch(t2, isUtc: true),
        );
        await phone.router.receive(_s1Envelope());
        final sessionId = phone.state.currentSession!.id;
        final startedAtMs = phone.state.currentSession!.startedAtMs;

        // The wrist logs a set while the two are paired: one staged row the
        // discard has to account for.
        await phone.router.receive(
          observationsUp(
            sessionId,
            [wristSet('e-w1-1', '2026-10-05T12:01:00Z')],
            messageId: 'msg-set-1',
          ),
        );
        expect(
          phone.state.currentSession?.id,
          sessionId,
          reason: 'the fixture: a wrist set does not end the session',
        );

        // The phone finishes its copy at 12:05 — its own end, and the one
        // Health holds a workout for.
        await phone.state.endSession(atMs: t2);
        expect(
          health.writes.single.end,
          DateTime.fromMillisecondsSinceEpoch(t2),
          reason:
              'the fixture: the finish wrote the workout Health must remove',
        );
        await phone.mirror.reportLifecycleFor(
          sessionId,
          WatchLifecycleState.completed,
        );
        expect(
          phone.mirror.status,
          WatchSessionStatus.completed,
          reason: 'the fixture: the mirror holds the phone\'s own end',
        );
        final sentBefore = phone.transport.sent.length;

        // The link rises and the wrist's earlier discard — its own act at 12:02
        // — arrives.
        await phone.router.receive(
          _lifecycle(
            sessionId,
            state: WatchLifecycleState.abandoned,
            atMs: t1,
            messageId: 'msg-abandoned',
          ),
        );
        await pumpEventQueue();

        expect(
          await repository.getSession(sessionId),
          isNull,
          reason:
              'D-14630 the earlier end is the discard, so the phone\'s '
              'finished row goes',
        );
        expect(
          await repository.getAllSessions(),
          isEmpty,
          reason:
              'S-14630 the calendar lists nothing: the workout is gone, not '
              'merely ended',
        );
        expect(
          phone.state.currentSession,
          isNull,
          reason: 'S-14630 the summary the finish opened is closed with the row',
        );
        expect(phone.state.hasActiveSession, isFalse);
        expect(
          health.deletes,
          hasLength(1),
          reason:
              'D-14631 the delete reaches Health through onSessionDeleted, '
              'whether or not the toggle moved since the write',
        );
        expect(
          health.deletes.single.start,
          DateTime.fromMillisecondsSinceEpoch(startedAtMs),
        );
        expect(
          health.deletes.single.end,
          DateTime.fromMillisecondsSinceEpoch(t2),
          reason: 'D-14631 the delete\'s window is the one the write used',
        );
        expect(
          phone.mirror.status,
          WatchSessionStatus.abandoned,
          reason: 'S-14630 the wrist reads w1 abandoned',
        );

        // Nothing of the workout may come back: the same set again finds no
        // session to be imported into.
        await phone.router.receive(
          observationsUp(
            sessionId,
            [wristSet('e-w1-1', '2026-10-05T12:01:00Z')],
            messageId: 'msg-set-again',
          ),
        );
        expect(
          await repository.getAllSessions(),
          isEmpty,
          reason: 'S-14630 a redelivered set resurrects no workout',
        );
        expect(
          lifecyclesSince(phone, sentBefore),
          isEmpty,
          reason:
              'S-14630 the wrist\'s own frame retired the owed end, so the '
              'delete announces no lifecycle for w1',
        );
        expect(phone.failures, isEmpty);
      },
    );

    test(
      'S-14632 an arriving discard at exactly the held end instant is ignored',
      () async {
        final repository = await _repository();
        final phone = await _phone(
          repository,
          clock: () => DateTime.fromMillisecondsSinceEpoch(t2, isUtc: true),
        );
        await phone.router.receive(_s1Envelope());
        final sessionId = phone.state.currentSession!.id;
        await phone.state.endSession(atMs: t2);
        await phone.mirror.reportLifecycleFor(
          sessionId,
          WatchLifecycleState.completed,
        );
        final sentBefore = phone.transport.sent.length;

        await phone.router.receive(
          _lifecycle(
            sessionId,
            state: WatchLifecycleState.abandoned,
            atMs: t2,
            messageId: 'msg-abandoned-tie',
          ),
        );
        await pumpEventQueue();

        expect(
          (await repository.getSession(sessionId))?.endedAtMs,
          t2,
          reason:
              'S-14632 an instant that is not earlier is no discard: the '
              'workout stays, at the end it recorded',
        );
        expect(phone.state.currentSession?.id, sessionId);
        expect(
          phone.state.currentSession?.endedAtMs,
          t2,
          reason: 'S-14632 the tie moves no end either',
        );
        expect(
          phone.mirror.status,
          WatchSessionStatus.completed,
          reason: 'D-14601 completed wins a tie, whichever frame arrives first',
        );
        expect(lifecyclesSince(phone, sentBefore), isEmpty);
        expect(phone.failures, isEmpty);
      },
    );
  });

  // Plan 154 (D-15403) — two clocks stamp the same ending, and a second or two
  // between their stamps is skew, not a decision. Two ends within the tolerance
  // of each other are the SAME instant, so D-14601's tie-break decides (and a
  // finished workout is never deleted on one); only a discard earlier by more
  // than the tolerance is the earlier end D-14630 deletes for.
  group('D-15403 an end within the tolerance is the same instant', () {
    /// The phone's own finish.
    final t2 = _adoptedAt
        .add(const Duration(minutes: 5))
        .millisecondsSinceEpoch;

    /// A phone holding a workout it finished at [t2], with the mirror holding
    /// the same instant.
    Future<(WorkoutRepository, _Phone, String)> finishedPhone() async {
      final repository = await _repository();
      final phone = await _phone(
        repository,
        clock: () => DateTime.fromMillisecondsSinceEpoch(t2, isUtc: true),
      );
      await phone.router.receive(_s1Envelope());
      final sessionId = phone.state.currentSession!.id;
      await phone.state.endSession(atMs: t2);
      await phone.mirror.reportLifecycleFor(
        sessionId,
        WatchLifecycleState.completed,
      );
      return (repository, phone, sessionId);
    }

    test('S-15405 a discard one second earlier is no earlier end', () async {
      final (repository, phone, sessionId) = await finishedPhone();

      await phone.router.receive(
        _lifecycle(
          sessionId,
          state: WatchLifecycleState.abandoned,
          atMs: t2 - 1000,
          messageId: 'msg-skew-1s',
        ),
      );
      await pumpEventQueue();

      expect(
        (await repository.getSession(sessionId))?.endedAtMs,
        t2,
        reason: 'S-15405 one second between the two stamps is skew: the ends '
            'are the same instant and the finished workout stays',
      );
      expect(
        phone.mirror.status,
        WatchSessionStatus.completed,
        reason: 'S-15405 the tie is completed\'s, so the wrist reads finished',
      );
      expect(phone.state.currentSession?.id, sessionId);
      expect(phone.failures, isEmpty);
    });

    test('S-15406 a discard three seconds earlier is the earlier end', () async {
      final (repository, phone, sessionId) = await finishedPhone();

      await phone.router.receive(
        _lifecycle(
          sessionId,
          state: WatchLifecycleState.abandoned,
          atMs: t2 - 3000,
          messageId: 'msg-skew-3s',
        ),
      );
      await pumpEventQueue();

      expect(
        await repository.getSession(sessionId),
        isNull,
        reason: 'S-15406 three seconds is a decision, not skew: the earlier '
            'discard deletes the finished workout (D-14630)',
      );
      expect(phone.state.currentSession, isNull);
      expect(
        phone.mirror.status,
        WatchSessionStatus.abandoned,
        reason: 'S-15406 the wrist reads the discard it sent',
      );
      expect(phone.failures, isEmpty);
    });

    test('S-15407 a discard exactly at the tolerance is no earlier end',
        () async {
      final (repository, phone, sessionId) = await finishedPhone();

      await phone.router.receive(
        _lifecycle(
          sessionId,
          state: WatchLifecycleState.abandoned,
          atMs: t2 - 2000,
          messageId: 'msg-skew-2s',
        ),
      );
      await pumpEventQueue();

      expect(
        (await repository.getSession(sessionId))?.endedAtMs,
        t2,
        reason: 'S-15407 the tolerance is inclusive of two seconds, so this '
            'pair is the same instant and the finish stands',
      );
      expect(
        phone.mirror.status,
        WatchSessionStatus.completed,
        reason: 'S-15407 and the tie-break keeps the completion',
      );
      expect(phone.failures, isEmpty);
    });
  });

  // Plan 154 (D-15402) — a wrist `completed` that reaches a phone still holding
  // the workout open ends it at the wrist's own instant. The frame is delivered
  // long after the watch finished (the link was away), so the arrival instant
  // is not the end: using it would inflate the duration, its estimate and the
  // Health span. A frame without an instant keeps the phone's clock.
  group('D-15402 the wrist\'s end instant is the phone\'s end', () {
    test(
      'S-15403 a completed ends the open phone session at the wrist\'s own '
      'instant',
      () async {
        final repository = await _repository();
        final health = _RecordingHealthPlatform();
        final phone = await _phone(
          repository,
          healthSync: HealthSyncService(
            platform: health,
            repository: repository,
            isWriteEnabled: () => true,
            isReadEnabled: () => false,
          ),
        );
        await phone.router.receive(_s1Envelope());
        final sessionId = phone.state.currentSession!.id;
        final startedAtMs = phone.state.currentSession!.startedAtMs;
        // Four minutes: inside the five-minute future bound plan 164 puts on
        // an incoming end (S-16401) and still after the workout's start.
        final wristEnd = _adoptedAt
            .add(const Duration(minutes: 4))
            .millisecondsSinceEpoch;
        expect(
          wristEnd,
          greaterThan(startedAtMs),
          reason: 'the fixture: the wrist\'s end is inside the workout',
        );

        await phone.router.receive(
          _lifecycle(
            sessionId,
            state: WatchLifecycleState.completed,
            atMs: wristEnd,
            messageId: 'msg-completed-at',
          ),
        );
        await pumpEventQueue();

        expect(
          phone.state.currentSession?.endedAtMs,
          wristEnd,
          reason:
              'D-15402 the held workout ends when the wrist ended it, not when '
              'the frame arrived',
        );
        expect(
          (await repository.getSession(sessionId))?.endedAtMs,
          wristEnd,
          reason: 'S-15403 the stored row carries the same end',
        );
        expect(
          phone.mirror.status,
          WatchSessionStatus.completed,
          reason: 'S-15403 the wrist\'s own frame says the session is over',
        );
        expect(
          health.writes,
          isEmpty,
          reason:
              'the watch saved its own workout for this session, so the phone '
              'writes no second one (plan 89c1 D-1)',
        );
        expect(phone.failures, isEmpty);
      },
    );

    test(
      'S-15404 a completed with no instant ends at the arrival instant',
      () async {
        final repository = await _repository();
        final phone = await _phone(repository);
        await phone.router.receive(_s1Envelope());
        final sessionId = phone.state.currentSession!.id;

        final before = DateTime.now().millisecondsSinceEpoch;
        await phone.router.receive(
          _lifecycle(
            sessionId,
            state: WatchLifecycleState.completed,
            messageId: 'msg-completed-no-at',
          ),
        );
        final after = DateTime.now().millisecondsSinceEpoch;
        await pumpEventQueue();

        final endedAtMs = phone.state.currentSession?.endedAtMs;
        expect(
          endedAtMs,
          isNotNull,
          reason: 'S-15404 a completed ends the workout even with no instant',
        );
        expect(
          endedAtMs,
          inInclusiveRange(before, after),
          reason:
              'S-15404 with no `at` in the frame the phone\'s clock decides, as '
              'it did before D-15402',
        );
        expect(
          (await repository.getSession(sessionId))?.endedAtMs,
          endedAtMs,
          reason: 'S-15404 the stored row carries that same instant',
        );
        expect(phone.failures, isEmpty);
      },
    );
  });

  // Plan 164 (D-16401..D-16403) — an end the phone applies from a wrist frame is
  // bounded by the phone's own clock at decision time plus five minutes: a
  // wrong watch clock or a corrupt frame can no longer stretch the phone's
  // workout into the future. The clamp bounds one stamp against the receiver's
  // clock, so it never chooses between two ends (D-15403 stands), it has no
  // lower bound (a past end is a late sync, not an error), and it keeps the
  // frame in full: only the end instant is bounded.
  group('S-164 end-time upper bound', () {
    const capId = 's-cap-1';

    /// The plan-164 snapshot: the wrist's session, on its first slot.
    Map<String, Object?> capSnapshot() => _snapshot(
      sessionId: capId,
      revision: 2,
      exercises: [_slot('sl-1', 'ex-bench'), _slot('sl-2', 'ex-squat')],
      messageId: 'msg-cap-1',
    );

    /// Every line the bridge printed while [body] ran, so a test can say the
    /// clamp was reported once — and that an in-bound end was not.
    Future<List<String>> linesWhile(Future<void> Function() body) async {
      final previous = debugPrint;
      final lines = <String>[];
      debugPrint = (String? message, {int? wrapWidth}) {
        if (message != null) lines.add(message);
      };
      try {
        await body();
      } finally {
        debugPrint = previous;
      }
      return lines;
    }

    /// The clamp reports among [lines] (D-16407).
    List<String> clamped(List<String> lines) => [
      for (final line in lines)
        if (line.contains('bounded an end')) line,
    ];

    String iso(int ms) =>
        DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).toIso8601String();

    test('S-16401 a completed a day ahead ends the held workout at now + 5 min',
        () async {
      final repository = await _repository();
      final health = _RewriteSpy(repository);
      var bridgeNow = _adoptedAt;
      final phone = await _phone(
        repository,
        healthSync: health,
        bridgeClock: () => bridgeNow,
      );
      await phone.router.receive(capSnapshot());
      final startedAtMs = phone.state.currentSession!.startedAtMs;
      final t = startedAtMs + 1800000;
      bridgeNow = DateTime.fromMillisecondsSinceEpoch(t, isUtc: true);
      final phoneEndMs = t - 5000;
      await phone.state.endSession(atMs: phoneEndMs);
      expect(
        phone.state.currentSession?.endedAtMs,
        phoneEndMs,
        reason: 'the fixture: the phone finished its own workout',
      );

      // A wrong watch clock: the wrist claims the session ended a day from now.
      final claimedMs = t + 86400000;
      final lines = await linesWhile(() async {
        await phone.router.receive(
          _lifecycle(
            capId,
            state: WatchLifecycleState.completed,
            atMs: claimedMs,
            messageId: 'msg-cap-clamp',
          ),
        );
        await pumpEventQueue();
      });

      expect(
        (await repository.getSession(capId))?.endedAtMs,
        t + 300000,
        reason: 'S-16401 the stored end is the bound, not the claimed instant',
      );
      expect(
        phone.state.currentSession?.endedAtMs,
        t + 300000,
        reason: 'S-16401 the live row ends where the stored one does',
      );
      expect(
        health.rewrites,
        hasLength(1),
        reason: 'S-16401 a moved end still owed its Health rewrite',
      );
      expect(health.rewrites.single.session.id, capId);
      expect(
        health.rewrites.single.session.endedAtMs,
        t + 300000,
        reason: 'S-16401 the rewrite follows the bounded end',
      );
      expect(
        health.rewrites.single.previousEndedAtMs,
        phoneEndMs,
        reason: 'S-16401 and names the end the workout had',
      );
      expect(
        clamped(lines),
        hasLength(1),
        reason: 'D-16407 exactly one debug report per clamp',
      );
      expect(
        clamped(lines).single,
        allOf(contains(iso(claimedMs)), contains(iso(t + 300000))),
        reason: 'D-16407 the report names the claimed and the bounded instant',
      );
      expect(phone.failures, isEmpty);
    });

    test('S-16402 an hour ahead ends an open held workout at now + 5 min',
        () async {
      final repository = await _repository();
      final health = _RecordingHealthPlatform();
      var bridgeNow = _adoptedAt;
      final phone = await _phone(
        repository,
        healthSync: HealthSyncService(
          platform: health,
          repository: repository,
          isWriteEnabled: () => true,
          isReadEnabled: () => false,
        ),
        bridgeClock: () => bridgeNow,
      );
      await phone.router.receive(capSnapshot());
      final startedAtMs = phone.state.currentSession!.startedAtMs;
      final t = startedAtMs + 600000;
      bridgeNow = DateTime.fromMillisecondsSinceEpoch(t, isUtc: true);
      expect(
        phone.state.currentSession?.endedAtMs,
        isNull,
        reason: 'the fixture: the phone still holds the workout open',
      );

      final claimedMs = t + 3600000;
      final lines = await linesWhile(() async {
        await phone.router.receive(
          _lifecycle(
            capId,
            state: WatchLifecycleState.completed,
            atMs: claimedMs,
            messageId: 'msg-cap-open',
          ),
        );
        await pumpEventQueue();
      });

      expect(
        (await repository.getSession(capId))?.endedAtMs,
        t + 300000,
        reason: 'S-16402 the bounded end is what the open row stores',
      );
      expect(
        phone.state.currentSession?.endedAtMs,
        t + 300000,
        reason: 'S-16402 and it stays after the row\'s own start (D-153)',
      );
      expect(
        health.writes,
        isEmpty,
        reason: 'S-16402 the wrist saved its own workout, so no second one '
            'is written',
      );
      expect(clamped(lines), hasLength(1));
      expect(phone.failures, isEmpty);
    });

    test('S-16403 an end inside the bound applies untouched', () async {
      final repository = await _repository();
      var bridgeNow = _adoptedAt;
      final phone = await _phone(
        repository,
        bridgeClock: () => bridgeNow,
      );
      await phone.router.receive(capSnapshot());
      final startedAtMs = phone.state.currentSession!.startedAtMs;
      final t = startedAtMs + 1800000;
      bridgeNow = DateTime.fromMillisecondsSinceEpoch(t, isUtc: true);
      await phone.state.endSession(atMs: t - 600000);

      // Two minutes ahead of the phone's clock: a clock disagreement, not a
      // wrong clock, so the bound does not touch it.
      final claimedMs = t + 120000;
      final lines = await linesWhile(() async {
        await phone.router.receive(
          _lifecycle(
            capId,
            state: WatchLifecycleState.completed,
            atMs: claimedMs,
            messageId: 'msg-cap-in-bound',
          ),
        );
        await pumpEventQueue();
      });

      expect(
        (await repository.getSession(capId))?.endedAtMs,
        claimedMs,
        reason: 'S-16403 a stamp inside the bound is applied exactly',
      );
      expect(
        clamped(lines),
        isEmpty,
        reason: 'S-16403 nothing was clamped, so nothing is reported',
      );
      expect(phone.failures, isEmpty);
    });

    test('S-16409 a past end stands, and a later discard-end deletes nothing',
        () async {
      final repository = await _repository();
      var bridgeNow = _adoptedAt;
      final phone = await _phone(
        repository,
        bridgeClock: () => bridgeNow,
      );
      await phone.router.receive(capSnapshot());
      final startedAtMs = phone.state.currentSession!.startedAtMs;
      final t = startedAtMs + 1800000;
      bridgeNow = DateTime.fromMillisecondsSinceEpoch(t, isUtc: true);
      final phoneEndMs = t - 600000;
      await phone.state.endSession(atMs: phoneEndMs);

      // S-16409(b): the wrist's discard instant is LATER than the phone's own
      // end, so it is no earlier ending and deletes nothing — the clamp cannot
      // be read as ever enabling a deletion (D-15403 stands untouched).
      final lines = await linesWhile(() async {
        await phone.router.receive(
          _lifecycle(
            capId,
            state: WatchLifecycleState.abandoned,
            atMs: t + 30000,
            messageId: 'msg-cap-later-discard',
          ),
        );
        await pumpEventQueue();
      });

      expect(
        await repository.getSession(capId),
        isNotNull,
        reason: 'S-16409 a later discard instant is no ending at all',
      );
      expect(
        (await repository.getSession(capId))?.endedAtMs,
        phoneEndMs,
        reason: 'S-16409 the finish keeps the end it recorded',
      );
      expect(phone.state.currentSession?.id, capId);
      expect(
        clamped(lines),
        isEmpty,
        reason: 'S-16409 nothing was clamped on the discard path',
      );
      expect(phone.failures, isEmpty);
    });
  });
}

