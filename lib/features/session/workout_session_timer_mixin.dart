part of 'workout_session_screen.dart';

/// Timer mixin for [WorkoutSessionScreen].
///
/// Owns all per-effort timer UI state (maps keyed by `$effortId-$entryIndex`)
/// and all timer lifecycle methods: toggle, tick, pause, freeze, persist, reset.
///
/// Added to [_WorkoutSessionScreenState] via `with WorkoutSessionTimerMixin`.
/// Because this is a `mixin on State<WorkoutSessionScreen>`, all mixin methods
/// have access to `widget`, `mounted`, and `setState` from [State].
mixin WorkoutSessionTimerMixin on State<WorkoutSessionScreen> {
  // ── Abstract dependencies provided by _WorkoutSessionScreenState ──────────

  List<Map<String, dynamic>> get _exercises;
  int get _currentSet;
  Timer? get _ticker;
  Map<String, int> get _lastRestPingFiredAt;

  String _getEffortKind(String effortId);
  Map<String, dynamic>? _getEntryData(String effortId, int entryIndex);
  TimedInstance? _getTimedInstance(String effortId, int entryIndex);
  RoundInstance? _getRoundInstance(String effortId, int entryIndex);

  // ── Per-effort timer UI state ─────────────────────────────────────────────

  /// Active [Timer] periodic ticks for each effort entry.
  final Map<String, Timer?> _effortTimers = {};

  /// Whether each effort timer is currently running.
  final Map<String, bool> _effortRunning = {};

  /// Elapsed seconds display cache (derived from wall-clock on each tick).
  final Map<String, int> _effortElapsed = {};

  /// Whether the expiry alert was already fired for this entry.
  final Map<String, bool> _effortAlerted = {};

  /// Target seconds for countdown / expiry check.
  final Map<String, int> _effortTargetDuration = {};

  /// Keys for round-state transitions in-flight (debounce double-taps).
  final Set<String> _pendingRoundTransitions = {};

  /// Keys for timed-state transitions in-flight (debounce double-taps).
  final Set<String> _pendingTimedTransitions = {};

  /// Keys for effort entries whose timer has been started at least once and
  /// has not yet been logged (reset). Cleared by [_resetTimerState].
  /// Used to prevent starting a second concurrent timer.
  final Set<String> _inProgressKeys = {};

  bool get _isAppInForeground {
    final state = WidgetsBinding.instance.lifecycleState;
    if (state == null) return true;
    return state != AppLifecycleState.inactive &&
        state != AppLifecycleState.paused &&
        state != AppLifecycleState.detached;
  }

  /// Returns the first in-progress timer key that is NOT [currentKey],
  /// or null if no other timer is in-progress.
  String? _getAnotherInProgressKey(String currentKey) {
    for (final key in _inProgressKeys) {
      if (key != currentKey) return key;
    }
    return null;
  }

  /// Eagerly clears stale entries from [_inProgressKeys] for efforts whose
  /// timer has already expired by wall-clock time but whose periodic tick has
  /// not yet fired (user navigated faster than the tick interval), and for
  /// efforts already persisted as finished.
  ///
  /// Must be called inside `_toggleEffortTimer` before the in-progress-lock
  /// check so that a stale key never blocks the next entry from starting.
  void _drainStaleInProgressKeys() {
    // Snapshot the set: _handleEffortTimerExpired modifies _inProgressKeys.
    for (final key in List.of(_inProgressKeys)) {
      final sep = key.lastIndexOf('-');
      if (sep <= 0 || sep >= key.length - 1) continue;
      final effortId = key.substring(0, sep);
      final entryIndex = int.tryParse(key.substring(sep + 1));
      if (entryIndex == null) continue;
      final effortKind = _getEffortKind(effortId);
      if (effortKind == 'round') {
        final round = _getRoundInstance(effortId, entryIndex);
        if (round == null) continue;
        if (round.state == RoundState.finished) {
          _inProgressKeys.remove(key);
        } else if (round.plannedDurationSecs > 0 &&
            (round.elapsedMs / 1000).round() >= round.plannedDurationSecs) {
          // Wall-clock expired before the next tick. Fire the expiry handler
          // now; _effortAlerted guards against double-execution.
          _handleEffortTimerExpired(
            effortId,
            entryIndex,
            effortKind,
            round.plannedDurationSecs,
            playAlert: _noticedOnTime(
              (round.elapsedMs / 1000).round() - round.plannedDurationSecs,
            ),
          );
        }
      } else if (effortKind == 'timed' || effortKind == 'drill') {
        final instance = _getTimedInstance(effortId, entryIndex);
        if (instance == null) continue;
        if (instance.state == TimedState.finished) {
          _inProgressKeys.remove(key);
        } else {
          final targetSecs = _getEffortTargetDuration(
            effortId,
            entryIndex,
            effortKind,
          );
          if (targetSecs > 0 &&
              (instance.elapsedMs / 1000).round() >= targetSecs) {
            _handleEffortTimerExpired(
              effortId,
              entryIndex,
              effortKind,
              targetSecs,
              playAlert: _noticedOnTime(
                (instance.elapsedMs / 1000).round() - targetSecs,
              ),
            );
          }
        }
      }
    }
  }

  /// Plan 273: an expiry noticed more than a few seconds after it happened
  /// (the phone was locked) was already announced by the scheduled
  /// notification, so the in-app alert stays quiet instead of repeating it.
  bool _noticedOnTime(int lateBySecs) => lateBySecs <= 3;

  // ── Timer restore from persisted state ───────────────────────────────────

  /// Restore timer UI state from persisted [TimedInstance] and [RoundInstance]
  /// records after [_loadExercises()] fetches live data.
  ///
  /// Called from inside the [setState] block of [_loadExercises] so all map
  /// writes happen in a single synchronous batch before the next frame.
  void _restoreTimerStateFromPersisted(List<Map<String, dynamic>> exercises) {
    for (final exercise in exercises) {
      final effortId = exercise['id'] as String;
      final effortKind = exercise['effortKind'] as String? ?? 'set';
      final entries = exercise['entries'] as List<Map<String, dynamic>>? ?? [];

      if (effortKind == 'timed' || effortKind == 'drill') {
        for (int i = 0; i < entries.length; i++) {
          final timerKey = '$effortId-$i';
          final instance = _getTimedInstance(effortId, i);
          if (instance == null) continue;

          _effortTargetDuration[timerKey] = instance.targetDurationSecs;

          switch (instance.state) {
            case TimedState.active:
              final elapsedSecs = (instance.elapsedMs / 1000).round();
              final targetSecs = instance.targetDurationSecs;
              if (targetSecs > 0 && elapsedSecs >= targetSecs) {
                // Plan 241: it ended at its target, whenever it is noticed.
                unawaited(
                  widget.workoutState.finishTimedEntry(
                    effortId,
                    i,
                    expiredAfterSecs: targetSecs,
                  ),
                );
                _effortElapsed[timerKey] = targetSecs;
                _effortAlerted[timerKey] = true;
              } else {
                _effortElapsed[timerKey] = elapsedSecs;
                _effortRunning[timerKey] ??= false;
                _inProgressKeys.add(timerKey);
              }
            case TimedState.paused:
              _effortElapsed[timerKey] = (instance.elapsedMs / 1000).round();
              _effortRunning[timerKey] = false;
              _inProgressKeys.add(timerKey);
            case TimedState.finished:
              _effortElapsed[timerKey] = instance.actualDurationSecs;
              _effortAlerted[timerKey] = instance.targetDurationSecs > 0;
            case TimedState.notStarted:
              _effortElapsed[timerKey] = 0;
          }
        }
      } else if (effortKind == 'round') {
        for (int i = 0; i < entries.length; i++) {
          final timerKey = '$effortId-$i';
          final round = _getRoundInstance(effortId, i);
          if (round == null) continue;

          _effortTargetDuration[timerKey] = round.plannedDurationSecs;

          switch (round.state) {
            case RoundState.active:
              final elapsedMs = round.elapsedMs;
              final elapsedSecs = (elapsedMs / 1000).round();
              if (elapsedSecs >= round.plannedDurationSecs) {
                unawaited(widget.workoutState.completeRound(effortId, i));
                _effortElapsed[timerKey] = round.plannedDurationSecs;
                _effortAlerted[timerKey] = true;
              } else {
                _effortElapsed[timerKey] = elapsedSecs;
                _effortRunning[timerKey] ??= false;
                _inProgressKeys.add(timerKey);
              }
            case RoundState.paused:
              _effortElapsed[timerKey] = (round.elapsedMs / 1000).round();
              _effortRunning[timerKey] = false;
              _inProgressKeys.add(timerKey);
            case RoundState.finished:
              _effortElapsed[timerKey] = round.actualDurationSecs;
              _effortAlerted[timerKey] = round.completed;
            case RoundState.notStarted:
              _effortElapsed[timerKey] = 0;
          }
        }
      }
    }
  }

  // ── Timer state helpers ───────────────────────────────────────────────────

  /// Reset all timer UI state for a specific effort entry.
  /// Called after logging a set to prepare for the next entry.
  void _resetTimerState(String effortId, int entryIndex) {
    final timerKey = '$effortId-$entryIndex';
    _effortTimers[timerKey]?.cancel();
    _effortRunning[timerKey] = false;
    _cancelEffortExpiryNotification();
    _effortElapsed[timerKey] = 0;
    _effortTargetDuration.remove(timerKey);
    _effortAlerted[timerKey] = false;
    _inProgressKeys.remove(timerKey);
  }

  /// Drops the timer UI state of every interval the persisted data now holds
  /// as finished (plan 43a D-4): a watch-logged interval fills the phone's
  /// unfinished one, so a ticker the phone had running for that position has
  /// nothing left to count. Intervals still running stay untouched; a key whose
  /// instance is gone is left alone (a reload may be in flight).
  void _dropFinishedTimerState() {
    final keys = {..._effortTimers.keys, ..._effortRunning.keys, ..._inProgressKeys};
    for (final key in keys) {
      final sep = key.lastIndexOf('-');
      if (sep <= 0 || sep >= key.length - 1) continue;
      final effortId = key.substring(0, sep);
      final entryIndex = int.tryParse(key.substring(sep + 1));
      if (entryIndex == null) continue;
      final kind = _getEffortKind(effortId);
      final finished = switch (kind) {
        'round' => _getRoundInstance(effortId, entryIndex)?.state == RoundState.finished,
        'timed' || 'drill' => _getTimedInstance(effortId, entryIndex)?.state == TimedState.finished,
        _ => false,
      };
      if (finished) {
        _resetTimerState(effortId, entryIndex);
        continue;
      }
      // An interval the phone gave back to the wrist's stop (plan 244) is "not
      // started" again, but the ticker, the frozen digits and the in-progress
      // lock this screen built for it would stay. A start the phone's own tap
      // is still writing is "not started" for a moment too: it is left alone.
      final pending = kind == 'round'
          ? _pendingRoundTransitions.contains(key)
          : _pendingTimedTransitions.contains(key);
      final handedBack = !pending &&
          switch (kind) {
            'round' => _getRoundInstance(effortId, entryIndex)?.state == RoundState.notStarted,
            'timed' || 'drill' => _getTimedInstance(effortId, entryIndex)?.state == TimedState.notStarted,
            _ => false,
          };
      if (handedBack &&
          (_inProgressKeys.contains(key) ||
              _effortRunning[key] == true ||
              _effortTimers[key]?.isActive == true)) {
        _resetTimerState(effortId, entryIndex);
      }
    }
  }

  /// Starts the timer UI state of every displayed interval the persisted data
  /// now holds as running or paused (plan 43b2 D-4): the watch started it, so
  /// no tap on this screen created its ticker, its running flag or its place in
  /// the in-progress lock. An interval that already has a live ticker, and every
  /// interval that is not running or paused, is left alone.
  void _adoptRunningTimerState() {
    for (final exercise in _exercises) {
      final effortId = exercise['id'] as String;
      final effortKind = _getEffortKind(effortId);
      if (effortKind != 'timed' &&
          effortKind != 'drill' &&
          effortKind != 'round') {
        continue;
      }
      final count = effortKind == 'round'
          ? widget.workoutState.getRoundsForEffort(effortId).length
          : widget.workoutState.getTimedInstancesForEffort(effortId).length;
      for (var i = 0; i < count; i++) {
        final key = '$effortId-$i';
        final bool active;
        final bool paused;
        final int elapsedMs;
        final int targetSecs;
        if (effortKind == 'round') {
          final round = _getRoundInstance(effortId, i);
          if (round == null) continue;
          active = round.state == RoundState.active;
          paused = round.state == RoundState.paused;
          elapsedMs = round.elapsedMs;
          targetSecs = round.plannedDurationSecs;
        } else {
          final instance = _getTimedInstance(effortId, i);
          if (instance == null) continue;
          active = instance.state == TimedState.active;
          paused = instance.state == TimedState.paused;
          elapsedMs = instance.elapsedMs;
          targetSecs = instance.targetDurationSecs;
        }
        if (active || paused) {
          // A round counts from the length its persisted instance holds now (the
          // watch's, once adopted). A timed or hold interval's persisted target
          // is wiped when it starts, so one the watch started drops the cache
          // entry and the entry data governs. One the phone started itself
          // (already in the in-progress lock) keeps the target dialled before
          // the start, which no persisted record holds any more.
          if (effortKind == 'round') {
            _effortTargetDuration[key] = targetSecs;
          } else if (!_inProgressKeys.contains(key)) {
            _effortTargetDuration.remove(key);
          }
        }
        if (active) {
          if (_effortTimers[key]?.isActive == true) continue;
          _effortElapsed[key] = (elapsedMs / 1000).round();
          _effortRunning[key] = true;
          _inProgressKeys.add(key);
          _effortTimers[key]?.cancel();
          _effortTimers[key] = Timer.periodic(
            _kTimerUpdateInterval,
            (_) => _onEffortTick(effortId, i),
          );
          // An open-ended interval has nothing to schedule, and scheduling with a
          // zero target would cancel another interval's notification.
          if (_getEffortTargetDuration(effortId, i, effortKind) > 0) {
            _scheduleEffortExpiryNotification(
              effortId,
              i,
              effortKind,
              playSound: !_isAppInForeground,
            );
          }
        } else if (paused) {
          _effortTimers[key]?.cancel();
          _effortElapsed[key] = (elapsedMs / 1000).round();
          _effortRunning[key] = false;
          _inProgressKeys.add(key);
        }
      }
    }
  }

  /// Entry [deletedIndex] of [effortId] was deleted. Timer UI state is keyed by
  /// position, so drop that entry's state (and its ticker) and move every later
  /// entry's state, and its live ticker, down one place, the way the persisted
  /// instances were re-indexed. Without this the next set shows the deleted
  /// set's elapsed time and a ticker keeps writing an index that is gone.
  /// Forgets every per-entry timer and progress key of an exercise that is
  /// being removed whole (plan 269): running tickers stop and an expiry
  /// notification for a running one is cancelled.
  void _dropTimerStateForEffort(String effortId) {
    final prefix = '$effortId-';
    var hadRunning = false;
    for (final key in _effortTimers.keys.toList()) {
      if (key.startsWith(prefix)) _effortTimers.remove(key)?.cancel();
    }
    for (final key in _effortRunning.keys.toList()) {
      if (key.startsWith(prefix) && _effortRunning.remove(key) == true) {
        hadRunning = true;
      }
    }
    _effortElapsed.removeWhere((k, _) => k.startsWith(prefix));
    _effortAlerted.removeWhere((k, _) => k.startsWith(prefix));
    _effortTargetDuration.removeWhere((k, _) => k.startsWith(prefix));
    _inProgressKeys.removeWhere((k) => k.startsWith(prefix));
    _pendingRoundTransitions.removeWhere((k) => k.startsWith(prefix));
    _pendingTimedTransitions.removeWhere((k) => k.startsWith(prefix));
    if (hadRunning) _cancelEffortExpiryNotification();
  }

  void _rekeyTimerStateAfterDelete(String effortId, int deletedIndex) {
    final prefix = '$effortId-';
    int? indexOf(String key) => key.startsWith(prefix)
        ? int.tryParse(key.substring(prefix.length))
        : null;

    final indexes = <int>{};
    for (final key in [
      ..._effortTimers.keys,
      ..._effortRunning.keys,
      ..._effortElapsed.keys,
      ..._effortAlerted.keys,
      ..._effortTargetDuration.keys,
      ..._inProgressKeys,
      ..._pendingRoundTransitions,
      ..._pendingTimedTransitions,
    ]) {
      final index = indexOf(key);
      if (index != null && index >= deletedIndex) indexes.add(index);
    }

    for (final index in indexes.toList()..sort()) {
      final from = '$prefix$index';
      final ticker = _effortTimers.remove(from);
      final running = _effortRunning.remove(from);
      final elapsed = _effortElapsed.remove(from);
      final alerted = _effortAlerted.remove(from);
      final target = _effortTargetDuration.remove(from);
      final inProgress = _inProgressKeys.remove(from);
      _pendingRoundTransitions.remove(from);
      _pendingTimedTransitions.remove(from);
      ticker?.cancel();

      if (index == deletedIndex) {
        if (running == true) _cancelEffortExpiryNotification();
        continue;
      }

      final to = '$prefix${index - 1}';
      if (running != null) _effortRunning[to] = running;
      if (elapsed != null) _effortElapsed[to] = elapsed;
      if (alerted != null) _effortAlerted[to] = alerted;
      if (target != null) _effortTargetDuration[to] = target;
      if (inProgress) _inProgressKeys.add(to);
      if (running == true) {
        _effortTimers[to] = Timer.periodic(
          _kTimerUpdateInterval,
          (_) => _onEffortTick(effortId, index - 1),
        );
      }
    }
  }

  void _scheduleEffortExpiryNotification(
    String effortId,
    int entryIndex,
    String effortKind, {
    bool playSound = true,
  }) {
    final targetSeconds = _getEffortTargetDuration(
      effortId,
      entryIndex,
      effortKind,
    );
    if (targetSeconds <= 0) {
      _cancelEffortExpiryNotification();
      return;
    }

    final timerKey = '$effortId-$entryIndex';
    final elapsedSeconds = _effortElapsed[timerKey] ?? 0;
    final remainingSeconds = targetSeconds - elapsedSeconds;
    if (remainingSeconds <= 0) {
      _cancelEffortExpiryNotification();
      return;
    }

    final fireAtMs =
        DateTime.now().millisecondsSinceEpoch + (remainingSeconds * 1000);
    unawaited(
      widget.restNotificationService.scheduleEffortTimerExpiry(
        fireAtMs: fireAtMs,
        soundId: widget.settingsState.effortTimerSound,
        playSound: playSound,
      ),
    );
  }

  void _cancelEffortExpiryNotification() {
    unawaited(widget.restNotificationService.cancelEffortTimerNotification());
  }

  void _resyncEffortExpiryForLifecycle({required bool appInForeground}) {
    if (appInForeground) {
      _cancelEffortExpiryNotification();
      return;
    }

    String? activeTimerKey;
    for (final entry in _effortRunning.entries) {
      if (entry.value == true) {
        activeTimerKey = entry.key;
        break;
      }
    }
    if (activeTimerKey == null) {
      _cancelEffortExpiryNotification();
      return;
    }

    final sep = activeTimerKey.lastIndexOf('-');
    if (sep <= 0 || sep == activeTimerKey.length - 1) {
      _cancelEffortExpiryNotification();
      return;
    }
    final effortId = activeTimerKey.substring(0, sep);
    final entryIndex = int.tryParse(activeTimerKey.substring(sep + 1));
    if (entryIndex == null) {
      _cancelEffortExpiryNotification();
      return;
    }

    final effortKind = _getEffortKind(effortId);
    _scheduleEffortExpiryNotification(
      effortId,
      entryIndex,
      effortKind,
      playSound: true,
    );
  }

  int _getEffortTargetDuration(
    String effortId,
    int entryIndex,
    String effortKind,
  ) {
    final timerKey = '$effortId-$entryIndex';
    final cachedTarget = _effortTargetDuration[timerKey];
    if (cachedTarget != null) return cachedTarget;
    final entry = _getEntryData(effortId, entryIndex);
    if (entry == null) return 0;
    switch (effortKind) {
      case 'timed':
      case 'drill':
        return entry['duration'] as int? ?? 0;
      case 'round':
        return entry['round-duration'] as int? ?? 0;
      default:
        return 0;
    }
  }

  bool _isEffortExpired(String effortId, int entryIndex, String effortKind) {
    if (effortKind == 'timed' || effortKind == 'drill') {
      final instance = _getTimedInstance(effortId, entryIndex);
      if (instance?.state == TimedState.finished) return true;
    }
    final timerKey = '$effortId-$entryIndex';
    final target = _getEffortTargetDuration(effortId, entryIndex, effortKind);
    final elapsed = _effortElapsed[timerKey] ?? 0;
    final isRunning = _effortRunning[timerKey] ?? false;
    return target > 0 && elapsed >= target && !isRunning;
  }

  void _resetEffortAlertState(String effortId, int entryIndex) {
    final timerKey = '$effortId-$entryIndex';
    _effortAlerted[timerKey] = false;
  }

  void _handleEffortTimerExpired(
    String effortId,
    int entryIndex,
    String effortKind,
    int targetSeconds, {
    bool playAlert = true,
  }) {
    final timerKey = '$effortId-$entryIndex';
    if (_effortAlerted[timerKey] == true) return;

    _effortAlerted[timerKey] = true;
    _effortElapsed[timerKey] = targetSeconds;
    _cancelEffortExpiryNotification();

    if (mounted) setState(() {});

    if (effortKind == 'round') {
      _effortTimers[timerKey]?.cancel();
      _effortRunning[timerKey] = false;
      // Clear the in-progress lock so the next round can be started.
      // Without this, _isSetLogged returns true once completeRound resolves,
      // the UI shows "LOGGED" (skipping the Log Round button), and the user
      // navigates forward via the arrow — never calling _logSet/_resetTimerState.
      // The stale key then blocks _toggleEffortTimer for the next round entry.
      _inProgressKeys.remove(timerKey);
      if (playAlert) {
        unawaited(
          widget.timerAlertService.fireEffortTimerAlert(
            widget.settingsState.effortTimerSound,
          ),
        );
      }
      // After auto-expiry, open a rest for the NEXT entry (entryIndex + 1).
      // The manual `_logSet` path records a rest for `_currentSet` (which is
      // `entryIndex + 1` for the just-logged entry). Mirroring that contract
      // here is what makes the rest overlay chip appear when a period ends
      // itself — the original bug was that auto-expiry only completed the
      // round without recording the rest.
      final nextEntryIndex = entryIndex + 1;
      final restStartMs = DateTime.now().millisecondsSinceEpoch;
      widget.workoutState.completeRound(effortId, entryIndex).then((_) {
        if (!mounted) return;
        // Plan 241: the rest began when the round really ended, which is
        // earlier than now when the app noticed late (a locked phone).
        final endMs =
            _getRoundInstance(effortId, entryIndex)?.finishedAtMs ??
            restStartMs;
        unawaited(
          widget.workoutState.recordRestStart(
            effortId,
            nextEntryIndex,
            atMs: endMs,
          ),
        );
        unawaited(
          widget.restNotificationService.scheduleRestPings(
            restStartMs: endMs,
            intervalSecs: widget.settingsState.restPingInterval,
            soundId: widget.settingsState.restPingSound,
            playSound: !_isAppInForeground,
          ),
        );
      });
    } else {
      _effortTimers[timerKey]?.cancel();
      _effortRunning[timerKey] = false;
      // Clear the in-progress lock for timed/drill auto-expiry (parity with
      // the round path above). Without this, navigating forward via the arrow
      // after a timed entry auto-completes leaves a stale key that blocks
      // starting the next interval.
      _inProgressKeys.remove(timerKey);
      if (playAlert) {
        unawaited(
          widget.timerAlertService.fireEffortTimerAlert(
            widget.settingsState.effortTimerSound,
          ),
        );
      }
      // Parity with the round path: record a rest for the next entry and
      // schedule rest pings so the rest overlay chip appears after a timed
      // or drill entry auto-completes. The manual `_logSet` path does the
      // same; without this, a timed interval that finishes itself leaves
      // no rest indicator for the user to see.
      final nextEntryIndex = entryIndex + 1;
      final restStartMs = DateTime.now().millisecondsSinceEpoch;
      widget.workoutState
          .finishTimedEntry(
            effortId,
            entryIndex,
            expiredAfterSecs: targetSeconds,
          )
          .then((_) {
        if (!mounted) return;
        // Plan 255: the entry is finished now, so a list tile that is on stage
        // (the user went back while the hold ran) shows its new count and mark.
        setState(() {});
        // Plan 241: finished and resting from the real end, not from the
        // instant the app noticed.
        final endMs =
            _getTimedInstance(effortId, entryIndex)?.finishedAtMs ??
            restStartMs;
        unawaited(
          widget.workoutState.recordRestStart(
            effortId,
            nextEntryIndex,
            atMs: endMs,
          ),
        );
        unawaited(
          widget.restNotificationService.scheduleRestPings(
            restStartMs: endMs,
            intervalSecs: widget.settingsState.restPingInterval,
            soundId: widget.settingsState.restPingSound,
            playSound: !_isAppInForeground,
          ),
        );
      });
    }
  }

  // ── Timer toggle / tick ───────────────────────────────────────────────────

  void _toggleEffortTimer(String effortId) {
    final entryIndex = _currentSet - 1;
    final timerKey = '$effortId-$entryIndex';
    final effortKind = _getEffortKind(effortId);

    if (effortKind == 'round') {
      final round = _getRoundInstance(effortId, entryIndex);
      if (round == null) return;
      if (_pendingRoundTransitions.contains(timerKey) &&
          round.state != RoundState.paused) {
        return;
      }
      if (round.state == RoundState.paused) {
        _pendingRoundTransitions.remove(timerKey);
      }

      switch (round.state) {
        case RoundState.finished:
          return;
        case RoundState.active:
          _effortElapsed[timerKey] = (round.elapsedMs / 1000).round();
          _pendingRoundTransitions.add(timerKey);
          _effortTimers[timerKey]?.cancel();
          _effortRunning[timerKey] = false;
          _cancelEffortExpiryNotification();
          if (mounted) setState(() {});
          widget.workoutState
              .pauseRound(effortId, entryIndex)
              .whenComplete(() => _pendingRoundTransitions.remove(timerKey));
        case RoundState.paused:
          _pendingRoundTransitions.add(timerKey);
          _effortRunning[timerKey] = true;
          _effortTimers[timerKey]?.cancel();
          _effortTimers[timerKey] = Timer.periodic(
            _kTimerUpdateInterval,
            (_) => _onEffortTick(effortId, entryIndex),
          );
          _scheduleEffortExpiryNotification(
            effortId,
            entryIndex,
            effortKind,
            playSound: !_isAppInForeground,
          );
          if (mounted) setState(() {});
          widget.workoutState
              .resumeRound(effortId, entryIndex)
              .whenComplete(() => _pendingRoundTransitions.remove(timerKey));
        case RoundState.notStarted:
          // Drain any stale keys for efforts that have wall-clock expired but
          // whose periodic tick hasn't fired yet (user navigated faster than
          // the tick interval). Must run before the in-progress-lock check.
          _drainStaleInProgressKeys();
          // In-progress lock: block if another set's timer is already running.
          final otherKey = _getAnotherInProgressKey(timerKey);
          if (otherKey != null) {
            if (mounted) {
              OmniMessage.show(
                context,
                "Another set is still in progress. Pause or finish it before starting a new timer.",
              );
            }
            return;
          }

          _inProgressKeys.add(timerKey);
          _pendingRoundTransitions.add(timerKey);
          _effortRunning[timerKey] = true;
          _effortTimers[timerKey]?.cancel();
          _effortTimers[timerKey] = Timer.periodic(
            _kTimerUpdateInterval,
            (_) => _onEffortTick(effortId, entryIndex),
          );
          _scheduleEffortExpiryNotification(
            effortId,
            entryIndex,
            effortKind,
            playSound: !_isAppInForeground,
          );
          if (mounted) setState(() {});

          unawaited(widget.restNotificationService.cancelRestNotifications());
          _lastRestPingFiredAt.remove(effortId);
          widget.workoutState
              .startRound(effortId, entryIndex)
              .whenComplete(() => _pendingRoundTransitions.remove(timerKey));
      }
      return;
    }

    final instance = _getTimedInstance(effortId, entryIndex);
    if (instance == null) return;
    if (_pendingTimedTransitions.contains(timerKey) &&
        instance.state != TimedState.paused) {
      return;
    }
    if (instance.state == TimedState.paused) {
      _pendingTimedTransitions.remove(timerKey);
    }

    switch (instance.state) {
      case TimedState.finished:
        return;
      case TimedState.active:
        _effortElapsed[timerKey] = (instance.elapsedMs / 1000).round();
        _pendingTimedTransitions.add(timerKey);
        _effortTimers[timerKey]?.cancel();
        _effortRunning[timerKey] = false;
        _cancelEffortExpiryNotification();
        if (mounted) setState(() {});
        widget.workoutState
            .pauseTimedEntry(effortId, entryIndex)
            .whenComplete(() => _pendingTimedTransitions.remove(timerKey));
      case TimedState.paused:
        _pendingTimedTransitions.add(timerKey);
        _effortRunning[timerKey] = true;
        _effortTimers[timerKey]?.cancel();
        _effortTimers[timerKey] = Timer.periodic(
          _kTimerUpdateInterval,
          (_) => _onEffortTick(effortId, entryIndex),
        );
        _scheduleEffortExpiryNotification(
          effortId,
          entryIndex,
          effortKind,
          playSound: !_isAppInForeground,
        );
        if (mounted) setState(() {});
        widget.workoutState
            .resumeTimedEntry(effortId, entryIndex)
            .whenComplete(() => _pendingTimedTransitions.remove(timerKey));
      case TimedState.notStarted:
        // Drain stale keys before the in-progress-lock check (same reason as
        // the round notStarted branch above).
        _drainStaleInProgressKeys();
        // In-progress lock: block if another set's timer is already running.
        final otherKey = _getAnotherInProgressKey(timerKey);
        if (otherKey != null) {
          if (mounted) {
            OmniMessage.show(
              context,
              "Another set is still in progress. Pause or finish it before starting a new timer.",
            );
          }
          return;
        }

        _inProgressKeys.add(timerKey);
        _pendingTimedTransitions.add(timerKey);
        _effortRunning[timerKey] = true;
        _effortTimers[timerKey]?.cancel();
        _effortTimers[timerKey] = Timer.periodic(
          _kTimerUpdateInterval,
          (_) => _onEffortTick(effortId, entryIndex),
        );
        _scheduleEffortExpiryNotification(
          effortId,
          entryIndex,
          effortKind,
          playSound: !_isAppInForeground,
        );
        if (mounted) setState(() {});

        unawaited(widget.restNotificationService.cancelRestNotifications());
        _lastRestPingFiredAt.remove(effortId);
        // The dialled target stays cached: the started instance persists a zero
        // target, so a resync after a watch write could not recover it.
        widget.workoutState
            .startTimedEntry(effortId, entryIndex)
            .whenComplete(() => _pendingTimedTransitions.remove(timerKey));
    }
  }

  void _onEffortTick(String effortId, int entryIndex) {
    final session = widget.workoutState.currentSession;
    if (session == null || session.endedAtMs != null) return;

    final timerKey = '$effortId-$entryIndex';
    final effortKind = _getEffortKind(effortId);
    final targetSeconds = _getEffortTargetDuration(
      effortId,
      entryIndex,
      effortKind,
    );

    final int elapsed;
    if (effortKind == 'round') {
      if (_pendingRoundTransitions.contains(timerKey)) return;
      final round = _getRoundInstance(effortId, entryIndex);
      if (round == null || round.state != RoundState.active) return;
      elapsed = (round.elapsedMs / 1000).round();
    } else {
      if (_pendingTimedTransitions.contains(timerKey)) return;
      final instance = _getTimedInstance(effortId, entryIndex);
      if (instance == null || instance.state != TimedState.active) return;
      elapsed = (instance.elapsedMs / 1000).round();
    }

    if (targetSeconds > 0 && elapsed >= targetSeconds) {
      _handleEffortTimerExpired(
        effortId,
        entryIndex,
        effortKind,
        targetSeconds,
        playAlert: _noticedOnTime(elapsed - targetSeconds),
      );
      return;
    }

    if (mounted) {
      setState(() {
        _effortElapsed[timerKey] = elapsed;
      });
    }
  }

  // ── Session finish / freeze ───────────────────────────────────────────────

  /// Cancels all effort [Timer]s and marks every key as not running.
  /// Also cancels the global [_ticker]. Call before finishing or discarding.
  void _freezeAllLocalTimers() {
    _ticker?.cancel();
    for (final timer in _effortTimers.values) {
      timer?.cancel();
    }
    for (final key in _effortTimers.keys) {
      _effortRunning[key] = false;
    }
  }

  /// Ends any in-progress round/timed/drill timers and persists elapsed to
  /// the repository. Must be called before navigating away (e.g. Finish Workout).
  Future<void> _persistActiveEffortTimers() async {
    for (final exercise in _exercises) {
      final effortId = exercise['id'] as String;
      final effortKind = exercise['effortKind'] as String? ?? 'set';
      if (effortKind != 'round' &&
          effortKind != 'timed' &&
          effortKind != 'drill') {
        continue;
      }

      final entries = exercise['entries'] as List<Map<String, dynamic>>? ?? [];
      for (int i = 0; i < entries.length; i++) {
        final timerKey = '$effortId-$i';

        if (effortKind == 'round') {
          final round = _getRoundInstance(effortId, i);
          if (round != null &&
              (round.state == RoundState.active ||
                  round.state == RoundState.paused)) {
            await widget.workoutState.endRoundEarly(effortId, i);
          }
        } else {
          final instance = _getTimedInstance(effortId, i);
          if (instance != null &&
              (instance.state == TimedState.active ||
                  instance.state == TimedState.paused)) {
            await widget.workoutState.finishTimedEntry(effortId, i);
          }
        }

        _effortAlerted[timerKey] = false;
      }
    }
  }
}
