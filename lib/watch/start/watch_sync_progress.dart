/// Whether the wrist is still waiting on the phone's answer to a sync (plan
/// 322, D-32205): a port of the Apple `WatchSyncProgress` (plan 55).
///
/// `WatchSyncOrchestrator.sync` awaits only the sends; the phone's replies
/// arrive later through `receive`. So "still syncing" cannot be read from the
/// request: it is derived from the arrivals, and capped so a phone that never
/// answers cannot leave the wrist spinning.
library;

/// The window's lengths and the reply types, in one place so the app and the
/// suite read the same numbers.
abstract final class WatchSyncProgressCopy {
  /// How long the wrist waits after the newest reply before calling the sync
  /// finished.
  static const Duration quiet = Duration(seconds: 2);

  /// The longest a sync may show as running, whether or not anything arrives.
  static const Duration cap = Duration(seconds: 20);

  /// The message types that are a sync's replies. Anything else says nothing
  /// about the sync being finished.
  static const Set<String> replyTypes = {
    'preferences_down',
    'routines_down',
    'foods_down',
    'exercises_down',
    'session_snapshot',
    'bests_down',
    'water_down',
  };
}

/// Whether a sync is running, derived from the clock and the replies that have
/// arrived since it began. The clock is injected so a test drives the window by
/// hand.
class WatchSyncProgress {
  WatchSyncProgress({DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;

  DateTime? _beganAt;
  DateTime? _newestReplyAt;
  bool _routinesArrived = false;

  /// Whether a sync is still running at [at] (default: the clock's now).
  ///
  /// Finished at the cap regardless of arrivals; otherwise finished once the
  /// routines have arrived and the newest reply has been quiet for
  /// [WatchSyncProgressCopy.quiet].
  bool isActive({DateTime? at}) {
    final now = at ?? _clock();
    final began = _beganAt;
    if (began == null) return false;
    if (now.difference(began) >= WatchSyncProgressCopy.cap) return false;
    final newest = _newestReplyAt;
    if (!_routinesArrived || newest == null) return true;
    return now.difference(newest) < WatchSyncProgressCopy.quiet;
  }

  /// Whether a sync began, is over, and never received the routines it asked
  /// for: only the cap ends such a sync, so this is "the phone never answered".
  bool endedWithoutAnswer({DateTime? at}) {
    final now = at ?? _clock();
    return _beganAt != null && !isActive(at: now) && !_routinesArrived;
  }

  /// Starts a sync, unless one is still running: a second request while the
  /// wrist is waiting continues the running one rather than restarting its
  /// window. A fresh begin forgets every earlier arrival.
  void begin({DateTime? at}) {
    final now = at ?? _clock();
    if (isActive(at: now)) return;
    _beganAt = now;
    _newestReplyAt = null;
    _routinesArrived = false;
  }

  /// Records one arriving message. Only a reply type counts, and only while the
  /// sync is running: a straggler after it finished must not revive it.
  void noteArrival(String type, {DateTime? at}) {
    final now = at ?? _clock();
    if (!isActive(at: now) ||
        !WatchSyncProgressCopy.replyTypes.contains(type)) {
      return;
    }
    _newestReplyAt = now;
    if (type == 'routines_down') _routinesArrived = true;
  }
}
