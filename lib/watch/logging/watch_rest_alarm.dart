/// The Dart half of the native rest ping (plan 336, D-33601..D-33604).
///
/// With the wrist down nothing ticks the rest screen, so the ping cannot depend
/// on it. The shell tells a native scheduler (the workout's foreground service)
/// which rest is running and the phone's Rest Ping interval, and the native half
/// vibrates at each multiple. This file holds the channel client and the small
/// piece that decides WHEN to tell it, once per change of plan.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The rest the native scheduler is told about: the rest row, its effective
/// start in epoch milliseconds (pauses already taken out) and the interval in
/// whole seconds.
typedef WatchRestAlarmPlan = ({
  String restId,
  int startedAtMs,
  int intervalSeconds,
});

/// One ping the native scheduler played while the screen was not ticking.
@immutable
class WatchNativePing {
  const WatchNativePing({required this.boundarySeconds, required this.lateMs});

  /// The multiple of the interval the ping stands for, in whole seconds of the
  /// rest.
  final int boundarySeconds;

  /// How many milliseconds after its due instant it was played.
  final int lateMs;
}

abstract interface class WatchRestAlarmChannel {
  /// Arms (or replaces) the native schedule. True only when the native half
  /// accepted it; a missing native half, a refusal or an error answers false.
  Future<bool> arm({required int startedAtMs, required int intervalSeconds});

  /// Cancels the native schedule. Never throws.
  Future<void> disarm();

  /// The pings played since the last call (the native half empties its list).
  /// Never throws; an unreadable answer is an empty list.
  Future<List<WatchNativePing>> fires();
}

/// The platform channel `omnitrain/wear_rest`, answered by the Wear build's
/// Kotlin. A build without it fails every call with a missing-plugin error,
/// which reads as "not armed", so the screen keeps pinging as before.
class WearRestAlarmChannel implements WatchRestAlarmChannel {
  const WearRestAlarmChannel({MethodChannel channel = _channelOfRecord})
    : _channel = channel;

  static const MethodChannel _channelOfRecord = MethodChannel(
    'omnitrain/wear_rest',
  );

  final MethodChannel _channel;

  @override
  Future<bool> arm({
    required int startedAtMs,
    required int intervalSeconds,
  }) async {
    try {
      final answer = await _channel.invokeMethod<bool>('arm', {
        'startedAtMs': startedAtMs,
        'intervalSeconds': intervalSeconds,
      });
      return answer == true;
    } on Object {
      return false;
    }
  }

  @override
  Future<void> disarm() async {
    try {
      await _channel.invokeMethod<void>('disarm');
    } on Object {
      // Nothing armed is the same as disarmed.
    }
  }

  @override
  Future<List<WatchNativePing>> fires() async {
    try {
      final answer = await _channel.invokeMethod<List<Object?>>('fires');
      if (answer == null) return const [];
      final pings = <WatchNativePing>[];
      for (final item in answer) {
        if (item is! Map) continue;
        final boundary = item['boundarySeconds'];
        final late = item['lateMs'];
        if (boundary is! num || late is! num) continue;
        pings.add(
          WatchNativePing(
            boundarySeconds: boundary.toInt(),
            lateMs: late.toInt(),
          ),
        );
      }
      return pings;
    } on Object {
      return const [];
    }
  }
}

/// Keeps the native schedule in step with the running rest.
///
/// [sync] is cheap and idempotent: the shell calls it every second and on every
/// change, and only a plan that differs from the last one sent reaches the
/// channel. The channel calls run one at a time, in order.
class WatchRestAlarm {
  WatchRestAlarm(
    this._channel, {
    required void Function(WatchNativePing) onFire,
    DateTime Function()? clock,
  }) : _onFire = onFire,
       _clock = clock ?? DateTime.now;

  /// A plan the native half did not accept is asked again at most this many
  /// times, not sooner than [retryGap] apart (the workout service may not be up
  /// yet after a relaunch adopts the workout); then the screen's own ping stays.
  static const int maxRetries = 5;
  static const Duration retryGap = Duration(seconds: 2);

  final WatchRestAlarmChannel _channel;
  final void Function(WatchNativePing ping) _onFire;
  final DateTime Function() _clock;

  int _retries = 0;
  int _inFlight = 0;
  DateTime? _lastAsk;

  /// The last plan asked for (null: none), compared without waiting for the
  /// channel.
  WatchRestAlarmPlan? _wanted;
  bool _armed = false;
  Future<void> _lane = Future<void>.value();

  /// Whether the native half answered that it holds the current plan. The rest
  /// screen skips its own tap while this is true (D-33603).
  bool get isArmed => _armed;

  /// The end of every call made so far; a test waits on it.
  @visibleForTesting
  Future<void> get settled => _lane;

  /// Makes the native schedule match [plan] (null: none).
  void sync(WatchRestAlarmPlan? plan) {
    if (plan == _wanted) {
      // The same plan: only a plan the native half has not accepted yet is
      // asked again, a few times and not in quick succession.
      if (plan == null || _armed || _inFlight > 0 || _retries >= maxRetries) {
        return;
      }
      final last = _lastAsk;
      if (last != null && _clock().difference(last) < retryGap) return;
      _retries++;
    } else {
      _wanted = plan;
      _retries = 0;
      if (plan == null) _armed = false;
    }
    _lastAsk = _clock();
    _inFlight++;
    _enqueue(() => _apply(plan));
  }

  /// Reads the pings the native half played and hands each to the log hook.
  /// Called when the app resumes.
  Future<void> collect() {
    _enqueue(_drain);
    return _lane;
  }

  void _enqueue(Future<void> Function() step) {
    _lane = _lane.then((_) => step()).catchError((Object error) {
      debugPrint('OmniTrain wrist rest alarm: $error');
    });
  }

  Future<void> _apply(WatchRestAlarmPlan? plan) async {
    try {
      // A schedule that is about to be replaced or cancelled hands over what it
      // played first, so no ping is lost to the swap.
      await _drain();
      if (plan == null) {
        await _channel.disarm();
        _armed = false;
        return;
      }
      _armed = await _channel.arm(
        startedAtMs: plan.startedAtMs,
        intervalSeconds: plan.intervalSeconds,
      );
    } finally {
      _inFlight--;
    }
  }

  Future<void> _drain() async {
    for (final ping in await _channel.fires()) {
      _onFire(ping);
    }
  }
}
