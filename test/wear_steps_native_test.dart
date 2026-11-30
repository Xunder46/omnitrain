// Steps on the Wear wrist, the native half (plan 340 group D, D-34004).
//
//   S-34010 the Kotlin steps stream, the workout asking for the step total and
//           the registrar (source guards)
//
// No Kotlin test harness exists and the Kotlin is not compiled on the Mac, so it
// is guarded as text, as the calories' half is (`wear_calories_native_test.dart`);
// its behaviour on Health Services is owner check 58 on a real watch with the
// Kotlin built on a machine with the Android SDK.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:omnitrain/watch/sensors/wear_sensor_source.dart';

String _read(String path) =>
    File(path).readAsStringSync().replaceAll('\r\n', '\n');

const String _kt = 'android/app/src/wear/kotlin/dev/sasha/omnitrain';

/// The text of the member that starts with [signature] in [source], up to the
/// next member or comment block at the same indentation.
String _body(String source, String signature) {
  final start = source.indexOf(signature);
  expect(start, greaterThan(0), reason: '$signature is missing');
  final rest = source.substring(start + signature.length);
  final next = RegExp(
    r'\n    (/\*\*|// MARK|private fun |override fun |fun )',
  ).firstMatch(rest);
  return source.substring(
    start,
    next == null ? source.length : start + signature.length + next.start,
  );
}

void main() {
  group('S-34010 the Kotlin steps stream (source guards)', () {
    final source = _read('$_kt/StepsStream.kt');

    test('its channel is the one Dart listens to', () {
      expect(WearSensorSource.stepsName, 'omnitrain/wear_sensors/steps');
      expect(
        source,
        contains('const val CHANNEL = "${WearSensorSource.stepsName}"'),
      );
      expect(
        source,
        contains('EventChannel(messenger, CHANNEL).setStreamHandler(this)'),
      );
    });

    test(
      'a number goes to the main thread and is dropped with no listener',
      () {
        expect(source, contains('fun emit(steps: Double) {'));
        expect(source, contains('main.post { sink?.success(steps) }'));
        expect(
          _body(source, 'override fun onListen('),
          contains('sink = events'),
        );
        expect(
          _body(source, 'override fun onCancel('),
          contains('sink = null'),
        );
      },
    );
  });

  group('S-34010 the workout asks for the step total (source guards)', () {
    final source = _read('$_kt/WearWorkout.kt');

    test('the stream is a constructor dependency', () {
      expect(source, contains('private val stepsStream: StepsStream,'));
    });

    test('steps only under the permission and the capability', () {
      final begin = _body(source, 'private fun begin(');

      expect(begin, contains('val held = holdsActivity()'));
      expect(
        begin,
        contains(
          'val steps = held && supported.contains(DataType.STEPS_TOTAL)',
        ),
      );
      expect(begin, contains('start(type, calories, steps, result)'));
      expect(
        begin,
        contains('start(type, calories = false, steps = false, result)'),
      );
    });

    test('the step total joins the data types only when asked', () {
      final start = _body(source, 'private fun start(');

      expect(start, contains('if (steps) dataTypes.add(DataType.STEPS_TOTAL)'));
      expect(
        start,
        contains(
          'val callback = if (calories || steps) metricsCallback() else null',
        ),
      );
    });

    test('an update puts the cumulative count on the stream', () {
      final body = _body(source, 'private fun metricsCallback(');

      expect(
        body,
        contains(
          'val count = update.latestMetrics.getData(DataType.STEPS_TOTAL)?.total',
        ),
      );
      expect(
        body,
        contains('if (count != null) stepsStream.emit(count.toDouble())'),
      );
    });

    test(
      'an adopted exercise reports steps too, under the same permission',
      () {
        final body = _body(source, 'private fun adopt(');

        expect(body, contains('if (holdsActivity()) {'));
        expect(body, contains('val callback = metricsCallback()'));
      },
    );
  });

  group('S-34010 the registrar builds the stream (source guards)', () {
    final source = _read('$_kt/SensorsRegistrar.kt');

    test('the stream is built and handed to the workout', () {
      expect(source, contains('val steps = StepsStream(messenger)'));
      expect(source, contains('stepsStream = steps,'));
    });
  });
}
