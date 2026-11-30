// The gateway's heart-rate write, delete and permission, over the plugin
// channel mock (plan 350).
//
// Plan: `docs/plans/2026-11-29-350-wear-heart-rate-health-connect-plan/2026-11-29-350-wear-heart-rate-health-connect-plan.md`
//   S-35001 writeHeartRate: one record per reading, in order, the failures,
//           the short drafts, iOS
//   S-35002 deleteHeartRate: the span, the failures, iOS
//   S-35003 requestWritePermission asks the heart rate third, Android only,
//           and the manifest declares the write
//
// Plain `test()`; every plugin answer comes from a settable handler.

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/core/services/health_platform_gateway_io.dart';
import 'package:omnitrain/core/services/health_platform_service.dart';

const plugin = MethodChannel('flutter_health');
// Some plugin paths resolve the device id first (device_info_plus); on the
// host that is a channel call the mock must answer.
const deviceInfo = MethodChannel('dev.fluttercommunity.plus/device_info');

final calls = <MethodCall>[];

Object? _defaultAnswer(MethodCall call) {
  switch (call.method) {
    case 'getData':
      return <Map<String, Object?>>[];
    case 'startWorkoutRoute':
      return 'b-1';
    case 'finishWorkoutRoute':
      return {'uuid': 'r-1'};
    case 'insertWorkoutRouteData':
    case 'discardWorkoutRoute':
    case 'requestAuthorization':
    case 'writeData':
    case 'delete':
      return true;
  }
  return true;
}

Object? Function(MethodCall) answer = _defaultAnswer;

List<MethodCall> methodCalls(String method) =>
    calls.where((c) => c.method == method).toList();

Map<Object?, Object?> argsOf(MethodCall call) =>
    Map<Object?, Object?>.from(call.arguments as Map);

final hrStart = DateTime.utc(2026, 11, 29, 10);
final hrEnd = DateTime.utc(2026, 11, 29, 11);

List<HealthHeartRatePoint> fourPoints() => [
  HealthHeartRatePoint(at: hrStart.add(const Duration(seconds: 5)), bpm: 96),
  HealthHeartRatePoint(at: hrStart.add(const Duration(seconds: 15)), bpm: 118.5),
  HealthHeartRatePoint(at: hrStart.add(const Duration(seconds: 25)), bpm: 131),
  HealthHeartRatePoint(at: hrStart.add(const Duration(seconds: 35)), bpm: 127.5),
];

HealthHeartRateDraft hrDraft([List<HealthHeartRatePoint>? points]) =>
    HealthHeartRateDraft(
      sessionId: 's-hr',
      start: hrStart,
      end: hrEnd,
      points: points ?? fourPoints(),
    );

void main() {
  setUp(() {
    calls.clear();
    answer = _defaultAnswer;
    TestWidgetsFlutterBinding.ensureInitialized();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(plugin, (call) async {
          calls.add(call);
          return answer(call);
        });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          deviceInfo,
          (_) async => {
            // IosDeviceInfo.fromMap requires every one of these keys.
            'name': 'Test Phone',
            'systemName': 'iOS',
            'systemVersion': '18.0',
            'model': 'iPhone',
            'modelName': 'iPhone',
            'localizedModel': 'iPhone',
            'identifierForVendor': 'test-device',
            'freeDiskSize': 1,
            'totalDiskSize': 2,
            'isPhysicalDevice': true,
            'physicalRamSize': 3,
            'availableRamSize': 4,
            'isiOSAppOnMac': false,
            'isiOSAppOnVision': false,
            'utsname': {
              'sysname': 'Darwin',
              'nodename': 'test',
              'release': '18.0',
              'version': 'test',
              'machine': 'test',
            },
          },
        );
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(plugin, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(deviceInfo, null);
  });

  group('S-35001 writeHeartRate over the channel mock', () {
    test(
      'S-35001 writeHeartRate on Android writes one record per reading in order',
      () async {
        final ok = await HealthPluginPlatformService(
          isIOS: false,
        ).writeHeartRate(hrDraft());

        expect(ok, isTrue);
        expect(calls, hasLength(4), reason: 'nothing else touches the channel');
        final writes = methodCalls('writeData');
        expect(writes, hasLength(4));
        final values = [96, 119, 131, 128];
        for (var i = 0; i < 4; i++) {
          final args = argsOf(writes[i]);
          final at = hrStart.add(Duration(seconds: 5 + 10 * i));
          expect(args['dataTypeKey'], 'HEART_RATE', reason: 'point $i');
          expect(
            args['value'],
            values[i],
            reason: 'point $i: 118.5 rounds to 119, 127.5 to 128',
          );
          expect(args['dataUnitKey'], 'BEATS_PER_MINUTE', reason: 'point $i');
          expect(
            args['startTime'],
            at.millisecondsSinceEpoch,
            reason: 'point $i',
          );
          expect(
            args['endTime'],
            at.add(const Duration(seconds: 1)).millisecondsSinceEpoch,
            reason: 'point $i: one second after its start',
          );
          expect(
            args['clientRecordId'],
            'omnitrain-hr-s-hr-$i',
            reason: 'point $i',
          );
          expect(args['clientRecordVersion'], 1, reason: 'point $i');
        }
      },
    );

    test('S-35001 the first failed write stops the rest', () async {
      answer = (call) =>
          call.method == 'writeData' &&
              calls.where((c) => c.method == 'writeData').length == 2
          ? false
          : _defaultAnswer(call);
      final refused = await HealthPluginPlatformService(
        isIOS: false,
      ).writeHeartRate(hrDraft());

      expect(refused, isFalse);
      expect(methodCalls('writeData'), hasLength(2));

      calls.clear();
      answer = (call) =>
          call.method == 'writeData' &&
              calls.where((c) => c.method == 'writeData').length == 3
          ? throw PlatformException(code: 'HR_ERROR')
          : _defaultAnswer(call);
      final threw = await HealthPluginPlatformService(
        isIOS: false,
      ).writeHeartRate(hrDraft());

      expect(threw, isFalse);
      expect(methodCalls('writeData'), hasLength(3));
    });

    test('S-35001 fewer than two points and iOS write nothing', () async {
      final one = await HealthPluginPlatformService(
        isIOS: false,
      ).writeHeartRate(hrDraft([fourPoints().first]));

      expect(one, isFalse);
      expect(methodCalls('writeData'), isEmpty);

      calls.clear();
      final ios = await HealthPluginPlatformService(
        isIOS: true,
      ).writeHeartRate(hrDraft());

      expect(ios, isFalse);
      expect(calls, isEmpty);
    });
  });

  group('S-35002 deleteHeartRate over the channel mock', () {
    test(
      'S-35002 deleteHeartRate on Android asks the store to delete heart-rate records of the span',
      () async {
        final ok = await HealthPluginPlatformService(
          isIOS: false,
        ).deleteHeartRate(hrStart, hrEnd);

        expect(ok, isTrue);
        final deletes = methodCalls('delete');
        expect(deletes, hasLength(1));
        final args = argsOf(deletes[0]);
        expect(args['dataTypeKey'], 'HEART_RATE');
        expect(args['startTime'], hrStart.millisecondsSinceEpoch);
        expect(args['endTime'], hrEnd.millisecondsSinceEpoch);

        calls.clear();
        answer = (call) => call.method == 'delete' ? false : _defaultAnswer(call);
        final refused = await HealthPluginPlatformService(
          isIOS: false,
        ).deleteHeartRate(hrStart, hrEnd);
        expect(refused, isFalse);
        expect(methodCalls('delete'), hasLength(1));

        calls.clear();
        answer = (call) => call.method == 'delete'
            ? throw PlatformException(code: 'HR_ERROR')
            : _defaultAnswer(call);
        final threw = await HealthPluginPlatformService(
          isIOS: false,
        ).deleteHeartRate(hrStart, hrEnd);
        expect(threw, isFalse);
        expect(methodCalls('delete'), hasLength(1));

        calls.clear();
        final ios = await HealthPluginPlatformService(
          isIOS: true,
        ).deleteHeartRate(hrStart, hrEnd);
        expect(ios, isFalse);
        expect(calls, isEmpty);
      },
    );
  });

  group('S-35003 requestWritePermission asks the heart rate third', () {
    test('S-35003 Android asks the heart rate third and never lets it decide',
        () async {
      final ok = await HealthPluginPlatformService(
        isIOS: false,
      ).requestWritePermission();

      expect(ok, isTrue);
      final asks = methodCalls('requestAuthorization');
      expect(asks, hasLength(3));
      final first = argsOf(asks[0]);
      expect(first['types'], [
        'WORKOUT',
        'TOTAL_CALORIES_BURNED',
        'DISTANCE_DELTA',
      ]);
      expect(first['permissions'], [1, 1, 1]);
      final second = argsOf(asks[1]);
      expect(second['types'], ['WORKOUT_ROUTE']);
      expect(second['permissions'], [2], reason: 'READ_WRITE');
      final third = argsOf(asks[2]);
      expect(third['types'], ['HEART_RATE']);
      expect(third['permissions'], [1], reason: 'WRITE');

      calls.clear();
      var asksSeen = 0;
      // Asks 2 and 3 answer false: the first answer still decides.
      answer = (call) => call.method == 'requestAuthorization'
          ? ++asksSeen == 1
          : _defaultAnswer(call);
      expect(
        await HealthPluginPlatformService(
          isIOS: false,
        ).requestWritePermission(),
        isTrue,
      );
      expect(methodCalls('requestAuthorization'), hasLength(3));

      calls.clear();
      asksSeen = 0;
      // Asks 2 and 3 throw: still never the toggle's answer.
      answer = (call) {
        if (call.method != 'requestAuthorization') return _defaultAnswer(call);
        return ++asksSeen == 1
            ? true
            : throw PlatformException(code: 'HR_ERROR');
      };
      expect(
        await HealthPluginPlatformService(
          isIOS: false,
        ).requestWritePermission(),
        isTrue,
      );
      expect(methodCalls('requestAuthorization'), hasLength(3));

      calls.clear();
      asksSeen = 0;
      // Ask 1 answers false, so no further request is made.
      answer = (call) => call.method == 'requestAuthorization'
          ? ++asksSeen != 1
          : _defaultAnswer(call);
      expect(
        await HealthPluginPlatformService(
          isIOS: false,
        ).requestWritePermission(),
        isFalse,
      );
      expect(methodCalls('requestAuthorization'), hasLength(1));

      calls.clear();
      answer = _defaultAnswer;
      expect(
        await HealthPluginPlatformService(
          isIOS: true,
        ).requestWritePermission(),
        isTrue,
      );
      final iosAsks = methodCalls('requestAuthorization');
      expect(iosAsks, hasLength(1));
      final iosArgs = argsOf(iosAsks[0]);
      expect(iosArgs['types'], ['WORKOUT']);
      expect(iosArgs['permissions'], [1]);
    });

    test('S-35003 the manifest declares the heart-rate write', () {
      final manifest = File('android/app/src/main/AndroidManifest.xml')
          .readAsStringSync()
          .replaceAll('\r\n', '\n');

      expect(
        manifest,
        contains(
          '<uses-permission android:name="android.permission.health.WRITE_HEART_RATE" />',
        ),
      );
    });
  });
}
