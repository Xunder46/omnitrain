/// The words the wrist uses when a sensor is silent for a reason it knows
/// (plan 319, D-31904). Wrist-only copy, not part of the shared contract; the
/// Apple wrist's twin is `WatchSensorNoticeCopy` in `WatchHealthAccess.swift`,
/// with its own words ("Health access", "Health workout").
library;

abstract final class WatchSensorNoticeCopy {
  static const String noHeartRate = 'No heart rate, sensor permission is off';
  static const String noDistance = 'No distance, location permission is off';
  static const String noWorkout = "Workout didn't start";
  static const String noHeartRateNoWorkout =
      'No heart rate, the workout did not start';

  /// The Start screen's Health line (plan 339, D-33902): Apple's sentence
  /// (`WatchHealthAccessCopy`) with the place changed to the watch's own
  /// settings, where a Wear user turns the permission back on.
  static const String healthAccessOff =
      "Health access is off. Turn it on in the watch's settings.";
}
