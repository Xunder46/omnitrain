import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/app.dart';
import 'package:omnitrain/core/services/routine_session_service.dart';
import 'package:omnitrain/core/services/session_summary_service.dart';
import 'package:omnitrain/core/constants/modality.dart';
import 'package:omnitrain/core/constants/omni_theme.dart';
import 'package:omnitrain/data/models/models.dart';
import 'package:omnitrain/data/repositories/mock_workout_repository.dart';
import 'package:omnitrain/features/calendar/calendar_screen.dart';
import 'package:omnitrain/features/calendar/day_session_list_screen.dart';
import 'package:omnitrain/state/calendar/calendar_state.dart';
import 'package:omnitrain/state/period/period_state.dart';
import 'package:omnitrain/state/routine/routine_state.dart';
import 'package:omnitrain/state/settings/settings_state.dart';
import 'package:omnitrain/state/workout/workout_state.dart';
import 'package:omnitrain/widgets/layout/omni_back_header.dart';
import 'package:omnitrain/widgets/layout/omni_gradient_background.dart';
import 'package:omnitrain/widgets/layout/omni_bottom_cta.dart';
import 'package:omnitrain/widgets/common/omni_empty_state.dart';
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
  // ══════════════════════════════════════════════════════════════════════════
  // CalendarScreen
  // ══════════════════════════════════════════════════════════════════════════

  group('CalendarScreen', () {
    Future<
      ({
        CalendarState calendarState,
        PeriodState periodState,
        WorkoutState workoutState,
        RoutineState routineState,
        RoutineSessionService routineSessionService,
        SessionSummaryService sessionSummaryService,
        SettingsState settingsState,
      })
    >
    setupCalendar() async {
      final repo = await _freshRepo();
      final calendarState = CalendarState(repo);
      await calendarState.init();
      final periodState = PeriodState(repo);
      final workoutState = WorkoutState(repo);
      final routineState = RoutineState(repo);
      final routineSessionService = RoutineSessionService(repo);
      final sessionSummaryService = SessionSummaryService(repo);
      final settingsState = SettingsState(repo, fakePreferencesService());
      return (
        calendarState: calendarState,
        periodState: periodState,
        workoutState: workoutState,
        routineState: routineState,
        routineSessionService: routineSessionService,
        sessionSummaryService: sessionSummaryService,
        settingsState: settingsState,
      );
    }

    testWidgets('renders Calendar title and month navigation', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(400, 1000));
      final deps = await setupCalendar();

      await tester.pumpWidget(
        MaterialApp(
          home: CalendarScreen(
            calendarState: deps.calendarState,
            periodState: deps.periodState,
            workoutState: deps.workoutState,
            routineState: deps.routineState,
            routineSessionService: deps.routineSessionService,
            sessionSummaryService: deps.sessionSummaryService,
            settingsState: deps.settingsState,
            timerAlertService: FakeTimerAlertService(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(OmniBackHeader), findsOneWidget);
      expect(find.text('Calendar'), findsOneWidget);
      expect(find.byIcon(Icons.chevron_left), findsOneWidget);
      expect(find.byIcon(Icons.chevron_right), findsOneWidget);
    });

    testWidgets('shows weekday headers', (WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 1000));
      final deps = await setupCalendar();

      await tester.pumpWidget(
        MaterialApp(
          home: CalendarScreen(
            calendarState: deps.calendarState,
            periodState: deps.periodState,
            workoutState: deps.workoutState,
            routineState: deps.routineState,
            routineSessionService: deps.routineSessionService,
            sessionSummaryService: deps.sessionSummaryService,
            settingsState: deps.settingsState,
            timerAlertService: FakeTimerAlertService(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Mon'), findsOneWidget);
      expect(find.text('Sun'), findsOneWidget);
    });

    testWidgets('navigating months changes displayed month', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(400, 1000));
      final deps = await setupCalendar();

      await tester.pumpWidget(
        MaterialApp(
          home: CalendarScreen(
            calendarState: deps.calendarState,
            periodState: deps.periodState,
            workoutState: deps.workoutState,
            routineState: deps.routineState,
            routineSessionService: deps.routineSessionService,
            sessionSummaryService: deps.sessionSummaryService,
            settingsState: deps.settingsState,
            timerAlertService: FakeTimerAlertService(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final initialMonth = deps.calendarState.month;

      await tester.tap(find.byIcon(Icons.chevron_left));
      await tester.pumpAndSettle();

      if (initialMonth == 1) {
        expect(deps.calendarState.month, 12);
      } else {
        expect(deps.calendarState.month, initialMonth - 1);
      }
    });
  });

  group('DaySessionListScreen', () {
    testWidgets('shows "No sessions on this day." for a past date', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(400, 1000));
      final repo = await _freshRepo();
      final calendarState = CalendarState(repo);
      await calendarState.init();
      final routineState = RoutineState(repo);
      final workoutState = WorkoutState(repo);
      final routineSessionService = RoutineSessionService(repo);
      final sessionSummaryService = SessionSummaryService(repo);

      final pastDate = DateTime(2020, 1, 15);

      await tester.pumpWidget(
        MaterialApp(
          home: DaySessionListScreen(
            date: pastDate,
            calendarState: calendarState,
            routineState: routineState,
            workoutState: workoutState,
            routineSessionService: routineSessionService,
            sessionSummaryService: sessionSummaryService,
            settingsState: SettingsState(repo, fakePreferencesService()),
            timerAlertService: FakeTimerAlertService(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(OmniBackHeader), findsOneWidget);
      expect(find.text('No sessions on this day.'), findsOneWidget);
    });

    testWidgets('shows "No sessions planned yet." for a future date', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(400, 1000));
      final repo = await _freshRepo();
      final calendarState = CalendarState(repo);
      await calendarState.init();
      final routineState = RoutineState(repo);
      final workoutState = WorkoutState(repo);
      final routineSessionService = RoutineSessionService(repo);
      final sessionSummaryService = SessionSummaryService(repo);

      final futureDate = DateTime(2099, 12, 31);

      await tester.pumpWidget(
        MaterialApp(
          home: DaySessionListScreen(
            date: futureDate,
            calendarState: calendarState,
            routineState: routineState,
            workoutState: workoutState,
            routineSessionService: routineSessionService,
            sessionSummaryService: sessionSummaryService,
            settingsState: SettingsState(repo, fakePreferencesService()),
            timerAlertService: FakeTimerAlertService(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('No sessions planned yet.'), findsOneWidget);
    });

    testWidgets('empty day renders the shared OmniEmptyState (S-2802)', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(400, 1000));
      final repo = await _freshRepo();
      final calendarState = CalendarState(repo);
      await calendarState.init();
      final routineState = RoutineState(repo);
      final workoutState = WorkoutState(repo);

      Widget screen(DateTime date) => MaterialApp(
        home: DaySessionListScreen(
          date: date,
          calendarState: calendarState,
          routineState: routineState,
          workoutState: workoutState,
          routineSessionService: RoutineSessionService(repo),
          sessionSummaryService: SessionSummaryService(repo),
          settingsState: SettingsState(repo, fakePreferencesService()),
          timerAlertService: FakeTimerAlertService(),
        ),
      );

      // A past day is read-only — no bottom button, so no hint naming one.
      await tester.pumpWidget(screen(DateTime(2020, 1, 15)));
      await tester.pumpAndSettle();
      expect(find.byType(OmniEmptyState), findsOneWidget);
      expect(
        find.widgetWithText(OmniEmptyState, 'No sessions on this day.'),
        findsOneWidget,
      );
      expect(find.text('Add one with the button below.'), findsNothing);

      // A future day has the "+ New Planned Session" CTA to point at.
      await tester.pumpWidget(screen(DateTime(2099, 12, 31)));
      await tester.pumpAndSettle();
      expect(find.byType(OmniEmptyState), findsOneWidget);
      expect(
        find.widgetWithText(OmniEmptyState, 'No sessions planned yet.'),
        findsOneWidget,
      );
      expect(
        find.widgetWithText(OmniEmptyState, 'Add one with the button below.'),
        findsOneWidget,
      );
    });

    testWidgets('shows formatted date in AppBar title', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(400, 1000));
      final repo = await _freshRepo();
      final calendarState = CalendarState(repo);
      await calendarState.init();
      final routineState = RoutineState(repo);
      final workoutState = WorkoutState(repo);
      final routineSessionService = RoutineSessionService(repo);
      final sessionSummaryService = SessionSummaryService(repo);

      // Use a fixed past date so OmniDateUtils.formatShort produces known output
      final date = DateTime(2024, 6, 15); // "Jun 15, 2024"

      await tester.pumpWidget(
        MaterialApp(
          home: DaySessionListScreen(
            date: date,
            calendarState: calendarState,
            routineState: routineState,
            workoutState: workoutState,
            routineSessionService: routineSessionService,
            sessionSummaryService: sessionSummaryService,
            settingsState: SettingsState(repo, fakePreferencesService()),
            timerAlertService: FakeTimerAlertService(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // title contains the date in some format — AppBar must render a Text with date
      expect(find.textContaining('Jun'), findsOneWidget);
    });

    testWidgets(
      'planned session form shows session type and full mode labels',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(400, 1000));
        final repo = await _freshRepo();
        final calendarState = CalendarState(repo);
        await calendarState.init();
        final routineState = RoutineState(repo);
        final workoutState = WorkoutState(repo);
        final routineSessionService = RoutineSessionService(repo);
        final sessionSummaryService = SessionSummaryService(repo);

        final futureDate = DateTime(2099, 12, 31);

        await tester.pumpWidget(
          MaterialApp(
            home: DaySessionListScreen(
              date: futureDate,
              calendarState: calendarState,
              routineState: routineState,
              workoutState: workoutState,
              routineSessionService: routineSessionService,
              sessionSummaryService: sessionSummaryService,
              settingsState: SettingsState(repo, fakePreferencesService()),
              timerAlertService: FakeTimerAlertService(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.widgetWithText(FilledButton, '+ New Planned Session'),
        );
        await tester.pumpAndSettle();

        expect(find.text('Session Type'), findsOneWidget);
        expect(
          find.widgetWithText(FilledButton, 'Free Training'),
          findsOneWidget,
        );
        expect(find.widgetWithText(OutlinedButton, 'Routine'), findsOneWidget);
      },
    );

    testWidgets(
      'planned session form uses active theme tokens for sheet, title, and close icon',
      (WidgetTester tester) async {
        addTearDown(() => OmniTheme.activeTheme = AppTheme.abyssalNeon);
        OmniTheme.activeTheme = AppTheme.forgeEmber;

        await tester.binding.setSurfaceSize(const Size(400, 1000));
        final repo = await _freshRepo();
        final calendarState = CalendarState(repo);
        await calendarState.init();
        final routineState = RoutineState(repo);
        final workoutState = WorkoutState(repo);
        final routineSessionService = RoutineSessionService(repo);
        final sessionSummaryService = SessionSummaryService(repo);
        final forgeTokens = OmniTheme.colorsForTheme(AppTheme.forgeEmber);
        final forgeTheme = buildTheme(
          theme: AppTheme.forgeEmber,
          brightness: Brightness.dark,
          background: forgeTokens.backgroundBottom,
          surface: forgeTokens.surface,
          secondary: forgeTokens.secondary,
          textPrimary: const Color(0xFFE6EDF3),
          textSecondary: forgeTokens.textMuted,
          divider: forgeTokens.divider,
          onPrimary: getOnPrimaryForTheme(AppTheme.forgeEmber),
          onSecondary: getOnSecondaryForTheme(AppTheme.forgeEmber),
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: forgeTheme,
            home: DaySessionListScreen(
              date: DateTime(2099, 12, 31),
              calendarState: calendarState,
              routineState: routineState,
              workoutState: workoutState,
              routineSessionService: routineSessionService,
              sessionSummaryService: sessionSummaryService,
              settingsState: SettingsState(repo, fakePreferencesService()),
              timerAlertService: FakeTimerAlertService(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.widgetWithText(FilledButton, '+ New Planned Session'),
        );
        await tester.pumpAndSettle();

        final tokens = OmniTheme.colorsForTheme(AppTheme.forgeEmber);
        final sheetContainer = tester.widget<Container>(
          find.byWidgetPredicate((widget) {
            if (widget is! Container) return false;
            final decoration = widget.decoration;
            if (decoration is! BoxDecoration) return false;
            return decoration.borderRadius ==
                const BorderRadius.vertical(top: Radius.circular(20));
          }).first,
        );
        final sheetDecoration = sheetContainer.decoration! as BoxDecoration;
        expect(sheetDecoration.color, tokens.surface);

        final titleText = tester.widget<Text>(
          find.descendant(
            of: find.byType(BottomSheet),
            matching: find.text('New Planned Session'),
          ),
        );
        expect(titleText.style?.color, tokens.textMuted);

        final closeButton = tester.widget<IconButton>(
          find.descendant(
            of: find.byType(BottomSheet),
            matching: find.widgetWithIcon(IconButton, Icons.close),
          ),
        );
        expect(closeButton.color, tokens.textMuted);
      },
    );

    testWidgets(
      'planned session form reflects new theme tokens after theme switch and rebuild',
      (WidgetTester tester) async {
        addTearDown(() => OmniTheme.activeTheme = AppTheme.abyssalNeon);

        await tester.binding.setSurfaceSize(const Size(400, 1000));
        final repo = await _freshRepo();
        final calendarState = CalendarState(repo);
        await calendarState.init();
        final routineState = RoutineState(repo);
        final workoutState = WorkoutState(repo);
        final routineSessionService = RoutineSessionService(repo);
        final sessionSummaryService = SessionSummaryService(repo);

        Future<void> pumpDayScreen() async {
          await tester.pumpWidget(
            MaterialApp(
              home: DaySessionListScreen(
                date: DateTime(2099, 12, 31),
                calendarState: calendarState,
                routineState: routineState,
                workoutState: workoutState,
                routineSessionService: routineSessionService,
                sessionSummaryService: sessionSummaryService,
                settingsState: SettingsState(repo, fakePreferencesService()),
                timerAlertService: FakeTimerAlertService(),
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(
            find.widgetWithText(FilledButton, '+ New Planned Session'),
          );
          await tester.pumpAndSettle();
        }

        OmniTheme.activeTheme = AppTheme.forgeEmber;
        await pumpDayScreen();

        Color sheetColorForTopRadiusSheet() {
          final container = tester.widget<Container>(
            find.byWidgetPredicate((widget) {
              if (widget is! Container) return false;
              final decoration = widget.decoration;
              if (decoration is! BoxDecoration) return false;
              return decoration.borderRadius ==
                  const BorderRadius.vertical(top: Radius.circular(20));
            }).first,
          );
          final decoration = container.decoration! as BoxDecoration;
          return decoration.color!;
        }

        final closeA = tester.widget<IconButton>(
          find.descendant(
            of: find.byType(BottomSheet),
            matching: find.widgetWithIcon(IconButton, Icons.close),
          ),
        );
        final sheetA = sheetColorForTopRadiusSheet();
        final tokensA = OmniTheme.colorsForTheme(AppTheme.forgeEmber);
        expect(sheetA, tokensA.surface);
        expect(closeA.color, tokensA.textMuted);

        await tester.tap(
          find.descendant(
            of: find.byType(BottomSheet),
            matching: find.widgetWithIcon(IconButton, Icons.close),
          ),
        );
        await tester.pumpAndSettle();

        OmniTheme.activeTheme = AppTheme.malachiteCore;
        await pumpDayScreen();

        final closeB = tester.widget<IconButton>(
          find.descendant(
            of: find.byType(BottomSheet),
            matching: find.widgetWithIcon(IconButton, Icons.close),
          ),
        );
        final sheetB = sheetColorForTopRadiusSheet();
        final tokensB = OmniTheme.colorsForTheme(AppTheme.malachiteCore);
        expect(sheetB, tokensB.surface);
        expect(closeB.color, tokensB.textMuted);
        expect(sheetB, isNot(sheetA));
      },
    );

    testWidgets(
      'planned session mode toggle keeps selected and unselected styles theme-consistent',
      (WidgetTester tester) async {
        addTearDown(() => OmniTheme.activeTheme = AppTheme.abyssalNeon);
        OmniTheme.activeTheme = AppTheme.forgeEmber;

        await tester.binding.setSurfaceSize(const Size(400, 1000));
        final repo = await _freshRepo();
        final calendarState = CalendarState(repo);
        await calendarState.init();
        final routineState = RoutineState(repo);
        final workoutState = WorkoutState(repo);
        final routineSessionService = RoutineSessionService(repo);
        final sessionSummaryService = SessionSummaryService(repo);
        final forgeTokens = OmniTheme.colorsForTheme(AppTheme.forgeEmber);
        final forgeTheme = buildTheme(
          theme: AppTheme.forgeEmber,
          brightness: Brightness.dark,
          background: forgeTokens.backgroundBottom,
          surface: forgeTokens.surface,
          secondary: forgeTokens.secondary,
          textPrimary: const Color(0xFFE6EDF3),
          textSecondary: forgeTokens.textMuted,
          divider: forgeTokens.divider,
          onPrimary: getOnPrimaryForTheme(AppTheme.forgeEmber),
          onSecondary: getOnSecondaryForTheme(AppTheme.forgeEmber),
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: forgeTheme,
            home: DaySessionListScreen(
              date: DateTime(2099, 12, 31),
              calendarState: calendarState,
              routineState: routineState,
              workoutState: workoutState,
              routineSessionService: routineSessionService,
              sessionSummaryService: sessionSummaryService,
              settingsState: SettingsState(repo, fakePreferencesService()),
              timerAlertService: FakeTimerAlertService(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.widgetWithText(FilledButton, '+ New Planned Session'),
        );
        await tester.pumpAndSettle();

        final bottomSheet = find.byType(BottomSheet);
        final selectedStyle = tester
            .widget<FilledButton>(
              find.descendant(
                of: bottomSheet,
                matching: find.widgetWithText(FilledButton, 'Free Training'),
              ),
            )
            .style!;
        final unselectedStyle = tester
            .widget<OutlinedButton>(
              find.descendant(
                of: bottomSheet,
                matching: find.widgetWithText(OutlinedButton, 'Routine'),
              ),
            )
            .style!;

        final selectedBackground = selectedStyle.backgroundColor?.resolve({});
        final selectedBorder = selectedStyle.side?.resolve({});
        final unselectedBorder = unselectedStyle.side?.resolve({});

        expect(
          selectedBackground,
          OmniTheme.colorsForTheme(
            AppTheme.forgeEmber,
          ).primary.withValues(alpha: 0.22),
        );
        expect(
          selectedBorder?.color,
          OmniTheme.colorsForTheme(
            AppTheme.forgeEmber,
          ).primary.withValues(alpha: 0.75),
        );

        await tester.tap(
          find.descendant(
            of: bottomSheet,
            matching: find.widgetWithText(OutlinedButton, 'Routine'),
          ),
        );
        await tester.pumpAndSettle();

        final selectedRoutineStyle = tester
            .widget<FilledButton>(
              find.descendant(
                of: bottomSheet,
                matching: find.widgetWithText(FilledButton, 'Routine'),
              ),
            )
            .style!;
        final unselectedFreeStyle = tester
            .widget<OutlinedButton>(
              find.descendant(
                of: bottomSheet,
                matching: find.widgetWithText(OutlinedButton, 'Free Training'),
              ),
            )
            .style!;

        final selectedRoutineBackground = selectedRoutineStyle.backgroundColor
            ?.resolve({});
        final selectedRoutineBorder = selectedRoutineStyle.side?.resolve({});
        final unselectedFreeBorder = unselectedFreeStyle.side?.resolve({});

        expect(selectedRoutineBackground, selectedBackground);
        expect(selectedRoutineBorder?.color, selectedBorder?.color);
        expect(unselectedFreeBorder?.color, unselectedBorder?.color);
      },
    );

    testWidgets(
      'edit planned session opens shared form with session type toggle',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(400, 1000));
        final repo = await _freshRepo();
        final calendarState = CalendarState(repo);
        await calendarState.init();
        final routineState = RoutineState(repo);
        final workoutState = WorkoutState(repo);
        final routineSessionService = RoutineSessionService(repo);
        final sessionSummaryService = SessionSummaryService(repo);

        final today = DateTime.now();
        await calendarState.createPlannedSession(
          date: today,
          modality: Modality.cardioEndurance,
          title: 'Planned Test',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: DaySessionListScreen(
              date: DateTime(today.year, today.month, today.day),
              calendarState: calendarState,
              routineState: routineState,
              workoutState: workoutState,
              routineSessionService: routineSessionService,
              sessionSummaryService: sessionSummaryService,
              settingsState: SettingsState(repo, fakePreferencesService()),
              timerAlertService: FakeTimerAlertService(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Planned Test'));
        await tester.pumpAndSettle();

        expect(find.text('Edit Session'), findsOneWidget);
        expect(find.text('Session Type'), findsOneWidget);
        expect(find.text('Free Training'), findsAtLeastNWidgets(1));
        expect(find.text('Routine'), findsOneWidget);
      },
    );

    testWidgets(
      'completed session cards show time, duration, and feeling border',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(400, 1000));
        final repo = await _freshRepo();
        final today = DateTime.now();
        final startedAt = DateTime(today.year, today.month, today.day, 13, 5);
        final timestamp = startedAt.millisecondsSinceEpoch;

        await repo.createSession(
          TrainingSession(
            id: 'session-complete',
            ownerUserId: 'u-1',
            startedAtMs: timestamp,
            endedAtMs: startedAt
                .add(const Duration(minutes: 72))
                .millisecondsSinceEpoch,
            title: 'Lunch Lift',
            modality: Modality.resistanceLifting,
            sessionFeeling: 4,
            createdAtMs: timestamp,
            updatedAtMs: timestamp,
          ),
        );

        final calendarState = CalendarState(repo);
        await calendarState.init();
        final routineState = RoutineState(repo);
        final workoutState = WorkoutState(repo);
        final routineSessionService = RoutineSessionService(repo);
        final sessionSummaryService = SessionSummaryService(repo);

        await tester.pumpWidget(
          MaterialApp(
            home: DaySessionListScreen(
              date: DateTime(today.year, today.month, today.day),
              calendarState: calendarState,
              routineState: routineState,
              workoutState: workoutState,
              routineSessionService: routineSessionService,
              sessionSummaryService: sessionSummaryService,
              settingsState: SettingsState(repo, fakePreferencesService()),
              timerAlertService: FakeTimerAlertService(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Lunch Lift'), findsOneWidget);
        expect(find.text('1:05 PM · 1h 12m'), findsOneWidget);

        final highlightedCards = tester
            .widgetList<Container>(find.byType(Container))
            .where((container) {
              final decoration = container.decoration;
              if (decoration is! BoxDecoration ||
                  decoration.border is! Border) {
                return false;
              }
              final border = decoration.border! as Border;
              return border.left.width == 4;
            })
            .toList();

        expect(highlightedCards, isNotEmpty);
        final border =
            (highlightedCards.first.decoration! as BoxDecoration).border!
                as Border;
        // Session has sessionFeeling: 4 → ramp step 4, asserted against the
        // token directly so a regression in feelingColor fails here.
        expect(border.left.color, OmniTheme.colors.intensityRamp.step4);
      },
    );

    testWidgets(
      'completed session cards without a feeling keep the standard border',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(400, 1000));
        final repo = await _freshRepo();
        final today = DateTime.now();
        final startedAt = DateTime(today.year, today.month, today.day, 9, 7);
        final timestamp = startedAt.millisecondsSinceEpoch;

        await repo.createSession(
          TrainingSession(
            id: 'session-neutral',
            ownerUserId: 'u-1',
            startedAtMs: timestamp,
            endedAtMs: startedAt
                .add(const Duration(minutes: 45))
                .millisecondsSinceEpoch,
            title: 'Easy Spin',
            modality: Modality.cardioEndurance,
            createdAtMs: timestamp,
            updatedAtMs: timestamp,
          ),
        );

        final calendarState = CalendarState(repo);
        await calendarState.init();
        final routineState = RoutineState(repo);
        final workoutState = WorkoutState(repo);
        final routineSessionService = RoutineSessionService(repo);
        final sessionSummaryService = SessionSummaryService(repo);

        await tester.pumpWidget(
          MaterialApp(
            home: DaySessionListScreen(
              date: DateTime(today.year, today.month, today.day),
              calendarState: calendarState,
              routineState: routineState,
              workoutState: workoutState,
              routineSessionService: routineSessionService,
              sessionSummaryService: sessionSummaryService,
              settingsState: SettingsState(repo, fakePreferencesService()),
              timerAlertService: FakeTimerAlertService(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Easy Spin'), findsOneWidget);
        expect(find.text('9:07 AM · 45m'), findsOneWidget);

        final themeColors = OmniTheme.colorsForTheme(OmniTheme.activeTheme);
        final standardCards = tester
            .widgetList<Container>(find.byType(Container))
            .where((container) {
              final decoration = container.decoration;
              if (decoration is! BoxDecoration ||
                  decoration.border is! Border) {
                return false;
              }
              final border = decoration.border! as Border;
              return border.left.width != 4 &&
                  border.left.color == themeColors.surfaceBorder;
            })
            .toList();

        expect(standardCards, isNotEmpty);
      },
    );

    testWidgets(
      'rolling completed session shows start time only — no duration suffix',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(400, 1000));
        final repo = await _freshRepo();
        final today = DateTime.now();

        // Rolling session starts at 8:00 AM, stays open 8 h of wall-clock.
        final rollingStart = DateTime(
          today.year,
          today.month,
          today.day,
          8,
          0,
        ).millisecondsSinceEpoch;
        await repo.createSession(
          TrainingSession(
            id: 'session-rolling',
            ownerUserId: 'u-1',
            startedAtMs: rollingStart,
            endedAtMs: rollingStart + 28800000, // 8 h wall-clock
            isRolling: true,
            title: 'Rolling Day',
            createdAtMs: rollingStart,
            updatedAtMs: rollingStart,
          ),
        );

        // Non-rolling session starts at 10:30 AM, lasts 1 h.
        final nonRollingStart = DateTime(
          today.year,
          today.month,
          today.day,
          10,
          30,
        ).millisecondsSinceEpoch;
        await repo.createSession(
          TrainingSession(
            id: 'session-normal',
            ownerUserId: 'u-1',
            startedAtMs: nonRollingStart,
            endedAtMs: nonRollingStart + 3600000, // 1 h
            isRolling: false,
            title: 'Normal Lift',
            createdAtMs: nonRollingStart,
            updatedAtMs: nonRollingStart,
          ),
        );

        final calendarState = CalendarState(repo);
        await calendarState.init();

        await tester.pumpWidget(
          MaterialApp(
            home: DaySessionListScreen(
              date: DateTime(today.year, today.month, today.day),
              calendarState: calendarState,
              routineState: RoutineState(repo),
              workoutState: WorkoutState(repo),
              routineSessionService: RoutineSessionService(repo),
              sessionSummaryService: SessionSummaryService(repo),
              settingsState: SettingsState(repo, fakePreferencesService()),
              timerAlertService: FakeTimerAlertService(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Rolling session: only start time, no duration suffix.
        expect(find.text('8:00 AM'), findsOneWidget);
        expect(
          find.textContaining('8:00 AM ·'),
          findsNothing,
          reason: 'Rolling session must not show a duration suffix',
        );

        // Non-rolling session: start time + duration suffix.
        expect(find.text('10:30 AM · 1h 0m'), findsOneWidget);
      },
    );

    testWidgets(
      'anchors the primary bottom CTA at the shared width and vertical anchor for today/future dates (S-001)',
      (tester) async {
        // Fixed surface so the test can assert exact pixel math.
        const surface = Size(400, 800);
        await tester.binding.setSurfaceSize(surface);
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final repo = await _freshRepo();
        final calendarState = CalendarState(repo);
        await calendarState.init();
        final routineState = RoutineState(repo);
        final workoutState = WorkoutState(repo);
        final routineSessionService = RoutineSessionService(repo);
        final sessionSummaryService = SessionSummaryService(repo);

        // Future date — primary bottom CTA must be visible.
        final futureDate = DateTime(2099, 12, 31);

        // Production pushes this screen via OmniRoute, which wraps
        // it in OmniGradientBackground — we mirror that here so
        // the large-screen content column cap is exercised.
        await tester.pumpWidget(
          MaterialApp(
            home: OmniGradientBackground(
              child: DaySessionListScreen(
                date: futureDate,
                calendarState: calendarState,
                routineState: routineState,
                workoutState: workoutState,
                routineSessionService: routineSessionService,
                sessionSummaryService: sessionSummaryService,
                settingsState: SettingsState(repo, fakePreferencesService()),
                timerAlertService: FakeTimerAlertService(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // The host's Scaffold has a non-null bottomNavigationBar
        // (the shared primary bottom CTA on the bottomNavigationBar
        // slot, not inline in the body).
        final scaffold = tester.widget<Scaffold>(find.byType(Scaffold).first);
        expect(
          scaffold.bottomNavigationBar,
          isNotNull,
          reason:
              'Today/future DaySessionListScreen must have a primary '
              'bottom CTA on the host Scaffold.bottomNavigationBar',
        );

        // The CTA is an OmniBottomCTA. We look for it as a descendant
        // of the Scaffold because the bottomNavigationBar slot is the
        // canonical location.
        final ctaFinder = find.descendant(
          of: find.byType(Scaffold),
          matching: find.byType(OmniBottomCTA),
        );
        expect(ctaFinder, findsOneWidget);

        // The CTA label is "+ New Planned Session" — preserved verbatim
        // from the previous inline `_AddButton` widget.
        expect(
          find.widgetWithText(FilledButton, '+ New Planned Session'),
          findsOneWidget,
        );

        // The CTA sits at the shared width and vertical anchor,
        // measured from the **centered content column's** edges
        // (not the surface's) so the assertion holds on both
        // phone- and tablet-class surfaces.
        final buttonRect = tester.getRect(
          find.descendant(of: ctaFinder, matching: find.byType(FilledButton)),
        );
        final column = contentColumnRectFor(surface.width);
        final expectedLeft = column.left + OmniTheme.bottomCTAHorizontalPadding;
        final expectedRight =
            column.left + column.width - OmniTheme.bottomCTAHorizontalPadding;
        expect(buttonRect.left, closeTo(expectedLeft, 0.5));
        expect(buttonRect.right, closeTo(expectedRight, 0.5));
        expect(buttonRect.height, closeTo(OmniTheme.buttonPrimaryHeight, 0.5));
        final expectedBottom =
            surface.height -
            tester.view.padding.bottom / tester.view.devicePixelRatio -
            OmniTheme.bottomCTAVerticalBottomPadding;
        expect(buttonRect.bottom, closeTo(expectedBottom, 0.5));
      },
    );

    testWidgets('renders no bottom CTA for past dates (S-002)', (tester) async {
      final repo = await _freshRepo();
      final calendarState = CalendarState(repo);
      await calendarState.init();
      final routineState = RoutineState(repo);
      final workoutState = WorkoutState(repo);
      final routineSessionService = RoutineSessionService(repo);
      final sessionSummaryService = SessionSummaryService(repo);

      // Past date — read-only, no primary bottom CTA.
      final pastDate = DateTime(2020, 6, 15);

      await tester.pumpWidget(
        MaterialApp(
          home: DaySessionListScreen(
            date: pastDate,
            calendarState: calendarState,
            routineState: routineState,
            workoutState: workoutState,
            routineSessionService: routineSessionService,
            sessionSummaryService: sessionSummaryService,
            settingsState: SettingsState(repo, fakePreferencesService()),
            timerAlertService: FakeTimerAlertService(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // The host's Scaffold has a null bottomNavigationBar.
      final scaffold = tester.widget<Scaffold>(find.byType(Scaffold).first);
      expect(
        scaffold.bottomNavigationBar,
        isNull,
        reason: 'Past dates are read-only and must not render a bottom CTA',
      );

      // The "+ New Planned Session" label is absent on past dates.
      expect(
        find.widgetWithText(FilledButton, '+ New Planned Session'),
        findsNothing,
      );

      // The empty-state copy for past dates is shown.
      expect(find.text('No sessions on this day.'), findsOneWidget);
    });

    testWidgets(
      'effort tint: ratings 1, 3 and 5 on one day draw ramp steps 1, 3 and 5, '
      'each visibly different',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(400, 1200));
        final repo = await _freshRepo();
        final today = DateTime.now();

        Future<void> seedRated(String id, String title, int hour, int rating) {
          final startedAt = DateTime(today.year, today.month, today.day, hour);
          final ms = startedAt.millisecondsSinceEpoch;
          return repo.createSession(
            TrainingSession(
              id: id,
              ownerUserId: 'u-1',
              startedAtMs: ms,
              endedAtMs: startedAt
                  .add(const Duration(minutes: 30))
                  .millisecondsSinceEpoch,
              title: title,
              modality: Modality.resistanceLifting,
              sessionFeeling: rating,
              createdAtMs: ms,
              updatedAtMs: ms,
            ),
          );
        }

        await seedRated('s-r1', 'Rated One', 7, 1);
        await seedRated('s-r3', 'Rated Three', 10, 3);
        await seedRated('s-r5', 'Rated Five', 13, 5);

        final calendarState = CalendarState(repo);
        await calendarState.init();

        await tester.pumpWidget(
          MaterialApp(
            home: DaySessionListScreen(
              date: DateTime(today.year, today.month, today.day),
              calendarState: calendarState,
              routineState: RoutineState(repo),
              workoutState: WorkoutState(repo),
              routineSessionService: RoutineSessionService(repo),
              sessionSummaryService: SessionSummaryService(repo),
              settingsState: SettingsState(repo, fakePreferencesService()),
              timerAlertService: FakeTimerAlertService(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        Color leftTintOf(String title) {
          final tinted = tester
              .widgetList<Container>(
                find.ancestor(
                  of: find.text(title),
                  matching: find.byType(Container),
                ),
              )
              .where((c) {
                final d = c.decoration;
                return d is BoxDecoration &&
                    d.border is Border &&
                    (d.border! as Border).left.width == 4;
              })
              .toList();
          expect(tinted, hasLength(1), reason: '$title must carry a left tint');
          return ((tinted.single.decoration! as BoxDecoration).border!
                  as Border)
              .left
              .color;
        }

        // Asserted against the ramp tokens directly (not via feelingColor)
        // so a regression in the shared helper back to the old
        // red/orange/yellow/green palette fails here.
        final ramp = OmniTheme.colors.intensityRamp;
        final c1 = leftTintOf('Rated One');
        final c3 = leftTintOf('Rated Three');
        final c5 = leftTintOf('Rated Five');
        expect(c1, ramp.step1);
        expect(c3, ramp.step3);
        expect(c5, ramp.step5);
        expect(
          {c1, c3, c5},
          hasLength(3),
          reason: 'ratings 1, 3 and 5 must be visibly different',
        );
      },
    );
  });
}
