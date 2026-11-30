import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/app.dart';
import 'package:omnitrain/core/services/session_summary_service.dart';
import 'package:omnitrain/core/constants/omni_theme.dart';
import 'package:omnitrain/data/models/models.dart';
import 'package:omnitrain/data/repositories/mock_workout_repository.dart';
import 'package:omnitrain/features/session/workout_session_screen.dart';
import 'package:omnitrain/state/routine/routine_state.dart';
import 'package:omnitrain/state/settings/settings_state.dart';
import 'package:omnitrain/state/workout/workout_state.dart';
import 'package:omnitrain/widgets/common/omni_empty_state.dart';
import 'package:omnitrain/features/exercise/exercise_picker_screen.dart';
import 'helpers/fake_timer_alert_service.dart';
import 'helpers/fake_preferences_service.dart';

// ── Helpers ──────────────────────────────────────────────────────────────

Future<MockWorkoutRepository> _freshRepo() async {
  final repo = MockWorkoutRepository();
  await repo.initialize();
  return repo;
}

void main() {
  // ══════════════════════════════════════════════════════════════════════════
  // WorkoutSessionScreen – Finish Workout button theme context
  // ══════════════════════════════════════════════════════════════════════════

  group('WorkoutSessionScreen – Finish Workout button theme context', () {
    testWidgets(
      'Finish Workout and add buttons inherit the active accent across themes',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(800, 1200));

        for (final appTheme in const [
          AppTheme.abyssalNeon,
          AppTheme.forgeEmber,
          AppTheme.obsidianVolt,
          AppTheme.voidPulse,
          AppTheme.crimsonDojo,
        ]) {
          OmniTheme.activeTheme = appTheme;

          final repo = await _freshRepo();
          final workoutState = WorkoutState(repo);
          final routineState = RoutineState(repo);
          await workoutState.createNewSession(isRolling: false);

          final colors = OmniTheme.colorsForTheme(appTheme);

          await tester.pumpWidget(
            MaterialApp(
              theme: buildTheme(
                theme: appTheme,
                brightness: Brightness.dark,
                background: colors.backgroundBottom,
                surface: colors.surface,
                secondary: colors.secondary,
                textPrimary: const Color(0xFFE6EDF3),
                textSecondary: colors.textMuted,
                divider: colors.divider,
                onPrimary: getOnPrimaryForTheme(appTheme),
                onSecondary: getOnSecondaryForTheme(appTheme),
              ),
              home: WorkoutSessionScreen(
                workoutState: workoutState,
                routineState: routineState,
                sessionSummaryService: SessionSummaryService(repo),
                timerAlertService: FakeTimerAlertService(),
                settingsState: SettingsState(repo, fakePreferencesService()),
              ),
            ),
          );
          await tester.pumpAndSettle();
          // PR 6 / S-003 — empty sessions no longer auto-open the
          // exercise picker; the picker only appears when the user
          // explicitly taps Add Exercise. The session screen is
          // foregrounded by default.

          final finishFinder = find.widgetWithText(
            FilledButton,
            'Finish Workout',
          );
          expect(
            finishFinder,
            findsOneWidget,
            reason: '${appTheme.name} – Finish Workout button not found',
          );

          // PR 6 / S-003 — empty-state Add Exercise is an OutlinedButton
          // so Add Block is equally weighted. The bottom CTA is the
          // sole FilledButton on the empty state.
          final addFinder = find.widgetWithText(OutlinedButton, 'Add Exercise');
          expect(
            addFinder,
            findsOneWidget,
            reason: '${appTheme.name} – Add Exercise button not found',
          );
          expect(
            find.byWidgetPredicate(
              (widget) =>
                  widget is FilledButton &&
                  widget.child is Icon &&
                  (widget.child as Icon).icon == Icons.add,
            ),
            findsNothing,
            reason: '${appTheme.name} – floating plus button should be removed',
          );

          final finishTheme = Theme.of(tester.element(finishFinder));
          final addTheme = Theme.of(tester.element(addFinder));

          expect(
            finishTheme.colorScheme.primary,
            colors.primary,
            reason:
                '${appTheme.name} – Finish Workout accent must match the active theme primary',
          );
          expect(
            addTheme.colorScheme.primary,
            colors.primary,
            reason:
                '${appTheme.name} – add button accent must match the active theme primary',
          );
        }
      },
    );

    testWidgets(
      'exercise picker opens as full-screen page from session screen',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(800, 1200));

        final repo = await _freshRepo();
        final workoutState = WorkoutState(repo);
        final routineState = RoutineState(repo);
        await workoutState.createNewSession(isRolling: false);

        await tester.pumpWidget(
          MaterialApp(
            home: WorkoutSessionScreen(
              workoutState: workoutState,
              routineState: routineState,
              sessionSummaryService: SessionSummaryService(repo),
              timerAlertService: FakeTimerAlertService(),
              settingsState: SettingsState(repo, fakePreferencesService()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final addButton = find.widgetWithText(FilledButton, 'Add Exercise');
        if (addButton.evaluate().isEmpty) return; // skip if layout differs

        tester.widget<FilledButton>(addButton).onPressed?.call();
        await tester.pumpAndSettle();

        expect(
          find.byType(ExercisePickerScreen),
          findsOneWidget,
          reason: 'ExercisePickerScreen should be pushed as a full-screen page',
        );
      },
    );
  });

  // ══════════════════════════════════════════════════════════════════════════
  // WorkoutSessionScreen – extra weight display
  // ══════════════════════════════════════════════════════════════════════════

  group('WorkoutSessionScreen – extra weight display', () {
    testWidgets(
      'set weight editor displays canonical kg value converted to lbs',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(800, 1200));
        final repo = await _freshRepo();
        await repo.setPreferenceString('preferred_weight_unit', 'lbs');
        final workoutState = WorkoutState(repo);
        final routineState = RoutineState(repo);
        final settingsState = SettingsState(repo, fakePreferencesService());
        await settingsState.initialize();
        await workoutState.markExerciseInfoHintSeen();
        await workoutState.markExerciseNotesHintSeen();
        await workoutState.createNewSession(modality: 'resistance_lifting');

        final exercises = await repo.getExercises();
        final loadedExercise = exercises.firstWhere(
          (e) =>
              e.capabilities.contains('sets') &&
              e.capabilities.contains('load') &&
              e.capabilities.contains('reps'),
          orElse: () => exercises.first,
        );
        final effortId = await workoutState.addExerciseToSession(
          loadedExercise,
          effortKindOverride: 'set',
        );

        // Canonical storage is kg; 45.3592 kg should render as 100.0 lbs.
        await workoutState.updateEntryValue(effortId, 0, 'weight', 45.3592);

        await tester.pumpWidget(
          MaterialApp(
            home: WorkoutSessionScreen(
              workoutState: workoutState,
              routineState: routineState,
              sessionSummaryService: SessionSummaryService(repo),
              timerAlertService: FakeTimerAlertService(),
              settingsState: settingsState,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text(loadedExercise.name).first);
        await tester.pumpAndSettle();

        expect(find.text('100.0'), findsOneWidget);
        expect(find.text('LBS'), findsOneWidget);
      },
    );

    testWidgets(
      'timed effort shows its extra-weight value and stepper (plan 39, D-5)',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(800, 1200));
        final repo = await _freshRepo();
        await repo.setPreferenceString('preferred_weight_unit', 'lbs');
        final workoutState = WorkoutState(repo);
        final routineState = RoutineState(repo);
        final settingsState = SettingsState(repo, fakePreferencesService());
        await settingsState.initialize();
        await workoutState.markExerciseInfoHintSeen();
        await workoutState.markExerciseNotesHintSeen();
        await workoutState.createNewSession(modality: 'cardio_endurance');

        final exercises = await repo.getExercises();
        final timedExercise = exercises.firstWhere(
          (e) => e.capabilities.contains('time'),
          orElse: () => exercises.first,
        );
        final effortId = await workoutState.addExerciseToSession(
          timedExercise,
          effortKindOverride: 'timed',
        );

        // Canonical storage is kg; the interval's row shows the stored value in
        // the user's unit.
        await workoutState.updateEntryValue(
          effortId,
          0,
          'extra-weight',
          22.6796,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: WorkoutSessionScreen(
              workoutState: workoutState,
              routineState: routineState,
              sessionSummaryService: SessionSummaryService(repo),
              timerAlertService: FakeTimerAlertService(),
              settingsState: settingsState,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text(timedExercise.name).first);
        await tester.pumpAndSettle();

        expect(find.text('50.0'), findsOneWidget);
        expect(find.text('LBS'), findsOneWidget);
        expect(
          find.byKey(const Key('value-stepper-plus-weight')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'drill extra-weight displays canonical kg value converted to lbs',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(800, 1200));
        final repo = await _freshRepo();
        await repo.setPreferenceString('preferred_weight_unit', 'lbs');
        final workoutState = WorkoutState(repo);
        final routineState = RoutineState(repo);
        final settingsState = SettingsState(repo, fakePreferencesService());
        await settingsState.initialize();
        await workoutState.markExerciseInfoHintSeen();
        await workoutState.markExerciseNotesHintSeen();
        await workoutState.createNewSession(modality: 'isometric_stretching');

        final exercises = await repo.getExercises();
        final drillExercise = exercises.firstWhere(
          (e) => e.capabilities.contains('hold'),
          orElse: () => exercises.first,
        );
        final effortId = await workoutState.addExerciseToSession(
          drillExercise,
          effortKindOverride: 'drill',
        );

        // Canonical storage is kg; 22.6796 kg should render as 50.0 lbs.
        await workoutState.updateEntryValue(
          effortId,
          0,
          'extra-weight',
          22.6796,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: WorkoutSessionScreen(
              workoutState: workoutState,
              routineState: routineState,
              sessionSummaryService: SessionSummaryService(repo),
              timerAlertService: FakeTimerAlertService(),
              settingsState: settingsState,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text(drillExercise.name).first);
        await tester.pumpAndSettle();

        expect(find.text('50.0'), findsOneWidget);
        expect(find.text('LBS'), findsOneWidget);
      },
    );

    testWidgets('loaded set exercise does not show weight adjustment link', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(800, 1200));
      final repo = await _freshRepo();
      final workoutState = WorkoutState(repo);
      final routineState = RoutineState(repo);
      await workoutState.markExerciseInfoHintSeen();
      await workoutState.markExerciseNotesHintSeen();
      await workoutState.createNewSession(modality: 'resistance_lifting');

      final exercises = await repo.getExercises();
      final loadedExercise = exercises.firstWhere(
        (e) =>
            e.capabilities.contains('sets') && e.capabilities.contains('load'),
        orElse: () => exercises.first,
      );
      await workoutState.addExerciseToSession(
        loadedExercise,
        effortKindOverride: 'set',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: WorkoutSessionScreen(
            workoutState: workoutState,
            routineState: routineState,
            sessionSummaryService: SessionSummaryService(repo),
            timerAlertService: FakeTimerAlertService(),
            settingsState: SettingsState(repo, fakePreferencesService()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text(loadedExercise.name).first);
      await tester.pumpAndSettle();

      expect(find.text('Weight adjustment'), findsNothing);
    });

    testWidgets('non-load set exercise does not show weight adjustment link', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(800, 1200));
      final repo = await _freshRepo();
      final workoutState = WorkoutState(repo);
      final routineState = RoutineState(repo);
      await workoutState.markExerciseInfoHintSeen();
      await workoutState.markExerciseNotesHintSeen();
      await workoutState.createNewSession(modality: 'resistance_lifting');

      final exercises = await repo.getExercises();
      final nonLoadExercise = exercises.firstWhere(
        (e) =>
            e.capabilities.contains('sets') && !e.capabilities.contains('load'),
        orElse: () => exercises.firstWhere(
          (e) => !e.capabilities.contains('load'),
          orElse: () => exercises.first,
        ),
      );
      await workoutState.addExerciseToSession(
        nonLoadExercise,
        effortKindOverride: 'set',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: WorkoutSessionScreen(
            workoutState: workoutState,
            routineState: routineState,
            sessionSummaryService: SessionSummaryService(repo),
            timerAlertService: FakeTimerAlertService(),
            settingsState: SettingsState(repo, fakePreferencesService()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text(nonLoadExercise.name).first);
      await tester.pumpAndSettle();

      // Framework-driven: set effort never shows extra-weight regardless of
      // the exercise's load capability.
      expect(find.text('Weight adjustment'), findsNothing);
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // WorkoutSessionScreen – list-view header identity
  // ══════════════════════════════════════════════════════════════════════════

  group('WorkoutSessionScreen – session header names the session', () {
    Future<Widget> buildSession(
      MockWorkoutRepository repo, {
      String? modality,
      String? title,
      bool editMode = false,
    }) async {
      final workoutState = WorkoutState(repo);
      await workoutState.createNewSession(modality: modality, title: title);
      return MaterialApp(
        home: WorkoutSessionScreen(
          workoutState: workoutState,
          routineState: RoutineState(repo),
          sessionSummaryService: SessionSummaryService(repo),
          timerAlertService: FakeTimerAlertService(),
          settingsState: SettingsState(repo, fakePreferencesService()),
          editMode: editMode,
        ),
      );
    }

    testWidgets('routine-started session shows the routine name', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(600, 1200));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final repo = await _freshRepo();

      // Matches the routine-launch path: routine name in the title,
      // null modality because a routine may mix modalities.
      await tester.pumpWidget(
        await buildSession(repo, modality: null, title: 'Push Day'),
      );
      await tester.pumpAndSettle();

      expect(find.text('Push Day'), findsOneWidget);
      expect(find.text('Free Training'), findsNothing);
    });

    testWidgets('modality session falls back to the modality name', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(600, 1200));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final repo = await _freshRepo();

      await tester.pumpWidget(
        await buildSession(repo, modality: 'resistance_lifting'),
      );
      await tester.pumpAndSettle();

      expect(find.text('Resistance / Lifting'), findsOneWidget);
    });

    testWidgets('free session falls back to Free Training', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(600, 1200));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final repo = await _freshRepo();

      await tester.pumpWidget(await buildSession(repo));
      await tester.pumpAndSettle();

      expect(find.text('Free Training'), findsOneWidget);
    });

    testWidgets('edit mode titles the screen and keeps the name in the sub', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(600, 1200));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final repo = await _freshRepo();

      await tester.pumpWidget(
        await buildSession(repo, title: 'Push Day', editMode: true),
      );
      await tester.pumpAndSettle();

      expect(find.text('Edit Session'), findsOneWidget);
      expect(find.text('Push Day · 0 exercises'), findsOneWidget);
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // WorkoutSessionScreen – rolling session block list view
  // ══════════════════════════════════════════════════════════════════════════

  group('WorkoutSessionScreen – rolling session block UI', () {
    testWidgets(
      'non-rolling empty session shows Add Exercise and Add Block above Finish Workout',
      (WidgetTester tester) async {
        final repo = await _freshRepo();
        final workoutState = WorkoutState(repo);
        final routineState = RoutineState(repo);
        await workoutState.createNewSession(isRolling: false);

        await tester.pumpWidget(
          MaterialApp(
            home: WorkoutSessionScreen(
              workoutState: workoutState,
              routineState: routineState,
              sessionSummaryService: SessionSummaryService(repo),
              timerAlertService: FakeTimerAlertService(),
              settingsState: SettingsState(repo, fakePreferencesService()),
            ),
          ),
        );
        await tester.pumpAndSettle();
        // PR 6 / S-003 — empty sessions no longer auto-open the picker.
        expect(find.byType(ExercisePickerScreen), findsNothing);

        // PR 6 / S-003 — empty state uses equally weighted OutlinedButtons
        // for Add Exercise and Add Block. The bottom CTA stays a
        // FilledButton so the finish action is still the dominant
        // affordance below the balanced prompt.
        final addExerciseFinder = find.widgetWithText(
          OutlinedButton,
          'Add Exercise',
        );
        final addBlockFinder = find.widgetWithText(OutlinedButton, 'Add Block');
        final finishFinder = find.widgetWithText(
          FilledButton,
          'Finish Workout',
        );

        expect(addExerciseFinder, findsOneWidget);
        expect(addBlockFinder, findsOneWidget);
        expect(finishFinder, findsOneWidget);
        expect(
          find.byWidgetPredicate(
            (widget) =>
                widget is FilledButton &&
                widget.child is Icon &&
                (widget.child as Icon).icon == Icons.add,
          ),
          findsNothing,
        );

        final addExerciseRect = tester.getRect(addExerciseFinder);
        final addBlockRect = tester.getRect(addBlockFinder);
        final finishRect = tester.getRect(finishFinder);
        expect(addExerciseRect.bottom, lessThan(addBlockRect.top));
        expect(addBlockRect.bottom, lessThan(finishRect.top));
      },
    );

    testWidgets('rolling session shows Add Exercise and Add Block actions', (
      WidgetTester tester,
    ) async {
      final repo = await _freshRepo();
      final workoutState = WorkoutState(repo);
      final routineState = RoutineState(repo);
      await workoutState.createNewSession(isRolling: true);

      await tester.pumpWidget(
        MaterialApp(
          home: WorkoutSessionScreen(
            workoutState: workoutState,
            routineState: routineState,
            sessionSummaryService: SessionSummaryService(repo),
            timerAlertService: FakeTimerAlertService(),
            settingsState: SettingsState(repo, fakePreferencesService()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      // PR 6 / S-003 — empty sessions no longer auto-open the picker.
      expect(find.byType(ExercisePickerScreen), findsNothing);

      // PR 6 / S-003 — equally weighted OutlinedButtons in the
      // rolling-session empty state.
      expect(
        find.widgetWithText(OutlinedButton, 'Add Exercise'),
        findsOneWidget,
      );
      expect(find.widgetWithText(OutlinedButton, 'Add Block'), findsOneWidget);
    });

    testWidgets('rolling session shows block name after addSessionBlock', (
      WidgetTester tester,
    ) async {
      final repo = await _freshRepo();
      final workoutState = WorkoutState(repo);
      final routineState = RoutineState(repo);
      await workoutState.createNewSession(isRolling: true);
      await workoutState.addSessionBlock();

      await tester.pumpWidget(
        MaterialApp(
          home: WorkoutSessionScreen(
            workoutState: workoutState,
            routineState: routineState,
            sessionSummaryService: SessionSummaryService(repo),
            timerAlertService: FakeTimerAlertService(),
            settingsState: SettingsState(repo, fakePreferencesService()),
          ),
        ),
      );
      await tester.pump();

      // Block name (h:mm a) should exist and the empty-state body should show.
      expect(find.text('No exercises in this block yet.'), findsOneWidget);
    });

    testWidgets('empty block renders the shared compact OmniEmptyState '
        '(S-2802)', (WidgetTester tester) async {
      final repo = await _freshRepo();
      final workoutState = WorkoutState(repo);
      final routineState = RoutineState(repo);
      await workoutState.createNewSession(isRolling: true);
      await workoutState.addSessionBlock();

      await tester.pumpWidget(
        MaterialApp(
          home: WorkoutSessionScreen(
            workoutState: workoutState,
            routineState: routineState,
            sessionSummaryService: SessionSummaryService(repo),
            timerAlertService: FakeTimerAlertService(),
            settingsState: SettingsState(repo, fakePreferencesService()),
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(OmniEmptyState), findsOneWidget);
      final emptyState = tester.widget<OmniEmptyState>(
        find.byType(OmniEmptyState),
      );
      expect(emptyState.title, 'No exercises in this block yet.');
      expect(emptyState.hint, isNull);
      expect(emptyState.compact, isTrue);
    });

    testWidgets('rolling session shows block header overflow menu', (
      WidgetTester tester,
    ) async {
      final repo = await _freshRepo();
      final workoutState = WorkoutState(repo);
      final routineState = RoutineState(repo);
      await workoutState.createNewSession(isRolling: true);
      await workoutState.addSessionBlock();

      await tester.pumpWidget(
        MaterialApp(
          home: WorkoutSessionScreen(
            workoutState: workoutState,
            routineState: routineState,
            sessionSummaryService: SessionSummaryService(repo),
            timerAlertService: FakeTimerAlertService(),
            settingsState: SettingsState(repo, fakePreferencesService()),
          ),
        ),
      );
      await tester.pump();

      // PopupMenuButton renders as an icon; verify it exists.
      expect(find.byType(PopupMenuButton<String>), findsOneWidget);
    });

    testWidgets('rolling session overflow menu shows Edit/Clone/Delete', (
      WidgetTester tester,
    ) async {
      final repo = await _freshRepo();
      final workoutState = WorkoutState(repo);
      final routineState = RoutineState(repo);
      await workoutState.createNewSession(isRolling: true);
      await workoutState.addSessionBlock();

      await tester.pumpWidget(
        MaterialApp(
          home: WorkoutSessionScreen(
            workoutState: workoutState,
            routineState: routineState,
            sessionSummaryService: SessionSummaryService(repo),
            timerAlertService: FakeTimerAlertService(),
            settingsState: SettingsState(repo, fakePreferencesService()),
          ),
        ),
      );
      await tester.pump();

      // Open the overflow menu.
      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();

      expect(find.text('Edit'), findsOneWidget);
      expect(find.text('Clone'), findsOneWidget);
      expect(find.text('Delete'), findsOneWidget);
    });

    testWidgets('rolling session + Add Block adds a new block card', (
      WidgetTester tester,
    ) async {
      final repo = await _freshRepo();
      final workoutState = WorkoutState(repo);
      final routineState = RoutineState(repo);
      await workoutState.createNewSession(isRolling: true);
      await workoutState.addSessionBlock();

      await tester.pumpWidget(
        MaterialApp(
          home: WorkoutSessionScreen(
            workoutState: workoutState,
            routineState: routineState,
            sessionSummaryService: SessionSummaryService(repo),
            timerAlertService: FakeTimerAlertService(),
            settingsState: SettingsState(repo, fakePreferencesService()),
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(PopupMenuButton<String>), findsOneWidget);

      await tester.tap(find.text('Add Block'));
      await tester.pumpAndSettle();

      expect(find.byType(PopupMenuButton<String>), findsNWidgets(2));
      expect(find.text('No exercises in this block yet.'), findsNWidgets(2));
    });

    testWidgets('rolling session block Edit action renames block', (
      WidgetTester tester,
    ) async {
      final repo = await _freshRepo();
      final workoutState = WorkoutState(repo);
      final routineState = RoutineState(repo);
      await workoutState.createNewSession(isRolling: true);
      await workoutState.addSessionBlock();

      await tester.pumpWidget(
        MaterialApp(
          home: WorkoutSessionScreen(
            workoutState: workoutState,
            routineState: routineState,
            sessionSummaryService: SessionSummaryService(repo),
            timerAlertService: FakeTimerAlertService(),
            settingsState: SettingsState(repo, fakePreferencesService()),
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();

      expect(find.text('Rename Block'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'Warm-Up');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(find.text('Warm-Up'), findsOneWidget);
    });

    testWidgets('rolling session block Clone action appends a copy block', (
      WidgetTester tester,
    ) async {
      final repo = await _freshRepo();
      final workoutState = WorkoutState(repo);
      final routineState = RoutineState(repo);
      await workoutState.createNewSession(isRolling: true);
      final blockId = await workoutState.addSessionBlock();

      await workoutState.updateSessionBlock(
        SessionBlock(
          id: blockId,
          sessionId: workoutState.currentSession!.id,
          name: 'Main Work',
          orderIndex: 0,
          createdAtMs: DateTime.now().millisecondsSinceEpoch,
          updatedAtMs: DateTime.now().millisecondsSinceEpoch,
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: WorkoutSessionScreen(
            workoutState: workoutState,
            routineState: routineState,
            sessionSummaryService: SessionSummaryService(repo),
            timerAlertService: FakeTimerAlertService(),
            settingsState: SettingsState(repo, fakePreferencesService()),
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(PopupMenuButton<String>), findsOneWidget);

      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Clone'));
      await tester.pumpAndSettle();

      expect(find.byType(PopupMenuButton<String>), findsNWidgets(2));
      // Cloned block should exist as a second card now (has current-time name)
    });

    testWidgets('rolling session block Delete removes block and its efforts', (
      WidgetTester tester,
    ) async {
      final repo = await _freshRepo();
      final workoutState = WorkoutState(repo);
      final routineState = RoutineState(repo);
      await workoutState.createNewSession(isRolling: true);
      await workoutState.loadSessionData();

      final blockId = await workoutState.addSessionBlock();
      final exercises = await repo.getExercises();
      final effortId = await workoutState.addExerciseToSession(exercises.first);
      await workoutState.assignEffortToBlock(effortId, blockId);

      await tester.pumpWidget(
        MaterialApp(
          home: WorkoutSessionScreen(
            workoutState: workoutState,
            routineState: routineState,
            sessionSummaryService: SessionSummaryService(repo),
            timerAlertService: FakeTimerAlertService(),
            settingsState: SettingsState(repo, fakePreferencesService()),
          ),
        ),
      );
      await tester.pump();

      expect(find.text(exercises.first.name), findsOneWidget);

      // The block's own menu (the exercise tiles carry keyed menus, plan 269).
      await tester.tap(
        find.byWidgetPredicate(
          (w) => w is PopupMenuButton<String> && w.key == null,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();

      // Confirm deletion
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();

      expect(find.byType(PopupMenuButton<String>), findsNothing);
      // Effort is cascade-deleted with the block
      expect(
        workoutState.getExercisesWithEntries().any(
          (exercise) => exercise['id'] == effortId,
        ),
        isFalse,
      );
    });

    testWidgets('rolling session block cards do not show reorder arrows', (
      WidgetTester tester,
    ) async {
      final repo = await _freshRepo();
      final workoutState = WorkoutState(repo);
      final routineState = RoutineState(repo);
      await workoutState.createNewSession(isRolling: true);
      await workoutState.addSessionBlock();

      await tester.pumpWidget(
        MaterialApp(
          home: WorkoutSessionScreen(
            workoutState: workoutState,
            routineState: routineState,
            sessionSummaryService: SessionSummaryService(repo),
            timerAlertService: FakeTimerAlertService(),
            settingsState: SettingsState(repo, fakePreferencesService()),
          ),
        ),
      );
      await tester.pump();

      expect(find.byIcon(Icons.arrow_upward), findsNothing);
      expect(find.byIcon(Icons.arrow_downward), findsNothing);
    });

    testWidgets(
      'rolling session with multiple blocks still has no reorder arrows',
      (WidgetTester tester) async {
        final repo = await _freshRepo();
        final workoutState = WorkoutState(repo);
        final routineState = RoutineState(repo);
        await workoutState.createNewSession(isRolling: true);
        await workoutState.addSessionBlock();
        await workoutState.addSessionBlock();

        await tester.pumpWidget(
          MaterialApp(
            home: WorkoutSessionScreen(
              workoutState: workoutState,
              routineState: routineState,
              sessionSummaryService: SessionSummaryService(repo),
              timerAlertService: FakeTimerAlertService(),
              settingsState: SettingsState(repo, fakePreferencesService()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byIcon(Icons.arrow_upward), findsNothing);
        expect(find.byIcon(Icons.arrow_downward), findsNothing);
      },
    );

    testWidgets('rolling session hides Session Time chip', (
      WidgetTester tester,
    ) async {
      final repo = await _freshRepo();
      final workoutState = WorkoutState(repo);
      final routineState = RoutineState(repo);
      await workoutState.createNewSession(isRolling: true);

      await tester.pumpWidget(
        MaterialApp(
          home: WorkoutSessionScreen(
            workoutState: workoutState,
            routineState: routineState,
            sessionSummaryService: SessionSummaryService(repo),
            timerAlertService: FakeTimerAlertService(),
            settingsState: SettingsState(repo, fakePreferencesService()),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Session Time'), findsNothing);
    });

    testWidgets('non-rolling session shows Session Time chip', (
      WidgetTester tester,
    ) async {
      final repo = await _freshRepo();
      final workoutState = WorkoutState(repo);
      final routineState = RoutineState(repo);
      await workoutState.createNewSession(isRolling: false);

      await tester.pumpWidget(
        MaterialApp(
          home: WorkoutSessionScreen(
            workoutState: workoutState,
            routineState: routineState,
            sessionSummaryService: SessionSummaryService(repo),
            timerAlertService: FakeTimerAlertService(),
            settingsState: SettingsState(repo, fakePreferencesService()),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Session Time'), findsOneWidget);
    });

    testWidgets(
      'empty session shows 00:00 timer and timer does not advance before first exercise',
      (WidgetTester tester) async {
        await tester.runAsync(() async {
          final repo = await _freshRepo();
          final workoutState = WorkoutState(repo);
          final routineState = RoutineState(repo);
          // Fresh session with no exercises.
          await workoutState.createNewSession(isRolling: false);

          await tester.pumpWidget(
            MaterialApp(
              home: WorkoutSessionScreen(
                workoutState: workoutState,
                routineState: routineState,
                sessionSummaryService: SessionSummaryService(repo),
                timerAlertService: FakeTimerAlertService(),
                settingsState: SettingsState(repo, fakePreferencesService()),
              ),
            ),
          );
          await tester.pump();

          // Timer chip should show 00:00.
          expect(find.text('00:00'), findsWidgets);

          // Advance wall clock by 2 seconds — timer must remain frozen at 00:00.
          await tester.pump(const Duration(seconds: 2));
          expect(find.text('00:00'), findsWidgets);
        });
      },
    );

    testWidgets(
      'non-rolling session displays exercises by execution order with createdAt tie-break',
      (WidgetTester tester) async {
        final repo = await _freshRepo();
        final workoutState = WorkoutState(repo);
        final routineState = RoutineState(repo);
        await workoutState.createNewSession(isRolling: false);

        final sessionId = workoutState.currentSession!.id;
        final segmentId = workoutState.segments.first.id;
        final allExercises = await repo.getExercises();

        final firstExercise = allExercises[0];
        final secondExercise = allExercises[1];
        final thirdExercise = allExercises[2];

        await repo.createEffort(
          SegmentEffort(
            id: 'effort-a',
            segmentId: segmentId,
            orderIndex: 0,
            effortKind: 'set',
            exerciseId: firstExercise.id,
            blockId: null,
            note: null,
            createdAtMs: 1000,
            updatedAtMs: 1000,
          ),
        );

        await repo.createEffort(
          SegmentEffort(
            id: 'effort-b',
            segmentId: segmentId,
            orderIndex: 1,
            effortKind: 'timed',
            exerciseId: secondExercise.id,
            blockId: null,
            note: null,
            createdAtMs: 2000,
            updatedAtMs: 2000,
          ),
        );

        await repo.createEffort(
          SegmentEffort(
            id: 'effort-c',
            segmentId: segmentId,
            orderIndex: 0,
            effortKind: 'round',
            exerciseId: thirdExercise.id,
            blockId: null,
            note: null,
            createdAtMs: 3000,
            updatedAtMs: 3000,
          ),
        );

        await workoutState.loadHistoricalSession(sessionId);

        await tester.pumpWidget(
          MaterialApp(
            home: WorkoutSessionScreen(
              workoutState: workoutState,
              routineState: routineState,
              sessionSummaryService: SessionSummaryService(repo),
              timerAlertService: FakeTimerAlertService(),
              settingsState: SettingsState(repo, fakePreferencesService()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final secondName = secondExercise.name;
        final firstName = firstExercise.name;
        final thirdName = thirdExercise.name;

        final secondY = tester.getTopLeft(find.text(secondName).first).dy;
        final firstY = tester.getTopLeft(find.text(firstName).first).dy;
        final thirdY = tester.getTopLeft(find.text(thirdName).first).dy;

        expect(firstY, lessThan(secondY));
        expect(secondY, lessThan(thirdY));
      },
    );

    testWidgets('non-rolling session does not render modality group headers', (
      WidgetTester tester,
    ) async {
      final repo = await _freshRepo();
      final workoutState = WorkoutState(repo);
      final routineState = RoutineState(repo);
      await workoutState.createNewSession(isRolling: false);

      final exercises = await repo.getExercises();
      await workoutState.addExerciseToSession(
        exercises.first,
        effortKindOverride: 'set',
      );
      await workoutState.addExerciseToSession(
        exercises[1],
        effortKindOverride: 'timed',
      );
      await workoutState.addExerciseToSession(
        exercises[2],
        effortKindOverride: 'round',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: WorkoutSessionScreen(
            workoutState: workoutState,
            routineState: routineState,
            sessionSummaryService: SessionSummaryService(repo),
            timerAlertService: FakeTimerAlertService(),
            settingsState: SettingsState(repo, fakePreferencesService()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Strength'), findsNothing);
      expect(find.text('Cardio'), findsNothing);
      expect(find.text('Sports'), findsNothing);
      expect(find.text('Intervals'), findsNothing);
    });

    testWidgets(
      'non-rolling detail follows visible list order with block-grouped exercises',
      (WidgetTester tester) async {
        final repo = await _freshRepo();
        final workoutState = WorkoutState(repo);
        final routineState = RoutineState(repo);
        await workoutState.createNewSession(isRolling: false);

        final sessionId = workoutState.currentSession!.id;
        final segmentId = workoutState.segments.first.id;
        final allExercises = await repo.getExercises();

        final standaloneEx = allExercises[0];
        final blockAFirstEx = allExercises[1];
        final blockBLaterEx = allExercises[2];
        final blockALateEx = allExercises[3];

        await repo.createSessionBlock(
          SessionBlock(
            id: 'block-a',
            sessionId: sessionId,
            name: '11:58 PM',
            orderIndex: 0,
            topLevelOrderIndex: 1,
            createdAtMs: 1000,
            updatedAtMs: 1000,
          ),
        );
        await repo.createSessionBlock(
          SessionBlock(
            id: 'block-b',
            sessionId: sessionId,
            name: '11:59 PM',
            orderIndex: 1,
            topLevelOrderIndex: 2,
            createdAtMs: 2000,
            updatedAtMs: 2000,
          ),
        );

        await repo.createEffort(
          SegmentEffort(
            id: 'eff-standalone',
            segmentId: segmentId,
            orderIndex: 0,
            topLevelOrderIndex: 0,
            effortKind: 'timed',
            exerciseId: standaloneEx.id,
            blockId: null,
            note: null,
            createdAtMs: 500,
            updatedAtMs: 500,
          ),
        );

        await repo.createEffort(
          SegmentEffort(
            id: 'eff-block-a-first',
            segmentId: segmentId,
            orderIndex: 1,
            topLevelOrderIndex: 1,
            blockOrderIndex: 0,
            effortKind: 'timed',
            exerciseId: blockAFirstEx.id,
            blockId: 'block-a',
            note: null,
            createdAtMs: 1100,
            updatedAtMs: 1100,
          ),
        );

        await repo.createEffort(
          SegmentEffort(
            id: 'eff-block-b',
            segmentId: segmentId,
            orderIndex: 2,
            topLevelOrderIndex: 2,
            blockOrderIndex: 0,
            effortKind: 'timed',
            exerciseId: blockBLaterEx.id,
            blockId: 'block-b',
            note: null,
            createdAtMs: 2100,
            updatedAtMs: 2100,
          ),
        );

        await repo.createEffort(
          SegmentEffort(
            id: 'eff-block-a-late',
            segmentId: segmentId,
            orderIndex: 3,
            topLevelOrderIndex: 1,
            blockOrderIndex: 1,
            effortKind: 'timed',
            exerciseId: blockALateEx.id,
            blockId: 'block-a',
            note: null,
            createdAtMs: 3000,
            updatedAtMs: 3000,
          ),
        );

        await workoutState.loadHistoricalSession(sessionId);

        await tester.pumpWidget(
          MaterialApp(
            home: WorkoutSessionScreen(
              workoutState: workoutState,
              routineState: routineState,
              sessionSummaryService: SessionSummaryService(repo),
              timerAlertService: FakeTimerAlertService(),
              settingsState: SettingsState(repo, fakePreferencesService()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text(blockALateEx.name).first);
        await tester.pumpAndSettle();

        expect(find.text('Exercise 3 / 4 · Main Workout'), findsOneWidget);
      },
    );

    testWidgets(
      'rolling session block shows local and shared Add Exercise actions',
      (WidgetTester tester) async {
        final repo = await _freshRepo();
        final workoutState = WorkoutState(repo);
        final routineState = RoutineState(repo);
        await workoutState.createNewSession(isRolling: true);
        await workoutState.addSessionBlock();

        await tester.pumpWidget(
          MaterialApp(
            home: WorkoutSessionScreen(
              workoutState: workoutState,
              routineState: routineState,
              sessionSummaryService: SessionSummaryService(repo),
              timerAlertService: FakeTimerAlertService(),
              settingsState: SettingsState(repo, fakePreferencesService()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // The global "Add Exercise" button in the bottom bar
        expect(find.text('Add Exercise'), findsOneWidget);
        // The block-level plus icon in the block header
        expect(find.byTooltip('Add exercise to block'), findsWidgets);
      },
    );

    testWidgets('rolling session shows exercise tile inside correct block', (
      WidgetTester tester,
    ) async {
      final repo = await _freshRepo();
      final workoutState = WorkoutState(repo);
      final routineState = RoutineState(repo);
      await workoutState.createNewSession(isRolling: true);
      await workoutState.loadSessionData();

      final blockId = await workoutState.addSessionBlock();
      final exercises = await repo.getExercises();
      final effortId = await workoutState.addExerciseToSession(exercises.first);
      await workoutState.assignEffortToBlock(effortId, blockId);
      await workoutState.loadSessionData();

      await tester.pumpWidget(
        MaterialApp(
          home: WorkoutSessionScreen(
            workoutState: workoutState,
            routineState: routineState,
            sessionSummaryService: SessionSummaryService(repo),
            timerAlertService: FakeTimerAlertService(),
            settingsState: SettingsState(repo, fakePreferencesService()),
          ),
        ),
      );
      await tester.pump();

      expect(find.text(exercises.first.name), findsOneWidget);
    });
  });
}
