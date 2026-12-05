// The gateway's route attach and the second permission request, over the
// plugin channel mock (plan 329).
//
// Plan: `docs/plans/2026-11-27-329-wear-route-health-connect-plan/2026-11-27-329-wear-route-health-connect-plan.md`
//   S-32901 attachRoute: the match, the call order, the failures, iOS
//   S-32902 requestWritePermission asks the route second, Android only, and
//           the manifest declares the two new permissions
//
// Plain `test()`; every plugin answer comes from a settable handler.

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/core/services/health_platform_gateway_io.dart';
import 'package:omnitrain/core/services/health_platform_service.dart';

const plugin = MethodChannel('flutter_health');
// The plugin's getHealthDataFromTypes resolves the device id first
// (device_info_plus); on the host that is a channel call the mock must answer.
const deviceInfo = MethodChannel('dev.fluttercommunity.plus/device_info');

final calls = <MethodCall>[];
final workouts = <Map<String, Object?>>[];

Object? _defaultAnswer(MethodCall call) {
  switch (call.method) {
    case 'getData':
      return List<Map<String, Object?>>.from(workouts);
    case 'startWorkoutRoute':
      return 'b-1';
    case 'finishWorkoutRoute':
      return {'uuid': 'r-1'};
    case 'insertWorkoutRouteData':
    case 'discardWorkoutRoute':
    case 'requestAuthorization':
      return true;
  }
  return true;
}

Object? Function(MethodCall) answer = _defaultAnswer;

final routeStart = DateTime.utc(2026, 11, 26, 10);
final routeEnd = DateTime.utc(2026, 11, 26, 11);

HealthRouteDraft route() => HealthRouteDraft(
  start: routeStart,
  end: routeEnd,
  points: [
    HealthRoutePoint(
      at: routeStart.add(const Duration(seconds: 5)),
      latitude: 51.5,
      longitude: -0.1,
    ),
    HealthRoutePoint(
      at: routeStart.add(const Duration(seconds: 15)),
      latitude: 51.50018,
      longitude: -0.1,
    ),
    HealthRoutePoint(
      at: routeStart.add(const Duration(seconds: 25)),
      latitude: 51.50036,
      longitude: -0.09965,
    ),
  ],
);

/// The smallest dataPoint map the plugin's `_parse` turns into a WORKOUT
/// `HealthDataPoint` (`fromHealthDataPoint` needs date_from/date_to in epoch
/// ms, source_id and source_name; uuid names the workout).
Map<String, Object?> workoutRecord(String uuid, DateTime from, DateTime to) => {
  'uuid': uuid,
  'date_from': from.millisecondsSinceEpoch,
  'date_to': to.millisecondsSinceEpoch,
  'source_id': 'omnitrain',
  'source_name': 'OmniTrain',
};

List<MethodCall> methodCalls(String method) =>
    calls.where((c) => c.method == method).toList();

void main() {
  setUp(() {
    calls.clear();
    workouts.clear();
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

  group('S-32901 attachRoute over the channel mock', () {
    test(
      'the matching workout wins and the builder runs to its finish',
      () async {
        workouts.addAll([
          workoutRecord(
            'u-other',
            routeStart.subtract(const Duration(hours: 1)),
            routeStart.subtract(const Duration(minutes: 30)),
          ),
          workoutRecord('u-ours', routeStart, routeEnd),
        ]);

        final ok = await HealthPluginPlatformService(
          isIOS: false,
        ).attachRoute(route());

        expect(ok, isTrue);
        expect(calls.map((c) => c.method).toList(), [
          'getData',
          'startWorkoutRoute',
          'insertWorkoutRouteData',
          'finishWorkoutRoute',
        ]);
        final read = calls[0].arguments as Map;
        expect(read['dataTypeKey'], 'WORKOUT');
        expect(
          read['startTime'],
          routeStart
              .subtract(const Duration(minutes: 1))
              .millisecondsSinceEpoch,
        );
        expect(
          read['endTime'],
          routeEnd.add(const Duration(minutes: 1)).millisecondsSinceEpoch,
        );
        final insert = calls[2].arguments as Map;
        expect(insert['builderId'], 'b-1');
        final locations = insert['locations'] as List;
        expect(locations, hasLength(3));
        expect((locations[0] as Map)['latitude'], 51.5);
        expect((locations[0] as Map)['longitude'], -0.1);
        expect(
          (locations[0] as Map)['timestamp'],
          routeStart.add(const Duration(seconds: 5)).millisecondsSinceEpoch,
        );
        expect((locations[1] as Map)['latitude'], 51.50018);
        expect((locations[1] as Map)['longitude'], -0.1);
        expect(
          (locations[1] as Map)['timestamp'],
          routeStart.add(const Duration(seconds: 15)).millisecondsSinceEpoch,
        );
        expect((locations[2] as Map)['latitude'], 51.50036);
        expect((locations[2] as Map)['longitude'], -0.09965);
        expect(
          (locations[2] as Map)['timestamp'],
          routeStart.add(const Duration(seconds: 25)).millisecondsSinceEpoch,
        );
        final finish = calls[3].arguments as Map;
        expect(finish['builderId'], 'b-1');
        expect(finish['workoutUUID'], 'u-ours');
      },
    );

    test('the closest of two near matches wins', () async {
      workouts.addAll([
        workoutRecord(
          'u-a',
          routeStart.add(const Duration(milliseconds: 900)),
          routeEnd,
        ),
        workoutRecord(
          'u-b',
          routeStart.add(const Duration(milliseconds: 200)),
          routeEnd,
        ),
      ]);

      final ok = await HealthPluginPlatformService(
        isIOS: false,
      ).attachRoute(route());

      expect(ok, isTrue);
      final finish = calls.singleWhere((c) => c.method == 'finishWorkoutRoute');
      expect((finish.arguments as Map)['workoutUUID'], 'u-b');
    });

    test('a workout 1.5 s off its start is not a match', () async {
      workouts.add(
        workoutRecord(
          'u-late',
          routeStart.add(const Duration(milliseconds: 1500)),
          routeEnd,
        ),
      );

      final ok = await HealthPluginPlatformService(
        isIOS: false,
      ).attachRoute(route());

      expect(ok, isFalse);
      expect(calls.where((c) => c.method == 'startWorkoutRoute'), isEmpty);
    });

    test('a workout 1.5 s off its end is not a match', () async {
      workouts.add(
        workoutRecord(
          'u-long',
          routeStart,
          routeEnd.add(const Duration(milliseconds: 1500)),
        ),
      );

      final ok = await HealthPluginPlatformService(
        isIOS: false,
      ).attachRoute(route());

      expect(ok, isFalse);
      expect(calls.where((c) => c.method == 'startWorkoutRoute'), isEmpty);
    });

    test('no workout in the window: false, no builder started', () async {
      final ok = await HealthPluginPlatformService(
        isIOS: false,
      ).attachRoute(route());

      expect(ok, isFalse);
      expect(calls.where((c) => c.method == 'startWorkoutRoute'), isEmpty);
    });

    test(
      'an insert that throws discards the builder and answers false',
      () async {
        workouts.add(workoutRecord('u-ours', routeStart, routeEnd));
        answer = (call) => call.method == 'insertWorkoutRouteData'
            ? throw PlatformException(code: 'ROUTE_ERROR')
            : _defaultAnswer(call);

        final ok = await HealthPluginPlatformService(
          isIOS: false,
        ).attachRoute(route());

        expect(ok, isFalse);
        final discard = calls.singleWhere(
          (c) => c.method == 'discardWorkoutRoute',
        );
        expect((discard.arguments as Map)['builderId'], 'b-1');
        expect(calls.where((c) => c.method == 'finishWorkoutRoute'), isEmpty);
      },
    );

    test('an insert that answers false discards the builder too', () async {
      workouts.add(workoutRecord('u-ours', routeStart, routeEnd));
      answer = (call) => call.method == 'insertWorkoutRouteData'
          ? false
          : _defaultAnswer(call);

      final ok = await HealthPluginPlatformService(
        isIOS: false,
      ).attachRoute(route());

      expect(ok, isFalse);
      final discard = calls.singleWhere(
        (c) => c.method == 'discardWorkoutRoute',
      );
      expect((discard.arguments as Map)['builderId'], 'b-1');
    });

    test(
      'a finish that throws discards the builder and answers false',
      () async {
        workouts.add(workoutRecord('u-ours', routeStart, routeEnd));
        answer = (call) => call.method == 'finishWorkoutRoute'
            ? throw PlatformException(code: 'ROUTE_ERROR')
            : _defaultAnswer(call);

        final ok = await HealthPluginPlatformService(
          isIOS: false,
        ).attachRoute(route());

        expect(ok, isFalse);
        final discard = calls.singleWhere(
          (c) => c.method == 'discardWorkoutRoute',
        );
        expect((discard.arguments as Map)['builderId'], 'b-1');
      },
    );

    test('a discard that itself throws still answers false', () async {
      workouts.add(workoutRecord('u-ours', routeStart, routeEnd));
      answer = (call) =>
          call.method == 'insertWorkoutRouteData' ||
              call.method == 'discardWorkoutRoute'
          ? throw PlatformException(code: 'ROUTE_ERROR')
          : _defaultAnswer(call);

      final ok = await HealthPluginPlatformService(
        isIOS: false,
      ).attachRoute(route());

      expect(ok, isFalse);
    });

    test('iOS answers false and calls nothing', () async {
      final ok = await HealthPluginPlatformService(
        isIOS: true,
      ).attachRoute(route());

      expect(ok, isFalse);
      expect(calls, isEmpty);
    });

    test('fewer than two points answers false and calls nothing', () async {
      final ok = await HealthPluginPlatformService(isIOS: false).attachRoute(
        HealthRouteDraft(
          start: routeStart,
          end: routeEnd,
          points: [
            HealthRoutePoint(
              at: routeStart.add(const Duration(seconds: 5)),
              latitude: 51.5,
              longitude: -0.1,
            ),
          ],
        ),
      );

      expect(ok, isFalse);
      expect(calls, isEmpty);
    });
  });

  group('S-32902 requestWritePermission asks the route second', () {
    test(
      'Android: workout and calories first, then one route request',
      () async {
        final ok = await HealthPluginPlatformService(
          isIOS: false,
        ).requestWritePermission();

        expect(ok, isTrue);
        final asks = methodCalls('requestAuthorization');
        expect(
          asks,
          hasLength(3),
          reason: 'the third is the heart-rate request',
        );
        final first = Map<Object?, Object?>.from(asks[0].arguments as Map);
        expect(first['types'], [
          'WORKOUT',
          'TOTAL_CALORIES_BURNED',
          'DISTANCE_DELTA',
        ]);
        expect(first['permissions'], [1, 1, 1]);
        final second = Map<Object?, Object?>.from(asks[1].arguments as Map);
        expect(second['types'], ['WORKOUT_ROUTE']);
        expect(second['permissions'], [2], reason: 'READ_WRITE');
      },
    );

    test('a denied route request never decides the toggle', () async {
      var asks = 0;
      answer = (call) => call.method == 'requestAuthorization'
          ? ++asks == 1
          : _defaultAnswer(call);

      final ok = await HealthPluginPlatformService(
        isIOS: false,
      ).requestWritePermission();

      expect(ok, isTrue);
      expect(
        methodCalls('requestAuthorization'),
        hasLength(3),
        reason: 'the route request is followed by the heart-rate request',
      );
    });

    test('a route request that throws never decides the toggle', () async {
      var asks = 0;
      answer = (call) {
        if (call.method != 'requestAuthorization') return _defaultAnswer(call);
        return ++asks == 1
            ? true
            : throw PlatformException(code: 'ROUTE_ERROR');
      };

      final ok = await HealthPluginPlatformService(
        isIOS: false,
      ).requestWritePermission();

      expect(ok, isTrue);
      expect(
        methodCalls('requestAuthorization'),
        hasLength(3),
        reason: 'the route request is followed by the heart-rate request',
      );
    });

    test('a denied first request asks nothing more', () async {
      var asks = 0;
      // Ask 1 answers false, so the route request is never made.
      answer = (call) => call.method == 'requestAuthorization'
          ? ++asks != 1
          : _defaultAnswer(call);

      final ok = await HealthPluginPlatformService(
        isIOS: false,
      ).requestWritePermission();

      expect(ok, isFalse);
      expect(methodCalls('requestAuthorization'), hasLength(1));
    });

    test('iOS asks the workout write only, no route request', () async {
      final ok = await HealthPluginPlatformService(
        isIOS: true,
      ).requestWritePermission();

      expect(ok, isTrue);
      final asks = methodCalls('requestAuthorization');
      expect(asks, hasLength(1));
      final args = Map<Object?, Object?>.from(asks[0].arguments as Map);
      expect(args['types'], ['WORKOUT']);
      expect(args['permissions'], [1]);
    });
  });

  group('S-32902 the manifest (source guard)', () {
    test('the manifest declares the exercise-route permissions', () {
      final manifest = File(
        'android/app/src/main/AndroidManifest.xml',
      ).readAsStringSync();

      expect(
        manifest,
        contains(
          '<uses-permission android:name="android.permission.health.READ_EXERCISE" />',
        ),
      );
      expect(
        manifest,
        contains(
          '<uses-permission android:name="android.permission.health.WRITE_EXERCISE_ROUTE" />',
        ),
      );
      expect(
        manifest,
        contains(
          '<uses-permission android:name="android.permission.health.WRITE_EXERCISE" />',
        ),
      );
      expect(
        manifest,
        contains(
          '<uses-permission android:name="android.permission.health.WRITE_TOTAL_CALORIES_BURNED" />',
        ),
      );
      expect(
        manifest,
        contains(
          '<uses-permission android:name="android.permission.health.READ_WEIGHT" />',
        ),
      );
    });
  });
}
