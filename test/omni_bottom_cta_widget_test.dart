import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/core/models/app_version_info.dart';
import 'package:omnitrain/core/constants/omni_theme.dart';
import 'package:omnitrain/data/repositories/mock_workout_repository.dart';
import 'package:omnitrain/features/settings/settings_screen.dart';
import 'package:omnitrain/state/settings/settings_state.dart';
import 'package:omnitrain/widgets/layout/omni_back_header.dart';
import 'package:omnitrain/widgets/layout/omni_gradient_background.dart';
import 'package:omnitrain/widgets/layout/omni_bottom_cta.dart';
import 'helpers/fake_timer_alert_service.dart';
import 'helpers/fake_preferences_service.dart';
import 'helpers/test_content_column.dart';

// ── Helpers ──────────────────────────────────────────────────────────────

Future<MockWorkoutRepository> _freshRepo() async {
  final repo = MockWorkoutRepository();
  await repo.initialize();
  return repo;
}

void main() {
  group('OmniBottomCTA', () {
    testWidgets(
      'uses the shared primary height, width, corner radius, and vertical anchor',
      (WidgetTester tester) async {
        // Fixed surface so the test can assert exact pixel math.
        const surface = Size(400, 800);
        await tester.binding.setSurfaceSize(surface);
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          MaterialApp(
            home: OmniGradientBackground(
              child: Scaffold(
                bottomNavigationBar: OmniBottomCTA(
                  label: 'Continue',
                  onPressed: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Height: the shared `OmniTheme.buttonPrimaryHeight`.
        final ctaBox = tester.widget<SizedBox>(
          find.descendant(
            of: find.byType(OmniBottomCTA),
            matching: find.byType(SizedBox),
          ),
        );
        expect(ctaBox.height, OmniTheme.buttonPrimaryHeight);

        // Width: full-width minus 2 × horizontal padding.
        expect(
          ctaBox.width,
          double.infinity,
          reason: 'CTA must fill its parent (width: double.infinity)',
        );
        final button = tester.widget<FilledButton>(find.byType(FilledButton));
        final style = button.style!;
        final shape =
            style.shape!.resolve(<WidgetState>{})! as RoundedRectangleBorder;
        expect(
          shape.borderRadius,
          BorderRadius.circular(OmniTheme.buttonBorderRadius),
        );

        // Vertical anchor: the button's bottom edge sits at
        //   surfaceHeight - bottomSafeArea - bottomCTAVerticalBottomPadding.
        // With no bottom safe area (test default), that's
        //   surfaceHeight - OmniTheme.bottomCTAVerticalBottomPadding.
        final buttonBox = tester.getRect(find.byType(FilledButton));
        final expectedBottom =
            surface.height -
            tester.view.padding.bottom / tester.view.devicePixelRatio -
            OmniTheme.bottomCTAVerticalBottomPadding;
        expect(
          buttonBox.bottom,
          closeTo(expectedBottom, 0.5),
          reason:
              'CTA bottom must clear the device safe area by '
              'OmniTheme.bottomCTAVerticalBottomPadding',
        );

        // Width rule: the button's render box is inset by
        //   OmniTheme.bottomCTAHorizontalPadding on each side from
        //   the **centered content column's** edges, not the
        //   surface's. On a phone-class surface the column fills
        //   the surface and the assertion is identical to the
        //   pre-large-screen contract; on a tablet-class surface
        //   the column is narrower than the surface and the
        //   assertion still holds because it is measured from the
        //   column.
        final column = contentColumnRectFor(surface.width);
        final expectedLeft = column.left + OmniTheme.bottomCTAHorizontalPadding;
        final expectedRight =
            column.left + column.width - OmniTheme.bottomCTAHorizontalPadding;
        expect(buttonBox.left, closeTo(expectedLeft, 0.5));
        expect(buttonBox.right, closeTo(expectedRight, 0.5));
      },
    );

    testWidgets('respects the device bottom safe area (S-002)', (
      WidgetTester tester,
    ) async {
      // Fixed surface; force a non-zero bottom safe area via
      // MediaQuery override. This simulates an iPhone with the
      // home indicator (34 px) or an Android with the gesture
      // nav bar (~16-24 px).
      const surface = Size(400, 800);
      const bottomInset = 34.0;
      await tester.binding.setSurfaceSize(surface);
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              size: surface,
              padding: EdgeInsets.only(bottom: bottomInset),
            ),
            child: Scaffold(
              bottomNavigationBar: OmniBottomCTA(
                label: 'Save',
                onPressed: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // The button's render box bottom must be at or above
      //   surfaceHeight - bottomInset - bottomCTAVerticalBottomPadding.
      // (Above the home indicator by exactly the bottom padding.)
      final buttonBox = tester.getRect(find.byType(FilledButton));
      final expectedBottom =
          surface.height -
          bottomInset -
          OmniTheme.bottomCTAVerticalBottomPadding;
      expect(
        buttonBox.bottom,
        closeTo(expectedBottom, 0.5),
        reason:
            'CTA must sit above the home indicator, offset by '
            'OmniTheme.bottomCTAVerticalBottomPadding',
      );
    });

    testWidgets('settings screen keeps the streamlined section layout', (
      WidgetTester tester,
    ) async {
      final repo = await _freshRepo();
      final settingsState = SettingsState(repo, fakePreferencesService());
      await settingsState.initialize();

      await tester.pumpWidget(
        MaterialApp(
          home: SettingsScreen(
            settingsState: settingsState,
            timerAlertService: FakeTimerAlertService(),
            appVersionInfo: const AppVersionInfo(version: '0.0.0', build: '0'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(OmniBackHeader), findsOneWidget);
      expect(find.text('PREFERENCES'), findsOneWidget);
      expect(find.text('TRAINING'), findsNothing);
      expect(find.text('MEASUREMENTS'), findsNothing);
      expect(find.text('100 kg'), findsOneWidget);
      expect(find.text('5 km'), findsOneWidget);
      expect(find.text('Start of Week'), findsOneWidget);
      // Height unit row lives in the PREFERENCES section.
      expect(find.text('Height'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('WORKOUT'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(find.text('WORKOUT'), findsOneWidget);
      expect(find.text('Effort Rating'), findsOneWidget);
      expect(
        find.text('Ask how hard the workout was after finishing'),
        findsOneWidget,
      );

      await tester.scrollUntilVisible(
        find.text('APPEARANCE'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('APPEARANCE'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('Version 0.0.0 (0)'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(find.text('Version 0.0.0 (0)'), findsOneWidget);
      // S-001 lock-out: the legacy hardcoded literal must no longer
      // appear in the version footer.
      expect(find.text('Version 1.0.0'), findsNothing);
    });

    testWidgets(
      'settings version row reflects injected metadata, not a constant '
      '(S-002)',
      (WidgetTester tester) async {
        final repo = await _freshRepo();
        final settingsState = SettingsState(repo, fakePreferencesService());
        await settingsState.initialize();

        await tester.pumpWidget(
          MaterialApp(
            home: SettingsScreen(
              settingsState: settingsState,
              timerAlertService: FakeTimerAlertService(),
              appVersionInfo: const AppVersionInfo(
                version: '9.8.7',
                build: '6',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.text('Version 9.8.7 (6)'),
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();

        // The row must display the injected version + build, formatted
        // exactly as "Version X.Y.Z (N)", regardless of any previous
        // value the codebase might have used.
        expect(find.text('Version 9.8.7 (6)'), findsOneWidget);
        // Hardcoded literal must remain absent.
        expect(find.text('Version 1.0.0'), findsNothing);
      },
    );

    testWidgets('shows only the five retained theme options', (
      WidgetTester tester,
    ) async {
      final repo = await _freshRepo();
      final settingsState = SettingsState(repo, fakePreferencesService());
      await settingsState.initialize();

      await tester.pumpWidget(
        MaterialApp(
          home: SettingsScreen(
            settingsState: settingsState,
            timerAlertService: FakeTimerAlertService(),
            appVersionInfo: const AppVersionInfo(version: '0.0.0', build: '0'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Abyssal Neon'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Abyssal Neon'), findsOneWidget);
      expect(find.text('Forge & Ember'), findsOneWidget);
      expect(find.text('Obsidian Volt'), findsOneWidget);
      expect(find.text('Void Pulse'), findsOneWidget);
      expect(find.text('Crimson Dojo'), findsOneWidget);

      expect(find.text('Circuit Green'), findsNothing);
      expect(find.text('Arctic Core'), findsNothing);
      expect(find.text('Titanium Rose'), findsNothing);
    });
  });
}
