// The Wear always-on (ambient) rest state, plan 336b (D-33609 and D-33610):
// the dimmed clock's whole minutes, the Dart ambient state, and the channel
// client against a mock messenger.
//
//   S-33615 WatchLoggingState.dimmedRestClock: whole minutes, never negative
//   S-33616 WatchAmbientState: starts false, start() hears `current`, the
//     stream is the truth, a repeated value is silent, an answer that throws
//     reads as "not ambient", and a change heard before the answer wins
//   S-33617 WearAmbientChannel: `current` over a mock channel, and the
//     native `changed` calls landing on the stream
//
// Plain `test()` only: no widget is pumped, so nothing here runs under
// fake-async. The mock messenger handler is cleared in `tearDown` so one
// test's scripted answers never reach the next.

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:omnitrain/watch/ambient/watch_ambient.dart';
import 'package:omnitrain/watch/logging/watch_logging_state.dart';

const MethodChannel _ambientWire = MethodChannel('omnitrain/wear_ambient');

TestDefaultBinaryMessenger get _messenger =>
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

/// A fake source: a broadcast stream the test pushes into, and a settable
/// `current` answer that can be held back by a gate or made to throw.
class _FakeSource implements WatchAmbientSource {
  final StreamController<bool> _controller = StreamController<bool>.broadcast();

  /// What `current` answers once it resolves (never set means false).
  bool answer = false;

  /// When set, `current` waits on it, so the test can send a stream value
  /// before the answer resolves.
  Completer<bool>? gate;

  /// When true, `current`'s future completes with an error.
  bool throwOnCurrent = false;

  @override
  Future<bool> current() {
    if (throwOnCurrent) return Future<bool>.error(StateError('no answer'));
    final held = gate;
    if (held != null) return held.future;
    return Future<bool>.value(answer);
  }

  @override
  Stream<bool> changes() => _controller.stream;

  void emit(bool value) => _controller.add(value);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    _messenger.setMockMethodCallHandler(_ambientWire, null);
  });

  group('S-33615 dimmedRestClock', () {
    test('S-33615: whole minutes, the second dropped, never negative', () {
      expect(WatchLoggingState.dimmedRestClock(0), '0 min',
          reason: 'S-33615');
      expect(WatchLoggingState.dimmedRestClock(59), '0 min',
          reason: 'S-33615');
      expect(WatchLoggingState.dimmedRestClock(60), '1 min',
          reason: 'S-33615');
      expect(WatchLoggingState.dimmedRestClock(3599), '59 min',
          reason: 'S-33615');
      expect(WatchLoggingState.dimmedRestClock(3600), '60 min',
          reason: 'S-33615');
      expect(WatchLoggingState.dimmedRestClock(-5), '0 min',
          reason: 'S-33615');
      // Dart's `~/` truncates toward zero, so -5 reads `0` even unclamped:
      // a whole negative minute is the case only the clamp answers.
      expect(WatchLoggingState.dimmedRestClock(-60), '0 min',
          reason: 'S-33615: a negative elapsed never shows a negative minute');
    });
  });

  group('S-33616 WatchAmbientState', () {
    test('S-33616: starts false', () {
      final state = WatchAmbientState(_FakeSource());
      expect(state.value, isFalse, reason: 'S-33616');
      state.dispose();
    });

    test('S-33616: start() with current true turns it true and notifies once',
        () async {
      final source = _FakeSource()..answer = true;
      final state = WatchAmbientState(source);
      var notifications = 0;
      state.addListener(() => notifications++);

      await state.start();

      expect(state.value, isTrue, reason: 'S-33616');
      expect(notifications, 1, reason: 'S-33616');
      state.dispose();
    });

    test('S-33616: a stream false turns it false; a repeated value is silent',
        () async {
      final source = _FakeSource()..answer = true;
      final state = WatchAmbientState(source);
      var notifications = 0;
      state.addListener(() => notifications++);
      await state.start();
      expect(notifications, 1, reason: 'S-33616');

      source.emit(false);
      await pumpEventQueue();
      expect(state.value, isFalse, reason: 'S-33616');
      expect(notifications, 2, reason: 'S-33616');

      source.emit(false);
      await pumpEventQueue();
      expect(state.value, isFalse, reason: 'S-33616');
      expect(notifications, 2, reason: 'S-33616');
      state.dispose();
    });

    test('S-33616: a current answer that throws stays false and start() '
        'does not throw', () async {
      final source = _FakeSource()..throwOnCurrent = true;
      final state = WatchAmbientState(source);
      var notifications = 0;
      state.addListener(() => notifications++);

      await state.start();

      expect(state.value, isFalse, reason: 'S-33616');
      expect(notifications, 0, reason: 'S-33616');
      state.dispose();
    });

    test('S-33616: a stream value heard before the answer wins over the late '
        'answer', () async {
      final source = _FakeSource();
      source.gate = Completer<bool>();
      final state = WatchAmbientState(source);
      var notifications = 0;
      state.addListener(() => notifications++);

      final started = state.start();
      source.emit(true);
      source.gate!.complete(false);
      await started;
      await pumpEventQueue();

      expect(state.value, isTrue, reason: 'S-33616');
      expect(notifications, 1, reason: 'S-33616');
      state.dispose();
    });

    test('S-33616: after dispose a stream value does not throw', () async {
      final source = _FakeSource()..answer = true;
      final state = WatchAmbientState(source);
      await state.start();
      state.dispose();

      source.emit(false);
      await pumpEventQueue();
      expect(state.value, isTrue, reason: 'S-33616');
    });
  });

  group('S-33617 WearAmbientChannel', () {
    test('S-33617: current answering true reads true', () async {
      _messenger.setMockMethodCallHandler(_ambientWire, (call) async => true);
      final channel = WearAmbientChannel();
      expect(await channel.current(), isTrue, reason: 'S-33617');
    });

    test('S-33617: current answering false reads false', () async {
      _messenger.setMockMethodCallHandler(_ambientWire, (call) async => false);
      final channel = WearAmbientChannel();
      expect(await channel.current(), isFalse, reason: 'S-33617');
    });

    test('S-33617: current answering null reads false', () async {
      _messenger.setMockMethodCallHandler(_ambientWire, (call) async => null);
      final channel = WearAmbientChannel();
      expect(await channel.current(), isFalse, reason: 'S-33617');
    });

    test('S-33617: a PlatformException on current reads false', () async {
      _messenger.setMockMethodCallHandler(_ambientWire, (call) async {
        throw PlatformException(code: 'ambient_unavailable');
      });
      final channel = WearAmbientChannel();
      expect(await channel.current(), isFalse, reason: 'S-33617');
    });

    test('S-33617: a native changed(true) lands on the stream', () async {
      final channel = WearAmbientChannel();
      final seen = <bool>[];
      final sub = channel.changes().listen(seen.add);

      await _messenger.handlePlatformMessage(
        _ambientWire.name,
        const StandardMethodCodec()
            .encodeMethodCall(const MethodCall('changed', true)),
        (_) {},
      );
      await pumpEventQueue();

      expect(seen, [true], reason: 'S-33617');
      await sub.cancel();
    });

    test('S-33617: a native changed(1) is not a bool and reads false',
        () async {
      final channel = WearAmbientChannel();
      final seen = <bool>[];
      final sub = channel.changes().listen(seen.add);

      await _messenger.handlePlatformMessage(
        _ambientWire.name,
        const StandardMethodCodec()
            .encodeMethodCall(const MethodCall('changed', 1)),
        (_) {},
      );
      await pumpEventQueue();

      expect(seen, [false], reason: 'S-33617');
      await sub.cancel();
    });

    test("S-33617: a native changed('yes') is not a bool and reads false",
        () async {
      final channel = WearAmbientChannel();
      final seen = <bool>[];
      final sub = channel.changes().listen(seen.add);

      await _messenger.handlePlatformMessage(
        _ambientWire.name,
        const StandardMethodCodec()
            .encodeMethodCall(const MethodCall('changed', 'yes')),
        (_) {},
      );
      await pumpEventQueue();

      expect(seen, [false], reason: 'S-33617');
      await sub.cancel();
    });
  });
}
