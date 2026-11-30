// The heart-rate series the wrist's `session_end` carries through the watch
// importer (plan 349). A `completed` end with a valid `heartRate` — 2 to 360
// `{tMs, bpm}` maps, `tMs` an integer of at least 0 and not smaller than the
// one before, `bpm` finite from 1 to 300 — stores it as a `SessionHeartRate`
// row; a bad series is no series, and the rest of the end imports as before
// (D-34905). The pass reports `heartRateAttached`, which is deliberately not
// part of `sensorSummaryAttached`: a series alone must not trigger the energy
// hook (D-34906).
//
// Scenarios (plan 349):
//
//   S-34904 the importer through Mock AND Hive: first pass, the same end
//           again, an abandoned end with a series, bad series, equal times,
//           a followed completed end, the phone-held variants
//   S-34905 an end that carries only a series: no summary, no energy hook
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

/// The series the wrist's end carries: four valid points.
final List<Map<String, Object?>> _fixtureSeries = [
  {'tMs': 5000, 'bpm': 96},
  {'tMs': 15000, 'bpm': 118.5},
  {'tMs': 25000, 'bpm': 131},
  {'tMs': 35000, 'bpm': 127.5},
];

/// A wrist `session_end` in the protocol's shape. [modality] absent means Free
/// Training; [energy] absent means the wrist measured nothing; [series] absent
/// means the end carries no heart-rate series.
Map<String, Object?> _wristEnd(
  String sessionId, {
  String? modality,
  double? energy,
  String status = 'completed',
  bool followed = false,
  int? heartRate,
  List<Map<String, Object?>>? series,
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
  'heartRate': ?series,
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

/// The phone's own ended session: 80 kg logged, no energy row.
Future<void> _seedPhoneHeld(WorkoutRepository repo, String sessionId) async {
  await seedSession(repo, sessionId: sessionId);
  await seedExercise(
    repo,
    id: 'ex-bench',
    name: 'Bench',
    capabilities: ['load'],
  );
}

void main() {
  for (final harnessFactory in harnessFactories) {
    final harness = harnessFactory();
    group(
      'the wrist\'s heart-rate series through the watch importer '
      '(${harness.name})',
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

        test('S-34904 a completed end stores the series, the energy and the '
            'route exactly as before', () async {
          await seedExercise(
            repo,
            id: 'ex-bench',
            name: 'Bench',
            capabilities: ['load'],
          );
          await _stageWristSession(
            repo,
            'w-hr-1',
            end: _wristEnd(
              'w-hr-1',
              modality: 'resistance_lifting',
              energy: 412.6,
              series: _fixtureSeries,
              route: [
                {'tMs': 5000, 'lat': 51.5, 'lon': -0.1},
                {'tMs': 15000, 'lat': 51.50018, 'lon': -0.1},
                {'tMs': 25000, 'lat': 51.50036, 'lon': -0.09965},
              ],
            ),
          );

          final result = await WatchSessionImporter(
            repository: repo,
          ).apply('w-hr-1');

          final series = await repo.getSessionHeartRate('w-hr-1');
          expect(series, isNotNull, reason: 'S-34904 the series row exists');
          expect(
            series!.startedAtMs,
            _start,
            reason: 'S-34904 the series counts from the end\'s startedAt',
          );
          expect(
            series.points.length,
            4,
            reason: 'S-34904 four points stored',
          );
          expect(series.points[0].tMs, 5000);
          expect(series.points[0].bpm, 96);
          expect(series.points[1].tMs, 15000);
          expect(series.points[1].bpm, 118.5);
          expect(series.points[2].tMs, 25000);
          expect(series.points[2].bpm, 131);
          expect(series.points[3].tMs, 35000);
          expect(series.points[3].bpm, 127.5);
          expect(
            series.updatedAtMs,
            _start + 3600000,
            reason: 'S-34904 the stamp is the end\'s loggedAt',
          );
          expect(
            result.heartRateAttached,
            isTrue,
            reason: 'S-34904 the pass reports the series it stored',
          );
          final row = await repo.getSessionEnergy('w-hr-1');
          expect(row, isNotNull, reason: 'S-34904 the energy row is stored');
          expect(row!.source, SessionEnergy.sourceMeasured);
          expect(row.activeKcal, closeTo(412.6, 1e-9));
          final route = await repo.getSessionRoute('w-hr-1');
          expect(
            route,
            isNotNull,
            reason: 'S-34904 an end that also carries a route stores both',
          );
          expect(
            route!.points.length,
            3,
            reason: 'S-34904 the route is stored as before',
          );
        });

        test('S-34904 the same end again changes nothing', () async {
          await seedExercise(
            repo,
            id: 'ex-bench',
            name: 'Bench',
            capabilities: ['load'],
          );
          await _stageWristSession(
            repo,
            'w-hr-2',
            end: _wristEnd(
              'w-hr-2',
              modality: 'resistance_lifting',
              energy: 412.6,
              series: _fixtureSeries,
            ),
          );
          final importer = WatchSessionImporter(repository: repo);
          await importer.apply('w-hr-2');
          final before = (await repo.getSessionHeartRate('w-hr-2'))!;

          final second = await importer.apply('w-hr-2');

          final after = (await repo.getSessionHeartRate('w-hr-2'))!;
          expect(
            after.updatedAtMs,
            before.updatedAtMs,
            reason: 'S-34904 the stamp replay is byte-identical',
          );
          expect(
            second.heartRateAttached,
            isFalse,
            reason: 'S-34904 the second pass wrote nothing',
          );
        });

        test('S-34904 an abandoned end stores no series', () async {
          await seedExercise(
            repo,
            id: 'ex-bench',
            name: 'Bench',
            capabilities: ['load'],
          );
          await _stageWristSession(
            repo,
            'w-hr-3',
            end: _wristEnd(
              'w-hr-3',
              modality: 'resistance_lifting',
              energy: 412.6,
              status: 'abandoned',
              series: _fixtureSeries,
            ),
          );

          final result = await WatchSessionImporter(
            repository: repo,
          ).apply('w-hr-3');

          expect(
            await repo.getSessionHeartRate('w-hr-3'),
            isNull,
            reason: 'S-34904 an abandoned end carries nothing the phone stores',
          );
          expect(
            result.heartRateAttached,
            isFalse,
            reason: 'S-34904 nothing was stored',
          );
        });

        test('S-34904 a followed completed end stores its series', () async {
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
                series: _fixtureSeries,
              ),
            ),
          );

          final result = await WatchSessionImporter(
            repository: repo,
          ).apply('phone-s1');

          final series = await repo.getSessionHeartRate('phone-s1');
          expect(
            series,
            isNotNull,
            reason: 'S-34904 the followed end\'s series is stored',
          );
          expect(series!.startedAtMs, _start);
          expect(series.points.length, 4);
          expect(
            result.heartRateAttached,
            isTrue,
            reason: 'S-34904 the pass reports the series it stored',
          );
          final row = await repo.getSessionEnergy('phone-s1');
          expect(row, isNotNull, reason: 'S-34904 the measured row is stored');
          expect(row!.source, SessionEnergy.sourceMeasured);
          expect(row.activeKcal, closeTo(300.0, 1e-9));
        });

        // The phone-held arms: the merge path reaches `_attachHeartRate` even
        // for an abandoned end, so these kill a removed-status-guard mutant.
        test('S-34904 an abandoned end with a series on a phone-held session '
            'stores no series', () async {
          await _seedPhoneHeld(repo, 'phone-hr-1');
          await repo.stageWatchInboxEntry(
            _wristRow(
              'end-phone-hr-1',
              WatchInboxEntry.kindSessionEnd,
              'phone-hr-1',
              _wristEnd(
                'phone-hr-1',
                status: 'abandoned',
                series: _fixtureSeries,
                energy: 150.0,
              ),
            ),
          );

          final result = await WatchSessionImporter(
            repository: repo,
          ).apply('phone-hr-1', phoneOwnsSession: true);

          expect(
            await repo.getSessionHeartRate('phone-hr-1'),
            isNull,
            reason: 'S-34904 an abandoned end stores no series',
          );
          expect(
            result.heartRateAttached,
            isFalse,
            reason: 'S-34904 nothing was stored',
          );
        });

        test('S-34904 a completed end with a series on a phone-held session '
            'stores it', () async {
          await _seedPhoneHeld(repo, 'phone-hr-2');
          await repo.stageWatchInboxEntry(
            _wristRow(
              'end-phone-hr-2',
              WatchInboxEntry.kindSessionEnd,
              'phone-hr-2',
              _wristEnd(
                'phone-hr-2',
                status: 'completed',
                series: _fixtureSeries,
                energy: 150.0,
              ),
            ),
          );

          final result = await WatchSessionImporter(
            repository: repo,
          ).apply('phone-hr-2', phoneOwnsSession: true);

          final series = await repo.getSessionHeartRate('phone-hr-2');
          expect(
            series,
            isNotNull,
            reason: 'S-34904 the completed end\'s series is stored',
          );
          expect(
            series!.points.length,
            4,
            reason: 'S-34904 four points stored',
          );
          expect(
            result.heartRateAttached,
            isTrue,
            reason: 'S-34904 the pass reports the series it stored',
          );
        });

        // One case per bad series, each on a fresh session with the measured
        // energy so the bad series is never what costs the end. A loop
        // generating the separate test bodies is fine.
        final badCases = <(String, Object?)>[
          (
            'one point',
            [
              {'tMs': 5000, 'bpm': 96},
            ],
          ),
          (
            '361 points',
            [
              for (var i = 0; i < 361; i++)
                {'tMs': i * 1000, 'bpm': 96},
            ],
          ),
          (
            'tMs decreasing',
            [
              {'tMs': 15000, 'bpm': 96},
              {'tMs': 5000, 'bpm': 100},
            ],
          ),
          (
            'bpm 301',
            [
              {'tMs': 5000, 'bpm': 96},
              {'tMs': 15000, 'bpm': 301},
            ],
          ),
          (
            'bpm 0.5',
            [
              {'tMs': 5000, 'bpm': 96},
              {'tMs': 15000, 'bpm': 0.5},
            ],
          ),
          (
            "bpm a string",
            [
              {'tMs': 5000, 'bpm': 96},
              {'tMs': 15000, 'bpm': 'x'},
            ],
          ),
          (
            'an item that is not a map',
            [
              'x',
              {'tMs': 5000, 'bpm': 96},
            ],
          ),
          ("heartRate 'x'", 'x'),
        ];
        var badCaseNumber = 0;
        for (final (label, badSeries) in badCases) {
          badCaseNumber++;
          final session = 'w-hr-bad-$badCaseNumber';
          test('S-34904 a series with $label stores no series and the session '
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
            end['heartRate'] = badSeries;
            await _stageWristSession(repo, session, end: end);

            final result = await WatchSessionImporter(
              repository: repo,
            ).apply(session);

            final imported = await repo.getSession(session);
            expect(
              imported,
              isNotNull,
              reason: 'S-34904 $label the session still imports',
            );
            expect(
              await repo.getSessionHeartRate(session),
              isNull,
              reason: 'S-34904 $label a bad series is no series',
            );
            expect(
              result.heartRateAttached,
              isFalse,
              reason: 'S-34904 $label nothing was stored',
            );
            final row = await repo.getSessionEnergy(session);
            expect(
              row,
              isNotNull,
              reason: 'S-34904 $label the bad series never costs the end',
            );
            expect(row!.source, SessionEnergy.sourceMeasured);
            expect(row.activeKcal, closeTo(412.6, 1e-9));
          });
        }

        test('S-34904 equal times are a series', () async {
          await seedExercise(
            repo,
            id: 'ex-bench',
            name: 'Bench',
            capabilities: ['load'],
          );
          await _stageWristSession(
            repo,
            'w-hr-eq',
            end: _wristEnd(
              'w-hr-eq',
              modality: 'resistance_lifting',
              energy: 412.6,
              series: [
                {'tMs': 5000, 'bpm': 96},
                {'tMs': 5000, 'bpm': 100},
              ],
            ),
          );

          final result = await WatchSessionImporter(
            repository: repo,
          ).apply('w-hr-eq');

          final series = await repo.getSessionHeartRate('w-hr-eq');
          expect(
            series,
            isNotNull,
            reason: 'S-34904 equal times are allowed (D-34901)',
          );
          expect(series!.points.length, 2);
          expect(series.points[1].tMs, 5000);
          expect(series.points[1].bpm, 100);
          expect(
            result.heartRateAttached,
            isTrue,
            reason: 'S-34904 the pass reports the series it stored',
          );
        });

        test(
          'S-34905 an end that carries only a series does not trigger the '
          'energy hook',
          () async {
            await seedExercise(
              repo,
              id: 'ex-bench',
              name: 'Bench',
              capabilities: ['load'],
            );
            await _stageWristSession(
              repo,
              'w-hr-6',
              end: _wristEnd(
                'w-hr-6',
                modality: 'resistance_lifting',
                energy: null,
                heartRate: null,
                series: _fixtureSeries,
              ),
            );

            final result = await WatchSessionImporter(
              repository: repo,
            ).apply('w-hr-6');

            final series = await repo.getSessionHeartRate('w-hr-6');
            expect(
              series,
              isNotNull,
              reason: 'S-34905 the series alone is stored',
            );
            expect(series!.points.length, 4);
            expect(
              result.heartRateAttached,
              isTrue,
              reason: 'S-34905 the pass reports the series it stored',
            );
            expect(
              result.sensorSummaryAttached,
              isFalse,
              reason:
                  'S-34905 a series alone does not trigger the energy hook '
                  '(D-34906)',
            );
            expect(
              await repo.getSessionEnergy('w-hr-6'),
              isNull,
              reason: 'S-34905 no energy row behind a series alone',
            );
          },
        );
      },
    );
  }
}
