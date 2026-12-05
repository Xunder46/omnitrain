/// The wrist's own distance: raw location fixes in, a monotonic total out (plan
/// 334, D-33401). A port of Apple's `WatchDistanceTracker.swift`, so a walk reads
/// the same distance on both watches.
///
/// One rule shapes it: a fix is either accepted or ignored, never corrected. A
/// wrist reports positions it cannot honour (an 80 m accuracy in a doorway, a
/// hop between two cell towers, the same instant twice) and the honest answer is
/// to leave the total where it was. Every gate below is a reason to add nothing,
/// and a refused fix leaves the reference where it was.
library;

import 'dart:math' as math;

import 'watch_route_keeper.dart';

class WatchDistanceTracker {
  /// A fix the platform is less sure of than this is refused outright.
  static const double maxAccuracyMeters = 30.0;

  /// Metres per second above which a step is a jump, not a person.
  static const double maxSpeedMetersPerSecond = 20.0;

  /// The least a wrist has to move before it counts: a still wrist drifts a
  /// metre or two, and the floor scales with the fix's own accuracy.
  static const double movementFloorMeters = 2.0;

  double _total = 0;
  WatchRoutePoint? _reference;

  /// Metres covered since the tracker was made. Only ever grows.
  double get totalMeters => _total;

  /// Takes one raw fix and returns the new total when the fix added to it, and
  /// null when it adds nothing: it is the origin, the platform is unsure of it,
  /// it is not newer than the last accepted one, it arrived too fast to be a
  /// person, or the wrist did not move far enough for the reading to mean
  /// anything.
  double? accept(WatchRoutePoint fix) {
    if (!fix.latitude.isFinite ||
        !fix.longitude.isFinite ||
        !fix.accuracyMeters.isFinite ||
        fix.accuracyMeters < 0 ||
        fix.accuracyMeters > maxAccuracyMeters) {
      return null;
    }

    final last = _reference;
    if (last == null) {
      _reference = fix;
      return null;
    }

    final elapsed = fix.at.difference(last.at).inMicroseconds / 1e6;
    if (elapsed <= 0) return null;

    final distance = WatchRouteKeeper.haversineMeters(
      last.latitude,
      last.longitude,
      fix.latitude,
      fix.longitude,
    );
    if (distance / elapsed > maxSpeedMetersPerSecond) return null;

    // The floor scales with the fix's own accuracy: a metre of drift on a 10 m
    // fix is noise, while a slow creep of 2.2 m on a 3 m fix is real.
    if (distance < math.max(movementFloorMeters, 0.5 * fix.accuracyMeters)) {
      return null;
    }

    _total += distance;
    _reference = fix;
    return _total;
  }
}
