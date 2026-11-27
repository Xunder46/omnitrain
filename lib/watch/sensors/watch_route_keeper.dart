/// The rules for which GPS fixes enter a Wear workout's route, and whether the
/// route is kept when the workout ends (plan 326a). A port of the Apple wrist's
/// `WatchRouteKeeper.swift` (plans 68 and 76), pure Dart: the recorder feeds it
/// fixes and takes the saved points when measuring stops.
///
/// Every gate is a reason to accept nothing, and a rejected fix is never
/// corrected and never becomes the reference. Unlike the Apple keeper, which
/// hands Health batches of ten, this one keeps the whole accepted route in
/// memory (about 1,800 points an hour at the 2 s / 3 m cadence), because the
/// phone is given the route in one piece when the session ends.
library;

import 'dart:math' as math;

/// One GPS fix the route may take.
class WatchRoutePoint {
  const WatchRoutePoint({
    required this.latitude,
    required this.longitude,
    required this.accuracyMeters,
    required this.at,
  });

  /// Degrees, -90..90.
  final double latitude;

  /// Degrees, -180..180.
  final double longitude;

  /// The fix's horizontal accuracy in metres.
  final double accuracyMeters;

  /// When the fix was taken (UTC wall clock).
  final DateTime at;
}

/// What the keeper decided when its workout closed.
enum WatchRouteVerdict {
  /// No fix was accepted (never opened, or no usable fix).
  none,

  /// The route qualifies: hand its points on.
  save,

  /// Fixes were accepted but the route does not qualify (a treadmill, a
  /// standing workout, a single fix): throw it away.
  discard,
}

/// The verdict at close and, for [WatchRouteVerdict.save] on the first close,
/// the thinned points.
class WatchRouteResult {
  const WatchRouteResult(this.verdict, this.points);

  final WatchRouteVerdict verdict;

  /// Empty unless [verdict] is [WatchRouteVerdict.save] and this is the first
  /// close.
  final List<WatchRoutePoint> points;
}

/// The straight-line distance in metres between two coordinates.
typedef WatchRouteDistance =
    double Function(double lat1, double lon1, double lat2, double lon2);

class WatchRouteKeeper {
  WatchRouteKeeper({WatchRouteDistance? distance})
    : _distance = distance ?? haversineMeters;

  /// No fix less accurate than this enters the route.
  static const double maxAccuracyMeters = 50.0;

  /// No fix more than this many metres per second from the last accepted one.
  static const double maxSpeedMetersPerSecond = 20.0;

  /// A route is kept only when an accepted point got at least this far from the
  /// first one (exactly this counts).
  static const double minimumSpreadMeters = 50.0;

  /// A saved route longer than this is thinned.
  static const int maxPoints = 1000;

  final WatchRouteDistance _distance;

  bool _open = false;
  DateTime _beganAt = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
  final List<WatchRoutePoint> _points = [];
  double _farthest = 0;
  WatchRouteVerdict? _closed;

  /// How many fixes have been accepted since [open].
  int get acceptedCount => _points.length;

  /// Starts a fresh route for a workout that began at [beganAt]. Everything
  /// from an earlier workout is dropped.
  void open(DateTime beganAt) {
    _open = true;
    _beganAt = beganAt;
    _points.clear();
    _farthest = 0;
    _closed = null;
  }

  /// Whether [point] entered the route. False when the keeper is not open or a
  /// gate refused the point.
  bool accept(WatchRoutePoint point) {
    if (!_open) return false;
    if (!point.latitude.isFinite ||
        !point.longitude.isFinite ||
        point.latitude < -90 ||
        point.latitude > 90 ||
        point.longitude < -180 ||
        point.longitude > 180) {
      return false;
    }
    final accuracy = point.accuracyMeters;
    if (!accuracy.isFinite || accuracy < 0 || accuracy > maxAccuracyMeters) {
      return false;
    }
    if (point.at.isBefore(_beganAt)) return false;

    if (_points.isNotEmpty) {
      final last = _points.last;
      if (!point.at.isAfter(last.at)) return false;
      final seconds = point.at.difference(last.at).inMicroseconds / 1000000.0;
      final step = _distance(
        last.latitude,
        last.longitude,
        point.latitude,
        point.longitude,
      );
      if (step / seconds > maxSpeedMetersPerSecond) return false;
    }

    _points.add(point);
    final first = _points.first;
    final spread = _distance(
      first.latitude,
      first.longitude,
      point.latitude,
      point.longitude,
    );
    if (spread > _farthest) _farthest = spread;
    return true;
  }

  /// Ends the route. The first close decides and, for a route worth keeping,
  /// returns its thinned points; a second close answers the same verdict with
  /// no points.
  WatchRouteResult close() {
    final earlier = _closed;
    if (earlier != null) return WatchRouteResult(earlier, const []);
    _open = false;
    final verdict = _verdictNow();
    _closed = verdict;
    final kept = verdict == WatchRouteVerdict.save
        ? thin(List<WatchRoutePoint>.of(_points))
        : const <WatchRoutePoint>[];
    _points.clear();
    return WatchRouteResult(verdict, kept);
  }

  /// What [close] would answer now, without closing: the keeper stays open and
  /// a later fix is still accepted (plan 327, D-32705). After a close it answers
  /// the closed verdict with no points.
  WatchRouteResult peek() {
    final earlier = _closed;
    if (earlier != null) return WatchRouteResult(earlier, const []);
    final verdict = _verdictNow();
    return WatchRouteResult(
      verdict,
      verdict == WatchRouteVerdict.save
          ? thin(List<WatchRoutePoint>.of(_points))
          : const <WatchRoutePoint>[],
    );
  }

  WatchRouteVerdict _verdictNow() {
    if (_points.isEmpty) return WatchRouteVerdict.none;
    if (_points.length >= 2 && _farthest >= minimumSpreadMeters) {
      return WatchRouteVerdict.save;
    }
    return WatchRouteVerdict.discard;
  }

  /// [points] reduced to at most [maxPoints]: the first, the last and every
  /// k-th between, with the smallest k that fits, in order.
  static List<WatchRoutePoint> thin(List<WatchRoutePoint> points) {
    if (points.length <= maxPoints) return points;
    final last = points.length - 1;
    var k = 2;
    while ((last / k).ceil() + 1 > maxPoints) {
      k++;
    }
    return [for (var i = 0; i < last; i += k) points[i], points[last]];
  }

  /// Great-circle distance on a sphere of radius 6,371,000 m.
  static double haversineMeters(
    double lat1,
    double lon1,
    double lat2,
    double lon2,
  ) {
    const radius = 6371000.0;
    final p1 = lat1 * math.pi / 180;
    final p2 = lat2 * math.pi / 180;
    final dp = (lat2 - lat1) * math.pi / 180;
    final dl = (lon2 - lon1) * math.pi / 180;
    final h =
        math.pow(math.sin(dp / 2), 2) +
        math.cos(p1) * math.cos(p2) * math.pow(math.sin(dl / 2), 2);
    return 2 * radius * math.asin(math.sqrt(h));
  }
}
