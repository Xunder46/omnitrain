import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/app.dart';
import 'package:omnitrain/core/services/routine_session_service.dart';
import 'package:omnitrain/core/services/session_summary_service.dart';
import 'package:omnitrain/data/repositories/mock_workout_repository.dart';
import 'package:omnitrain/features/home/home_screen.dart';
import 'package:omnitrain/features/onboarding/onboarding_screen.dart';
import 'package:omnitrain/features/splash/omni_splash_screen.dart';
import 'package:omnitrain/state/calendar/calendar_state.dart';
import 'package:omnitrain/state/food_library_state.dart';
import 'package:omnitrain/state/home/home_state.dart';
import 'package:omnitrain/state/nutrition_state.dart';
import 'package:omnitrain/state/nutrition/nutrition_primer_state.dart';
import 'package:omnitrain/state/exercise/exercise_library_state.dart';
import 'package:omnitrain/core/services/exercise_library_service.dart';
import 'package:omnitrain/state/period/period_state.dart';
import 'package:omnitrain/state/profile/profile_state.dart';
import 'package:omnitrain/state/routine/routine_state.dart';
import 'package:omnitrain/state/settings/settings_state.dart';
import 'package:omnitrain/state/workout/workout_state.dart';
import 'helpers/fake_timer_alert_service.dart';
import 'helpers/test_nutrition_primer_state.dart';
import 'helpers/fake_preferences_service.dart';

// ── Helpers ──────────────────────────────────────────────────────────────

Future<MockWorkoutRepository> _freshRepo() async {
  final repo = MockWorkoutRepository();
  await repo.initialize();
  return repo;
}

void main() {
  // ══════════════════════════════════════════════════════════════════════════
  // OnboardingScreen
  // ══════════════════════════════════════════════════════════════════════════

  group('OnboardingScreen', () {
    Future<
      ({
        MockWorkoutRepository repo,
        WorkoutState workoutState,
        HomeState homeState,
        RoutineState routineState,
        RoutineSessionService routineSessionService,
        SessionSummaryService sessionSummaryService,
        CalendarState calendarState,
        PeriodState periodState,
        ProfileState profileState,
        SettingsState settingsState,
        NutritionPrimerState nutritionPrimerState,
        ExerciseLibraryState exerciseLibraryState,
      })
    >
    buildOnboardingDeps() async {
      final repo = await _freshRepo();
      final workoutState = WorkoutState(repo);
      final homeState = HomeState(repo);
      await homeState.init();
      final routineState = RoutineState(repo);
      final routineSessionService = RoutineSessionService(repo);
      final sessionSummaryService = SessionSummaryService(repo);
      final calendarState = CalendarState(repo);
      await calendarState.init();
      final periodState = PeriodState(repo);
      final profileState = ProfileState(repo);
      await profileState.loadProfile();
      final settingsState = SettingsState(repo, fakePreferencesService());
      await settingsState.initialize();

      return (
        repo: repo,
        workoutState: workoutState,
        homeState: homeState,
        routineState: routineState,
        routineSessionService: routineSessionService,
        sessionSummaryService: sessionSummaryService,
        calendarState: calendarState,
        periodState: periodState,
        profileState: profileState,
        settingsState: settingsState,
        nutritionPrimerState: await buildNutritionPrimerState(repo),
        exerciseLibraryState: ExerciseLibraryState(
          service: ExerciseLibraryService(repo),
          workoutState: workoutState,
        ),
      );
    }

    Widget buildOnboardingScreen(
      ({
        MockWorkoutRepository repo,
        WorkoutState workoutState,
        HomeState homeState,
        RoutineState routineState,
        RoutineSessionService routineSessionService,
        SessionSummaryService sessionSummaryService,
        CalendarState calendarState,
        PeriodState periodState,
        ProfileState profileState,
        SettingsState settingsState,
        NutritionPrimerState nutritionPrimerState,
        ExerciseLibraryState exerciseLibraryState,
      })
      deps,
    ) {
      return MaterialApp(
        home: OnboardingScreen(
          repository: deps.repo,
          workoutState: deps.workoutState,
          homeState: deps.homeState,
          routineState: deps.routineState,
          routineSessionService: deps.routineSessionService,
          sessionSummaryService: deps.sessionSummaryService,
          calendarState: deps.calendarState,
          periodState: deps.periodState,
          profileState: deps.profileState,
          settingsState: deps.settingsState,
          timerAlertService: FakeTimerAlertService(),
          nutritionState: NutritionState(deps.repo),
          foodLibraryState: FoodLibraryState(deps.repo),
          nutritionPrimerState: deps.nutritionPrimerState,
          exerciseLibraryState: deps.exerciseLibraryState,
        ),
      );
    }

    testWidgets('renders welcome page with no skip button', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(400, 900));
      final deps = await buildOnboardingDeps();

      await tester.pumpWidget(buildOnboardingScreen(deps));
      await tester.pumpAndSettle();

      expect(find.byType(OnboardingScreen), findsOneWidget);
      expect(find.text('OMNITRAIN'), findsOneWidget);
      expect(find.text('one app for every way you train'), findsOneWidget);
      expect(find.text('Skip'), findsNothing);
      expect(find.byType(TextButton), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('swiping advances pages and final page shows get started', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(400, 900));
      final deps = await buildOnboardingDeps();

      await tester.pumpWidget(buildOnboardingScreen(deps));
      await tester.pumpAndSettle();

      await tester.drag(find.byType(PageView), const Offset(-400, 0));
      await tester.pumpAndSettle();

      expect(find.text('How You Train'), findsOneWidget);
      expect(
        find.text(
          'OmniTrain adapts its interface to the way you actually train.',
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);

      await tester.drag(find.byType(PageView), const Offset(-400, 0));
      await tester.pumpAndSettle();

      expect(find.text('How You Plan'), findsOneWidget);
      expect(find.text('Get Started'), findsOneWidget);

      // No Skip button should exist on any card, including the final one.
      expect(find.text('Skip'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('no skip button is present on any onboarding card', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(400, 900));
      final deps = await buildOnboardingDeps();

      await tester.pumpWidget(buildOnboardingScreen(deps));
      await tester.pumpAndSettle();

      // First card (welcome)
      expect(find.text('OMNITRAIN'), findsOneWidget);
      expect(find.text('Skip'), findsNothing);
      expect(find.byType(TextButton), findsNothing);

      // Middle card (how you train)
      await tester.drag(find.byType(PageView), const Offset(-400, 0));
      await tester.pumpAndSettle();
      expect(find.text('How You Train'), findsOneWidget);
      expect(find.text('Skip'), findsNothing);
      expect(find.byType(TextButton), findsNothing);

      // Final card (how you plan) — still no Skip, only Get Started
      await tester.drag(find.byType(PageView), const Offset(-400, 0));
      await tester.pumpAndSettle();
      expect(find.text('How You Plan'), findsOneWidget);
      expect(find.text('Get Started'), findsOneWidget);
      expect(find.text('Skip'), findsNothing);
      expect(find.byType(TextButton), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('tapping Get Started completes onboarding and navigates home', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(400, 900));
      final deps = await buildOnboardingDeps();

      await tester.pumpWidget(buildOnboardingScreen(deps));
      await tester.pumpAndSettle();

      await tester.drag(find.byType(PageView), const Offset(-400, 0));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(PageView), const Offset(-400, 0));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Get Started'));
      await tester.pumpAndSettle();

      expect(await deps.repo.getPreferenceBool('onboarding_complete'), isTrue);
      expect(find.byType(OnboardingScreen), findsNothing);
      expect(find.byType(HomeScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('MyApp skips onboarding when showOnboarding is false', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(400, 900));
      final deps = await buildOnboardingDeps();

      await tester.pumpWidget(
        MyApp(
          repository: deps.repo,
          showOnboarding: false,
          workoutState: deps.workoutState,
          homeState: deps.homeState,
          routineState: deps.routineState,
          routineSessionService: deps.routineSessionService,
          sessionSummaryService: deps.sessionSummaryService,
          calendarState: deps.calendarState,
          periodState: deps.periodState,
          profileState: deps.profileState,
          settingsState: deps.settingsState,
          timerAlertService: FakeTimerAlertService(),
          nutritionState: NutritionState(deps.repo),
          foodLibraryState: FoodLibraryState(deps.repo),
          nutritionPrimerState: deps.nutritionPrimerState,
          exerciseLibraryState: deps.exerciseLibraryState,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(HomeScreen), findsOneWidget);
      expect(find.byType(OnboardingScreen), findsNothing);
      expect(tester.takeException(), isNull);
    });

    test('repository persists onboarding_complete preference', () async {
      final repo = await _freshRepo();

      expect(await repo.getPreferenceBool('onboarding_complete'), isFalse);

      await repo.setPreferenceBool('onboarding_complete', true);

      expect(await repo.getPreferenceBool('onboarding_complete'), isTrue);
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // OmniSplashScreen
  // ══════════════════════════════════════════════════════════════════════════

  group('OmniSplashScreen', () {
    Future<OmniSplashScreen> buildSplashScreen(
      MockWorkoutRepository repo,
    ) async {
      final workoutState = WorkoutState(repo);
      final homeState = HomeState(repo);
      await homeState.init();
      final routineState = RoutineState(repo);
      routineState.setAutosaveEnabled(false);
      final routineSessionService = RoutineSessionService(repo);
      final sessionSummaryService = SessionSummaryService(repo);
      final calendarState = CalendarState(repo);
      await calendarState.init();
      final periodState = PeriodState(repo);
      final profileState = ProfileState(repo);
      await profileState.loadProfile();
      final settingsState = SettingsState(repo, fakePreferencesService());
      await settingsState.initialize();

      final nutritionPrimerState = await buildNutritionPrimerState(repo);
      return OmniSplashScreen(
        workoutState: workoutState,
        homeState: homeState,
        routineState: routineState,
        routineSessionService: routineSessionService,
        sessionSummaryService: sessionSummaryService,
        calendarState: calendarState,
        periodState: periodState,
        profileState: profileState,
        settingsState: settingsState,
        nutritionState: NutritionState(repo),
        foodLibraryState: FoodLibraryState(repo),
        nutritionPrimerState: nutritionPrimerState,
        exerciseLibraryState: ExerciseLibraryState(
          service: ExerciseLibraryService(repo),
          workoutState: workoutState,
        ),
        timerAlertService: FakeTimerAlertService(),
        // Use a very short duration so no navigation fires during the test
        duration: const Duration(milliseconds: 1),
      );
    }

    testWidgets('shows OMNITRAIN text', (WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 1000));
      final repo = await _freshRepo();
      final screen = await buildSplashScreen(repo);

      await tester.pumpWidget(MaterialApp(home: screen));
      await tester.pump(); // single frame — splash is visible

      expect(find.text('OMNITRAIN'), findsOneWidget);

      // Advance time past the 1ms duration so the timer fires, then settle
      await tester.pump(const Duration(milliseconds: 10));
      await tester.pumpAndSettle();
    });

    testWidgets('renders without crash', (WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 1000));
      final repo = await _freshRepo();
      final screen = await buildSplashScreen(repo);

      await tester.pumpWidget(MaterialApp(home: screen));
      await tester.pump();
      // Advance past timer and settle to clear pending timers
      await tester.pump(const Duration(milliseconds: 10));
      await tester.pumpAndSettle();

      // The splash hands over to the home screen.
      expect(tester.takeException(), isNull);
      expect(find.byType(HomeScreen), findsOneWidget);
    });
  });
}
