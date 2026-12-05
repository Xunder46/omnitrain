// The route the wrist's `session_end` carries through the watch importer
// (plan 328). A `completed` end with a valid `route` — 2 to 1,000
// `{tMs, lat, lon}` maps, `tMs` an integer of at least 0 and strictly
// increasing, coordinates finite and in range — stores it as a
// `SessionRoute` row; a bad route is no route, and the rest of the end
// imports as before (D-32805). The pass reports `routeAttached`, which is
// deliberately not part of `sensorSummaryAttached`: a route alone must not
// trigger the energy hook (D-32806).
//
// Scenarios (plan 328):
//
//   S-32804 the importer through Mock AND Hive: first pass, the same end
//           again, an abandoned end with a route, malformed routes, a
//           followed completed end, an end on a session that is not imported
//   S-32805 an end that carries only a route: no summary, no energy hook
//
// Both repositories run each scenario (the parity invariant). Plain `test()`:
// no widget is involved, and a Hive write inside a widget test's fake-async
// zone never drains.

import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/core/services/watch_session_importer.dart';
import 'package:omnitrain/data/models/models.dart';
import 'package:omnitrain/data/repositories/workout_repository.dart';

import 'helpers/repository_harness.dart';

String _iso(int ms) =>
    DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).toIso8601String();

/// `fixtureStart` pinned once per test: the getter re-reads the real clock, so
/// the moments the wrist staged must not drift against the ones asserted.
late int _start;

/// The route the wrist's end carries: three valid points.
final List<Map<String, Object?>> _fixtureRoute = [
  {'tMs': 5000, 'lat': 51.5, 'lon': -0.1},
  {'tMs': 15000, 'lat': 51.50018, 'lon': -0.1},
  {'tMs': 25000, 'lat': 51.50036, 'lon': -0.09965},
];

/// A wrist `session_end` in the protocol's shape. [modality] absent means Free
/// Training; [energy] absent means the wrist measured nothing; [heartRate]
/// absent means the end carries no heart rate (both keys travel together).
Map<String, Object?> _wristEnd(
  String sessionId, {
  String? modality,
  double? energy,
  String status = 'completed',
  bool followed = false,
  int? heartRate,
  List<Map<String, Object?>>? route,
}) => {
  'entryId': 'end-$sessionId',
  'eventId': 'end-$sessionId',
  'kind': 'session_end',
  'loggedAt': _iso(_start + 3600000),
  'startedAt': _iso(_start),
  'endedAt': _iso(_start + 3600000),
  'status': status,
  'modality': ?modality,
  'avgHeartRateBpm': ?heartRate,
  'maxHeartRateBpm': ?heartRate,
  'activeEnergyKcal': ?energy,
  'route': ?route,
  if (followed) 'followed': true,
};

/// A wrist set (the D-133 regression arm): without an effort row behind it a
/// completed end is consumed as an empty session, not imported.
Map<String, Object?> _wristSet(String entryId, String sessionExerciseId) => {
  'entryId': entryId,
  'eventId': entryId,
  'kind': 'set',
  'loggedAt': _iso(_start + 60000),
  'sessionExerciseId': sessionExerciseId,
  'exerciseId': 'ex-bench',
  'reps': 9,
};

/// A staged wrist row from a payload map, the way the inbox stages one.
WatchInboxEntry _wristRow(
  String entryId,
  String kind,
  String session,
  Map<String, Object?> payload,
) => WatchInboxEntry(
  entryId: entryId,
  watchSessionId: session,
  kind: kind,
  origin: WatchInboxEntry.originWatch,
  payload: {'eventId': entryId, 'entryId': entryId, 'kind': kind, ...payload},
  receivedAtMs: _start + 7200000,
);

/// The phone's own ended session: 80 kg logged. [priced] false leaves the
/// session with no energy row.
Future<void> _seedPhoneHeld(
  WorkoutRepository repo,
  String sessionId, {
  bool priced = true,
}) async {
  await seedSession(repo, sessionId: sessionId);
  await seedExercise(
    repo,
    id: 'ex-bench',
    name: 'Bench',
    capabilities: ['load'],
  );
  if (priced) {
    await repo.putSessionEnergy(
      SessionEnergy(
        sessionId: sessionId,
        activeKcal: 200.0,
        source: SessionEnergy.sourceEstimated,
        bodyWeightKg: 80.0,
        updatedAtMs: _start - 1000,
      ),
    );
  }
}

/// Stages the wrist's set row and then the end row for a wrist-created
/// session (S-13460's staging), the order the protocol delivers them in.
Future<void> _stageWristSession(
  WorkoutRepository repo,
  String session, {
  required Map<String, Object?> end,
}) async {
  await repo.stageWatchInboxEntry(
    _wristRow('t-set-$session', WatchInboxEntry.kindSet, session, {
      ..._wristSet('t-set-$session', 'sx-$session'),
    }),
  );
  await repo.stageWatchInboxEntry(
    _wristRow('end-$session', WatchInboxEntry.kindSessionEnd, session, end),
  );
}

void main() {
  for (final harnessFactory in harnessFactories) {
    final harness = harnessFactory();
    group(
      'the wrist\'s route through the watch importer (${harness.name})',
      () {
        late WorkoutRepository repo;

        setUp(() async {
          _start = fixtureStart;
          repo = await harness.open();
          await repo.saveMeasurementEntry(
            BodyMeasurementEntry(
              id: 'bm-1',
              measurementType: 'bodyweight',
              value: 80.0,
              unitId: 'unit-kg',
              recordedAtMs: _start,
            ),
          );
        });

        tearDown(harness.close);

        test('S-32804 a completed wrist-created end with the route and the '
            'measured energy stores both', () async {
          await seedExercise(
            repo,
            id: 'ex-bench',
            name: 'Bench',
            capabilities: ['load'],
          );
          await _stageWristSession(
            repo,
            'w-route-1',
            end: _wristEnd(
              'w-route-1',
              modality: 'resistance_lifting',
              energy: 412.6,
              route: _fixtureRoute,
            ),
          );

          final result = await WatchSessionImporter(
            repository: repo,
          ).apply('w-route-1');

          final route = await repo.getSessionRoute('w-route-1');
          expect(route, isNotNull, reason: 'S-32804 the route row exists');
          expect(
            route!.startedAtMs,
            _start,
            reason: 'S-32804 the route counts from the end\'s startedAt',
          );
          expect(route.points.length, 3, reason: 'S-32804 three points stored');
          expect(
            route.points[1].lat,
            51.50018,
            reason: 'S-32804 the second point is the fixture\'s',
          );
          expect(
            route.updatedAtMs,
            _start + 3600000,
            reason: 'S-32804 the stamp is the end\'s loggedAt',
          );
          expect(
            result.routeAttached,
            isTrue,
            reason: 'S-32804 the pass reports the route it stored',
          );
          expect(result.historyChanged, isTrue);
          final row = await repo.getSessionEnergy('w-route-1');
          expect(row, isNotNull, reason: 'S-32804 the energy row is stored');
          expect(row!.source, SessionEnergy.sourceMeasured);
          expect(row.activeKcal, closeTo(412.6, 1e-9));
          expect(
            result.sensorSummaryAttached,
            isTrue,
            reason: 'S-32804 the end still says the summary is attached',
          );
        });

        test('S-32804 the same end applied again reports no route and leaves '
            'the stored one unchanged', () async {
          await seedExercise(
            repo,
            id: 'ex-bench',
            name: 'Bench',
            capabilities: ['load'],
          );
          await _stageWristSession(
            repo,
            'w-route-2',
            end: _wristEnd(
              'w-route-2',
              modality: 'resistance_lifting',
              energy: 412.6,
              route: _fixtureRoute,
            ),
          );
          final importer = WatchSessionImporter(repository: repo);
          await importer.apply('w-route-2');
          final before = (await repo.getSessionRoute('w-route-2'))!;

          final second = await importer.apply('w-route-2');

          final after = (await repo.getSessionRoute('w-route-2'))!;
          expect(
            after.updatedAtMs,
            before.updatedAtMs,
            reason: 'S-32804 the stamp replay is byte-identical',
          );
          expect(
            second.routeAttached,
            isFalse,
            reason: 'S-32804 the second pass wrote nothing',
          );
        });

        test('S-32804 an abandoned end with a route stores no route', () async {
          await seedExercise(
            repo,
            id: 'ex-bench',
            name: 'Bench',
            capabilities: ['load'],
          );
          await _stageWristSession(
            repo,
            'w-route-3',
            end: _wristEnd(
              'w-route-3',
              modality: 'resistance_lifting',
              energy: 412.6,
              status: 'abandoned',
              route: _fixtureRoute,
            ),
          );

          final result = await WatchSessionImporter(
            repository: repo,
          ).apply('w-route-3');

          expect(
            await repo.getSessionRoute('w-route-3'),
            isNull,
            reason: 'S-32804 an abandoned end carries nothing the phone stores',
          );
          expect(
            result.routeAttached,
            isFalse,
            reason: 'S-32804 nothing was stored',
          );
        });

        // One case per bad route, each on a fresh session with the measured
        // energy so the bad route is never what costs the end. A loop
        // generating the separate test bodies is fine.
        final badCases = <(String, Object?)>[
          (
            'one point',
            [
              {'tMs': 5000, 'lat': 51.5, 'lon': -0.1},
            ],
          ),
          (
            'tMs decreasing',
            [
              {'tMs': 15000, 'lat': 51.5, 'lon': -0.1},
              {'tMs': 5000, 'lat': 51.5, 'lon': -0.1},
            ],
          ),
          (
            'equal tMs',
            [
              {'tMs': 5000, 'lat': 51.5, 'lon': -0.1},
              {'tMs': 5000, 'lat': 51.5, 'lon': -0.1},
            ],
          ),
          (
            'tMs -1',
            [
              {'tMs': -1, 'lat': 51.5, 'lon': -0.1},
              {'tMs': 5000, 'lat': 51.5, 'lon': -0.1},
            ],
          ),
          (
            'lat 91',
            [
              {'tMs': 5000, 'lat': 91, 'lon': -0.1},
              {'tMs': 15000, 'lat': 51.5, 'lon': -0.1},
            ],
          ),
          (
            'lon -181',
            [
              {'tMs': 5000, 'lat': 51.5, 'lon': -181},
              {'tMs': 15000, 'lat': 51.5, 'lon': -0.1},
            ],
          ),
          (
            'tMs a double (1000.5)',
            [
              {'tMs': 1000.5, 'lat': 51.5, 'lon': -0.1},
              {'tMs': 15000, 'lat': 51.5, 'lon': -0.1},
            ],
          ),
          ("route 'x'", 'x'),
          (
            'an item that is not a map',
            [
              'x',
              {'tMs': 5000, 'lat': 51.5, 'lon': -0.1},
            ],
          ),
          (
            '1001 points',
            [
              for (var i = 0; i < 1001; i++)
                {'tMs': i * 1000, 'lat': 51.5, 'lon': -0.1},
            ],
          ),
          ('an empty list', <Object?>[]),
        ];
        var badCaseNumber = 0;
        for (final (label, badRoute) in badCases) {
          badCaseNumber++;
          final session = 'w-route-bad-$badCaseNumber';
          test('S-32804 a route with $label stores no route and the session '
              'still imports', () async {
            await seedExercise(
              repo,
              id: 'ex-bench',
              name: 'Bench',
              capabilities: ['load'],
            );
            final end = _wristEnd(
              session,
              modality: 'resistance_lifting',
              energy: 412.6,
            );
            end['route'] = badRoute;
            await _stageWristSession(repo, session, end: end);

            final result = await WatchSessionImporter(
              repository: repo,
            ).apply(session);

            final imported = await repo.getSession(session);
            expect(
              imported,
              isNotNull,
              reason: 'S-32804 $label the session still imports',
            );
            expect(
              await repo.getSessionRoute(session),
              isNull,
              reason: 'S-32804 $label a bad route is no route',
            );
            expect(
              result.routeAttached,
              isFalse,
              reason: 'S-32804 $label nothing was stored',
            );
            final row = await repo.getSessionEnergy(session);
            expect(
              row,
              isNotNull,
              reason: 'S-32804 $label the bad route never costs the end',
            );
            expect(row!.source, SessionEnergy.sourceMeasured);
            expect(row.activeKcal, closeTo(412.6, 1e-9));
          });
        }

        test('S-32804 a followed completed end carrying the route and the '
            'measured energy stores both', () async {
          await _seedPhoneHeld(repo, 'phone-s1');
          await repo.stageWatchInboxEntry(
            _wristRow(
              'end-phone-s1',
              WatchInboxEntry.kindSessionEnd,
              'phone-s1',
              _wristEnd(
                'phone-s1',
                energy: 300.0,
                followed: true,
                heartRate: 140,
                route: _fixtureRoute,
              ),
            ),
          );

          final result = await WatchSessionImporter(
            repository: repo,
          ).apply('phone-s1');

          final route = await repo.getSessionRoute('phone-s1');
          expect(
            route,
            isNotNull,
            reason: 'S-32804 the followed end\'s route is stored',
          );
          expect(route!.startedAtMs, _start);
          expect(route.points.length, 3);
          expect(
            result.routeAttached,
            isTrue,
            reason: 'S-32804 the pass reports the route it stored',
          );
          final row = await repo.getSessionEnergy('phone-s1');
          expect(row, isNotNull, reason: 'S-32804 the measured row is stored');
          expect(row!.source, SessionEnergy.sourceMeasured);
          expect(row.activeKcal, closeTo(300.0, 1e-9));
        });

        // The phone-held arms: the merge path reaches `_attachRoute` even for
        // an abandoned end, so only these kill the removed-status-guard mutant
        // (S-13463b's shape, plan 328 fix 1).
        test('S-32804b an abandoned end carrying a route on a phone-held '
            'session stores no route', () async {
          await _seedPhoneHeld(repo, 'phone-route-1', priced: false);
          await repo.stageWatchInboxEntry(
            _wristRow(
              'end-phone-route-1',
              WatchInboxEntry.kindSessionEnd,
              'phone-route-1',
              _wristEnd(
                'phone-route-1',
                status: 'abandoned',
                route: _fixtureRoute,
                energy: 150.0,
              ),
            ),
          );

          final result = await WatchSessionImporter(
            repository: repo,
          ).apply('phone-route-1', phoneOwnsSession: true);

          expect(
            await repo.getSessionRoute('phone-route-1'),
            isNull,
            reason: 'S-32804b an abandoned end stores no route',
          );
          expect(
            result.routeAttached,
            isFalse,
            reason: 'S-32804b nothing was stored',
          );
        });

        test('S-32804b a completed end carrying a route on a phone-held '
            'session stores it', () async {
          await _seedPhoneHeld(repo, 'phone-route-2', priced: false);
          await repo.stageWatchInboxEntry(
            _wristRow(
              'end-phone-route-2',
              WatchInboxEntry.kindSessionEnd,
              'phone-route-2',
              _wristEnd(
                'phone-route-2',
                status: 'completed',
                route: _fixtureRoute,
                energy: 150.0,
              ),
            ),
          );

          final result = await WatchSessionImporter(
            repository: repo,
          ).apply('phone-route-2', phoneOwnsSession: true);

          final route = await repo.getSessionRoute('phone-route-2');
          expect(
            route,
            isNotNull,
            reason: 'S-32804b the completed end\'s route is stored',
          );
          expect(
            route!.points.length,
            3,
            reason: 'S-32804b three points stored',
          );
          expect(
            result.routeAttached,
            isTrue,
            reason: 'S-32804b the pass reports the route it stored',
          );
        });

        test(
          'S-32805 an end that carries only a route stores the route without '
          'the summary',
          () async {
            await seedExercise(
              repo,
              id: 'ex-bench',
              name: 'Bench',
              capabilities: ['load'],
            );
            await _stageWristSession(
              repo,
              'w-route-6',
              end: _wristEnd(
                'w-route-6',
                modality: 'resistance_lifting',
                energy: null,
                heartRate: null,
                route: _fixtureRoute,
              ),
            );

            final result = await WatchSessionImporter(
              repository: repo,
            ).apply('w-route-6');

            final route = await repo.getSessionRoute('w-route-6');
            expect(
              route,
              isNotNull,
              reason: 'S-32805 the route alone is stored',
            );
            expect(route!.points.length, 3);
            expect(
              result.routeAttached,
              isTrue,
              reason: 'S-32805 the pass reports the route it stored',
            );
            expect(
              result.sensorSummaryAttached,
              isFalse,
              reason:
                  'S-32805 a route alone does not trigger the energy hook '
                  '(D-32806)',
            );
            expect(
              await repo.getSessionEnergy('w-route-6'),
              isNull,
              reason: 'S-32805 no energy row behind a route alone',
            );
          },
        );

        test('S-32804 a route on a session that is not imported stores no '
            'route', () async {
          // The wrist's end alone, with no effort row behind it: the end is
          // consumed as an empty session, not imported (the `_wristSet`
          // comment, D-133).
          await repo.stageWatchInboxEntry(
            _wristRow(
              'end-w-route-7',
              WatchInboxEntry.kindSessionEnd,
              'w-route-7',
              _wristEnd(
                'w-route-7',
                modality: 'resistance_lifting',
                energy: 412.6,
                route: _fixtureRoute,
              ),
            ),
          );

          final result = await WatchSessionImporter(
            repository: repo,
          ).apply('w-route-7');

          expect(
            await repo.getSession('w-route-7'),
            isNull,
            reason: 'S-32804 the end alone is consumed as an empty session',
          );
          expect(
            await repo.getSessionRoute('w-route-7'),
            isNull,
            reason: 'S-32804 the consumed end stores no route',
          );
          expect(
            result.routeAttached,
            isFalse,
            reason: 'S-32804 nothing was stored',
          );
        });
      },
    );
  }
}
