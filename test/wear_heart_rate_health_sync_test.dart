// The heart-rate series a wrist run stored is written to Health Connect with
// the workout the phone writes (plan 350).
//
// Plan: `docs/plans/2026-11-29-350-wear-heart-rate-health-connect-plan/2026-11-29-350-wear-heart-rate-health-connect-plan.md`
//   S-35004 onSessionCompleted writes the stored series after the workout:
//           whole series, points outside the window dropped (ends inclusive),
//           one point inside, no series, write disabled, a failed workout
//           write, a sink that refuses
//   S-35005 onHeartRateAttached writes the series when the ledger names the
//           session as written by this phone; twice in a row, two concurrent
//           calls, not in the ledger, disabled, a non-sink platform and no
//           end write nothing
//   S-35007 the delete paths: onSessionDeleted deletes the workout and the
//           heart-rate records for the span; a rewrite writes no series again
//
// Plain `test()` over the in-memory repository and a recording sink platform,
// copied from `test/wear_route_health_sync_test.dart`.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/core/constants/modality.dart';
import 'package:omnitrain/core/services/health_platform_service.dart';
import 'package:omnitrain/core/services/health_sync_service.dart';
import 'package:omnitrain/data/models/models.dart';
import 'package:omnitrain/data/repositories/mock_workout_repository.dart';

class _Platform implements HealthPlatformService, HealthHeartRateSink {
  final List<String> events = [];
  final List<HealthHeartRateDraft> hrDrafts = [];

  /// The `[start, end]` pairs an accepted heart-rate delete carried.
  final List<(DateTime, DateTime)> hrDeletes = [];
  final List<HealthWorkoutDraft> written = [];
  final Set<int> failWriteCalls = {};
  int writeCalls = 0;
  int hrWriteCalls = 0;
  int deletes = 0;
  bool hrAnswer = true;
  bool hrDeleteAnswer = true;

  /// When set, every `writeHeartRate` parks on it: the concurrency test
  /// completes it only after both calls have started.
  Completer<void>? hrWriteGate;

  /// When set, `deleteHeartRate` throws it.
  Object? hrDeleteError;

  @override
  Future<bool> writeWorkout(HealthWorkoutDraft workout) async {
    writeCalls++;
    events.add('write');
    if (failWriteCalls.contains(writeCalls)) return false;
    written.add(workout);
    return true;
  }

  @override
  Future<bool> deleteWorkouts(DateTime start, DateTime end) async {
    deletes++;
    events.add('delete');
    return true;
  }

  @override
  Future<bool> writeHeartRate(HealthHeartRateDraft draft) async {
    hrWriteCalls++;
    events.add('hr-write');
    final gate = hrWriteGate;
    if (gate != null) await gate.future;
    if (!hrAnswer) return false;
    hrDrafts.add(draft);
    return true;
  }

  @override
  Future<bool> deleteHeartRate(DateTime start, DateTime end) async {
    events.add('hr-delete');
    final error = hrDeleteError;
    if (error != null) throw error;
    if (!hrDeleteAnswer) return false;
    hrDeletes.add((start, end));
    return true;
  }

  @override
  Future<bool> requestWritePermission() async => true;

  @override
  Future<bool> requestReadPermission() async => true;

  @override
  Future<HealthEffortOutcome> setWorkoutEffort(
    DateTime start,
    DateTime end,
    int score,
  ) async => HealthEffortOutcome.unavailable;

  @override
  Future<bool> clearWorkoutEffort(DateTime start, DateTime end) async => true;

  @override
  Future<List<HealthWeightSample>> readBodyWeightSince(DateTime since) async =>
      const [];
}

/// The plain gateway of the original rig, without the sink: the non-sink case.
class _PlainPlatform implements HealthPlatformService {
  final List<HealthWorkoutDraft> written = [];

  @override
  Future<bool> writeWorkout(HealthWorkoutDraft workout) async {
    written.add(workout);
    return true;
  }

  @override
  Future<bool> deleteWorkouts(DateTime start, DateTime end) async => true;

  @override
  Future<bool> requestWritePermission() async => true;

  @override
  Future<bool> requestReadPermission() async => true;

  @override
  Future<HealthEffortOutcome> setWorkoutEffort(
    DateTime start,
    DateTime end,
    int score,
  ) async => HealthEffortOutcome.unavailable;

  @override
  Future<bool> clearWorkoutEffort(DateTime start, DateTime end) async => true;

  @override
  Future<List<HealthWeightSample>> readBodyWeightSince(DateTime since) async =>
      const [];
}

class _Rig {
  _Rig._(this.repo, this.platform, this.sync);

  final MockWorkoutRepository repo;
  final _Platform platform;
  final HealthSyncService sync;
  bool writeEnabled = true;

  static Future<_Rig> create() async {
    final repo = MockWorkoutRepository();
    await repo.initialize();
    final platform = _Platform();
    late _Rig rig;
    final sync = HealthSyncService(
      platform: platform,
      repository: repo,
      isWriteEnabled: () => rig.writeEnabled,
      isReadEnabled: () => false,
    );
    rig = _Rig._(repo, platform, sync);
    return rig;
  }
}

DateTime _at(int minutes) => DateTime(2026, 11, 22, 9, minutes);

TrainingSession _session(String id, {int endMinute = 60}) => TrainingSession(
  id: id,
  ownerUserId: 'u-1',
  startedAtMs: _at(0).millisecondsSinceEpoch,
  endedAtMs: _at(endMinute).millisecondsSinceEpoch,
  modality: Modality.resistanceLifting,
  title: 'Wear day',
  createdAtMs: _at(0).millisecondsSinceEpoch,
  updatedAtMs: _at(endMinute).millisecondsSinceEpoch,
);

TrainingSession _sessionNoEnd(String id) => TrainingSession(
  id: id,
  ownerUserId: 'u-1',
  startedAtMs: _at(0).millisecondsSinceEpoch,
  modality: Modality.resistanceLifting,
  title: 'Wear day',
  createdAtMs: _at(0).millisecondsSinceEpoch,
  updatedAtMs: _at(0).millisecondsSinceEpoch,
);

/// The fixture series: four valid points, at most one reading apart in bpm.
const List<(int, double)> _fixtureSeries = [
  (5000, 96.0),
  (15000, 118.5),
  (25000, 131.0),
  (35000, 127.5),
];

void main() {
  Future<void> storeSeries(
    _Rig rig,
    String id, {
    required int startedAtMs,
    List<(int, double)> points = _fixtureSeries,
  }) async => rig.repo.putSessionHeartRate(
    SessionHeartRate(
      sessionId: id,
      startedAtMs: startedAtMs,
      points: [
        for (final (tMs, bpm) in points)
          SessionHeartRatePoint(tMs: tMs, bpm: bpm),
      ],
      updatedAtMs: 1,
    ),
  );

  group('S-35004 onSessionCompleted writes the stored series', () {
    test('a completed session writes its stored series after the workout and '
        'deletes the copy', () async {
      final rig = await _Rig.create();
      await storeSeries(rig, 's', startedAtMs: _at(0).millisecondsSinceEpoch);

      await rig.sync.onSessionCompleted(_session('s'));

      expect(rig.platform.events, ['write', 'hr-write']);
      final draft = rig.platform.hrDrafts.single;
      expect(draft.sessionId, 's');
      expect(draft.start, _at(0));
      expect(draft.end, _at(60));
      expect(draft.points, hasLength(4));
      expect(draft.points[0].at, _at(0).add(const Duration(seconds: 5)));
      expect(draft.points[0].bpm, 96.0);
      expect(draft.points[1].at, _at(0).add(const Duration(seconds: 15)));
      expect(draft.points[1].bpm, 118.5);
      expect(draft.points[2].at, _at(0).add(const Duration(seconds: 25)));
      expect(draft.points[2].bpm, 131.0);
      expect(draft.points[3].at, _at(0).add(const Duration(seconds: 35)));
      expect(draft.points[3].bpm, 127.5);
      expect(
        await rig.repo.getSessionHeartRate('s'),
        isNull,
        reason: 'Health holds the line now, the stored copy goes',
      );
    });

    test('points outside the window are dropped', () async {
      // The series counts from its own start 10 s before the phone session's;
      // a point 5 s before the start and one 1 s past the hour end are
      // dropped, the two inside go out.
      final out = await _Rig.create();
      await storeSeries(
        out,
        's',
        startedAtMs: _at(0).millisecondsSinceEpoch - 10000,
        points: const [
          (5000, 96.0),
          (15000, 118.5),
          (25000, 131.0),
          (3611000, 127.5),
        ],
      );
      await out.sync.onSessionCompleted(_session('s'));
      final draft = out.platform.hrDrafts.single;
      expect(draft.points, hasLength(2));
      expect(draft.points[0].at, _at(0).add(const Duration(seconds: 5)));
      expect(draft.points[0].bpm, 118.5);
      expect(draft.points[1].at, _at(0).add(const Duration(seconds: 15)));
      expect(draft.points[1].bpm, 131.0);

      // A single point inside the window is no series: nothing is written and
      // the copy stays.
      final oneInside = await _Rig.create();
      await storeSeries(
        oneInside,
        's',
        startedAtMs: _at(0).millisecondsSinceEpoch - 10000,
        points: const [(5000, 96.0), (15000, 118.5)],
      );
      await oneInside.sync.onSessionCompleted(_session('s'));
      expect(oneInside.platform.events, ['write']);
      expect(oneInside.platform.hrDrafts, isEmpty);
      expect(
        await oneInside.repo.getSessionHeartRate('s'),
        isNotNull,
        reason: 'a series that never wrote keeps its copy',
      );
    });

    test('no stored series, write disabled, a failed workout write and a '
        'refusing sink write nothing or keep the copy', () async {
      // No stored series: the workout goes out, the series does not.
      final noSeries = await _Rig.create();
      await noSeries.sync.onSessionCompleted(_session('s'));
      expect(noSeries.platform.events, ['write']);
      expect(noSeries.platform.hrDrafts, isEmpty);

      // Write disabled: nothing at all.
      final disabled = await _Rig.create();
      disabled.writeEnabled = false;
      await storeSeries(
        disabled,
        's',
        startedAtMs: _at(0).millisecondsSinceEpoch,
      );
      await disabled.sync.onSessionCompleted(_session('s'));
      expect(disabled.platform.events, isEmpty);
      expect(disabled.platform.hrDrafts, isEmpty);

      // The workout write fails: no series write follows, the copy stays.
      final failed = await _Rig.create();
      failed.platform.failWriteCalls.add(1);
      await storeSeries(
        failed,
        's',
        startedAtMs: _at(0).millisecondsSinceEpoch,
      );
      await failed.sync.onSessionCompleted(_session('s'));
      expect(failed.platform.events, ['write']);
      expect(failed.platform.hrDrafts, isEmpty);
      expect(await failed.repo.getSessionHeartRate('s'), isNotNull);

      // The sink refuses the series: the draft was offered once and the copy
      // stays, so a later hook can try again.
      final refused = await _Rig.create();
      refused.platform.hrAnswer = false;
      await storeSeries(
        refused,
        's',
        startedAtMs: _at(0).millisecondsSinceEpoch,
      );
      await refused.sync.onSessionCompleted(_session('s'));
      expect(refused.platform.events, ['write', 'hr-write']);
      expect(refused.platform.hrWriteCalls, 1);
      expect(refused.platform.hrDrafts, isEmpty);
      expect(await refused.repo.getSessionHeartRate('s'), isNotNull);
    });
  });

  group('S-35005 onHeartRateAttached', () {
    test('writes once for a ledgered session', () async {
      final rig = await _Rig.create();
      await rig.sync.onSessionCompleted(_session('s'));
      expect(rig.platform.events, ['write']);
      await storeSeries(rig, 's', startedAtMs: _at(0).millisecondsSinceEpoch);

      await rig.sync.onHeartRateAttached(_session('s'));

      expect(rig.platform.events, ['write', 'hr-write']);
      expect(rig.platform.hrDrafts, hasLength(1));
      expect(rig.platform.hrDrafts.single.points, hasLength(4));
      expect(await rig.repo.getSessionHeartRate('s'), isNull);

      await rig.sync.onHeartRateAttached(_session('s'));

      expect(rig.platform.events, ['write', 'hr-write']);
      expect(rig.platform.hrDrafts, hasLength(1));
    });

    test('two concurrent calls write once', () async {
      final rig = await _Rig.create();
      await rig.sync.onSessionCompleted(_session('s'));
      await storeSeries(rig, 's', startedAtMs: _at(0).millisecondsSinceEpoch);
      final gate = Completer<void>();
      rig.platform.hrWriteGate = gate;

      final first = rig.sync.onHeartRateAttached(_session('s'));
      for (var i = 0; i < 200 && rig.platform.hrWriteCalls == 0; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      final second = rig.sync.onHeartRateAttached(_session('s'));
      gate.complete();
      await first;
      await second;

      expect(rig.platform.events, ['write', 'hr-write']);
      expect(rig.platform.hrDrafts, hasLength(1));
    });

    test('two calls started back to back write once', () async {
      // Both pass the entry checks before either has begun writing: only the
      // in-flight guard inside the write keeps the second out.
      final rig = await _Rig.create();
      await rig.sync.onSessionCompleted(_session('s'));
      await storeSeries(rig, 's', startedAtMs: _at(0).millisecondsSinceEpoch);
      final gate = Completer<void>();
      rig.platform.hrWriteGate = gate;

      final first = rig.sync.onHeartRateAttached(_session('s'));
      final second = rig.sync.onHeartRateAttached(_session('s'));
      for (var i = 0; i < 200 && rig.platform.hrWriteCalls == 0; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      for (var i = 0; i < 20; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      gate.complete();
      await first;
      await second;

      expect(rig.platform.hrDrafts, hasLength(1));
      expect(rig.platform.hrWriteCalls, 1);
    });

    test('a session deleted while its series is being written leaves no '
        'partial line', () async {
      final rig = await _Rig.create();
      await rig.sync.onSessionCompleted(_session('s'));
      await storeSeries(rig, 's', startedAtMs: _at(0).millisecondsSinceEpoch);
      final gate = Completer<void>();
      rig.platform.hrWriteGate = gate;

      final writing = rig.sync.onHeartRateAttached(_session('s'));
      for (var i = 0; i < 200 && rig.platform.hrWriteCalls == 0; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      await rig.sync.onSessionDeleted(_session('s'));
      final deletesBeforeTheWriteEnds = rig.platform.hrDeletes.length;
      gate.complete();
      await writing;

      expect(
        rig.platform.hrDeletes.length,
        deletesBeforeTheWriteEnds + 1,
        reason: 'the write removes what it wrote once it ends',
      );
    });

    test('a ledgered session writes nothing once the toggle is off', () async {
      final rig = await _Rig.create();
      await rig.sync.onSessionCompleted(_session('s'));
      await storeSeries(rig, 's', startedAtMs: _at(0).millisecondsSinceEpoch);
      rig.writeEnabled = false;

      await rig.sync.onHeartRateAttached(_session('s'));

      expect(rig.platform.hrDrafts, isEmpty);
      expect(
        await rig.repo.getSessionHeartRate('s'),
        isNotNull,
        reason: 'the copy stays for a later write',
      );
    });

    test('a session not in the ledger, write disabled and a session with no '
        'end write nothing and do not throw', () async {
      final notLedgered = await _Rig.create();
      await notLedgered.repo.createSession(_session('s'));
      await storeSeries(
        notLedgered,
        's',
        startedAtMs: _at(0).millisecondsSinceEpoch,
      );
      await notLedgered.sync.onHeartRateAttached(_session('s'));
      expect(notLedgered.platform.events, isEmpty);
      expect(notLedgered.platform.hrDrafts, isEmpty);

      final disabled = await _Rig.create();
      disabled.writeEnabled = false;
      await storeSeries(
        disabled,
        's',
        startedAtMs: _at(0).millisecondsSinceEpoch,
      );
      await disabled.sync.onHeartRateAttached(_session('s'));
      expect(disabled.platform.events, isEmpty);
      expect(disabled.platform.hrDrafts, isEmpty);

      final noEnd = await _Rig.create();
      await storeSeries(noEnd, 's', startedAtMs: _at(0).millisecondsSinceEpoch);
      await noEnd.sync.onHeartRateAttached(_sessionNoEnd('s'));
      expect(noEnd.platform.events, isEmpty);
      expect(noEnd.platform.hrDrafts, isEmpty);
    });

    test('a non-sink platform does not throw', () async {
      final repo = MockWorkoutRepository();
      await repo.initialize();
      final platform = _PlainPlatform();
      final sync = HealthSyncService(
        platform: platform,
        repository: repo,
        isWriteEnabled: () => true,
        isReadEnabled: () => false,
      );
      await sync.onSessionCompleted(_session('s'));
      await repo.putSessionHeartRate(
        SessionHeartRate(
          sessionId: 's',
          startedAtMs: _at(0).millisecondsSinceEpoch,
          points: const [
            SessionHeartRatePoint(tMs: 5000, bpm: 96),
            SessionHeartRatePoint(tMs: 15000, bpm: 118.5),
          ],
          updatedAtMs: 1,
        ),
      );

      await sync.onHeartRateAttached(_session('s'));

      expect(platform.written, hasLength(1));
    });
  });

  group('S-35007 the delete paths', () {
    test(
      'deleting a session deletes the workout and its heart-rate records',
      () async {
        final rig = await _Rig.create();
        await storeSeries(rig, 's', startedAtMs: _at(0).millisecondsSinceEpoch);
        await rig.sync.onSessionCompleted(_session('s'));
        expect(rig.platform.events, ['write', 'hr-write']);

        await rig.sync.onSessionDeleted(_session('s'));

        expect(rig.platform.events, [
          'write',
          'hr-write',
          'delete',
          'hr-delete',
        ]);
        expect(rig.platform.hrDeletes.single.$1, _at(0));
        expect(rig.platform.hrDeletes.single.$2, _at(60));
      },
    );

    test(
      'deleting a session the ledger does not name still deletes both',
      () async {
        final notLedgered = await _Rig.create();
        await notLedgered.repo.createSession(_session('s'));

        await notLedgered.sync.onSessionDeleted(_session('s'));

        expect(notLedgered.platform.events, ['delete', 'hr-delete']);
        expect(notLedgered.platform.hrDeletes.single.$1, _at(0));
        expect(notLedgered.platform.hrDeletes.single.$2, _at(60));
      },
    );

    test(
      'a session without an end and a disabled toggle delete neither',
      () async {
        final noEnd = await _Rig.create();
        await noEnd.sync.onSessionDeleted(_sessionNoEnd('s'));
        expect(noEnd.platform.events, isEmpty);

        final disabled = await _Rig.create();
        disabled.writeEnabled = false;
        await disabled.sync.onSessionDeleted(_session('s'));
        expect(disabled.platform.events, isEmpty);
      },
    );

    test('a refusing or throwing heart-rate delete does not throw out of the '
        'delete', () async {
      final refused = await _Rig.create();
      refused.platform.hrDeleteAnswer = false;
      await refused.sync.onSessionDeleted(_session('s'));
      expect(refused.platform.events, ['delete', 'hr-delete']);
      expect(refused.platform.hrDeletes, isEmpty);

      final throwing = await _Rig.create();
      throwing.platform.hrDeleteError = StateError('boom');
      await throwing.sync.onSessionDeleted(_session('s'));
      expect(throwing.platform.events, ['delete', 'hr-delete']);
    });

    test('a rewrite does not write the series again', () async {
      final rig = await _Rig.create();
      await storeSeries(rig, 's', startedAtMs: _at(0).millisecondsSinceEpoch);
      await rig.sync.onSessionCompleted(_session('s'));
      expect(rig.platform.events, ['write', 'hr-write']);

      await rig.sync.rewriteWorkout(
        _session('s', endMinute: 90),
        previousEndedAtMs: _at(60).millisecondsSinceEpoch,
      );
      expect(rig.platform.events.sublist(2), ['delete', 'write']);
      expect(rig.platform.hrDrafts, hasLength(1));

      await rig.repo.putSessionEnergy(
        SessionEnergy(
          sessionId: 's',
          activeKcal: 412.0,
          source: SessionEnergy.sourceMeasured,
          updatedAtMs: 1,
        ),
      );
      await rig.sync.onEnergyAttached(_session('s', endMinute: 90));

      expect(rig.platform.events.sublist(2), [
        'delete',
        'write',
        'delete',
        'write',
      ]);
      expect(rig.platform.hrDrafts, hasLength(1));
    });
  });
}
