/// The wrist's "waiting for your phone" line (plan 322, D-32207): a port of the
/// Apple `deriveSyncNotice` (plan 51d). The wrist speaks always when the radio
/// says the phone is out of reach, and otherwise only once the oldest
/// unacknowledged entry has waited long enough that a receipt should have
/// arrived.
library;

import '../session/watch_records.dart';
import 'watch_phone_status.dart';

/// How long an entry may wait on a reachable (or not yet known) phone before the
/// wrist says so; a receipt normally lands within a second or two.
abstract final class WatchSyncNoticeCopy {
  static const Duration grace = Duration(seconds: 90);
}

/// The observations that count: a rest window is the wrist's own bookkeeping
/// between two efforts, not something the user logged, so it is neither counted
/// nor aged.
List<WatchObservationRecord> _logged(List<WatchObservationRecord> pending) => [
  for (final observation in pending)
    if (observation.kind != WatchObservationKind.rest) observation,
];

/// The line to show for [pending] (the observations the phone has not
/// acknowledged), or null when the wrist has nothing to say.
String? deriveSyncNotice({
  required List<WatchObservationRecord> pending,
  required WatchPhoneReachability reachability,
  required DateTime now,
}) {
  final logged = _logged(pending);
  if (logged.isEmpty) return null;
  if (reachability == WatchPhoneReachability.unreachable) {
    return WatchStartConnectionCopy.waiting(logged.length);
  }
  final oldest = logged
      .map((observation) => observation.recordedAt)
      .reduce((a, b) => a.isBefore(b) ? a : b);
  return now.difference(oldest) >= WatchSyncNoticeCopy.grace
      ? WatchStartConnectionCopy.waiting(logged.length)
      : null;
}

/// The instant the line will start to show for [pending] when it is not showing
/// yet, or null when nothing is waiting, or the phone is already known to be
/// out of reach (the line shows at once). The shell sets one one-shot timer for
/// it instead of an idle ticker.
DateTime? syncNoticeDeadline({
  required List<WatchObservationRecord> pending,
  required WatchPhoneReachability reachability,
}) {
  final logged = _logged(pending);
  if (logged.isEmpty) return null;
  if (reachability == WatchPhoneReachability.unreachable) return null;
  final oldest = logged
      .map((observation) => observation.recordedAt)
      .reduce((a, b) => a.isBefore(b) ? a : b);
  return oldest.add(WatchSyncNoticeCopy.grace);
}
