/// Pushes the phone's startable plans to the wrist whenever they change
/// (plan 357, D-35703..D-35707).
///
/// The plans only reached the wrist as the answer to a routines request, and a
/// wrist asks only while the phone is reachable, so a plan finished on the
/// phone kept showing on the wrist for hours. This listens to the states that
/// change plans, rebuilds the same `planned_down` frame the request handler
/// builds, and sends it when the list differs from the one last handed to the
/// radio. The frame is durable (see `WatchConnectivityTransport.isDurable`), so
/// a wrist that is out of reach gets the newest list when the OS meets it.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show Listenable;

import '../../core/platform/watch_delivery.dart';
import '../../core/platform/watch_transport.dart';
import '../../core/services/diagnostics_log.dart';
import '../../core/utils/watch_reference_sync.dart';
import '../../data/repositories/workout_repository.dart';

class WatchPlannedPush {
  WatchPlannedPush({
    required WorkoutRepository repository,
    required WatchTransport transport,
    DateTime Function()? clock,
    Duration debounce = const Duration(milliseconds: 400),
    void Function(Object error, StackTrace stack)? onFailure,
    DiagnosticsLog? diagnostics,
  }) : _repository = repository,
       _transport = transport,
       _clock = clock ?? DateTime.now,
       _debounce = debounce,
       _onFailure = onFailure,
       _diagnostics = diagnostics;

  final WorkoutRepository _repository;
  final WatchTransport _transport;
  final DateTime Function() _clock;
  final Duration _debounce;
  final void Function(Object error, StackTrace stack)? _onFailure;
  final DiagnosticsLog? _diagnostics;

  Listenable? _source;
  Timer? _window;
  bool _running = false;
  bool _again = false;

  /// The `plans` list, as JSON, the radio last took. Null until one was.
  String? _handedOver;

  /// Starts listening: every notification of [source] opens (or restarts) the
  /// debounce window.
  void bind(Listenable source) {
    _source?.removeListener(_changed);
    _source = source..addListener(_changed);
  }

  void dispose() {
    _source?.removeListener(_changed);
    _source = null;
    _window?.cancel();
    _window = null;
  }

  void _changed() {
    _window?.cancel();
    _window = Timer(_debounce, () => unawaited(flush()));
  }

  /// Runs one pass now. A pass that is already running asks for one more when
  /// it ends, so a change made while the radio is busy is never lost.
  Future<void> flush() async {
    if (_running) {
      _again = true;
      return;
    }
    _running = true;
    try {
      do {
        _again = false;
        await _pass();
      } while (_again);
    } finally {
      _running = false;
    }
  }

  Future<void> _pass() async {
    try {
      final frame = await WatchReferenceSync.buildPlannedDown(
        repository: _repository,
        generatedAt: _clock(),
      );
      final plans = jsonEncode((frame['payload']! as Map)['plans']);
      if (plans == _handedOver) return;
      final delivery = await _transport.send(frame);
      _diagnostics?.note('planned_push', detail: delivery.name);
      if (delivery != WatchDelivery.undelivered) _handedOver = plans;
    } catch (error, stack) {
      _onFailure?.call(error, stack);
    }
  }
}
