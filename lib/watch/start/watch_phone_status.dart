/// What the wrist knows about the phone's radio, and the words the Start
/// screen says about it (plan 322, D-32201). The words are the Apple wrist's
/// (`WatchStartPaths.swift`).
library;

/// Nothing yet, or one of the two answers the platform has given. A `bool`
/// cannot say "not asked yet", which is why this is not one: a sentence drawn
/// from a bool that starts false would say "not reachable" on every launch.
enum WatchPhoneReachability { unknown, reachable, unreachable }

/// The Start screen's words about the phone link.
abstract final class WatchStartConnectionCopy {
  static const String connectedLabel = 'Phone connected';
  static const String unreachableLabel = 'Phone not reachable';
  static const String syncingLabel = 'Syncing…';
  static const String syncNoAnswerLabel =
      'No answer from your phone. Open OmniTrain on it and try again.';

  /// Shown when the platform's phone link cannot be used at all (Google Play
  /// services missing): the Apple wrist's `linkUnavailableLabel` (plan 335).
  static const String linkUnavailableLabel =
      'Phone link unavailable. Restart the watch app.';

  /// The line for entries the phone has not acknowledged.
  static String waiting(int count) => count == 1
      ? '1 entry waiting for your phone'
      : '$count entries waiting for your phone';
}

/// The one status line about the phone, or nothing.
class WatchPhoneStatus {
  const WatchPhoneStatus(this.reachability);

  final WatchPhoneReachability reachability;

  /// The sentence about the phone, or null when nothing honest can be said:
  /// only an observed answer earns one.
  String? get sentence => switch (reachability) {
    WatchPhoneReachability.unknown => null,
    WatchPhoneReachability.reachable => WatchStartConnectionCopy.connectedLabel,
    WatchPhoneReachability.unreachable =>
      WatchStartConnectionCopy.unreachableLabel,
  };
}
