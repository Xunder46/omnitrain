/// Whether the watch is in its always-on (ambient) display, for the rest screen
/// (plan 336b, D-33609 and D-33610).
///
/// The platform half tells Dart over `omnitrain/wear_ambient`: Dart asks
/// `current` once, and the platform calls `changed` with a bool on every enter
/// and exit. Anything that is not a bool, or an error, reads as "not ambient",
/// so a watch without the observer behaves exactly as before.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Where ambient state comes from; a fake in tests, the platform channel on the wrist.
abstract interface class WatchAmbientSource {
  Future<bool> current();
  Stream<bool> changes();
}

class WearAmbientChannel implements WatchAmbientSource {
  WearAmbientChannel() {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'changed') _changes.add(call.arguments == true);
      return null;
    });
  }

  static const MethodChannel _channel = MethodChannel('omnitrain/wear_ambient');

  final StreamController<bool> _changes = StreamController<bool>.broadcast();

  @override
  Future<bool> current() async {
    try {
      return await _channel.invokeMethod<bool>('current') == true;
    } on Object {
      return false;
    }
  }

  @override
  Stream<bool> changes() => _changes.stream;
}

/// The ambient flag the rest screen listens to. Starts false; notifies only when the
/// value really changes (a [ValueNotifier] does that); a change heard before the first
/// answer to `current` wins over that answer.
class WatchAmbientState extends ValueNotifier<bool> {
  WatchAmbientState(this._source) : super(false);

  final WatchAmbientSource _source;
  StreamSubscription<bool>? _subscription;
  bool _heard = false;
  bool _disposed = false;

  Future<void> start() async {
    _subscription ??= _source.changes().listen(_hear);
    bool now;
    try {
      now = await _source.current();
    } on Object {
      now = false;
    }
    if (!_heard && !_disposed) value = now;
  }

  /// A change from the stream is the truth: it marks [start]'s answer as
  /// already beaten, whatever arrives first.
  void _hear(bool ambient) {
    if (_disposed) return;
    _heard = true;
    value = ambient;
  }

  @override
  void dispose() {
    _disposed = true;
    _subscription?.cancel();
    super.dispose();
  }
}
