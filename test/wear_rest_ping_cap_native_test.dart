// The Kotlin source guards of plan 336b and 336c (S-33614, S-33620).
//
// The Kotlin cannot be compiled on this machine and has no test harness, so
// these are guards on the Kotlin, gradle and manifest text; the behaviour on a
// watch is the owner checks 53 and 54. Every guard asserts a whole statement,
// so a changed argument or a deleted statement fails.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _read(String path) =>
    File(path).readAsStringSync().replaceAll('\r\n', '\n');

const String _dir = 'android/app/src/wear/kotlin/dev/sasha/omnitrain/';
final String _scheduler = _read('${_dir}RestPingScheduler.kt');
final String _ambient = _read('${_dir}WearAmbientChannel.kt');
final String _registrar = _read('${_dir}SensorsRegistrar.kt');
final String _manifest = _read('android/app/src/wear/AndroidManifest.xml');
final String _gradle = _read('android/app/build.gradle.kts');
final String _mainDart = _read('lib/watch/wear_main.dart');

/// The text between the braces of the block whose [signature] opens it.
String _block(String source, String signature) {
  final start = source.indexOf(signature);
  expect(start, greaterThan(0), reason: '$signature is missing');
  final open = source.indexOf('{', start);
  var depth = 0;
  for (var i = open; i < source.length; i++) {
    if (source[i] == '{') depth++;
    if (source[i] == '}') {
      depth--;
      if (depth == 0) return source.substring(open + 1, i);
    }
  }
  return source.substring(open + 1);
}

void main() {
  group('S-33614 the 30-minute ping limit in the Kotlin scheduler', () {
    test('S-33614 the limit is thirty minutes of rest', () {
      expect(
        _scheduler,
        contains('private const val MAX_PING_MS = 30 * 60 * 1000L'),
        reason: 'S-33614: the limit is 30 minutes, as the Apple scheduler',
      );
    });

    test('S-33614 scheduleNext stops before a due instant at the limit', () {
      final body = _block(_scheduler, 'private fun scheduleNext()');
      expect(
        body,
        contains(
          '        if (dueAt - startedAtMs >= MAX_PING_MS) {\n'
          '            cancel()\n'
          '            return\n'
          '        }\n',
        ),
        reason: 'S-33614: nothing is scheduled at or past the limit',
      );
      expect(
        body.indexOf('MAX_PING_MS'),
        lessThan(body.indexOf('main.postDelayed')),
        reason: 'S-33614: the limit is checked before the wake is posted',
      );
    });

    test('S-33614 fire plays no tap for a multiple at or past the limit', () {
      final body = _block(_scheduler, 'private fun fire(dueAt: Long)');
      expect(
        body,
        contains(
          '        if (reachedMs - startedAtMs >= MAX_PING_MS) {\n'
          '            cancel()\n'
          '            return\n'
          '        }\n',
        ),
        reason: 'S-33614: a late wake past the limit taps nothing',
      );
      expect(
        body.indexOf('MAX_PING_MS'),
        lessThan(body.indexOf('vibrate()')),
        reason: 'S-33614: the limit is checked before the tap',
      );
      expect(
        body.indexOf('MAX_PING_MS'),
        lessThan(body.indexOf('kept.add(')),
        reason: 'S-33614: a skipped ping leaves no fire line either',
      );
    });

    test('S-33614 the wake-lock cap stays as the battery bound', () {
      expect(
        _scheduler,
        contains('private const val MAX_HOLD_MS = 30 * 60 * 1000L'),
      );
      expect(_scheduler, contains('lock.acquire(MAX_HOLD_MS)'));
    });
  });

  group('S-33620 the ambient channel of the Wear rest screen', () {
    test('S-33620 the channel name matches the Dart half', () {
      expect(
        _ambient,
        contains('const val METHODS = "omnitrain/wear_ambient"'),
      );
      expect(
        File('lib/watch/ambient/watch_ambient.dart').readAsStringSync(),
        contains("MethodChannel('omnitrain/wear_ambient')"),
      );
    });

    test('S-33620 enter and exit are relayed as booleans', () {
      expect(
        _block(_ambient, 'override fun onEnterAmbient('),
        contains('channel.invokeMethod("changed", true)'),
      );
      expect(
        _block(_ambient, 'override fun onExitAmbient()'),
        contains('channel.invokeMethod("changed", false)'),
      );
    });

    test('S-33620 current answers the observer, the observer is attached', () {
      expect(_ambient, contains('"current" -> result.success(observer.isAmbient)'));
      expect(
        _ambient,
        contains(
          'private val observer = AmbientLifecycleObserver(activity, callback)',
        ),
      );
      expect(
        _ambient,
        contains(
          '(activity as? LifecycleOwner)?.lifecycle?.addObserver(observer)',
        ),
      );
      expect(
        _ambient,
        contains('channel.setMethodCallHandler(this)'),
      );
    });

    test('S-33620 the registrar creates it', () {
      expect(
        _registrar,
        contains('    WearAmbientChannel(activity, messenger)\n'),
      );
    });

    test('S-33620 the dependency and the manifest library are present', () {
      expect(
        _gradle,
        contains('"wearImplementation"("androidx.wear:wear:1.3.0")'),
      );
      expect(
        _manifest,
        contains(
          '        <uses-library\n'
          '            android:name="com.google.android.wearable"\n'
          '            android:required="false" />\n',
        ),
      );
    });

    test('S-33620 the shell hands the channel to the app', () {
      expect(_mainDart, contains('ambient: WearAmbientChannel(),'));
    });
  });
}
