import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/core/models/app_version_info.dart';
import 'package:omnitrain/core/utils/rest_notification_service.dart';
import 'package:omnitrain/data/repositories/mock_workout_repository.dart';
import 'package:omnitrain/features/settings/settings_screen.dart';
import 'package:omnitrain/state/settings/settings_state.dart';

import 'helpers/fake_preferences_service.dart';
import 'helpers/fake_rest_notification_service.dart';
import 'helpers/fake_timer_alert_service.dart';

// Android exact rest pings: the service answers the "Alarms & reminders"
// switch, Settings explains it once after rest pings are turned on, and a
// Settings row stays available. Android-only: every other platform answers
// notApplicable and sees nothing.
void main() {
  group('RestNotificationService exact alarms', () {
    test('web and non-Android answer notApplicable', () async {
      final web = RestNotificationService.withPlugin(
        FlutterLocalNotificationsPlugin(),
        isWeb: true,
      );
      expect(await web.exactAlarmStatus(), ExactAlarmStatus.notApplicable);

      // The test host is not Android, so the real plugin resolves no Android
      // implementation.
      final host = RestNotificationService.withPlugin(
        FlutterLocalNotificationsPlugin(),
      );
      expect(await host.exactAlarmStatus(), ExactAlarmStatus.notApplicable);
      await host.openExactAlarmSettings(); // must not throw
    });

    test('the overrides drive status and opening', () async {
      var opened = 0;
      final service = RestNotificationService.withPlugin(
        FlutterLocalNotificationsPlugin(),
        exactAlarmStatusOverride: () async => ExactAlarmStatus.notGranted,
        openExactAlarmSettingsOverride: () async => opened++,
      );
      expect(await service.exactAlarmStatus(), ExactAlarmStatus.notGranted);
      await service.openExactAlarmSettings();
      expect(opened, 1);
    });
  });

  group('SettingsState exact alarm prompt', () {
    test('starts unasked and the answer survives a reload', () async {
      final repo = MockWorkoutRepository();
      await repo.initialize();
      final state = SettingsState(repo, fakePreferencesService());
      await state.initialize();
      expect(state.exactAlarmPromptAsked, isFalse);

      await state.setExactAlarmPromptAsked();
      expect(state.exactAlarmPromptAsked, isTrue);

      final reloaded = SettingsState(repo, fakePreferencesService());
      await reloaded.initialize();
      expect(reloaded.exactAlarmPromptAsked, isTrue);
    });
  });

  group('Settings screen exact rest pings', () {
    Future<SettingsState> makeSettings({bool notificationsAsked = true}) async {
      final repo = MockWorkoutRepository();
      await repo.initialize();
      final state = SettingsState(repo, fakePreferencesService());
      await state.initialize();
      if (notificationsAsked) await state.setNotificationPermissionAsked();
      return state;
    }

    Future<void> pump(
      WidgetTester tester,
      SettingsState settings,
      FakeRestNotificationService service,
    ) async {
      await tester.binding.setSurfaceSize(const Size(600, 2400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          home: SettingsScreen(
            settingsState: settings,
            timerAlertService: FakeTimerAlertService(),
            restNotificationService: service,
            appVersionInfo: const AppVersionInfo(version: '0.0.0', build: '0'),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> pickOneMinute(WidgetTester tester) async {
      await tester.tap(find.text('Rest Ping'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('1 min'));
      await tester.pumpAndSettle();
    }

    const rowKey = Key('settings-exact-alarm-row');

    testWidgets('no row and no prompt when the platform has no such switch', (
      tester,
    ) async {
      final settings = await makeSettings();
      final service = FakeRestNotificationService(); // notApplicable
      await pump(tester, settings, service);

      expect(find.byKey(rowKey), findsNothing);
      await pickOneMinute(tester);
      expect(find.text('Exact Rest Pings?'), findsNothing);
    });

    testWidgets('row shows Approximate and opens the system screen on tap', (
      tester,
    ) async {
      final settings = await makeSettings();
      final service = FakeRestNotificationService()
        ..exactStatus = ExactAlarmStatus.notGranted;
      await pump(tester, settings, service);

      expect(find.byKey(rowKey), findsOneWidget);
      expect(find.text('Approximate - tap to allow'), findsOneWidget);
      await tester.tap(find.byKey(rowKey));
      await tester.pumpAndSettle();
      expect(service.openExactAlarmSettingsCallCount, 1);
    });

    testWidgets('row reads On and does nothing when already allowed', (
      tester,
    ) async {
      final settings = await makeSettings();
      final service = FakeRestNotificationService()
        ..exactStatus = ExactAlarmStatus.granted;
      await pump(tester, settings, service);

      expect(find.text('On'), findsOneWidget);
      await tester.tap(find.byKey(rowKey));
      await tester.pumpAndSettle();
      expect(service.openExactAlarmSettingsCallCount, 0);
    });

    testWidgets('turning rest pings on explains it once and opens settings', (
      tester,
    ) async {
      final settings = await makeSettings();
      final service = FakeRestNotificationService()
        ..exactStatus = ExactAlarmStatus.notGranted;
      await pump(tester, settings, service);

      await pickOneMinute(tester);
      expect(find.text('Exact Rest Pings?'), findsOneWidget);

      await tester.tap(find.byKey(const Key('settings-exact-alarm-confirm')));
      await tester.pumpAndSettle();
      expect(service.openExactAlarmSettingsCallCount, 1);
      expect(settings.exactAlarmPromptAsked, isTrue);
    });

    testWidgets('Not now keeps approximate pings and never asks again', (
      tester,
    ) async {
      final settings = await makeSettings();
      final service = FakeRestNotificationService()
        ..exactStatus = ExactAlarmStatus.notGranted;
      await pump(tester, settings, service);

      await pickOneMinute(tester);
      await tester.tap(find.byKey(const Key('settings-exact-alarm-cancel')));
      await tester.pumpAndSettle();
      expect(service.openExactAlarmSettingsCallCount, 0);
      expect(settings.exactAlarmPromptAsked, isTrue);

      await tester.tap(find.text('Rest Ping'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('2 min'));
      await tester.pumpAndSettle();
      expect(find.text('Exact Rest Pings?'), findsNothing);
    });

    testWidgets('no prompt when exact alarms are already allowed', (
      tester,
    ) async {
      final settings = await makeSettings();
      final service = FakeRestNotificationService()
        ..exactStatus = ExactAlarmStatus.granted;
      await pump(tester, settings, service);

      await pickOneMinute(tester);
      expect(find.text('Exact Rest Pings?'), findsNothing);
      expect(settings.exactAlarmPromptAsked, isFalse);
    });

    testWidgets('no prompt while notifications are denied', (tester) async {
      final settings = await makeSettings();
      final service = FakeRestNotificationService()
        ..permissionGranted = false
        ..exactStatus = ExactAlarmStatus.notGranted;
      await pump(tester, settings, service);

      await pickOneMinute(tester);
      expect(find.text('Exact Rest Pings?'), findsNothing);
    });

    testWidgets('turning rest pings Off never prompts', (tester) async {
      final settings = await makeSettings();
      final service = FakeRestNotificationService()
        ..exactStatus = ExactAlarmStatus.notGranted;
      await pump(tester, settings, service);

      await tester.tap(find.text('Rest Ping'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Off').last);
      await tester.pumpAndSettle();
      expect(find.text('Exact Rest Pings?'), findsNothing);
    });
  });
}
