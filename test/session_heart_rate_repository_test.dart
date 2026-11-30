// Plan 349, Phase P2 — the heart-rate series a wrist run sends with its
// session (S-34901, S-34902, S-34906 part).
//
// S-34901: `SessionHeartRate` refuses what the contract refuses and
// round-trips through `toMap`/`fromMap` unchanged. S-34902: one row per
// session, in the Hive `session_heart_rates` box and in Mock's in-memory
// twin, written and read back value for value; the second identical put writes
// nothing; a session delete, the series delete and a full wipe remove the row.
// S-34906: a backup carries the collection, a restore returns the row, and a
// snapshot without the collection empties the box.
//
// Plan: `docs/plans/2026-11-29-349-wear-heart-rate-series-store-plan/`.
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/data/models/backup_snapshot.dart';
import 'package:omnitrain/data/models/models.dart';
import 'package:omnitrain/data/repositories/hive_workout_repository.dart';
import 'package:omnitrain/data/repositories/mock_workout_repository.dart';
import 'package:omnitrain/data/repositories/workout_repository.dart';

import 'helpers/repository_harness.dart';

/// The fixture points: four readings ten seconds apart.
const List<SessionHeartRatePoint> _fixturePoints = [
  SessionHeartRatePoint(tMs: 5000, bpm: 96),
  SessionHeartRatePoint(tMs: 15000, bpm: 118.5),
  SessionHeartRatePoint(tMs: 25000, bpm: 131),
  SessionHeartRatePoint(tMs: 35000, bpm: 127.5),
];

/// The instant the fixture series starts at, read once: `fixtureStart` is a
/// `DateTime.now()`-based getter, and an assertion read in a later millisecond
/// would not match the series' stored start.
final int _start = fixtureStart;

/// A series for [sessionId]: it starts at the fixture start, was last updated
/// a second later, and carries [_fixturePoints] unless [points] says otherwise.
SessionHeartRate _series(
  String sessionId, {
  int? startedAtMs,
  int? updatedAtMs,
  List<SessionHeartRatePoint> points = _fixturePoints,
}) => SessionHeartRate(
  sessionId: sessionId,
  startedAtMs: startedAtMs ?? _start,
  updatedAtMs: updatedAtMs ?? _start + 1000,
  points: points,
);

void main() {
  // Plan 349, D-34901: the model's invariants are the contract's invariants.
  group('S-34901 SessionHeartRate refuses what the contract refuses', () {
    test('the fixture series is accepted', () {
      final series = _series('s-hr');
      expect(series.sessionId, 's-hr');
      expect(series.startedAtMs, _start);
      expect(series.updatedAtMs, _start + 1000);
      expect(series.points, hasLength(4));
    });

    test('an empty session id and negative instants are refused', () {
      expect(() => _series(''), throwsArgumentError);
      expect(() => _series('s-hr', startedAtMs: -1), throwsArgumentError);
      expect(() => _series('s-hr', updatedAtMs: -1), throwsArgumentError);
    });

    test('fewer than two and more than 360 points are refused', () {
      expect(
        () => _series(
          's-hr',
          points: const [SessionHeartRatePoint(tMs: 0, bpm: 96)],
        ),
        throwsArgumentError,
      );
      expect(
        () => _series(
          's-hr',
          points: [
            for (var i = 0; i < 361; i++)
              SessionHeartRatePoint(tMs: i * 1000, bpm: 96),
          ],
        ),
        throwsArgumentError,
      );
    });

    test('point times start at zero and never decrease', () {
      expect(
        () => _series(
          's-hr',
          points: const [
            SessionHeartRatePoint(tMs: -1, bpm: 96),
            SessionHeartRatePoint(tMs: 0, bpm: 96),
          ],
        ),
        throwsArgumentError,
      );
      expect(
        () => _series(
          's-hr',
          points: const [
            SessionHeartRatePoint(tMs: 2000, bpm: 96),
            SessionHeartRatePoint(tMs: 1000, bpm: 96),
          ],
        ),
        throwsArgumentError,
      );
    });

    test('equal point times are accepted', () {
      expect(
        _series(
          's-hr',
          points: const [
            SessionHeartRatePoint(tMs: 5000, bpm: 96),
            SessionHeartRatePoint(tMs: 5000, bpm: 97),
          ],
        ).points,
        hasLength(2),
      );
    });

    test('beats per minute outside 1..300 or non-finite are refused', () {
      for (final bad in const <double>[0, 301, double.nan, double.infinity]) {
        expect(
          () => _series(
            's-hr',
            points: [
              SessionHeartRatePoint(tMs: 0, bpm: bad),
              const SessionHeartRatePoint(tMs: 1000, bpm: 96),
            ],
          ),
          throwsArgumentError,
          reason: 'D-34901: $bad BPM is outside the contract',
        );
      }
    });

    test('one and 300 BPM, two points and 360 points are accepted', () {
      expect(
        _series(
          's-hr',
          points: const [
            SessionHeartRatePoint(tMs: 0, bpm: 1),
            SessionHeartRatePoint(tMs: 1000, bpm: 300),
          ],
        ).points,
        hasLength(2),
      );
      expect(
        _series(
          's-hr',
          points: [
            for (var i = 0; i < 360; i++)
              SessionHeartRatePoint(tMs: i * 1000, bpm: 96),
          ],
        ).points,
        hasLength(360),
      );
      expect(
        _series(
          's-hr',
          points: const [
            SessionHeartRatePoint(tMs: 0, bpm: 1),
            SessionHeartRatePoint(tMs: 1000, bpm: 300),
          ],
        ).points[1].bpm,
        300,
      );
    });

    test('toMap and fromMap round-trip the series, its points and its '
        'absolute times', () {
      final series = _series('s-hr');
      final map = series.toMap();
      final restored = SessionHeartRate.fromMap(map);

      expect(restored.hasSameSeries(series), isTrue);
      expect(restored.updatedAtMs, series.updatedAtMs);
      expect(restored.absoluteMs(1), _start + 15000);
      expect(restored.points[1].bpm, equals(118.5));
      expect(map['points'], [
        [5000, 96.0],
        [15000, 118.5],
        [25000, 131.0],
        [35000, 127.5],
      ]);
      expect(
        (map['points'] as List).every(
          (point) => point is List && point.length == 2,
        ),
        isTrue,
        reason: 'D-34901: the stored point is a [tMs, bpm] pair',
      );
    });
  });

  for (final factory in harnessFactories) {
    final harness = factory();

    group('Session heart rate — ${harness.name}', () {
      late WorkoutRepository repo;

      setUp(() async {
        repo = await harness.open();
      });

      tearDown(() async {
        await harness.close();
      });

      test(
        'S-34902 putSessionHeartRate stores a series and getSessionHeartRate '
        'reads it back unrounded',
        () async {
          await seedSession(repo, sessionId: 's-hr');
          final series = _series('s-hr');

          expect(await repo.putSessionHeartRate(series), isTrue);

          final stored = await repo.getSessionHeartRate('s-hr');
          expect(stored, isNotNull);
          expect(stored!.hasSameSeries(series), isTrue);
          expect(stored.updatedAtMs, _start + 1000);
          expect(stored.points, hasLength(4));
          expect(stored.points[1].bpm, equals(118.5));
          expect(stored.points[3].bpm, equals(127.5));
        },
      );

      test(
        'S-34902 an identical put answers false and leaves updatedAtMs as it '
        'was',
        () async {
          await seedSession(repo, sessionId: 's-hr');
          await repo.putSessionHeartRate(_series('s-hr'));

          expect(
            await repo.putSessionHeartRate(
              _series('s-hr', updatedAtMs: _start + 9000),
            ),
            isFalse,
          );

          final stored = await repo.getSessionHeartRate('s-hr');
          expect(
            stored!.updatedAtMs,
            _start + 1000,
            reason: 'S-34902: a no-op put writes nothing',
          );
        },
      );

      test(
        'S-34902 a different series answers true and replaces the row',
        () async {
          await seedSession(repo, sessionId: 's-hr');
          await repo.putSessionHeartRate(_series('s-hr'));

          expect(
            await repo.putSessionHeartRate(
              _series(
                's-hr',
                points: const [
                  SessionHeartRatePoint(tMs: 5000, bpm: 96),
                  SessionHeartRatePoint(tMs: 15000, bpm: 119),
                  SessionHeartRatePoint(tMs: 25000, bpm: 131),
                  SessionHeartRatePoint(tMs: 35000, bpm: 127.5),
                ],
              ),
            ),
            isTrue,
          );

          final stored = await repo.getSessionHeartRate('s-hr');
          expect(stored!.points[1].bpm, equals(119.0));
        },
      );

      test('S-34902 a different start answers true', () async {
        await seedSession(repo, sessionId: 's-hr');
        await repo.putSessionHeartRate(_series('s-hr'));

        expect(
          await repo.putSessionHeartRate(
            _series('s-hr', startedAtMs: _start + 1),
          ),
          isTrue,
        );

        final stored = await repo.getSessionHeartRate('s-hr');
        expect(stored!.startedAtMs, _start + 1);
      });

      test(
        'S-34902 getSessionHeartRate of an unknown session is null',
        () async {
          await seedSession(repo, sessionId: 's-hr');

          expect(await repo.getSessionHeartRate('s-no-hr'), isNull);
        },
      );

      test('S-34902 two sessions keep their own series', () async {
        await seedSession(repo, sessionId: 's-a');
        await seedSession(repo, sessionId: 's-b');
        await repo.putSessionHeartRate(_series('s-a'));
        await repo.putSessionHeartRate(_series('s-b'));

        expect((await repo.getSessionHeartRate('s-a'))!.sessionId, 's-a');
        expect((await repo.getSessionHeartRate('s-b'))!.sessionId, 's-b');

        await repo.putSessionHeartRate(
          _series(
            's-a',
            points: const [
              SessionHeartRatePoint(tMs: 5000, bpm: 100),
              SessionHeartRatePoint(tMs: 15000, bpm: 101),
            ],
          ),
        );

        expect(
          (await repo.getSessionHeartRate('s-a'))!.points[0].bpm,
          equals(100.0),
        );
        expect(
          (await repo.getSessionHeartRate(
            's-b',
          ))!.hasSameSeries(_series('s-b')),
          isTrue,
          reason: 'S-34902: replacing one session leaves the other alone',
        );
      });

      test(
        'S-34902 deleteSession removes only that session\'s series',
        () async {
          await seedSession(repo, sessionId: 's-hr');
          await seedSession(repo, sessionId: 's-other');
          await repo.putSessionHeartRate(_series('s-hr'));
          await repo.putSessionHeartRate(_series('s-other'));

          await repo.deleteSession('s-hr');

          expect(
            await repo.getSessionHeartRate('s-hr'),
            isNull,
            reason: 'D-34902: no series row outlives its session',
          );
          expect(
            await repo.getSessionHeartRate('s-other'),
            isNotNull,
            reason: 'only the deleted session\'s row goes',
          );
        },
      );

      test('S-34902 deleteSessionHeartRate removes the row, is a no-op when '
          'absent and leaves another session alone', () async {
        await seedSession(repo, sessionId: 's-a');
        await seedSession(repo, sessionId: 's-b');
        await repo.putSessionHeartRate(_series('s-a'));
        await repo.putSessionHeartRate(_series('s-b'));

        await expectLater(
          repo.deleteSessionHeartRate('s-a'),
          completes,
          reason: 'D-34903: the stored copy is removed',
        );
        expect(await repo.getSessionHeartRate('s-a'), isNull);

        final kept = await repo.getSessionHeartRate('s-b');
        expect(kept, isNotNull, reason: 'D-34903: no other session is touched');
        expect(kept!.hasSameSeries(_series('s-b')), isTrue);

        await expectLater(
          repo.deleteSessionHeartRate('s-a'),
          completes,
          reason: 'D-34903: deleting an absent row is a no-op',
        );
        await expectLater(
          repo.deleteSessionHeartRate('s-unknown'),
          completes,
          reason: 'D-34903: an unknown session id is a no-op',
        );
      });

      test(
        'S-34902 a full wipe of the repository removes the series',
        () async {
          await seedSession(repo, sessionId: 's-wipe');
          await repo.putSessionHeartRate(_series('s-wipe'));
          expect(await repo.getSessionHeartRate('s-wipe'), isNotNull);

          final target = repo;
          if (target is MockWorkoutRepository) {
            target.clear();
          } else if (target is HiveWorkoutRepository) {
            await target.clear();
          } else {
            fail('unknown repository ${target.runtimeType}');
          }

          expect(await repo.getSessionHeartRate('s-wipe'), isNull);
        },
      );

      test('S-34906 the export carries the series and a restore into a second '
          'repository returns it', () async {
        await seedSession(repo, sessionId: 's-hr');
        final series = _series('s-hr');
        await repo.putSessionHeartRate(series);

        final snapshot = await repo.exportSnapshot();
        expect(
          snapshot.collections['session_heart_rates'],
          isNotNull,
          reason: 'D-34902: the backup carries the session_heart_rates box',
        );
        expect(
          snapshot.collections['session_heart_rates']!.containsKey('s-hr'),
          isTrue,
        );
        await harness.close();

        final h2 = factory();
        try {
          final restored = await h2.open();
          await restored.importSnapshot(snapshot);

          final readBack = await restored.getSessionHeartRate('s-hr');
          expect(readBack, isNotNull);
          expect(readBack!.hasSameSeries(series), isTrue);
          expect(readBack.points[1].bpm, equals(118.5));
        } finally {
          await h2.close();
        }
      });

      test('S-34906 a snapshot without the collection empties the box and one '
          'that carries it keeps the series', () async {
        await seedSession(repo, sessionId: 's-hr');
        final series = _series('s-hr');
        await repo.putSessionHeartRate(series);
        final snapshot = await repo.exportSnapshot();

        final without = BackupSnapshot(
          collections: <String, Map<String, Object?>>{
            for (final entry in snapshot.collections.entries)
              if (entry.key != 'session_heart_rates') entry.key: entry.value,
          },
          lists: snapshot.lists,
          meta: snapshot.meta,
          dataVersion: snapshot.dataVersion,
          catalogVersion: snapshot.catalogVersion,
        );

        await repo.importSnapshot(without);

        expect(
          await repo.getSessionHeartRate('s-hr'),
          isNull,
          reason:
              'D-34902: the restore replaced the sessions, so their series '
              'go with them',
        );

        await repo.putSessionHeartRate(series);
        await repo.importSnapshot(snapshot);

        final kept = await repo.getSessionHeartRate('s-hr');
        expect(
          kept,
          isNotNull,
          reason: 'D-34902: a snapshot that carries the collection restores it',
        );
        expect(kept!.hasSameSeries(series), isTrue);
      });
    });
  }
}
