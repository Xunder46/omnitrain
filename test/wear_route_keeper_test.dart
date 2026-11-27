// Tests for the Wear route keeper's gates, close verdicts and thinning:
// plan 326a S-32601 (which fixes enter the route), S-32602 (the verdict at
// close) and S-32603 (thinning a long saved route). Pure Dart, plain test().
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/watch/sensors/watch_route_keeper.dart';

const base = 51.5;
const lon = -0.1;
final began = DateTime.utc(2026, 11, 25, 10);

WatchRoutePoint p(
  double dLat,
  int sec, {
  double acc = 5,
  double? latitude,
  double? longitude,
}) => WatchRoutePoint(
  latitude: latitude ?? base + dLat,
  longitude: longitude ?? lon,
  accuracyMeters: acc,
  at: began.add(Duration(seconds: sec)),
);

WatchRouteKeeper opened() {
  final keeper = WatchRouteKeeper();
  keeper.open(began);
  return keeper;
}

// A route of [n] fixes, 3 s apart, along the same meridian.
List<WatchRoutePoint> route(int n, {double stepDegrees = 0}) =>
    List.generate(n, (i) => p(stepDegrees * i, i * 3));

void main() {
  group('S-32601 gates', () {
    test('S-32601 accuracy 50.0 enters; 50.1, -1 and NaN refused', () {
      final k = opened();
      expect(k.accept(p(0, 0, acc: 50.0)), isTrue);
      expect(k.acceptedCount, 1);
      expect(k.accept(p(0, 1, acc: 50.1)), isFalse);
      expect(k.accept(p(0, 2, acc: -1)), isFalse);
      expect(k.accept(p(0, 3, acc: double.nan)), isFalse);
      expect(k.acceptedCount, 1);
    });

    test('S-32601 coordinates out of range or NaN refused', () {
      final k = opened();
      expect(k.accept(p(0, 0, latitude: 91)), isFalse);
      expect(k.accept(p(0, 0, latitude: -91)), isFalse);
      expect(k.accept(p(0, 0, longitude: 181)), isFalse);
      expect(k.accept(p(0, 0, longitude: -181)), isFalse);
      expect(k.accept(p(0, 0, latitude: double.nan)), isFalse);
      expect(k.acceptedCount, 0);
    });

    test('S-32601 a fix before began refused; began itself accepted', () {
      final k = opened();
      expect(k.accept(p(0, -1)), isFalse);
      expect(k.accept(p(0, 0)), isTrue);
      expect(k.acceptedCount, 1);
    });

    test('S-32601 a fix not later than the last accepted refused', () {
      final k = opened();
      expect(k.accept(p(0, 5)), isTrue);
      expect(k.accept(p(0, 5)), isFalse);
      expect(k.accept(p(0, 4)), isFalse);
      expect(k.accept(p(0, 6)), isTrue);
      expect(k.acceptedCount, 2);
    });

    test('S-32601 19.46 m/s enters; 22.24 m/s refused', () {
      final k = opened();
      expect(k.accept(p(0, 0)), isTrue);
      expect(k.accept(p(0.00035, 2)), isTrue); // 38.92 m in 2 s
      expect(k.accept(p(0.00075, 4)), isFalse); // 44.48 m from B in 2 s
      expect(k.acceptedCount, 2);
    });

    test('S-32601 the speed is measured from the last accepted fix, not the first', () {
      final k = opened();
      expect(k.accept(p(0, 0)), isTrue); // A
      expect(k.accept(p(0.00090, 100)), isTrue); // B: 100 m in 100 s, 1 m/s
      // C: 44.48 m from B in 1 s = 44.5 m/s; from A it would be 144.5 m in
      // 101 s = 1.4 m/s, which a keeper that used the first fix would accept.
      expect(k.accept(p(0.00130, 101)), isFalse);
      expect(k.acceptedCount, 2);
    });

    test('S-32601 a refused fix never becomes the reference', () {
      final k = opened();
      expect(k.accept(p(0, 0)), isTrue); // A
      expect(k.accept(p(0.00040, 2)), isFalse); // R: 44.48 m in 2 s
      expect(k.accept(p(0.00035, 4)), isTrue); // D: 38.92 m from A in 4 s
      expect(k.acceptedCount, 2);

      final k2 = opened();
      expect(k2.accept(p(0, 0)), isTrue); // A
      expect(k2.accept(p(0.00040, 2)), isFalse); // R: 44.48 m in 2 s
      // F: 22.24 m from A in 3 s = 7.4 m/s (accepted from A); from the refused R
      // it would be 22.24 m in 1 s = 22.2 m/s (refused).
      expect(k2.accept(p(0.00020, 3)), isTrue);
      expect(k2.acceptedCount, 2);
    });

    test('S-32601 the first accepted fix is exempt from the speed rule', () {
      final k = opened();
      expect(k.accept(p(0.00046, 0)), isTrue);
      expect(k.acceptedCount, 1);
    });

    test(
      'S-32601 accept on an unopened keeper refuses; open drops old points',
      () {
        final k = WatchRouteKeeper();
        expect(k.accept(p(0, 0)), isFalse);
        k.open(began);
        expect(k.accept(p(0.00045, 0)), isTrue);
        expect(k.accept(p(0.00090, 40)), isTrue);
        expect(k.acceptedCount, 2);
        k.open(began);
        expect(k.acceptedCount, 0);
      },
    );
  });

  group('S-32602 verdicts', () {
    test('S-32602 never opened or opened with no fix: none', () {
      expect(WatchRouteKeeper().close().verdict, WatchRouteVerdict.none);
      expect(opened().close().verdict, WatchRouteVerdict.none);
    });

    test('S-32602 one fix: discard, points empty', () {
      final k = opened()..accept(p(0, 0));
      final result = k.close();
      expect(result.verdict, WatchRouteVerdict.discard);
      expect(result.points, isEmpty);
    });

    test('S-32602 two fixes 10.01 m apart: discard', () {
      final k = opened()..accept(p(0, 0));
      expect(k.accept(p(0.00009, 40)), isTrue);
      expect(k.close().verdict, WatchRouteVerdict.discard);
    });

    test('S-32602 two fixes 48.93 m apart: discard', () {
      final k = opened()..accept(p(0, 0));
      expect(k.accept(p(0.00044, 40)), isTrue);
      expect(k.close().verdict, WatchRouteVerdict.discard);
    });

    test('S-32602 injected distance exactly 50.0: save; 49.999: discard', () {
      final save = WatchRouteKeeper(distance: (a, b, c, d) => 50.0)
        ..open(began)
        ..accept(p(0, 0))
        ..accept(p(0, 60));
      final saved = save.close();
      expect(saved.verdict, WatchRouteVerdict.save);
      expect(saved.points.length, 2);

      final discard = WatchRouteKeeper(distance: (a, b, c, d) => 49.999)
        ..open(began)
        ..accept(p(0, 0))
        ..accept(p(0, 60));
      expect(discard.close().verdict, WatchRouteVerdict.discard);
    });

    test('S-32602 two fixes 50.04 m apart: save with the same points', () {
      final k = opened()..accept(p(0, 0));
      expect(k.accept(p(0.00045, 40)), isTrue);
      final result = k.close();
      expect(result.verdict, WatchRouteVerdict.save);
      expect(result.points.length, 2);
      expect(result.points[0].latitude, base);
      expect(result.points[0].at, began);
      expect(result.points[1].latitude, base + 0.00045);
      expect(result.points[1].at, began.add(const Duration(seconds: 40)));
    });

    test('S-32602 spread is measured from the first point, not the last', () {
      final k = opened();
      expect(k.accept(p(0, 0)), isTrue);
      expect(k.accept(p(0.00030, 10)), isTrue);
      expect(k.accept(p(0.00010, 20)), isTrue);
      expect(k.accept(p(0.00020, 30)), isTrue);
      expect(k.close().verdict, WatchRouteVerdict.discard);

      final back = opened();
      expect(back.accept(p(0, 0)), isTrue);
      expect(back.accept(p(0.00046, 10)), isTrue);
      expect(back.accept(p(0, 20)), isTrue);
      expect(back.close().verdict, WatchRouteVerdict.save);
    });

    test('S-32602 a second close answers the same verdict with no points', () {
      final k = opened()..accept(p(0, 0));
      expect(k.accept(p(0.00045, 40)), isTrue);
      final first = k.close();
      expect(first.verdict, WatchRouteVerdict.save);
      final again = k.close();
      expect(again.verdict, WatchRouteVerdict.save);
      expect(again.points, isEmpty);
      expect(first.points.length, 2);
    });
  });

  group('S-32603 thinning', () {
    test(
      'S-32603 4000 points thinned to at most 1000, first and last kept',
      () {
        final points = route(4000);
        final thinned = WatchRouteKeeper.thin(points);
        expect(thinned.length, lessThanOrEqualTo(1000));
        expect(identical(thinned.first, points.first), isTrue);
        expect(identical(thinned.last, points.last), isTrue);
        for (var i = 1; i < thinned.length; i++) {
          expect(thinned[i].at.isAfter(thinned[i - 1].at), isTrue);
        }
      },
    );

    test('S-32603 1001 points thinned, first and last kept', () {
      final points = route(1001);
      final thinned = WatchRouteKeeper.thin(points);
      expect(thinned.length, lessThanOrEqualTo(1000));
      expect(identical(thinned.first, points.first), isTrue);
      expect(identical(thinned.last, points.last), isTrue);
    });

    test('S-32603 1000 points unchanged; 999 unchanged', () {
      final points = route(1000);
      expect(identical(WatchRouteKeeper.thin(points), points), isTrue);
      final short = route(999);
      expect(identical(WatchRouteKeeper.thin(short), short), isTrue);
    });

    test('S-32603 a 3000-point saved route closes save, thinned to 1000', () {
      final k = opened();
      for (final point in route(3000, stepDegrees: 0.00005)) {
        expect(k.accept(point), isTrue);
      }
      final result = k.close();
      expect(result.verdict, WatchRouteVerdict.save);
      expect(result.points.length, lessThanOrEqualTo(1000));
      expect(result.points.first.at, began);
      expect(
        result.points.last.at,
        began.add(const Duration(seconds: 2999 * 3)),
      );
    });
  });

  group('S-32703 peek', () {
    test('S-32703 peek answers none with no fix, discard with one fix', () {
      final empty = opened();
      final none = empty.peek();
      expect(none.verdict, WatchRouteVerdict.none);
      expect(none.points, isEmpty);

      final one = opened()..accept(p(0, 0));
      final discard = one.peek();
      expect(discard.verdict, WatchRouteVerdict.discard);
      expect(discard.points, isEmpty);
    });

    test('S-32703 peek answers save with both points 50.04 m apart', () {
      final k = opened()..accept(p(0, 0));
      expect(k.accept(p(0.00045, 40)), isTrue);
      final peeked = k.peek();
      expect(peeked.verdict, WatchRouteVerdict.save);
      expect(peeked.points.length, 2);
      expect(peeked.points[0].latitude, base);
      expect(peeked.points[1].latitude, base + 0.00045);
    });

    test('S-32703 peek answers discard with no points 10.01 m apart', () {
      final k = opened()..accept(p(0, 0));
      expect(k.accept(p(0.00009, 40)), isTrue);
      final peeked = k.peek();
      expect(peeked.verdict, WatchRouteVerdict.discard);
      expect(peeked.points, isEmpty);
    });

    test('S-32703 peek leaves the keeper open: a later fix is accepted', () {
      final k = opened()..accept(p(0, 0));
      expect(k.accept(p(0.00045, 40)), isTrue);
      final peeked = k.peek();
      expect(peeked.verdict, WatchRouteVerdict.save);
      expect(k.accept(p(0.00090, 80)), isTrue);
      expect(k.acceptedCount, 3);
      final closed = k.close();
      expect(closed.verdict, WatchRouteVerdict.save);
      expect(closed.points.length, 3);
      expect(closed.points.last.latitude, base + 0.00090);
    });

    test('S-32703 peek after close answers the closed verdict with no points',
        () {
      final k = opened()..accept(p(0, 0));
      expect(k.accept(p(0.00045, 40)), isTrue);
      expect(k.close().verdict, WatchRouteVerdict.save);
      final peeked = k.peek();
      expect(peeked.verdict, WatchRouteVerdict.save);
      expect(peeked.points, isEmpty);
    });

    test('S-32703 peek of a saved route over 1000 accepted answers at most 1000',
        () {
      final k = opened();
      for (final point in route(1100, stepDegrees: 0.00005)) {
        expect(k.accept(point), isTrue);
      }
      final peeked = k.peek();
      expect(peeked.verdict, WatchRouteVerdict.save);
      expect(peeked.points.length, lessThanOrEqualTo(1000));
      // The keeper is still open: nothing was consumed.
      expect(k.acceptedCount, 1100);
    });
  });
}
