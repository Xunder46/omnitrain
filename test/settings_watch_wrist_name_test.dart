// The Settings watch section names the wrist by the phone's platform
// (plan 324): `WEAR OS WATCH` / `Wear OS watch` on an Android phone, and the
// Apple wording everywhere else.
//
// Plan:
// `docs/plans/2026-11-25-324-settings-wrist-name-plan/2026-11-25-324-settings-wrist-name-plan.md`
// Scenario mapping:
//   S-32401 the getters name the wrist by platform → `S-32401 ...`
//   S-32402 the Settings section and row show the platform's name →
//   `S-32402 ...`

import 'dart:async';

import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/core/models/app_version_info.dart';
import 'package:omnitrain/core/platform/watch_link_info.dart';
import 'package:omnitrain/core/platform/watch_link_source.dart';
import 'package:omnitrain/data/repositories/mock_workout_repository.dart';
import 'package:omnitrain/features/settings/settings_screen.dart';
import 'package:omnitrain/state/settings/settings_state.dart';
import 'package:omnitrain/state/watch/watch_link_state.dart';

import 'helpers/fake_preferences_service.dart';
import 'helpers/fake_rest_notification_service.dart';
import 'helpers/fake_timer_alert_service.dart';

const WatchLinkInfo _notPaired = WatchLinkInfo(
  paired: false,
  appInstalled: false,
  reachable: false,
);

const WatchLinkInfo _connected = WatchLinkInfo(
  paired: true,
  appInstalled: true,
  reachable: true,
);

/// The fake source the state test uses, copied here so the widget test owns
/// its own instance.
class _Source implements WatchLinkSource {
  WatchLinkInfo infoValue = _connected;
  Object? infoError;

  final StreamController<WatchLinkInfo> changes =
      StreamController<WatchLinkInfo>.broadcast();
  final StreamController<DateTime> heardEvents =
      StreamController<DateTime>.broadcast();

  @override
  Future<WatchLinkInfo> linkInfo() async {
    final error = infoError;
    if (error != null) throw error;
    return infoValue;
  }

  @override
  Stream<WatchLinkInfo> get linkChanges => changes.stream;

  @override
  Stream<DateTime> get heard => heardEvents.stream;

  Future<void> close() async {
    await changes.close();
    await heardEvents.close();
  }
}

void main() {
  Future<SettingsState> makeSettings() async {
    final repo = MockWorkoutRepository();
    await repo.initialize();
    final state = SettingsState(repo, fakePreferencesService());
    await state.initialize();
    return state;
  }

  Future<void> pumpSettings(
    WidgetTester tester, {
    required SettingsState settings,
    WatchLinkState? watchLinkState,
    Size size = const Size(800, 3000),
  }) async {
    // The whole Settings column, so every section header is laid out and can
    // be compared by position. The size is set on the view the way
    // `settings_data_section_test.dart` does, so the narrow phone case can
    // ask for 360x800.
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: SettingsScreen(
          settingsState: settings,
          timerAlertService: FakeTimerAlertService(),
          restNotificationService: FakeRestNotificationService(),
          appVersionInfo: const AppVersionInfo(version: '0.0.0', build: '0'),
          watchLinkState: watchLinkState,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<WatchLinkState> makeWatchLink(
    _Source source,
    MockWorkoutRepository repository, {
    WatchLinkInfo info = _connected,
    required TargetPlatform platform,
  }) async {
    source.infoValue = info;
    final state = WatchLinkState(
      source: source,
      repository: repository,
      platform: platform,
    );
    await state.initialize();
    return state;
  }

  group('S-32401 the getters name the wrist by platform', () {
    WatchLinkState linkOf(TargetPlatform platform) {
      final link = WatchLinkState(
        source: _Source(),
        repository: MockWorkoutRepository(),
        platform: platform,
      );
      addTearDown(link.dispose);
      return link;
    }

    test('S-32401 Android names the Wear OS watch', () {
      final link = linkOf(TargetPlatform.android);

      expect(link.wristName, 'Wear OS watch');
      expect(link.sectionTitle, 'WEAR OS WATCH');
    });

    for (final platform in [
      TargetPlatform.iOS,
      TargetPlatform.macOS,
      TargetPlatform.fuchsia,
    ]) {
      test('S-32401 $platform keeps the Apple wording', () {
        final link = linkOf(platform);

        expect(link.wristName, 'Apple Watch');
        expect(link.sectionTitle, 'APPLE WATCH');
      });
    }

    test('S-32401 with no platform argument the test platform decides', () {
      // Registered before the first set, so the invariant check always sees
      // the override cleared.
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final source = _Source();

      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final android = WatchLinkState(
        source: source,
        repository: MockWorkoutRepository(),
      );
      addTearDown(android.dispose);
      expect(android.wristName, 'Wear OS watch');
      expect(android.sectionTitle, 'WEAR OS WATCH');

      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final ios = WatchLinkState(
        source: source,
        repository: MockWorkoutRepository(),
      );
      addTearDown(ios.dispose);
      expect(ios.wristName, 'Apple Watch');
      expect(ios.sectionTitle, 'APPLE WATCH');
    });
  });

  group('S-32402 the Settings section and row show the platform name', () {
    testWidgets('S-32402 a connected Wear OS watch on Android', (
      WidgetTester tester,
    ) async {
      final source = _Source();
      final repository = MockWorkoutRepository();
      await repository.initialize();
      final watch = await makeWatchLink(
        source,
        repository,
        platform: TargetPlatform.android,
      );
      addTearDown(() {
        watch.dispose();
        unawaited(source.close());
      });
      source.heardEvents.add(
        DateTime.now().subtract(const Duration(minutes: 5)),
      );
      await tester.pump();
      final settings = await makeSettings();

      await pumpSettings(tester, settings: settings, watchLinkState: watch);

      expect(find.text('WEAR OS WATCH'), findsOneWidget);
      expect(find.text('Wear OS watch'), findsOneWidget);
      expect(find.text('APPLE WATCH'), findsNothing);
      expect(find.text('Apple Watch'), findsNothing);
      expect(find.text('Connected'), findsOneWidget);
      expect(find.text('Last synced 5 min ago'), findsOneWidget);

      final workout = tester.getTopLeft(find.text('WORKOUT')).dy;
      final wearOs = tester.getTopLeft(find.text('WEAR OS WATCH')).dy;
      final health = tester.getTopLeft(find.text('HEALTH')).dy;
      expect(workout, lessThan(wearOs));
      expect(wearOs, lessThan(health));
    });

    testWidgets('S-32402 a not-paired state on Android keeps its words', (
      WidgetTester tester,
    ) async {
      final source = _Source();
      final repository = MockWorkoutRepository();
      await repository.initialize();
      final watch = await makeWatchLink(
        source,
        repository,
        info: _notPaired,
        platform: TargetPlatform.android,
      );
      addTearDown(() {
        watch.dispose();
        unawaited(source.close());
      });
      final settings = await makeSettings();

      await pumpSettings(tester, settings: settings, watchLinkState: watch);

      expect(find.text('WEAR OS WATCH'), findsOneWidget);
      expect(find.text('Wear OS watch'), findsOneWidget);
      expect(find.text('Not paired'), findsOneWidget);
      expect(find.text('Never synced'), findsOneWidget);
    });

    testWidgets('S-32402 iOS keeps the Apple words', (
      WidgetTester tester,
    ) async {
      final source = _Source();
      final repository = MockWorkoutRepository();
      await repository.initialize();
      final watch = await makeWatchLink(
        source,
        repository,
        platform: TargetPlatform.iOS,
      );
      addTearDown(() {
        watch.dispose();
        unawaited(source.close());
      });
      final settings = await makeSettings();

      await pumpSettings(tester, settings: settings, watchLinkState: watch);

      expect(find.text('APPLE WATCH'), findsOneWidget);
      expect(find.text('Apple Watch'), findsOneWidget);
      expect(find.text('WEAR OS WATCH'), findsNothing);
      expect(find.text('Wear OS watch'), findsNothing);
      expect(find.text('Connected'), findsOneWidget);
    });

    testWidgets('S-32402 the Wear OS title lays out at 360x800', (
      WidgetTester tester,
    ) async {
      final source = _Source();
      final repository = MockWorkoutRepository();
      await repository.initialize();
      final watch = await makeWatchLink(
        source,
        repository,
        platform: TargetPlatform.android,
      );
      addTearDown(() {
        watch.dispose();
        unawaited(source.close());
      });
      final settings = await makeSettings();

      await pumpSettings(
        tester,
        settings: settings,
        watchLinkState: watch,
        size: const Size(360, 800),
      );

      expect(tester.takeException(), isNull);
      expect(find.text('WEAR OS WATCH'), findsOneWidget);
      expect(find.text('Wear OS watch'), findsOneWidget);
    });
  });
}
