// The Wear wrist's distance tracker (plan 334): a Dart port of Apple's
// `WatchDistanceTracker` (`WatchDistanceTrackerTests.swift`), so the same walk
// reads the same distance on both watches.
//
// Plan: `docs/plans/2026-11-27-334-wear-distance-in-dart-plan/2026-11-27-334-wear-distance-in-dart-plan.md`.
//   S-33401 accepted fixes accumulate; accuracy gate; time order  (S-3200, S-3201, S-3205)
//   S-33402 a jump adds nothing and the reference stays           (S-3202)
//   S-33403 the floor scales with the fix's accuracy               (S-3203, S-3204, S-3220)
//
// Arithmetic (haversine on a 6,371,000 m sphere, the route keeper's formula):
// at 52 N, 0.0010 degrees of latitude is 111.195 m, 0.0020 is 222.390 m,
// 0.00002 is 2.224 m, 0.00005 is 5.560 m and 0.0003 is 33.358 m. Tolerance
// 0.01 m. Plain `test()`.

import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/watch/sensors/watch_distance_tracker.dart';
import 'package:omnitrain/watch/sensors/watch_route_keeper.dart';

final DateTime _t0 = DateTime.utc(2026, 11, 28, 9);

WatchRoutePoint _fix(
  double latitude, {
  required double accuracy,
  required double at,
  double longitude = 5.0,
}) => WatchRoutePoint(
  latitude: latitude,
  longitude: longitude,
  accuracyMeters: accuracy,
  at: _t0.add(Duration(milliseconds: (at * 1000).round())),
);

Matcher _near(double metres) => closeTo(metres, 0.01);

void main() {
  group('S-33401 accepted fixes accumulate, gated by accuracy and time', () {
    test('S-33401 testS3200: the first fix is the origin, steps add up', () {
      final tracker = WatchDistanceTracker();

      expect(tracker.accept(_fix(52.0000, accuracy: 5, at: 0)), isNull);
      expect(tracker.totalMeters, _near(0));

      expect(tracker.accept(_fix(52.0010, accuracy: 5, at: 30)), _near(111.195));
      expect(tracker.accept(_fix(52.0020, accuracy: 5, at: 60)), _near(222.390));
      expect(tracker.totalMeters, _near(222.390));
    });

    test('S-33401 testS3201: a worse fix is never an origin and never adds', () {
      final tracker = WatchDistanceTracker();

      expect(tracker.accept(_fix(52.0000, accuracy: 80, at: 0)), isNull);
      expect(tracker.accept(_fix(52.0000, accuracy: 80, at: 10)), isNull);
      expect(tracker.accept(_fix(52.0000, accuracy: 5, at: 20)), isNull,
          reason: 'the first accurate fix is the origin');

      expect(tracker.accept(_fix(52.0010, accuracy: -1, at: 30)), isNull);
      expect(tracker.accept(_fix(52.0010, accuracy: 31, at: 40)), isNull);
      expect(tracker.accept(_fix(52.0010, accuracy: double.nan, at: 45)), isNull);
      expect(tracker.totalMeters, _near(0));

      expect(
        tracker.accept(_fix(52.0010, accuracy: 30, at: 50)),
        _near(111.195),
        reason: 'accuracy 30 is still accepted, 31 is not',
      );
    });

    test('S-33401 a non-finite coordinate is refused', () {
      final tracker = WatchDistanceTracker();
      expect(tracker.accept(_fix(52.0, accuracy: 5, at: 0)), isNull);

      expect(tracker.accept(_fix(double.nan, accuracy: 5, at: 30)), isNull);
      expect(
        tracker.accept(_fix(52.001, longitude: double.infinity, accuracy: 5, at: 40)),
        isNull,
      );
      expect(tracker.totalMeters, _near(0));
    });

    test('S-33401 testS3205: a fix not after the last accepted one is ignored',
        () {
      final tracker = WatchDistanceTracker();
      expect(tracker.accept(_fix(52.0000, accuracy: 5, at: 0)), isNull);
      expect(tracker.accept(_fix(52.0010, accuracy: 5, at: 30)), _near(111.195));

      expect(tracker.accept(_fix(52.0020, accuracy: 5, at: 30)), isNull,
          reason: 'two fixes on one instant are one measurement');
      expect(tracker.accept(_fix(52.0020, accuracy: 5, at: 10)), isNull,
          reason: 'and time does not run backwards');
      expect(tracker.totalMeters, _near(111.195));
    });
  });

  group('S-33402 a jump adds nothing and the reference stays', () {
    test('S-33402 testS3202: 5 km in one second is a jump, not a person', () {
      final tracker = WatchDistanceTracker();
      expect(tracker.accept(_fix(52.0000, accuracy: 5, at: 0)), isNull);
      expect(tracker.accept(_fix(52.0010, accuracy: 5, at: 30)), _near(111.195));

      expect(tracker.accept(_fix(52.0450, accuracy: 5, at: 31)), isNull);

      expect(
        tracker.accept(_fix(52.0020, accuracy: 5, at: 60)),
        _near(222.390),
        reason: 'the reference did not move, so this step is from 52.0010',
      );
    });

    test('S-33402 just over 20 m/s is a jump, the same step later is not', () {
      // 0.00018 degrees is 20.015 m: over 20 m/s in one second, under in two.
      final fast = WatchDistanceTracker();
      expect(fast.accept(_fix(52.0000, accuracy: 3, at: 0)), isNull);
      expect(fast.accept(_fix(52.00018, accuracy: 3, at: 1)), isNull);
      expect(fast.totalMeters, _near(0));

      final ok = WatchDistanceTracker();
      expect(ok.accept(_fix(52.0000, accuracy: 3, at: 0)), isNull);
      expect(ok.accept(_fix(52.00018, accuracy: 3, at: 2)), _near(20.015));
    });
  });

  group('S-33403 the movement floor scales with the fix accuracy', () {
    test('S-33403 testS3203: a still wrist drifts and adds nothing', () {
      final tracker = WatchDistanceTracker();
      expect(tracker.accept(_fix(52.0000, accuracy: 10, at: 0)), isNull);

      for (var step = 1; step <= 10; step++) {
        final latitude = step.isEven ? 52.0 : 52.00002;
        expect(
          tracker.accept(_fix(latitude, accuracy: 10, at: step * 5.0)),
          isNull,
          reason: '2.224 m is under the max(2, 0.5 x 10) = 5 m floor',
        );
      }
      expect(tracker.totalMeters, _near(0));
    });

    test('S-33403 testS3204: a slow creep clears the floor and adds up', () {
      final tracker = WatchDistanceTracker();
      expect(tracker.accept(_fix(52.0000, accuracy: 3, at: 0)), isNull);

      expect(tracker.accept(_fix(52.00002, accuracy: 3, at: 30)), _near(2.224),
          reason: '2.224 m clears the max(2, 0.5 x 3) = 2 m floor');
      expect(tracker.accept(_fix(52.00004, accuracy: 3, at: 60)), _near(4.448),
          reason: 'the reference moved with the creep');
    });

    test('S-33403 testS3220: a 1.5 m step at 3 m accuracy is under the 2 m floor',
        () {
      // 0.0000135 degrees is 1.501 m.
      final tracker = WatchDistanceTracker();
      expect(tracker.accept(_fix(52.0000, accuracy: 3, at: 0)), isNull);
      expect(tracker.accept(_fix(52.0000135, accuracy: 3, at: 30)), isNull);
      expect(tracker.totalMeters, _near(0));
    });

    test('S-33403 testS3220: the floor is half the fix accuracy', () {
      final tracker = WatchDistanceTracker();
      expect(tracker.accept(_fix(52.0000, accuracy: 5, at: 0)), isNull);

      expect(
        tracker.accept(_fix(52.00005, accuracy: 20, at: 30)),
        isNull,
        reason: '5.560 m is under the max(2, 0.5 x 20) = 10 m floor',
      );
      expect(tracker.totalMeters, _near(0));

      expect(
        tracker.accept(_fix(52.0003, accuracy: 5, at: 60)),
        _near(33.358),
        reason: 'measured from the origin: the refused fix moved nothing',
      );
    });

    test('S-33403 a 4 m step at 10 m accuracy is under its 5 m floor', () {
      // 0.000036 degrees is 4.003 m.
      final tracker = WatchDistanceTracker();
      expect(tracker.accept(_fix(52.0000, accuracy: 10, at: 0)), isNull);
      expect(tracker.accept(_fix(52.000036, accuracy: 10, at: 30)), isNull);
      expect(tracker.totalMeters, _near(0));
    });
  });
}
