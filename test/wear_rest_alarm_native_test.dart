// The Kotlin rest-ping source guards (plan 336, S-33604; D-33601, D-33605).
//
// The Kotlin cannot be compiled on this machine and has no test harness, so
// these are guards on the Kotlin and manifest text; the behaviour on a
// platform is the owner check 53. Every guard asserts a whole statement, so a
// changed argument or a deleted statement fails.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _read(String path) =>
    File(path).readAsStringSync().replaceAll('\r\n', '\n');

const String _dir = 'android/app/src/wear/kotlin/dev/sasha/omnitrain/';
final String _scheduler = _read('${_dir}RestPingScheduler.kt');
final String _service = _read('${_dir}WorkoutService.kt');
final String _channel = _read('${_dir}WearRestChannel.kt');
final String _registrar = _read('${_dir}SensorsRegistrar.kt');
final String _manifest = _read('android/app/src/wear/AndroidManifest.xml');
final String _alarmDart = _read('lib/watch/logging/watch_rest_alarm.dart');
final String _appDart = _read('lib/watch/app/wear_app.dart');
final String _mainDart = _read('lib/watch/wear_main.dart');

/// The member of [source] that starts with [signature], up to the next member
/// or comment block at the same indentation.
String _body(String source, String signature) {
  final start = source.indexOf(signature);
  expect(start, greaterThan(0), reason: '$signature is missing');
  final rest = source.substring(start + signature.length);
  final next = RegExp(
    r'\n    (/\*\*|// MARK|private fun |override fun |fun |init )',
  ).firstMatch(rest);
  return source.substring(
    start,
    next == null ? source.length : start + signature.length + next.start,
  );
}

/// The text between the braces of the block whose signature [source] names.
String _block(String source, String signature) {
  final start = source.indexOf(signature);
  expect(start, greaterThan(0), reason: '$signature is missing');
  final open = source.indexOf('{', start);
  return source.substring(open + 1, _matchingBrace(source, open));
}

/// The matching `}` of the block whose `{` sits at [openBrace]; the end of
/// [source] when the block is never closed.
int _matchingBrace(String source, int openBrace) {
  var depth = 0;
  for (var i = openBrace; i < source.length; i++) {
    final char = source[i];
    if (char == '{') depth++;
    if (char == '}') {
      depth--;
      if (depth == 0) return i;
    }
  }
  return source.length;
}

void _has(String source, String statement, String what) {
  expect(
    source.contains(statement),
    isTrue,
    reason: '$what is missing the whole statement:\n$statement',
  );
}

void _inOrder(String source, List<String> statements, String what) {
  var last = -1;
  for (final statement in statements) {
    final at = source.indexOf(statement, last + 1);
    expect(
      at,
      greaterThan(last),
      reason: '$what: expected after the previous statement:\n$statement',
    );
    last = at;
  }
}

void main() {
  test('S-33604 the next due instant', () {
    final body = _body(_scheduler, 'fun nextDueAt(');
    _inOrder(body, [
      '        val elapsed = (nowMs - startedAtMs).coerceAtLeast(0L)',
      '        return startedAtMs + (elapsed / intervalMs + 1) * intervalMs',
    ], 'nextDueAt');
  });

  test(
    'S-33604 a late wake pings once for the multiple reached, an early wake waits',
    () {
      final body = _body(_scheduler, 'private fun fire(dueAt: Long) {');
      const earlyWake = '''
        if (now < dueAt) {
            val runnable = Runnable { fire(dueAt) }
            pending = runnable
            main.postDelayed(runnable, dueAt - now)
            return
        }''';
      const reached =
          '        val reachedMs = startedAtMs + ((now - startedAtMs) / intervalMs) * intervalMs';
      _has(body, earlyWake, 'fire');
      _has(body, reached, 'fire');
      expect(
        body.indexOf(earlyWake),
        lessThan(body.indexOf(reached)),
        reason:
            'fire: the early-wake block must come before the reached multiple',
      );
      _inOrder(body, ['        vibrate()', '        scheduleNext()'], 'fire');
    },
  );

  test('S-33604 the wake lock', () {
    _has(
      _scheduler,
      '    private const val WAKE_LOCK_TAG = "OmniTrain:restPing"',
      'RestPingScheduler',
    );
    // No cap (owner decision 2026-11-28): the lock is held until `cancel`, as the
    // Apple workout session keeps its app running for as long as the workout does.
    expect(_scheduler, isNot(contains('MAX_HOLD_MS')));
    final hold = _body(_scheduler, 'private fun holdAwake(');
    _has(
      hold,
      '        val lock = wakeLock ?: power.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, WAKE_LOCK_TAG)',
      'holdAwake',
    );
    _has(hold, '        lock.acquire()', 'holdAwake');
    _has(hold, '                it.setReferenceCounted(false)', 'holdAwake');
    final cancel = _body(_scheduler, 'fun cancel() {');
    _has(cancel, '        pending?.let { main.removeCallbacks(it) }', 'cancel');
    _has(cancel, '        pending = null', 'cancel');
    _has(
      cancel,
      '        wakeLock?.let { lock -> if (lock.isHeld) lock.release() }',
      'cancel',
    );
  });

  test('S-33604 arm', () {
    final body = _body(_scheduler, 'fun arm(');
    final afterBrace = body.substring(body.indexOf('{') + 1);
    expect(
      afterBrace.trimLeft().startsWith('cancel()'),
      isTrue,
      reason: 'arm: the first statement must be cancel()',
    );
    _inOrder(body, [
      '        if (!WorkoutService.running || intervalMs <= 0L) return false',
      '        holdAwake(context.applicationContext)',
      '        scheduleNext()',
      '        return true',
    ], 'arm');
  });

  test('S-33604 the pattern', () {
    _has(
      _scheduler,
      '    private const val TAP_COUNT = 7',
      'RestPingScheduler',
    );
    _has(
      _scheduler,
      '    private const val TAP_ON_MS = 25L',
      'RestPingScheduler',
    );
    _has(
      _scheduler,
      '    private const val TAP_GAP_MS = 75L',
      'RestPingScheduler',
    );
    _has(
      _scheduler,
      '    private const val TAP_AMPLITUDE = 90',
      'RestPingScheduler',
    );
    _has(
      _scheduler,
      '        .setUsage(AudioAttributes.USAGE_NOTIFICATION)',
      'RestPingScheduler',
    );
    _has(_scheduler, '        if (!vibrator.hasVibrator()) return', 'vibrate');
    _has(
      _scheduler,
      '        vibrator.vibrate(VibrationEffect.createWaveform(timings, amplitudes, -1), attributes)',
      'vibrate',
    );
  });

  test('S-33604 the kept fires', () {
    final take = _body(
      _scheduler,
      'fun takeFires(): List<Map<String, Long>> {',
    );
    _inOrder(take, [
      '        val out = kept.toList()',
      '        kept.clear()',
      '        return out',
    ], 'takeFires');
    final fire = _body(_scheduler, 'private fun fire(dueAt: Long) {');
    _has(
      fire,
      '                "boundarySeconds" to (reachedMs - startedAtMs) / 1000L,',
      'fire',
    );
    _has(
      fire,
      '                "lateMs" to (now - reachedMs).coerceAtLeast(0L),',
      'fire',
    );
    _has(
      fire,
      '        if (kept.size > MAX_KEPT_FIRES) kept.removeAt(0)',
      'fire',
    );
  });

  test('S-33604 the service', () {
    final start = _body(
      _service,
      'override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {',
    );
    _inOrder(start, [
      '        startForeground(NOTIFICATION_ID, builder.build(), ServiceInfo.FOREGROUND_SERVICE_TYPE_HEALTH)',
      '        running = true',
      '        return START_NOT_STICKY',
    ], 'onStartCommand');
    _has(_service, '''
        @Volatile
        var running = false
            private set''', 'WorkoutService');
    final destroy = _body(_service, 'override fun onDestroy() {');
    _inOrder(destroy, [
      '        running = false',
      '        RestPingScheduler.cancel()',
      '        super.onDestroy()',
    ], 'onDestroy');
  });

  test('S-33604 the channel', () {
    _has(
      _channel,
      '        const val METHODS = "omnitrain/wear_rest"',
      'WearRestChannel',
    );
    final call = _body(
      _channel,
      'override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {',
    );
    _inOrder(call, [
      '            "arm" -> {',
      '            "disarm" -> {',
      '            "fires" -> result.success(RestPingScheduler.takeFires())',
    ], 'onMethodCall');
    _has(
      call,
      '                if (startedAtMs == null || seconds == null || seconds <= 0L) {',
      'arm case',
    );
    _has(call, '                    result.success(false)', 'arm case');
    _has(
      call,
      '                    result.success(RestPingScheduler.arm(context, startedAtMs, seconds * 1000L))',
      'arm case',
    );
    _has(call, '                RestPingScheduler.cancel()', 'disarm case');
    // The Dart side names the same channel and the same methods and keys.
    final dartName = RegExp(
      r"MethodChannel\(\s*'([^']+)'",
    ).firstMatch(_alarmDart)?.group(1);
    expect(
      dartName,
      'omnitrain/wear_rest',
      reason: 'watch_rest_alarm.dart must name the channel the Kotlin answers',
    );
    _has(_alarmDart, "invokeMethod<bool>('arm', {", 'the Dart arm call');
    _has(_alarmDart, "invokeMethod<void>('disarm')", 'the Dart disarm call');
    _has(
      _alarmDart,
      "invokeMethod<List<Object?>>('fires')",
      'the Dart fires call',
    );
    _has(_alarmDart, "'startedAtMs': startedAtMs,", 'the Dart arm arguments');
    _has(
      _alarmDart,
      "'intervalSeconds': intervalSeconds,",
      'the Dart arm arguments',
    );
    _has(
      _channel,
      'call.argument<Number>("startedAtMs")?.toLong()',
      'the Kotlin arm read',
    );
    _has(
      _channel,
      'call.argument<Number>("intervalSeconds")?.toLong()',
      'the Kotlin arm read',
    );
  });

  test('S-33604 the registrar and the manifest', () {
    _has(
      _registrar,
      '    WearRestChannel(activity.applicationContext, messenger)',
      'registerSensors',
    );
    expect(
      '    <uses-permission android:name="android.permission.VIBRATE" />'
          .allMatches(_manifest)
          .length,
      1,
      reason: 'the wear manifest must declare VIBRATE exactly once',
    );
    expect(
      '    <uses-permission android:name="android.permission.WAKE_LOCK" />'
          .allMatches(_manifest)
          .length,
      1,
      reason: 'the wear manifest must declare WAKE_LOCK exactly once',
    );
    _has(_manifest, '''
        <service
            android:name="dev.sasha.omnitrain.WorkoutService"
            android:exported="false"
            android:foregroundServiceType="health" />''', 'the wear manifest');
  });

  test('S-33604 the Dart wiring', () {
    _has(
      _mainDart,
      '      restAlarm: const WearRestAlarmChannel(),',
      'wear_main',
    );
    final ticker = _block(_appDart, 'void _syncTicker() {');
    expect(
      ticker.trimLeft().startsWith(
        '_restAlarm?.sync(_logging.restAlarmPlan());',
      ),
      isTrue,
      reason: '_syncTicker: the first statement must sync the rest alarm',
    );
    final refresh = _block(_appDart, 'void _refresh() {');
    expect(
      refresh.trimLeft().startsWith(
        '_restAlarm?.sync(_logging.restAlarmPlan());',
      ),
      isTrue,
      reason: '_refresh: the first statement must sync the rest alarm',
    );
    final dispose = _block(_appDart, 'void dispose() {');
    _inOrder(dispose, [
      '    _restAlarm?.sync(null);',
      '    final sensors = widget.sensors;',
    ], 'dispose');
    _has(
      _appDart,
      '      unawaited(_restAlarm?.collect() ?? Future<void>.value());',
      'the resumed branch',
    );
    _has(
      _appDart,
      '              pingArmed: () => _restAlarm?.isArmed ?? false,',
      'the rest screen',
    );
  });
}
