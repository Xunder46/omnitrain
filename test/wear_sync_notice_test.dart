// The wrist's "N entries waiting for your phone" line (plan 322, D-32207): the
// Dart port of the Apple `WatchSyncNoticeTests.swift` (S-7701..S-7708), under
// S-32207 names, plus the shell's one-shot deadline and the engine getter.
//
// Plan: `docs/plans/2026-11-24-322-wear-start-connection-feedback-plan/
// 2026-11-24-322-wear-start-connection-feedback-plan.md`
//
// Plain `test()` throughout; the fixture clock is moved by hand (no
// real-clock thresholds, never a real `Future.delayed`). Records are built
// through the engine (`InMemoryWatchSessionStore`, a moving `_Clock`; a logged
// set also opens a rest, so a `rest` record appears), as
// `test/wear_alert_timing_log_state_test.dart` does; the harness is copied
// from there, not imported from it.

import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/watch/logging/watch_logging_state.dart';
import 'package:omnitrain/watch/session/in_memory_watch_session_store.dart';
import 'package:omnitrain/watch/session/watch_records.dart';
import 'package:omnitrain/watch/session/watch_session_engine.dart';
import 'package:omnitrain/watch/start/watch_phone_status.dart';
import 'package:omnitrain/watch/start/watch_sync_notice.dart';

/// Deterministic clock. The engine reads time only through an injected clock,
/// so nothing here waits on `DateTime.now()`.
class _Clock {
  _Clock(this.now);

  DateTime now;

  DateTime call() => now;

  void advance(Duration delta) => now = now.add(delta);
}

Map<String, Object?> _slot(String id, String name, List<String> capabilities) =>
    {
      'sessionExerciseId': id,
      'exerciseId': 'ex-$id',
      'name': name,
      'capabilities': capabilities,
    };

void main() {
  late _Clock clock;
  late WatchSessionEngine engine;

  setUp(() {
    clock = _Clock(DateTime.utc(2026, 11, 24, 9, 37));
  });

  Future<WatchLoggingState> startSession() async {
    engine = WatchSessionEngine(InMemoryWatchSessionStore(), clock: clock.call);
    await engine.createSession(
      modality: 'resistance_lifting',
      exercises: [
        _slot('sx-press', 'Overhead Press', ['reps', 'sets', 'load']),
      ],
    );
    return WatchLoggingState(engine: engine, clock: clock.call);
  }

  /// The rest record the second log stored (the window the first log opened).
  WatchObservationRecord restRecord() => engine.observations.singleWhere(
    (observation) => observation.kind == WatchObservationKind.rest,
  );

  group('S-32207 deriveSyncNotice', () {
    test(
      'S-32207 nothing pending says nothing for every reachability',
      () async {
        await startSession();
        final pending = engine.unconfirmedObservations;
        expect(pending, isEmpty);

        for (final reachability in WatchPhoneReachability.values) {
          expect(
            deriveSyncNotice(
              pending: pending,
              reachability: reachability,
              now: clock.now,
            ),
            isNull,
            reason: 'S-32207 nothing waiting says nothing ($reachability)',
          );
        }
      },
    );

    test(
      'S-32207 an unreachable phone is told at once, with the count',
      () async {
        final surface = await startSession();
        final first = await surface.log();
        expect(first.entryId, isNotEmpty);
        clock.advance(const Duration(seconds: 5));

        expect(
          deriveSyncNotice(
            pending: engine.unconfirmedObservations,
            reachability: WatchPhoneReachability.unreachable,
            now: clock.now,
          ),
          '1 entry waiting for your phone',
          reason: 'S-32207 one entry, seconds old, out of reach',
        );

        clock.advance(const Duration(seconds: 1));
        await surface.log();

        expect(
          deriveSyncNotice(
            pending: engine.unconfirmedObservations,
            reachability: WatchPhoneReachability.unreachable,
            now: clock.now,
          ),
          '2 entries waiting for your phone',
          reason:
              'S-32207 two entries, seconds old, out of reach; the rest '
              'window between them is not counted',
        );
      },
    );

    test('S-32207 a reachable phone is doubted only past the grace, and the '
        'count is every pending entry', () async {
      final surface = await startSession();
      await surface.log();
      clock.advance(const Duration(seconds: 30));

      expect(
        deriveSyncNotice(
          pending: engine.unconfirmedObservations,
          reachability: WatchPhoneReachability.reachable,
          now: clock.now,
        ),
        isNull,
        reason: 'S-32207 a young entry on a reachable phone says nothing',
      );

      clock.advance(const Duration(seconds: 90));
      await surface.log();
      clock.advance(const Duration(seconds: 10));

      expect(
        deriveSyncNotice(
          pending: engine.unconfirmedObservations,
          reachability: WatchPhoneReachability.reachable,
          now: clock.now,
        ),
        '2 entries waiting for your phone',
        reason:
            'S-32207 the count is all pending, not only the old one: the '
            'older set is 130 s old, the newer 10 s',
      );
    });

    test(
      'S-32207 an unknown phone gets the same grace as a reachable one',
      () async {
        final surface = await startSession();
        await surface.log();
        clock.advance(const Duration(seconds: 10));

        expect(
          deriveSyncNotice(
            pending: engine.unconfirmedObservations,
            reachability: WatchPhoneReachability.unknown,
            now: clock.now,
          ),
          isNull,
          reason: 'S-32207 a young entry on a not-yet-known phone says nothing',
        );

        clock.advance(const Duration(seconds: 190));

        expect(
          deriveSyncNotice(
            pending: engine.unconfirmedObservations,
            reachability: WatchPhoneReachability.unknown,
            now: clock.now,
          ),
          '1 entry waiting for your phone',
          reason: 'S-32207 an old entry on a not-yet-known phone is named',
        );
      },
    );

    test(
      'S-32207 the exact grace boundary shows, a second short of it does not',
      () async {
        final surface = await startSession();
        final set1 = await surface.log();

        clock.advance(const Duration(seconds: 89));
        expect(
          deriveSyncNotice(
            pending: engine.unconfirmedObservations,
            reachability: WatchPhoneReachability.reachable,
            now: clock.now,
          ),
          isNull,
          reason: 'S-32207 a second short of the grace does not show',
        );

        clock.advance(const Duration(seconds: 1));
        expect(
          deriveSyncNotice(
            pending: engine.unconfirmedObservations,
            reachability: WatchPhoneReachability.reachable,
            now: clock.now,
          ),
          '1 entry waiting for your phone',
          reason: 'S-32207 exactly the grace shows',
        );
        expect(
          set1.recordedAt.difference(clock.now).abs(),
          WatchSyncNoticeCopy.grace,
        );
      },
    );
  });

  group('S-32207 rest windows are neither counted nor aged', () {
    test(
      'S-32207 a pending list holding only a rest window says nothing',
      () async {
        final surface = await startSession();
        await surface.log();
        clock.advance(const Duration(seconds: 30));
        await surface.log();
        final rest = restRecord();

        expect(
          deriveSyncNotice(
            pending: [rest],
            reachability: WatchPhoneReachability.unreachable,
            now: clock.now,
          ),
          isNull,
          reason:
              'S-32207 a rest window alone is never counted, even out of '
              'reach',
        );

        clock.advance(const Duration(seconds: 200));
        expect(
          deriveSyncNotice(
            pending: [rest],
            reachability: WatchPhoneReachability.reachable,
            now: clock.now,
          ),
          isNull,
          reason: 'S-32207 an old rest window alone does not age the notice',
        );
      },
    );

    test('S-32207 a rest window beside one set is not counted among the '
        'waiting entries', () async {
      final surface = await startSession();
      final set1 = await surface.log();
      clock.advance(const Duration(seconds: 30));
      await surface.log();
      final rest = restRecord();

      expect(
        deriveSyncNotice(
          pending: [rest, set1],
          reachability: WatchPhoneReachability.unreachable,
          now: clock.now,
        ),
        '1 entry waiting for your phone',
        reason: 'S-32207 the rest window is not counted',
      );

      clock.advance(const Duration(seconds: 10));
      expect(
        deriveSyncNotice(
          pending: [rest, set1],
          reachability: WatchPhoneReachability.reachable,
          now: clock.now,
        ),
        isNull,
        reason:
            'S-32207 and an old rest window alone must not age the notice '
            'for a young set',
      );
    });
  });

  group('S-32207 syncNoticeDeadline', () {
    test(
      'S-32207 nothing pending, or an unreachable phone, sets no deadline',
      () async {
        await startSession();

        expect(
          syncNoticeDeadline(
            pending: engine.unconfirmedObservations,
            reachability: WatchPhoneReachability.reachable,
          ),
          isNull,
          reason: 'S-32207 nothing waiting, no deadline',
        );

        final surface = await startSession();
        await surface.log();
        expect(
          syncNoticeDeadline(
            pending: engine.unconfirmedObservations,
            reachability: WatchPhoneReachability.unreachable,
          ),
          isNull,
          reason: 'S-32207 out of reach the line shows at once, no deadline',
        );
      },
    );

    test(
      'S-32207 the deadline is the oldest recordedAt plus the grace',
      () async {
        final surface = await startSession();
        final set1 = await surface.log();

        expect(
          syncNoticeDeadline(
            pending: engine.unconfirmedObservations,
            reachability: WatchPhoneReachability.reachable,
          ),
          set1.recordedAt.add(WatchSyncNoticeCopy.grace),
        );
      },
    );

    test(
      'S-32207 the oldest of two sets 30 s apart decides, in either order',
      () async {
        final surface = await startSession();
        final set1 = await surface.log();
        clock.advance(const Duration(seconds: 30));
        final set2 = await surface.log();
        expect(set2.recordedAt.isAfter(set1.recordedAt), isTrue);

        expect(
          syncNoticeDeadline(
            pending: [set1, set2],
            reachability: WatchPhoneReachability.reachable,
          ),
          set1.recordedAt.add(WatchSyncNoticeCopy.grace),
          reason: 'the first set is the oldest: its grace ends first',
        );
        expect(
          syncNoticeDeadline(
            pending: [set2, set1],
            reachability: WatchPhoneReachability.reachable,
          ),
          set1.recordedAt.add(WatchSyncNoticeCopy.grace),
          reason: 'the order in the pending list does not matter',
        );
      },
    );

    test(
      'S-32207 a rest window older than the set does not move the deadline',
      () async {
        final surface = await startSession();
        await surface.log();
        clock.advance(const Duration(seconds: 120));
        await surface.log();
        clock.advance(const Duration(seconds: 120));
        await surface.log();

        // The rest window the second log stored (it ended the first log's rest,
        // so its recordedAt is 120 s older than the third set's).
        final rest = engine.observations.firstWhere(
          (observation) => observation.kind == WatchObservationKind.rest,
        );
        final set3 = engine.observations.last;
        expect(rest.recordedAt.isBefore(set3.recordedAt), isTrue);

        final deadline = syncNoticeDeadline(
          pending: [rest, set3],
          reachability: WatchPhoneReachability.reachable,
        );
        expect(deadline, set3.recordedAt.add(WatchSyncNoticeCopy.grace));

        expect(
          deriveSyncNotice(
            pending: [rest, set3],
            reachability: WatchPhoneReachability.reachable,
            now: set3.recordedAt.add(const Duration(seconds: 89)),
          ),
          isNull,
          reason:
              'S-32207 the rest window ages nothing: 89 s past the set is '
              'still silent',
        );
        expect(
          deriveSyncNotice(
            pending: [rest, set3],
            reachability: WatchPhoneReachability.reachable,
            now: set3.recordedAt.add(const Duration(seconds: 90)),
          ),
          '1 entry waiting for your phone',
        );
      },
    );
  });

  group('S-32207 the engine counts the unconfirmed', () {
    test(
      'S-32207 a logged set and its rest wait, a receipt removes the set',
      () async {
        final surface = await startSession();
        final first = await surface.log();
        clock.advance(const Duration(seconds: 30));
        await surface.log();

        final waiting = engine.unconfirmedObservations;
        expect(waiting, hasLength(3));
        expect(
          [for (final row in waiting) row.kind],
          [
            WatchObservationKind.set,
            WatchObservationKind.rest,
            WatchObservationKind.set,
          ],
          reason:
              'S-32207 the second log stored its set and the rest window '
              'that the first log opened',
        );

        final confirmed = await engine.confirmObservations([first.entryId]);
        expect(confirmed, [first.recordId]);
        final after = engine.unconfirmedObservations;
        expect(after, hasLength(2));
        expect(
          after.map((row) => row.entryId),
          isNot(contains(first.entryId)),
          reason: 'S-32207 the receipt removes its entry from the count',
        );
        expect(after.map((row) => row.kind), [
          WatchObservationKind.rest,
          WatchObservationKind.set,
        ]);
      },
    );

    test('S-32207 a just-finished workout counts its own end as an entry until '
        'the phone receipts it', () async {
      final surface = await startSession();
      await surface.log();
      await engine.finishSession();

      final waiting = engine.unconfirmedObservations;
      expect(
        waiting.map((row) => row.kind),
        contains(WatchObservationKind.sessionEnd),
        reason: 'S-32207 the end of the workout is an observation like a set',
      );
      final logged = waiting
          .where((row) => row.kind != WatchObservationKind.rest)
          .length;
      expect(logged, 2, reason: 'one set and the workout end');

      expect(
        deriveSyncNotice(
          pending: waiting,
          reachability: WatchPhoneReachability.unreachable,
          now: clock.now,
        ),
        '2 entries waiting for your phone',
        reason: 'S-32207 Apple parity: the end counts, rest windows do not',
      );
    });

    test('S-32207 rows of a second session are included too', () async {
      final surface = await startSession();
      await surface.log();
      clock.advance(const Duration(seconds: 30));
      await surface.log();
      final firstSessionId = engine.session!.sessionId;

      await engine.finishSession();
      await engine.createSession(
        modality: 'resistance_lifting',
        exercises: [
          _slot('sx-row', 'Seated Row', ['reps', 'sets', 'load']),
        ],
      );
      final second = WatchLoggingState(engine: engine, clock: clock.call);
      await second.log();

      final waiting = engine.unconfirmedObservations;
      expect(
        waiting.map((row) => row.sessionId).toSet(),
        containsAll([firstSessionId, engine.session!.sessionId]),
        reason: "S-32207 the getter is every session's, not the live one's",
      );
      expect(
        waiting.any((row) => row.sessionId == engine.session!.sessionId),
        isTrue,
      );
    });
  });
}
