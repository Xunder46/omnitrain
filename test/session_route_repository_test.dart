// Plan 328, Phase P2 — the GPS route a wrist run sends with its session
// (D-32801..D-32803, S-32801, S-32802, S-32806 part).
//
// S-32801: `SessionRoute` refuses what the contract refuses and round-trips
// through `toMap`/`fromMap` unchanged. S-32802: one row per session, in the
// Hive `session_routes` box and in Mock's in-memory twin, written and read
// back value for value; the second identical put writes nothing; a session
// delete and a full wipe remove the row. S-32806: a backup carries the
// collection, a restore returns the row, and a snapshot without the collection
// empties the box.
//
// Plan: `docs/plans/2026-11-26-328-wear-route-store-plan/`.
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:omnitrain/data/models/backup_snapshot.dart';
import 'package:omnitrain/data/models/models.dart';
import 'package:omnitrain/data/repositories/hive_workout_repository.dart';
import 'package:omnitrain/data/repositories/mock_workout_repository.dart';
import 'package:omnitrain/data/repositories/workout_repository.dart';

import 'helpers/repository_harness.dart';

/// The fixture points: three fixes a second apart, walking north-east.
const List<SessionRoutePoint> _fixturePoints = [
  SessionRoutePoint(tMs: 5000, lat: 51.5, lon: -0.1),
  SessionRoutePoint(tMs: 15000, lat: 51.50018, lon: -0.1),
  SessionRoutePoint(tMs: 25000, lat: 51.50036, lon: -0.09965),
];

/// The instant the fixture routes start at, read once: `fixtureStart` is a
/// `DateTime.now()`-based getter, and an assertion read in a later millisecond
/// would not match the route's stored start.
final int _start = fixtureStart;

/// A route for [sessionId]: it starts at the fixture start, was last updated a
/// second later, and carries [_fixturePoints] unless [points] says otherwise.
SessionRoute _route(
  String sessionId, {
  int? startedAtMs,
  int? updatedAtMs,
  List<SessionRoutePoint> points = _fixturePoints,
}) => SessionRoute(
  sessionId: sessionId,
  startedAtMs: startedAtMs ?? _start,
  updatedAtMs: updatedAtMs ?? _start + 1000,
  points: points,
);

void main() {
  // Plan 328, D-32801: the model's invariants are the contract's invariants.
  group('S-32801 SessionRoute refuses what the contract refuses', () {
    test('the fixture route is accepted', () {
      final route = _route('s-route');
      expect(route.sessionId, 's-route');
      expect(route.startedAtMs, _start);
      expect(route.updatedAtMs, _start + 1000);
      expect(route.points, hasLength(3));
    });

    test('an empty session id and negative instants are refused', () {
      expect(() => _route(''), throwsArgumentError);
      expect(() => _route('s-route', startedAtMs: -1), throwsArgumentError);
      expect(() => _route('s-route', updatedAtMs: -1), throwsArgumentError);
    });

    test('fewer than two and more than a thousand points are refused', () {
      expect(
        () => _route(
          's-route',
          points: const [SessionRoutePoint(tMs: 0, lat: 51.5, lon: -0.1)],
        ),
        throwsArgumentError,
      );
      expect(
        () => _route(
          's-route',
          points: [
            for (var i = 0; i < 1001; i++)
              SessionRoutePoint(tMs: i * 1000, lat: 51.5, lon: -0.1),
          ],
        ),
        throwsArgumentError,
      );
    });

    test('point times start at zero and strictly increase', () {
      expect(
        () => _route(
          's-route',
          points: const [
            SessionRoutePoint(tMs: -1, lat: 51.5, lon: -0.1),
            SessionRoutePoint(tMs: 0, lat: 51.5, lon: -0.1),
          ],
        ),
        throwsArgumentError,
      );
      expect(
        () => _route(
          's-route',
          points: const [
            SessionRoutePoint(tMs: 1000, lat: 51.5, lon: -0.1),
            SessionRoutePoint(tMs: 1000, lat: 51.5, lon: -0.1),
          ],
        ),
        throwsArgumentError,
      );
      expect(
        () => _route(
          's-route',
          points: const [
            SessionRoutePoint(tMs: 2000, lat: 51.5, lon: -0.1),
            SessionRoutePoint(tMs: 1000, lat: 51.5, lon: -0.1),
          ],
        ),
        throwsArgumentError,
      );
    });

    test('coordinates outside the earth and non-finite ones are refused', () {
      for (final bad in const [
        SessionRoutePoint(tMs: 0, lat: 91, lon: -0.1),
        SessionRoutePoint(tMs: 0, lat: -91, lon: -0.1),
        SessionRoutePoint(tMs: 0, lat: double.nan, lon: -0.1),
        SessionRoutePoint(tMs: 0, lat: 51.5, lon: 181),
        SessionRoutePoint(tMs: 0, lat: 51.5, lon: double.infinity),
      ]) {
        expect(
          () => _route(
            's-route',
            points: [
              bad,
              const SessionRoutePoint(tMs: 1000, lat: 51.5, lon: -0.1),
            ],
          ),
          throwsArgumentError,
          reason: 'D-32801: ${bad.lat}, ${bad.lon} is out of range',
        );
      }
    });

    test('two points and a thousand points are accepted', () {
      expect(
        _route(
          's-route',
          points: const [
            SessionRoutePoint(tMs: 0, lat: 51.5, lon: -0.1),
            SessionRoutePoint(tMs: 1000, lat: 51.5, lon: -0.1),
          ],
        ).points,
        hasLength(2),
      );
      expect(
        _route(
          's-route',
          points: [
            for (var i = 0; i < 1000; i++)
              SessionRoutePoint(tMs: i * 1000, lat: 51.5, lon: -0.1),
          ],
        ).points,
        hasLength(1000),
      );
    });

    test('toMap and fromMap round-trip the route, its points and its '
        'absolute times', () {
      final route = _route('s-route');
      final map = route.toMap();
      final restored = SessionRoute.fromMap(map);

      expect(restored.hasSameRoute(route), isTrue);
      expect(restored.updatedAtMs, route.updatedAtMs);
      expect(restored.absoluteMs(0), _start + 5000);
      expect(restored.absoluteMs(1), _start + 15000);
      expect(restored.absoluteMs(2), _start + 25000);
      expect(map['points'], [
        [5000, 51.5, -0.1],
        [15000, 51.50018, -0.1],
        [25000, 51.50036, -0.09965],
      ]);
    });

    test('the points list is unmodifiable', () {
      final route = _route('s-route');
      expect(
        () => route.points.add(
          const SessionRoutePoint(tMs: 30000, lat: 51.5, lon: -0.1),
        ),
        throwsUnsupportedError,
      );
    });

    test(
      'hasSameRoute compares the session, the start and the points only',
      () {
        final route = _route('s-route');

        expect(
          route.hasSameRoute(_route('s-route', startedAtMs: _start + 1)),
          isFalse,
          reason: 'a different start is a different route',
        );
        expect(
          route.hasSameRoute(
            _route(
              's-route',
              points: const [
                SessionRoutePoint(tMs: 5000, lat: 51.5, lon: -0.1),
                SessionRoutePoint(tMs: 15000, lat: 51.50018, lon: -0.1),
                SessionRoutePoint(tMs: 25000, lat: 51.50036, lon: -0.2),
              ],
            ),
          ),
          isFalse,
          reason: 'a different point is a different route',
        );
        expect(
          route.hasSameRoute(
            _route(
              's-route',
              points: const [
                SessionRoutePoint(tMs: 5000, lat: 51.5, lon: -0.1),
                SessionRoutePoint(tMs: 15000, lat: 51.50018, lon: -0.1),
              ],
            ),
          ),
          isFalse,
          reason: 'a different length is a different route',
        );
        expect(
          route.hasSameRoute(_route('s-other')),
          isFalse,
          reason: 'a different session is a different route',
        );
        expect(
          route.hasSameRoute(_route('s-route', updatedAtMs: _start + 9000)),
          isTrue,
          reason: 'S-32802: updatedAtMs is not part of the route',
        );
      },
    );
  });

  for (final factory in harnessFactories) {
    final harness = factory();

    group('Session route — ${harness.name}', () {
      late WorkoutRepository repo;

      setUp(() async {
        repo = await harness.open();
      });

      tearDown(() async {
        await harness.close();
      });

      test(
        'S-32802 putSessionRoute stores a route and getSessionRoute reads it '
        'back unrounded',
        () async {
          await seedSession(repo, sessionId: 's-route');
          final route = _route('s-route');

          expect(await repo.putSessionRoute(route), isTrue);

          final stored = await repo.getSessionRoute('s-route');
          expect(stored, isNotNull);
          expect(stored!.hasSameRoute(route), isTrue);
          expect(stored.updatedAtMs, _start + 1000);
          expect(stored.points, hasLength(3));
          expect(stored.points[2].lat, equals(51.50036));
          expect(stored.points[2].lon, equals(-0.09965));
        },
      );

      test(
        'S-32802 an identical put answers false and leaves updatedAtMs as it '
        'was',
        () async {
          await seedSession(repo, sessionId: 's-route');
          await repo.putSessionRoute(_route('s-route'));

          expect(
            await repo.putSessionRoute(
              _route('s-route', updatedAtMs: _start + 9000),
            ),
            isFalse,
          );

          final stored = await repo.getSessionRoute('s-route');
          expect(
            stored!.updatedAtMs,
            _start + 1000,
            reason: 'S-32802: a no-op put writes nothing',
          );
        },
      );

      test(
        'S-32802 a different route answers true and replaces the row',
        () async {
          await seedSession(repo, sessionId: 's-route');
          await repo.putSessionRoute(_route('s-route'));

          expect(
            await repo.putSessionRoute(
              _route(
                's-route',
                points: const [
                  SessionRoutePoint(tMs: 5000, lat: 51.5, lon: -0.1),
                  SessionRoutePoint(tMs: 15000, lat: 51.6, lon: -0.1),
                  SessionRoutePoint(tMs: 25000, lat: 51.50036, lon: -0.09965),
                ],
              ),
            ),
            isTrue,
          );

          final stored = await repo.getSessionRoute('s-route');
          expect(stored!.points[1].lat, equals(51.6));
        },
      );

      test('S-32802 getSessionRoute of an unknown session is null', () async {
        await seedSession(repo, sessionId: 's-route');

        expect(await repo.getSessionRoute('s-no-route'), isNull);
      });

      test(
        'S-32802 an unreadable stored row reads as no route and a put '
        'overwrites it',
        () async {
          // Only the Hive arm has a box a hand-edited backup can leave raw.
          if (repo is! HiveWorkoutRepository) return;
          await seedSession(repo, sessionId: 's-corrupt');
          await Hive.box<Map>(
            'session_routes',
          ).put('s-corrupt', {'session_id': 's-corrupt'});

          expect(
            await repo.getSessionRoute('s-corrupt'),
            isNull,
            reason: 'S-32802: an unreadable row is no route',
          );

          expect(
            await repo.putSessionRoute(_route('s-corrupt')),
            isTrue,
            reason: 'S-32802: an unreadable row differs from any route',
          );

          final stored = await repo.getSessionRoute('s-corrupt');
          expect(stored, isNotNull);
          expect(stored!.hasSameRoute(_route('s-corrupt')), isTrue);
        },
      );

      test('S-32802 two sessions keep their own routes', () async {
        await seedSession(repo, sessionId: 's-a');
        await seedSession(repo, sessionId: 's-b');
        await repo.putSessionRoute(_route('s-a'));
        await repo.putSessionRoute(_route('s-b'));

        expect((await repo.getSessionRoute('s-a'))!.sessionId, 's-a');
        expect((await repo.getSessionRoute('s-b'))!.sessionId, 's-b');

        await repo.putSessionRoute(
          _route(
            's-a',
            points: const [
              SessionRoutePoint(tMs: 5000, lat: 52.0, lon: -0.1),
              SessionRoutePoint(tMs: 15000, lat: 52.00018, lon: -0.1),
              SessionRoutePoint(tMs: 25000, lat: 52.00036, lon: -0.09965),
            ],
          ),
        );

        expect(
          (await repo.getSessionRoute('s-a'))!.points[0].lat,
          equals(52.0),
        );
        expect(
          (await repo.getSessionRoute('s-b'))!.hasSameRoute(_route('s-b')),
          isTrue,
          reason: 'S-32802: replacing one session leaves the other alone',
        );
      });

      test(
        'S-32802 deleteSession removes only that session\'s route',
        () async {
          await seedSession(repo, sessionId: 's-route');
          await seedSession(repo, sessionId: 's-other');
          await repo.putSessionRoute(_route('s-route'));
          await repo.putSessionRoute(_route('s-other'));

          await repo.deleteSession('s-route');

          expect(
            await repo.getSessionRoute('s-route'),
            isNull,
            reason: 'D-32802: no route row outlives its session',
          );
          expect(
            await repo.getSessionRoute('s-other'),
            isNotNull,
            reason: 'only the deleted session\'s row goes',
          );
        },
      );

      test(
        'S-32802 deleteSession of a session without a route does not throw',
        () async {
          await seedSession(repo, sessionId: 's-route');

          await repo.deleteSession('s-route');

          expect(await repo.getSessionRoute('s-route'), isNull);
        },
      );

      test(
        'S-32802 a full wipe of the repository removes the routes',
        () async {
          await seedSession(repo, sessionId: 's-wipe');
          await repo.putSessionRoute(_route('s-wipe'));
          expect(await repo.getSessionRoute('s-wipe'), isNotNull);

          final target = repo;
          if (target is MockWorkoutRepository) {
            target.clear();
          } else if (target is HiveWorkoutRepository) {
            await target.clear();
          } else {
            fail('unknown repository ${target.runtimeType}');
          }

          expect(await repo.getSessionRoute('s-wipe'), isNull);
        },
      );

      test('S-32806 the export carries the route and a restore into a second '
          'repository returns it', () async {
        await seedSession(repo, sessionId: 's-route');
        final route = _route('s-route');
        await repo.putSessionRoute(route);

        final snapshot = await repo.exportSnapshot();
        expect(
          snapshot.collections['session_routes'],
          isNotNull,
          reason: 'D-32802: the backup carries the session_routes box',
        );
        expect(
          snapshot.collections['session_routes']!.containsKey('s-route'),
          isTrue,
        );
        await harness.close();

        final h2 = factory();
        try {
          final restored = await h2.open();
          await restored.importSnapshot(snapshot);

          final readBack = await restored.getSessionRoute('s-route');
          expect(readBack, isNotNull);
          expect(readBack!.hasSameRoute(route), isTrue);
        } finally {
          await h2.close();
        }
      });

      test('S-32806 a snapshot without the collection empties the box and one '
          'that carries it keeps the route', () async {
        await seedSession(repo, sessionId: 's-route');
        final route = _route('s-route');
        await repo.putSessionRoute(route);
        final snapshot = await repo.exportSnapshot();

        final without = BackupSnapshot(
          collections: <String, Map<String, Object?>>{
            for (final entry in snapshot.collections.entries)
              if (entry.key != 'session_routes') entry.key: entry.value,
          },
          lists: snapshot.lists,
          meta: snapshot.meta,
          dataVersion: snapshot.dataVersion,
          catalogVersion: snapshot.catalogVersion,
        );

        await repo.importSnapshot(without);

        expect(
          await repo.getSessionRoute('s-route'),
          isNull,
          reason:
              'D-32802: the restore replaced the sessions, so their routes '
              'go with them',
        );

        await repo.putSessionRoute(route);
        await repo.importSnapshot(snapshot);

        final kept = await repo.getSessionRoute('s-route');
        expect(
          kept,
          isNotNull,
          reason: 'D-32802: a snapshot that carries the collection restores it',
        );
        expect(kept!.hasSameRoute(route), isTrue);
      });

      test(
        'S-34105 deleteSessionRoute removes the stored route',
        () async {
          await seedSession(repo, sessionId: 's-route');
          await repo.putSessionRoute(_route('s-route'));

          await repo.deleteSessionRoute('s-route');

          expect(
            await repo.getSessionRoute('s-route'),
            isNull,
            reason: 'D-34101: the phone keeps no copy once Health has it',
          );
        },
      );

      test(
        'S-34105 deleteSessionRoute removes only that session\'s route',
        () async {
          await seedSession(repo, sessionId: 's-a');
          await seedSession(repo, sessionId: 's-b');
          await repo.putSessionRoute(_route('s-a'));
          await repo.putSessionRoute(_route('s-b'));

          await repo.deleteSessionRoute('s-a');

          expect(await repo.getSessionRoute('s-a'), isNull);
          final kept = await repo.getSessionRoute('s-b');
          expect(
            kept,
            isNotNull,
            reason: 'D-34101: no other session is touched',
          );
          expect(kept!.hasSameRoute(_route('s-b')), isTrue);
        },
      );

      test(
        'S-34105 deleting a session without a route, or an unknown one, does '
        'not throw',
        () async {
          await seedSession(repo, sessionId: 's-route');

          await expectLater(
            repo.deleteSessionRoute('s-route'),
            completes,
            reason: 'D-34101: a session with no stored route is a no-op',
          );
          await expectLater(
            repo.deleteSessionRoute('s-unknown'),
            completes,
            reason: 'D-34101: an unknown session id is a no-op',
          );
        },
      );

      test(
        'S-34105 a put after the delete answers true and reads back',
        () async {
          await seedSession(repo, sessionId: 's-route');
          final route = _route('s-route');
          await repo.putSessionRoute(route);

          await repo.deleteSessionRoute('s-route');

          expect(
            await repo.putSessionRoute(route),
            isTrue,
            reason: 'S-34105: the row was really gone, so the put writes',
          );
          final stored = await repo.getSessionRoute('s-route');
          expect(stored, isNotNull);
          expect(stored!.hasSameRoute(route), isTrue);
        },
      );
    });
  }
}
