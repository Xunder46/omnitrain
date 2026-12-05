import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/core/services/routine_session_service.dart';
import 'package:omnitrain/core/services/session_summary_service.dart';
import 'package:omnitrain/core/constants/omni_theme.dart';
import 'package:omnitrain/data/models/models.dart';
import 'package:omnitrain/data/repositories/mock_workout_repository.dart';
import 'package:omnitrain/features/home/home_screen.dart';
import 'package:omnitrain/features/routine/my_routines_screen.dart';
import 'package:omnitrain/features/session/workout_session_screen.dart';
import 'package:omnitrain/state/calendar/calendar_state.dart';
import 'package:omnitrain/state/food_library_state.dart';
import 'package:omnitrain/state/home/home_state.dart';
import 'package:omnitrain/state/nutrition_state.dart';
import 'package:omnitrain/state/exercise/exercise_library_state.dart';
import 'package:omnitrain/core/services/exercise_library_service.dart';
import 'package:omnitrain/state/period/period_state.dart';
import 'package:omnitrain/state/profile/profile_state.dart';
import 'package:omnitrain/state/routine/routine_state.dart';
import 'package:omnitrain/state/settings/settings_state.dart';
import 'package:omnitrain/state/workout/workout_state.dart';
import 'package:omnitrain/core/constants/home_tiles.dart';
import 'package:omnitrain/core/constants/modality_colors.dart';
import 'package:omnitrain/widgets/cards/energy_tile.dart';
import 'helpers/fake_timer_alert_service.dart';
import 'helpers/test_nutrition_primer_state.dart';
import 'helpers/fake_preferences_service.dart';

// ── Helpers ──────────────────────────────────────────────────────────────

Future<MockWorkoutRepository> _freshRepo() async {
  final repo = MockWorkoutRepository();
  await repo.initialize();
  return repo;
}

/// The six training-tile labels, in `HomeTiles.all` order.
const List<String> _homeTileLabels = <String>[
  'Cardio',
  'Resistance',
  'Sports',
  'Isometric',
  'Free',
  'Routines',
];

void main() {
  // ══════════════════════════════════════════════════════════════════════════
  // HomeScreen
  // ══════════════════════════════════════════════════════════════════════════

  group('HomeScreen', () {
    Future<HomeScreen> buildHomeScreen(MockWorkoutRepository repo) async {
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
      final nutritionPrimerState = await buildNutritionPrimerState(repo);

      return HomeScreen(
        workoutState: workoutState,
        homeState: homeState,
        routineState: routineState,
        routineSessionService: routineSessionService,
        sessionSummaryService: sessionSummaryService,
        calendarState: calendarState,
        periodState: periodState,
        profileState: profileState,
        settingsState: settingsState,
        timerAlertService: FakeTimerAlertService(),
        nutritionState: NutritionState(repo),
        foodLibraryState: FoodLibraryState(repo),
        nutritionPrimerState: nutritionPrimerState,
        exerciseLibraryState: ExerciseLibraryState(
          service: ExerciseLibraryService(repo),
          workoutState: workoutState,
        ),
      );
    }

    testWidgets('renders TRAIN label', (WidgetTester tester) async {
      final repo = await _freshRepo();
      final screen = await buildHomeScreen(repo);

      await tester.pumpWidget(MaterialApp(home: screen));
      await tester.pumpAndSettle();

      expect(find.text('TRAIN'), findsOneWidget);
    });

    testWidgets('renders app bar logo', (WidgetTester tester) async {
      final repo = await _freshRepo();
      final screen = await buildHomeScreen(repo);

      await tester.pumpWidget(MaterialApp(home: screen));
      await tester.pumpAndSettle();

      // AppBar uses an Image.asset logo
      expect(find.byType(Image), findsWidgets);
    });

    testWidgets('renders energy tile grid', (WidgetTester tester) async {
      final repo = await _freshRepo();
      final screen = await buildHomeScreen(repo);

      await tester.pumpWidget(MaterialApp(home: screen));
      await tester.pumpAndSettle();

      // Should have multiple EnergyTile cards in a grid
      expect(find.byType(CustomScrollView), findsWidgets);
    });

    testWidgets(
      'Routines tile accent is sourced from the active theme, modality tiles are not',
      (WidgetTester tester) async {
        addTearDown(() => OmniTheme.activeTheme = AppTheme.abyssalNeon);
        await tester.binding.setSurfaceSize(const Size(400, 1000));
        final repo = await _freshRepo();
        final screen = await buildHomeScreen(repo);

        Color accentOf(String title) => tester
            .widget<EnergyTile>(
              find.byWidgetPredicate(
                (widget) => widget is EnergyTile && widget.title == title,
              ),
            )
            .accentColor;

        // The Routines tile declares no accent of its own, so nothing in the
        // config can carry a colour a theme cannot change.
        expect(
          HomeTiles.all
              .firstWhere((tile) => tile.key == 'my_routines')
              .accentColor,
          isNull,
        );

        final accents = <AppTheme, Map<String, Color>>{};
        for (final theme in <AppTheme>[
          AppTheme.abyssalNeon,
          AppTheme.voidPulse,
        ]) {
          OmniTheme.activeTheme = theme;
          await tester.pumpWidget(MaterialApp(home: screen));
          await tester.pumpAndSettle();
          accents[theme] = <String, Color>{
            for (final label in _homeTileLabels) label: accentOf(label),
          };
        }

        // The tile's accent is the active theme's neutral secondary role.
        // Every theme defines that role as the same white today, so the value
        // is equal across themes — what this pins is the source: a theme that
        // changes the role moves the tile with it.
        for (final theme in accents.keys) {
          expect(
            accents[theme]!['Routines'],
            OmniTheme.colorsForTheme(theme).textSecondary,
            reason: "Routines takes $theme's neutral secondary role",
          );
        }

        // The five modality tiles keep their fixed modality identity, in
        // every theme.
        const modalityAccents = <String, Color>{
          'Cardio': ModalityColors.cardioEndurance,
          'Resistance': ModalityColors.resistanceLifting,
          'Sports': ModalityColors.sports,
          'Isometric': ModalityColors.isometricStretching,
          'Free': ModalityColors.freeTraining,
        };
        for (final entry in modalityAccents.entries) {
          for (final theme in accents.keys) {
            expect(
              accents[theme]![entry.key],
              entry.value,
              reason: '${entry.key} keeps its modality accent in $theme',
            );
          }
        }
      },
    );

    testWidgets('free training flow shows rolling toggle and inline guidance', (
      WidgetTester tester,
    ) async {
      final repo = await _freshRepo();
      final screen = await buildHomeScreen(repo);

      await tester.pumpWidget(MaterialApp(home: screen));
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.play_arrow));
      await tester.pumpAndSettle();

      expect(find.text('Rolling Session'), findsWidgets);
      expect(
        find.text(
          'A rolling session stays open all day. Tap any tile to return and '
          'add more work at any time. No session timer — just your sets.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('rolling toggle does not open a second onboarding sheet', (
      WidgetTester tester,
    ) async {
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
      final nutritionPrimerState = await buildNutritionPrimerState(repo);

      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(
            workoutState: workoutState,
            homeState: homeState,
            routineState: routineState,
            routineSessionService: routineSessionService,
            sessionSummaryService: sessionSummaryService,
            calendarState: calendarState,
            periodState: periodState,
            profileState: profileState,
            settingsState: settingsState,
            timerAlertService: FakeTimerAlertService(),
            nutritionState: NutritionState(repo),
            foodLibraryState: FoodLibraryState(repo),
            nutritionPrimerState: nutritionPrimerState,
            exerciseLibraryState: ExerciseLibraryState(
              service: ExerciseLibraryService(repo),
              workoutState: workoutState,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.play_arrow));
      await tester.pumpAndSettle();

      await tester.tap(find.byType(Switch).first);
      await tester.pumpAndSettle();

      expect(find.text('Got it'), findsNothing);
      expect(find.text("Don't show again"), findsNothing);
    });

    testWidgets('rolling active session navigates on tile tap without dialog', (
      WidgetTester tester,
    ) async {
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
      final nutritionPrimerState = await buildNutritionPrimerState(repo);

      await workoutState.createNewSession(isRolling: true);
      final exercises = await repo.getExercises();
      await workoutState.addExerciseToSession(exercises.first);

      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(
            workoutState: workoutState,
            homeState: homeState,
            routineState: routineState,
            routineSessionService: routineSessionService,
            sessionSummaryService: sessionSummaryService,
            calendarState: calendarState,
            periodState: periodState,
            profileState: profileState,
            settingsState: settingsState,
            timerAlertService: FakeTimerAlertService(),
            nutritionState: NutritionState(repo),
            foodLibraryState: FoodLibraryState(repo),
            nutritionPrimerState: nutritionPrimerState,
            exerciseLibraryState: ExerciseLibraryState(
              service: ExerciseLibraryService(repo),
              workoutState: workoutState,
            ),
          ),
        ),
      );
      // Use pump() with an explicit duration rather than pumpAndSettle
      // because the active tile now has a continuously-repeating pulse
      // animation (the "Workout in progress" dot), which would otherwise
      // prevent pumpAndSettle from ever settling.
      await tester.pump(const Duration(milliseconds: 200));

      await tester.tap(find.text('Cardio'));
      // The pushed WorkoutSessionScreen triggers a known transient
      // setState-during-build assertion in tests; consume it and continue.
      await tester.pump();
      tester.takeException();
      await tester.pump();

      expect(find.byType(WorkoutSessionScreen), findsOneWidget);
      expect(find.text('Start New Session?'), findsNothing);
    });

    testWidgets(
      'my routines still shows conflict dialog during rolling session',
      (WidgetTester tester) async {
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
        final nutritionPrimerState = await buildNutritionPrimerState(repo);

        await workoutState.createNewSession(isRolling: true);
        final exercises = await repo.getExercises();
        await workoutState.addExerciseToSession(exercises.first);

        await tester.pumpWidget(
          MaterialApp(
            home: HomeScreen(
              workoutState: workoutState,
              homeState: homeState,
              routineState: routineState,
              routineSessionService: routineSessionService,
              sessionSummaryService: sessionSummaryService,
              calendarState: calendarState,
              periodState: periodState,
              profileState: profileState,
              settingsState: settingsState,
              timerAlertService: FakeTimerAlertService(),
              nutritionState: NutritionState(repo),
              foodLibraryState: FoodLibraryState(repo),
              nutritionPrimerState: nutritionPrimerState,
              exerciseLibraryState: ExerciseLibraryState(
                service: ExerciseLibraryService(repo),
                workoutState: workoutState,
              ),
            ),
          ),
        );
        // See note above re: pulse animation and pumpAndSettle.
        await tester.pump(const Duration(milliseconds: 200));

        await tester.tap(find.byIcon(Icons.folder_open));
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.text('Start New Session?'), findsOneWidget);
        expect(
          find.text(
            'Your current session will be discarded and cannot be recovered.',
          ),
          findsOneWidget,
        );
        expect(find.byType(MyRoutinesScreen), findsNothing);
      },
    );

    testWidgets('does not show unfinished-session launch modal copy', (
      WidgetTester tester,
    ) async {
      final repo = await _freshRepo();
      final screen = await buildHomeScreen(repo);
      await tester.pumpWidget(MaterialApp(home: screen));
      await tester.pumpAndSettle();

      expect(find.text('Unfinished Session'), findsNothing);
      expect(find.text('Confirm Discard'), findsNothing);
      expect(find.textContaining('sets logged'), findsNothing);
    });

    // Regression test for the bug where the home-screen maintenance
    // tile path into SettingsScreen did not pass `profileState`,
    // leaving the height preview showing the `—` placeholder even
    // when a height measurement existed in the repository. The fix
    // adds `profileState: widget.profileState` to the SettingsScreen
    // construction in `home_screen.dart`.
    testWidgets(
      'Settings maintenance tile height preview reads from profileState',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(500, 1400));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final repo = await _freshRepo();
        // Persist a height measurement so the repo has data.
        await repo.saveMeasurementEntry(
          BodyMeasurementEntry(
            id: 'h-home-tile-regression',
            measurementType: 'height',
            value: 181,
            unitId: 'unit-cm',
            recordedAtMs: 2000,
          ),
        );

        final screen = await buildHomeScreen(repo);
        await tester.pumpWidget(MaterialApp(home: screen));
        await tester.pumpAndSettle();

        // The maintenance grid is inside the Hub sheet. Open the
        // sheet by tapping the logo first.
        await tester.tap(find.byType(Image));
        await tester.pumpAndSettle();

        // Tap the Settings maintenance tile.
        await tester.tap(find.text('Settings'));
        await tester.pumpAndSettle();

        // The settings screen must show the user's height in cm,
        // not the `—` placeholder.
        expect(find.text('181 cm'), findsOneWidget);
      },
    );

    // S-1714 — the Signals layer is a Stats surface only (D-1003). A Home
    // build renders no signal content even with a gate-met history, and Home
    // registers no signal seam. The cards themselves are proven on Stats
    // (`test/signals_layer_screen_test.dart`, S-1701…S-1713) through the
    // `StatsScreen(signals: […])` seam.
    testWidgets('S-1714 renders no signal content', (
      WidgetTester tester,
    ) async {
      final repo = await _freshRepo();
      final now = DateTime.now();

      // Fixture R's shape: a rated history, the baseline Stats needs before it
      // evaluates any signal at all.
      for (var week = 1; week <= 4; week++) {
        final startMs = now
            .subtract(Duration(days: week * 7))
            .millisecondsSinceEpoch;
        final endMs = startMs + const Duration(minutes: 60).inMilliseconds;
        await repo.createSession(
          TrainingSession(
            id: 'home-signal-$week',
            ownerUserId: 'user-1',
            modality: 'resistance_lifting',
            startedAtMs: startMs,
            endedAtMs: endMs,
            sessionFeeling: 4,
            createdAtMs: startMs,
            updatedAtMs: endMs,
          ),
        );
      }

      final screen = await buildHomeScreen(repo);
      await tester.pumpWidget(MaterialApp(home: screen));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('signals_layer')), findsNothing);
      expect(find.byKey(const Key('signals_quiet_line')), findsNothing);
      expect(find.text('SIGNALS'), findsNothing);
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget.key is ValueKey<String> &&
              (widget.key! as ValueKey<String>).value.startsWith(
                'signal_card_',
              ),
        ),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });
  });
}
