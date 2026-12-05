// The Wear wrist builds the session's heart-rate series and the engine sends it
// on a completed `session_end` (plan 348).
//
// Plan: `docs/plans/2026-11-29-348-wear-heart-rate-series-wire-plan/2026-11-29-348-wear-heart-rate-series-wire-plan.md`
//   S-34801 `heartRateSeries`: the window, the rounding, the thinning
//   S-34802 the engine puts the series on a completed end only
//   S-34804 the emitted frame of a completed end with a series validates
//
// Mock-first. Plain `test()` for the state layer; widget tests never await a
// real `Future.delayed`.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/core/sync_protocol/message_validator.dart';
import 'package:omnitrain/watch/session/in_memory_watch_session_store.dart';
import 'package:omnitrain/watch/session/watch_records.dart';
import 'package:omnitrain/watch/session/watch_sensor_summaries.dart';
import 'package:omnitrain/watch/session/watch_session_engine.dart';

class _Clock {
  _Clock(this.now);
  DateTime now;
  DateTime call() => now;
  void advance(Duration d) => now = now.add(d);
}

final DateTime _t0 = DateTime.utc(2026, 1, 5, 10);

/// The series' own window (S-34801): a session from 10:00 for 55 minutes.
final DateTime _seriesStart = DateTime.utc(2026, 11, 25, 10);
final DateTime _seriesEnd = _seriesStart.add(const Duration(minutes: 55));

WatchSensorSampleRecord hr(
  double bpm,
  int minute,
  int second,
) => WatchSensorSampleRecord(
  recordId:
      'hr-${_t0.add(Duration(minutes: minute, seconds: second)).toUtc().millisecondsSinceEpoch}-$bpm',
  sessionId: 's',
  recordedAt: _t0.add(Duration(minutes: minute, seconds: second)),
  kind: WatchSensorKind.heartRate,
  value: bpm,
);

/// One series reading [seconds] into the series' window, with its own [sequence]
/// so two readings at the same instant stay distinct.
WatchSensorSampleRecord sr(
  double bpm,
  int seconds, {
  int sequence = 0,
  String kind = WatchSensorKind.heartRate,
}) => WatchSensorSampleRecord(
  recordId: 'sr-$seconds-$bpm-$sequence-$kind',
  sessionId: 's',
  recordedAt: _seriesStart.add(Duration(seconds: seconds)),
  kind: kind,
  value: bpm,
  sequence: sequence,
);

/// One `set` effort as the wrist's logging hands it to the engine.
Map<String, Object?> _setEntry(
  String id, {
  required String slot,
  required String exercise,
  required DateTime at,
}) => {
  'entryId': id,
  'eventId': id,
  'kind': 'set',
  'loggedAt': utcIso(at),
  'sessionExerciseId': slot,
  'exerciseId': exercise,
  'reps': 5,
  'loadKg': 80,
};

Map<String, Object?> _slot(String id) => {
  'sessionExerciseId': id,
  'exerciseId': 'ex-$id',
  'name': id,
  'capabilities': ['reps', 'sets', 'load'],
};

SyncProtocolValidator _validator() {
  final root = Directory(
    '${Directory.current.path}/watch/sync_protocol/schemas',
  );
  return SyncProtocolValidator({
    for (final file in root.listSync(recursive: true).whereType<File>())
      if (file.path.endsWith('.json'))
        file.path.substring(root.path.length + 1).replaceAll(r'\', '/'):
            jsonDecode(file.readAsStringSync()),
  });
}

class _Rig {
  _Rig({bool validate = true})
    : clock = _Clock(_t0),
      store = InMemoryWatchSessionStore() {
    engine = WatchSessionEngine(
      store,
      clock: clock.call,
      onEmit: emitted.add,
      validator: validate ? _validator() : null,
    );
  }

  final _Clock clock;
  final InMemoryWatchSessionStore store;
  final List<Map<String, Object?>> emitted = [];
  late final WatchSessionEngine engine;

  Future<WatchSessionRecord> start({String source = 'watch'}) =>
      engine.createSession(
        modality: 'resistance_lifting',
        source: source,
        exercises: [_slot('slotA'), _slot('slotB')],
      );

  Map<String, Object?>? sessionEnd(String sessionId) {
    for (final frame in engine.pendingObservations()) {
      for (final event in (frame['payload']! as Map)['events'] as List) {
        final map = (event as Map).cast<String, Object?>();
        if (map['kind'] == WatchObservationKind.sessionEnd) return map;
      }
    }
    return null;
  }
}

void main() {
  group('S-34801 the series the summaries build', () {
    test('S-34801a four readings inside the window travel one point each', () {
      final series = WatchSensorSummaries.heartRateSeries(
        [sr(96, 5), sr(118.5, 15), sr(131, 25), sr(127.5, 35)],
        _seriesStart,
        _seriesEnd,
      );

      expect(series, [
        (tMs: 5000, bpm: 96.0),
        (tMs: 15000, bpm: 118.5),
        (tMs: 25000, bpm: 131.0),
        (tMs: 35000, bpm: 127.5),
      ]);
    });

    test('S-34801b fewer than two qualifying readings give null', () {
      expect(
        WatchSensorSummaries.heartRateSeries(
          [sr(96, 5)],
          _seriesStart,
          _seriesEnd,
        ),
        isNull,
        reason: 'one reading is not a series',
      );
      expect(
        WatchSensorSummaries.heartRateSeries(
          const <WatchSensorSampleRecord>[],
          _seriesStart,
          _seriesEnd,
        ),
        isNull,
        reason: 'no readings at all',
      );
      expect(
        WatchSensorSummaries.heartRateSeries(
          [
            sr(999, 5, kind: WatchSensorKind.steps),
            sr(1000, 15, kind: WatchSensorKind.steps),
          ],
          _seriesStart,
          _seriesEnd,
        ),
        isNull,
        reason: 'only readings of another kind',
      );
    });

    test(
      'S-34801c readings outside the window give null, the ends are kept',
      () {
        expect(
          WatchSensorSummaries.heartRateSeries(
            [sr(96, -5), sr(118.5, -1)],
            _seriesStart,
            _seriesEnd,
          ),
          isNull,
          reason: 'all readings before the start',
        );
        expect(
          WatchSensorSummaries.heartRateSeries(
            [sr(96, 3301), sr(118.5, 3600)],
            _seriesStart,
            _seriesEnd,
          ),
          isNull,
          reason: 'all readings after the end',
        );
        final series = WatchSensorSummaries.heartRateSeries(
          [sr(96, 0), sr(118.5, 3300)],
          _seriesStart,
          _seriesEnd,
        );
        expect(series, [(tMs: 0, bpm: 96.0), (tMs: 3300000, bpm: 118.5)]);
      },
    );

    test('S-34801d the readings that are not heart rates are dropped', () {
      final series = WatchSensorSummaries.heartRateSeries(
        [
          sr(double.nan, 1),
          sr(0, 2),
          sr(300.5, 3),
          sr(301, 4),
          sr(100.04, 5),
          sr(100.05, 6),
          sr(300, 7),
          sr(90, 8),
        ],
        _seriesStart,
        _seriesEnd,
      );

      expect(series, [
        (tMs: 5000, bpm: 100.0),
        (tMs: 6000, bpm: 100.1),
        (tMs: 7000, bpm: 300.0),
        (tMs: 8000, bpm: 90.0),
      ]);
    });

    test(
      'S-34801e two readings at one instant keep both, in sequence order',
      () {
        final series = WatchSensorSummaries.heartRateSeries(
          [sr(120, 5, sequence: 2), sr(110, 5, sequence: 1)],
          _seriesStart,
          _seriesEnd,
        );

        expect(series, [(tMs: 5000, bpm: 110.0), (tMs: 5000, bpm: 120.0)]);
      },
    );

    test(
      'S-34801f a thousand readings one a second are thinned into 360 buckets',
      () {
        final offsets = [
          for (var i = 0; i < 1000; i++) 1000 + i * 1000, // ms from the start
        ];
        final bpms = [
          for (var i = 0; i < 1000; i++) (60 + (i % 100)).toDouble(),
        ];
        final samples = [
          for (var i = 0; i < 1000; i++)
            sr(bpms[i], (offsets[i] / 1000).round(), sequence: i),
        ];

        final series = WatchSensorSummaries.heartRateSeries(
          samples,
          _seriesStart,
          _seriesEnd,
        );
        expect(series, isNotNull);

        // The expected points, computed independently: 360 equal buckets over
        // the readings' span ([1000, 1000000] ms, so the width is
        // ceil(999001 / 360) = 2776 ms), each non-empty bucket one point at its
        // mean time and mean bpm.
        const width = (999001 + 359) ~/ 360;
        final expected = <({int tMs, double bpm})>[];
        for (var bucket = 0; bucket * width <= 999000; bucket++) {
          final inside = <int>[];
          for (var i = 0; i < 1000; i++) {
            final at = offsets[i] - 1000;
            if (at >= bucket * width && at < (bucket + 1) * width) {
              inside.add(i);
            }
          }
          if (inside.isEmpty) continue;
          var timeSum = 0;
          var bpmSum = 0.0;
          for (final i in inside) {
            timeSum += offsets[i];
            bpmSum += bpms[i];
          }
          expected.add((
            tMs: (timeSum / inside.length).round(),
            bpm: (bpmSum / inside.length * 10).roundToDouble() / 10,
          ));
        }

        expect(series!.length, 360);
        expect(series, expected);

        // The literals the throwaway derivation produced: the first three and
        // the last two buckets.
        expect(series.first, (tMs: 2000, bpm: 61.0));
        expect(series[1], (tMs: 5000, bpm: 64.0));
        expect(series[2], (tMs: 8000, bpm: 67.0));
        expect(series[series.length - 2], (tMs: 996000, bpm: 155.0));
        expect(series.last, (tMs: 999000, bpm: 158.0));

        for (var i = 1; i < series.length; i++) {
          expect(series[i].tMs, greaterThanOrEqualTo(series[i - 1].tMs));
        }
        expect(series.first.tMs, greaterThanOrEqualTo(1000));
        expect(series.last.tMs, lessThanOrEqualTo(1000000));
        for (final point in series) {
          expect(point.bpm, greaterThanOrEqualTo(60));
          expect(point.bpm, lessThanOrEqualTo(159.0));
        }
      },
    );

    test('S-34801g exactly 360 readings travel unchanged, 361 are thinned', () {
      final threeSixty = [
        for (var i = 0; i < 360; i++) sr(60.0 + (i % 100), i + 1, sequence: i),
      ];
      final series = WatchSensorSummaries.heartRateSeries(
        threeSixty,
        _seriesStart,
        _seriesEnd,
      );
      expect(series, [
        for (var i = 0; i < 360; i++)
          (tMs: 1000 * (i + 1), bpm: 60.0 + (i % 100)),
      ]);

      final threeSixtyOne = [
        for (var i = 0; i < 361; i++) sr(60.0 + (i % 100), i + 1, sequence: i),
      ];
      final thinned = WatchSensorSummaries.heartRateSeries(
        threeSixtyOne,
        _seriesStart,
        _seriesEnd,
      );
      expect(thinned, isNotNull);
      expect(thinned!.length, lessThanOrEqualTo(360));
      expect(thinned.length, greaterThanOrEqualTo(2));
      for (var i = 1; i < thinned.length; i++) {
        expect(thinned[i].tMs, greaterThanOrEqualTo(thinned[i - 1].tMs));
      }
    });

    WatchSensorSampleRecord srMs(double bpm, int ms, int sequence) =>
        WatchSensorSampleRecord(
          recordId: 'ms-$ms-$sequence',
          sessionId: 's',
          recordedAt: _seriesStart.add(Duration(milliseconds: ms)),
          kind: WatchSensorKind.heartRate,
          value: bpm,
          sequence: sequence,
        );

    test('S-34801i exactly 360 uneven readings are never merged', () {
      // Two readings a millisecond apart would share a bucket if 360 were
      // thinned; 360 travel one point each.
      final samples = [
        srMs(100, 1000, 0),
        srMs(101, 1001, 1),
        for (var i = 0; i < 358; i++) srMs(110, 2000 + i * 1000, i + 2),
      ];
      final series = WatchSensorSummaries.heartRateSeries(
        samples,
        _seriesStart,
        _seriesEnd,
      );
      expect(series, hasLength(360));
      expect(series![0], (tMs: 1000, bpm: 100.0));
      expect(series[1], (tMs: 1001, bpm: 101.0));
    });

    test('S-34801j a bucket sends its mean time and its mean bpm, rounded', () {
      // Two tight clusters, 361 readings: each lands in one bucket.
      // Cluster 1: 181 readings at 1000..1180 ms, bpm 100,101 alternating
      // (91 x 100 + 90 x 101 = 18190 over 181 = 100.4972 -> 100.5), mean time
      // 1090 ms. Cluster 2: 180 readings at 3000000..3000179 ms, bpm 120, mean
      // time 3000089.5 ms -> 3000090.
      final samples = [
        for (var i = 0; i < 181; i++) srMs(i.isEven ? 100 : 101, 1000 + i, i),
        for (var i = 0; i < 180; i++) srMs(120, 3000000 + i, 181 + i),
      ];
      final series = WatchSensorSummaries.heartRateSeries(
        samples,
        _seriesStart,
        _seriesEnd,
      );
      expect(series, [(tMs: 1090, bpm: 100.5), (tMs: 3000090, bpm: 120.0)]);
    });

    test('S-34801h a thousand readings at one instant give null', () {
      final samples = [
        for (var i = 0; i < 1000; i++) sr(60.0 + (i % 100), 5, sequence: i),
      ];
      expect(
        WatchSensorSummaries.heartRateSeries(samples, _seriesStart, _seriesEnd),
        isNull,
        reason: 'one bucket is one point, and one point is no series',
      );
    });
  });

  group('S-34802 the engine sends the series on a completed end only', () {
    Future<void> storeReadings(_Rig rig, {required int readings}) async {
      final minutes = [1, 5, 10, 20];
      final values = [100, 120, 140, 110];
      for (var i = 0; i < readings; i++) {
        await rig.engine.appendSensorSample(
          kind: WatchSensorKind.heartRate,
          value: values[i].toDouble(),
          recordedAt: _t0.add(Duration(minutes: minutes[i])),
        );
      }
    }

    test(
      'S-34802a a completed own session carries the series and the old keys',
      () async {
        final rig = _Rig(validate: false);
        await rig.start();
        await storeReadings(rig, readings: 4);
        await rig.engine.appendObservation(
          _setEntry(
            'e1',
            slot: 'slotA',
            exercise: 'exA',
            at: _t0.add(const Duration(minutes: 2)),
          ),
        );
        await rig.engine.appendObservation(
          _setEntry(
            'e2',
            slot: 'slotA',
            exercise: 'exA',
            at: _t0.add(const Duration(minutes: 6)),
          ),
        );
        await rig.engine.appendObservation(
          _setEntry(
            'e3',
            slot: 'slotB',
            exercise: 'exB',
            at: _t0.add(const Duration(minutes: 12)),
          ),
        );
        rig.clock.advance(const Duration(minutes: 30));
        await rig.engine.finishSession();

        final end = rig.sessionEnd(rig.engine.session!.sessionId)!;
        expect(end['heartRate'], [
          {'tMs': 60000, 'bpm': 100.0},
          {'tMs': 300000, 'bpm': 120.0},
          {'tMs': 600000, 'bpm': 140.0},
          {'tMs': 1200000, 'bpm': 110.0},
        ]);
        expect(end['avgHeartRateBpm'], 117.5);
        expect(end['maxHeartRateBpm'], 140);
        final blocks = end['setBlockHeartRates']! as List;
        expect(blocks, hasLength(2));
        expect(blocks[0], {
          'sessionExerciseId': 'slotA',
          'exerciseId': 'exA',
          'startedAt': '2026-01-05T10:00:00.000Z',
          'endedAt': '2026-01-05T10:06:00.000Z',
          'avgHeartRateBpm': 110,
          'maxHeartRateBpm': 120,
        });
        expect(blocks[1], {
          'sessionExerciseId': 'slotB',
          'exerciseId': 'exB',
          'startedAt': '2026-01-05T10:06:00.000Z',
          'endedAt': '2026-01-05T10:12:00.000Z',
          'avgHeartRateBpm': 140,
          'maxHeartRateBpm': 140,
        });
      },
    );

    test('S-34802b an abandoned session sends no series', () async {
      final rig = _Rig(validate: false);
      await rig.start();
      await storeReadings(rig, readings: 4);
      rig.clock.advance(const Duration(minutes: 30));
      await rig.engine.abandonSession();

      final end = rig.sessionEnd(rig.engine.session!.sessionId)!;
      expect(end.containsKey('heartRate'), isFalse);
    });

    test('S-34802c a session the phone discarded sends no series', () async {
      final rig = _Rig(validate: false);
      await rig.start();
      await storeReadings(rig, readings: 4);
      rig.clock.advance(const Duration(minutes: 30));
      expect(
        await rig.engine.applyMessage({
          'protocolVersion': SyncProtocolValidator.protocolVersion,
          'messageId': 'msg-discard-1',
          'sessionId': rig.engine.session!.sessionId,
          'type': 'session_lifecycle',
          'origin': 'phone',
          'sentAt': utcIso(_t0.add(const Duration(minutes: 30))),
          'payload': <String, Object?>{
            'state': 'abandoned',
            'at': utcIso(_t0.add(const Duration(minutes: 30))),
          },
        }),
        isTrue,
      );

      final end = rig.sessionEnd(rig.engine.session!.sessionId)!;
      expect(end['status'], 'abandoned');
      expect(end.containsKey('heartRate'), isFalse);
    });

    test('S-34802d a followed completed session carries its series', () async {
      final rig = _Rig(validate: false);
      await rig.start(source: 'phone');
      await storeReadings(rig, readings: 4);
      rig.clock.advance(const Duration(minutes: 30));
      await rig.engine.finishSession();

      final end = rig.sessionEnd(rig.engine.session!.sessionId)!;
      expect(end['followed'], true);
      expect(end['heartRate'], hasLength(4));
    });

    test('S-34802e one reading or none sends no series', () async {
      final one = _Rig(validate: false);
      await one.start();
      await storeReadings(one, readings: 1);
      one.clock.advance(const Duration(minutes: 30));
      await one.engine.finishSession();
      expect(
        one.sessionEnd(one.engine.session!.sessionId)!.containsKey('heartRate'),
        isFalse,
      );

      final none = _Rig(validate: false);
      await none.start();
      none.clock.advance(const Duration(minutes: 30));
      await none.engine.finishSession();
      expect(
        none
            .sessionEnd(none.engine.session!.sessionId)!
            .containsKey('heartRate'),
        isFalse,
      );
    });
  });

  group(
    'S-34804 the emission validator accepts a completed end with a series',
    () {
      test('the engine\'s own frames pass the schemas', () async {
        final validator = _validator();
        final rig = _Rig();
        await rig.start();
        await rig.engine.appendSensorSample(
          kind: WatchSensorKind.heartRate,
          value: 100,
          recordedAt: _t0.add(const Duration(minutes: 1)),
        );
        await rig.engine.appendSensorSample(
          kind: WatchSensorKind.heartRate,
          value: 120,
          recordedAt: _t0.add(const Duration(minutes: 5)),
        );
        await rig.engine.appendSensorSample(
          kind: WatchSensorKind.heartRate,
          value: 140,
          recordedAt: _t0.add(const Duration(minutes: 10)),
        );
        await rig.engine.appendSensorSample(
          kind: WatchSensorKind.heartRate,
          value: 110,
          recordedAt: _t0.add(const Duration(minutes: 20)),
        );
        rig.clock.advance(const Duration(minutes: 30));
        await rig.engine.finishSession();

        expect(
          rig
              .sessionEnd(rig.engine.session!.sessionId)!
              .containsKey('heartRate'),
          isTrue,
        );
        for (final frame in rig.emitted) {
          if (frame['type'] != 'observations_up') continue;
          final rejections = validator.validateEnvelope(frame);
          expect(
            rejections,
            isEmpty,
            reason: 'a wrist frame the schemas refused: ${frame['messageId']}',
          );
        }
      });
    },
  );
}
