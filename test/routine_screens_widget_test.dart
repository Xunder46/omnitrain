import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/core/constants/metric_ids.dart';
import 'package:omnitrain/core/services/routine_session_service.dart';
import 'package:omnitrain/core/services/session_summary_service.dart';
import 'package:omnitrain/data/models/models.dart';
import 'package:omnitrain/data/repositories/mock_workout_repository.dart';
import 'package:omnitrain/features/routine/my_routines_screen.dart';
import 'package:omnitrain/features/routine/routine_setup_screen.dart';
import 'package:omnitrain/state/routine/routine_state.dart';
import 'package:omnitrain/state/settings/settings_state.dart';
import 'package:omnitrain/state/workout/workout_state.dart';
import 'package:omnitrain/widgets/layout/omni_back_header.dart';
import 'package:omnitrain/widgets/layout/omni_surface.dart';
import 'package:omnitrain/widgets/common/omni_empty_state.dart';
import 'package:omnitrain/features/exercise/exercise_picker_screen.dart';
import 'package:omnitrain/widgets/pickers/modality_picker_dialog.dart';
import 'package:omnitrain/widgets/session/inline_metric_editor.dart';
import 'package:omnitrain/widgets/session/value_stepper_row.dart';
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
  // MyRoutinesScreen
  // ══════════════════════════════════════════════════════════════════════════

  group('MyRoutinesScreen', () {
    testWidgets('renders title and empty state', (WidgetTester tester) async {
      final repo = await _freshRepo();
      final routineState = RoutineState(repo);
      final routineSessionService = RoutineSessionService(repo);
      final sessionSummaryService = SessionSummaryService(repo);

      await tester.pumpWidget(
        MaterialApp(
          home: MyRoutinesScreen(
            routineState: routineState,
            routineSessionService: routineSessionService,
            sessionSummaryService: sessionSummaryService,
            settingsState: SettingsState(repo, fakePreferencesService()),
            timerAlertService: FakeTimerAlertService(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(OmniBackHeader), findsOneWidget);
      expect(find.text('My Routines'), findsOneWidget);
      expect(find.text('No Routines Yet'), findsOneWidget);
    });

    testWidgets('empty list renders the shared OmniEmptyState (S-2802)', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(400, 1000));
      final repo = await _freshRepo();

      await tester.pumpWidget(
        MaterialApp(
          home: MyRoutinesScreen(
            routineState: RoutineState(repo),
            routineSessionService: RoutineSessionService(repo),
            sessionSummaryService: SessionSummaryService(repo),
            settingsState: SettingsState(repo, fakePreferencesService()),
            timerAlertService: FakeTimerAlertService(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(OmniEmptyState), findsOneWidget);
      expect(
        find.widgetWithText(OmniEmptyState, 'No Routines Yet'),
        findsOneWidget,
      );
      expect(
        find.widgetWithText(
          OmniEmptyState,
          'Create your first routine to get started',
        ),
        findsOneWidget,
      );
    });

    testWidgets('shows unified "+ New Routine" bottom CTA', (
      WidgetTester tester,
    ) async {
      final repo = await _freshRepo();
      final routineState = RoutineState(repo);
      final routineSessionService = RoutineSessionService(repo);
      final sessionSummaryService = SessionSummaryService(repo);

      await tester.pumpWidget(
        MaterialApp(
          home: MyRoutinesScreen(
            routineState: routineState,
            routineSessionService: routineSessionService,
            sessionSummaryService: sessionSummaryService,
            settingsState: SettingsState(repo, fakePreferencesService()),
            timerAlertService: FakeTimerAlertService(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // S-001: unified footer button rendered with the "+ New Routine" label.
      expect(
        find.widgetWithText(FilledButton, '+ New Routine'),
        findsOneWidget,
      );
      // S-001: the old FAB is gone — the routines screen now uses the shared
      // primary bottom CTA pattern.
      expect(find.byType(FloatingActionButton), findsNothing);
    });

    testWidgets('shows routine when data exists', (WidgetTester tester) async {
      final repo = await _freshRepo();
      await repo.createTemplate(
        WorkoutTemplate(
          id: 'tmpl-1',
          name: 'Push Day',
          focusModality: 'resistance_lifting',
          createdAtMs: 100,
          updatedAtMs: 100,
        ),
      );

      final routineState = RoutineState(repo);
      final routineSessionService = RoutineSessionService(repo);
      final sessionSummaryService = SessionSummaryService(repo);
      final settingsState = SettingsState(repo, fakePreferencesService());

      await tester.pumpWidget(
        MaterialApp(
          home: MyRoutinesScreen(
            routineState: routineState,
            routineSessionService: routineSessionService,
            sessionSummaryService: sessionSummaryService,
            settingsState: settingsState,
            timerAlertService: FakeTimerAlertService(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Push Day'), findsOneWidget);
      expect(find.text('No Routines Yet'), findsNothing);
    });

    testWidgets('renders the "Demo" badge next to built-in demo routines', (
      WidgetTester tester,
    ) async {
      final repo = await _freshRepo();
      final now = DateTime.now().millisecondsSinceEpoch;
      // User routine: no badge.
      await repo.createTemplate(
        WorkoutTemplate(
          id: 'tmpl-user',
          name: 'My Squat Day',
          isBuiltInDemo: false,
          createdAtMs: now,
          updatedAtMs: now,
        ),
      );
      // Demo routine: badge visible.
      await repo.createTemplate(
        WorkoutTemplate(
          id: 'tmpl-demo',
          name: 'Push Day',
          isBuiltInDemo: true,
          focusModality: 'resistance_lifting',
          createdAtMs: now,
          updatedAtMs: now,
        ),
      );

      final routineState = RoutineState(repo);
      await routineState.loadRoutines();

      await tester.pumpWidget(
        MaterialApp(
          home: MyRoutinesScreen(
            routineState: routineState,
            routineSessionService: RoutineSessionService(repo),
            sessionSummaryService: SessionSummaryService(repo),
            settingsState: SettingsState(repo, fakePreferencesService()),
            timerAlertService: FakeTimerAlertService(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Push Day'), findsOneWidget);
      expect(find.text('My Squat Day'), findsOneWidget);
      // Only the demo row gets the chip; user rows don't.
      expect(find.text('Demo'), findsOneWidget);
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // RoutineSetupScreen
  // ══════════════════════════════════════════════════════════════════════════

  group('RoutineSetupScreen', () {
    testWidgets('shows Create Routine header and name field for new routine', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(600, 1200));
      final repo = await _freshRepo();
      final routineState = RoutineState(repo);
      routineState.setAutosaveEnabled(false);

      await tester.pumpWidget(
        MaterialApp(home: RoutineSetupScreen(routineState: routineState)),
      );
      await tester.pumpAndSettle();

      // Header
      expect(find.byType(OmniBackHeader), findsOneWidget);
      // Header title — no templateId, so this is a creation flow
      expect(find.text('Create Routine'), findsOneWidget);
      // Back arrow
      expect(find.byIcon(Icons.arrow_back), findsOneWidget);
    });

    testWidgets('empty block renders the shared OmniEmptyState (S-2802)', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(600, 1200));
      final repo = await _freshRepo();
      final routineState = RoutineState(repo);
      routineState.setAutosaveEnabled(false);

      await tester.pumpWidget(
        MaterialApp(home: RoutineSetupScreen(routineState: routineState)),
      );
      await tester.pumpAndSettle();

      // A new routine has one empty "Main Block" — and no hint, because the
      // block's own add button sits in the card header.
      expect(find.byType(OmniEmptyState), findsOneWidget);
      expect(
        find.widgetWithText(OmniEmptyState, 'No exercises in this block yet.'),
        findsOneWidget,
      );
      final emptyState = tester.widget<OmniEmptyState>(
        find.byType(OmniEmptyState),
      );
      expect(emptyState.hint, isNull);
      expect(emptyState.compact, isTrue);
    });

    testWidgets('shows loading state then settles', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(600, 1200));
      final repo = await _freshRepo();
      final routineState = RoutineState(repo);
      routineState.setAutosaveEnabled(false);

      await tester.pumpWidget(
        MaterialApp(home: RoutineSetupScreen(routineState: routineState)),
      );
      // Initially might show loading spinner, then settles
      await tester.pumpAndSettle();

      // After settle, should display the routine-creation header
      expect(find.text('Create Routine'), findsOneWidget);
    });

    testWidgets('add exercise button is visible', (WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(600, 1200));
      final repo = await _freshRepo();
      final routineState = RoutineState(repo);
      routineState.setAutosaveEnabled(false);

      await tester.pumpWidget(
        MaterialApp(home: RoutineSetupScreen(routineState: routineState)),
      );
      await tester.pumpAndSettle();

      // There should be an add exercise button (add icon)
      expect(find.byIcon(Icons.add), findsWidgets);
    });

    testWidgets('uses preferred lbs label for routine load editors', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(600, 1200));
      final repo = await _freshRepo();
      final routineState = RoutineState(repo);
      final workoutState = WorkoutState(repo);
      final settingsState = SettingsState(repo, fakePreferencesService());
      await settingsState.initialize();
      await settingsState.setPreferredWeightUnit('lbs');
      routineState.setAutosaveEnabled(false);
      await routineState.createNewRoutine('Upper Day');

      final exercises = await repo.getExercises();
      final loadedExercise = exercises.firstWhere(
        (e) =>
            e.capabilities.contains('load') && e.capabilities.contains('reps'),
        orElse: () => exercises.first,
      );
      await routineState.addExerciseToRoutine(loadedExercise, 'set');
      await routineState.saveRoutine();
      final templateId = routineState.currentTemplate!.id;

      await tester.pumpWidget(
        MaterialApp(
          home: RoutineSetupScreen(
            routineState: routineState,
            workoutState: workoutState,
            templateId: templateId,
            settingsState: settingsState,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text(loadedExercise.name).first);
      await tester.pumpAndSettle();

      expect(find.text('LBS'), findsOneWidget);
    });

    testWidgets('loads existing routine when templateId provided', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(600, 1200));
      final repo = await _freshRepo();
      // Create a template in the repo
      await repo.createTemplate(
        WorkoutTemplate(
          id: 'tmpl-existing',
          name: 'Leg Day',
          createdAtMs: 100,
          updatedAtMs: 100,
        ),
      );
      await repo.createTemplateSegment(
        TemplateSegment(
          id: 'tseg-1',
          templateId: 'tmpl-existing',
          orderIndex: 0,
          segmentType: 'main',
          createdAtMs: 100,
          updatedAtMs: 100,
        ),
      );

      final routineState = RoutineState(repo);
      routineState.setAutosaveEnabled(false);

      await tester.pumpWidget(
        MaterialApp(
          home: RoutineSetupScreen(
            routineState: routineState,
            templateId: 'tmpl-existing',
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Should not be in loading state
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('Edit Routine'), findsOneWidget);
    });

    testWidgets('tapping exercise card opens detail view', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(600, 1200));
      final repo = await _freshRepo();
      final workoutState = WorkoutState(repo);
      final routineState = RoutineState(repo);
      routineState.setAutosaveEnabled(false);

      final exercises = await repo.getExercises();
      await routineState.createNewRoutine('Detail View');
      await routineState.addExerciseToRoutine(exercises.first, 'set');
      await routineState.saveRoutine();
      final templateId = routineState.currentTemplate!.id;

      await tester.pumpWidget(
        MaterialApp(
          home: RoutineSetupScreen(
            routineState: routineState,
            workoutState: workoutState,
            templateId: templateId,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tap the exercise card to open detail view
      await tester.tap(find.text(exercises.first.name));
      await tester.pumpAndSettle();

      // Detail view should show inline add/remove set controls flanking the
      // set-progress label (session-parity design).
      expect(find.byKey(const Key('routine-add-set')), findsOneWidget);
      expect(find.byKey(const Key('routine-remove-set')), findsOneWidget);
      expect(find.text('Set 1 of 1'), findsOneWidget);
    });

    testWidgets('exercise row ink well paints on a Material inside the card', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(600, 1200));
      final repo = await _freshRepo();
      final workoutState = WorkoutState(repo);
      final routineState = RoutineState(repo);
      routineState.setAutosaveEnabled(false);

      final exercises = await repo.getExercises();
      await routineState.createNewRoutine('Ink Layer');
      await routineState.addExerciseToRoutine(exercises.first, 'set');
      await routineState.saveRoutine();
      final templateId = routineState.currentTemplate!.id;

      await tester.pumpWidget(
        MaterialApp(
          home: RoutineSetupScreen(
            routineState: routineState,
            workoutState: workoutState,
            templateId: templateId,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final cardFinder = find.byType(ExerciseCard).first;
      final surfaceFinder = find.descendant(
        of: cardFinder,
        matching: find.byType(OmniSurface),
      );
      // The row's own ink well is the outer one — the popup menu button
      // nests a second one below it.
      final inkFinder = find
          .descendant(of: cardFinder, matching: find.byType(InkWell))
          .first;
      expect(surfaceFinder, findsOneWidget);
      expect(inkFinder, findsOneWidget);

      // The splash paints on the nearest Material *ancestor* of the ink well.
      // With none inside the card it would paint on the scaffold's Material,
      // underneath the surface's opaque fill.
      Element? material;
      tester.element(inkFinder).visitAncestorElements((ancestor) {
        if (ancestor.widget is Material) {
          material = ancestor;
          return false;
        }
        return true;
      });
      expect(
        material,
        isNotNull,
        reason: 'the row ink well needs a Material of its own',
      );

      final surfaceElement = tester.element(surfaceFinder);
      var materialIsInsideSurface = false;
      material!.visitAncestorElements((ancestor) {
        if (identical(ancestor, surfaceElement)) {
          materialIsInsideSurface = true;
          return false;
        }
        return true;
      });
      expect(
        materialIsInsideSurface,
        isTrue,
        reason: 'the Material the splash paints on must be inside the card',
      );
    });

    testWidgets('tracking selection shows ModalityPickerDialog', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(600, 1200));
      final repo = await _freshRepo();
      final workoutState = WorkoutState(repo);
      final routineState = RoutineState(repo);
      routineState.setAutosaveEnabled(false);

      final exercises = await repo.getExercises();
      await routineState.createNewRoutine('Tracking Picker');
      await routineState.addExerciseToRoutine(exercises.first, 'set');
      await routineState.saveRoutine();
      final templateId = routineState.currentTemplate!.id;

      await tester.pumpWidget(
        MaterialApp(
          home: RoutineSetupScreen(
            routineState: routineState,
            workoutState: workoutState,
            templateId: templateId,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final exerciseCard = tester.widget<ExerciseCard>(
        find.byType(ExerciseCard),
      );
      exerciseCard.onChangeTracking();
      await tester.pumpAndSettle();

      expect(find.byType(ModalityPickerDialog), findsOneWidget);
      expect(find.text('Select Exercise Modality'), findsOneWidget);
    });

    testWidgets(
      'exercise overflow menu hides Edit Rest and keeps remaining actions tappable',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(600, 1200));
        final repo = await _freshRepo();
        final workoutState = WorkoutState(repo);
        final routineState = RoutineState(repo);
        routineState.setAutosaveEnabled(false);

        final exercises = await repo.getExercises();
        await routineState.createNewRoutine('Menu Actions');
        await routineState.addExerciseToRoutine(exercises.first, 'set');
        await routineState.saveRoutine();
        final templateId = routineState.currentTemplate!.id;

        await tester.pumpWidget(
          MaterialApp(
            home: RoutineSetupScreen(
              routineState: routineState,
              workoutState: workoutState,
              templateId: templateId,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final exerciseCardFinder = find.byType(ExerciseCard).first;
        final exerciseCard = tester.widget<ExerciseCard>(exerciseCardFinder);
        final popupMenuFinder = find.descendant(
          of: exerciseCardFinder,
          matching: find.byType(PopupMenuButton<String>),
        );
        final popupMenu = tester.widget<PopupMenuButton>(popupMenuFinder);
        final popupContext = tester.element(popupMenuFinder);
        final menuItems = popupMenu
            .itemBuilder(popupContext)
            .cast<PopupMenuItem>();

        final menuTexts = menuItems
            .map((item) => (item.child! as Row).children.last as Text)
            .map((text) => text.data)
            .toList();

        expect(menuTexts, contains('Change Tracking'));
        expect(menuTexts, contains('Remove'));
        expect(menuTexts, isNot(contains('Edit Rest')));

        exerciseCard.onDelete();
        await tester.pumpAndSettle();

        expect(find.text('Remove Exercise?'), findsOneWidget);
        expect(
          find.text('This exercise will be removed from the routine.'),
          findsOneWidget,
        );
      },
    );

    testWidgets('sets can be added in detail view', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(600, 1200));
      final repo = await _freshRepo();
      final workoutState = WorkoutState(repo);
      final routineState = RoutineState(repo);
      routineState.setAutosaveEnabled(false);

      final exercises = await repo.getExercises();
      await routineState.createNewRoutine('Add Set Detail');
      await routineState.addExerciseToRoutine(exercises.first, 'set');

      // Seed explicit set 0 target so add-set creates set 1 and advances to 2/2.
      final seededEffortId = routineState.currentEfforts.first.id;
      await routineState.setTargetValue(
        seededEffortId,
        'metric-reps',
        'unit-reps',
        setIndex: 0,
        targetInt: 10,
      );

      await routineState.saveRoutine();
      final templateId = routineState.currentTemplate!.id;

      await tester.pumpWidget(
        MaterialApp(
          home: RoutineSetupScreen(
            routineState: routineState,
            workoutState: workoutState,
            templateId: templateId,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tap the exercise card to open detail view
      await tester.tap(find.text(exercises.first.name));
      await tester.pumpAndSettle();

      // Initially shows 1 set
      expect(find.text('Set 1 of 1'), findsOneWidget);

      // Tap the inline add-set button using its key for reliable targeting
      await tester.tap(find.byKey(const Key('routine-add-set')));
      // Pump through the async addSetForEffort + setState cycle
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();

      // After adding, view advances to the new set: Set 2 of 2
      expect(find.text('Set 2 of 2'), findsOneWidget);
    });

    testWidgets('block header plus icon triggers add-exercise flow', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(600, 1200));
      final repo = await _freshRepo();
      final workoutState = WorkoutState(repo);
      final routineState = RoutineState(repo);
      routineState.setAutosaveEnabled(false);
      await routineState.createNewRoutine('Plus Icon Flow');
      await routineState.saveRoutine();
      final templateId = routineState.currentTemplate!.id;

      await tester.pumpWidget(
        MaterialApp(
          home: RoutineSetupScreen(
            routineState: routineState,
            workoutState: workoutState,
            templateId: templateId,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // The plus icon appears in the block header
      final addIcons = find.byTooltip('Add exercise to block');
      expect(addIcons, findsWidgets);

      // Tapping it opens the exercise picker dialog
      await tester.tap(addIcons.first);
      await tester.pumpAndSettle();

      expect(find.byType(ExercisePickerScreen), findsOneWidget);
    });

    testWidgets('old full-width Add Exercise button is absent', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(600, 1200));
      final repo = await _freshRepo();
      final routineState = RoutineState(repo);
      routineState.setAutosaveEnabled(false);
      await routineState.createNewRoutine('No Button');
      await routineState.saveRoutine();
      final templateId = routineState.currentTemplate!.id;

      await tester.pumpWidget(
        MaterialApp(
          home: RoutineSetupScreen(
            routineState: routineState,
            templateId: templateId,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.widgetWithText(OutlinedButton, 'Add Exercise'), findsNothing);
    });

    testWidgets('block header plus icon has accessible tooltip', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(600, 1200));
      final repo = await _freshRepo();
      final routineState = RoutineState(repo);
      routineState.setAutosaveEnabled(false);
      await routineState.createNewRoutine('Accessibility');
      await routineState.saveRoutine();
      final templateId = routineState.currentTemplate!.id;

      await tester.pumpWidget(
        MaterialApp(
          home: RoutineSetupScreen(
            routineState: routineState,
            templateId: templateId,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byTooltip('Add exercise to block'), findsWidgets);
    });

    testWidgets(
      'timed effort detail shows the weight row and leaves the stored '
      'extra-weight target untouched (plan 39, D-5)',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(600, 1200));
        final repo = await _freshRepo();
        final workoutState = WorkoutState(repo);
        final routineState = RoutineState(repo);
        routineState.setAutosaveEnabled(false);

        // Any exercise works — effort kind is set explicitly when adding.
        final exercises = await repo.getExercises();
        final timedExercise = exercises.first;

        await routineState.createNewRoutine('Timed Extra Weight');
        final effortId = await routineState.addExerciseToRoutine(
          timedExercise,
          'timed',
        );

        // Seed an extra-weight target: the interval's row reads it back.
        await routineState.setTargetValue(
          effortId,
          MetricIds.extraWeight,
          MetricIds.unitKg,
          setIndex: 0,
          targetMin: 12.5,
        );

        await routineState.saveRoutine();
        final templateId = routineState.currentTemplate!.id;

        await tester.pumpWidget(
          MaterialApp(
            home: RoutineSetupScreen(
              routineState: routineState,
              workoutState: workoutState,
              templateId: templateId,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Tap the exercise card to open detail view.
        await tester.tap(find.text(timedExercise.name).first);
        await tester.pumpAndSettle();

        // Plan 39 (D-5): the interval's body holds the same weight row a hold
        // shows, reading the stored target in the user's unit.
        expect(find.byType(ValueStepperRow), findsOneWidget);
        expect(find.byType(InlineMetricEditor), findsOneWidget);
        expect(find.text('12.5'), findsOneWidget);
        expect(find.text('KG'), findsOneWidget);
        expect(find.text('EXTRA KG'), findsNothing);

        // The seeded target survives the render unchanged.
        final storedExtraWeight = routineState
            .getEffortTargets(effortId)
            .where((target) => target.metricId == MetricIds.extraWeight)
            .toList();
        expect(storedExtraWeight, hasLength(1));
        expect(storedExtraWeight.single.targetMin, 12.5);

        // The sets control is the only body control an interval shows.
        expect(find.text('Interval 1 of 1'), findsOneWidget);
      },
    );

    testWidgets('timed effort detail view shows no duration editor', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(600, 1200));
      final repo = await _freshRepo();
      final workoutState = WorkoutState(repo);
      final routineState = RoutineState(repo);
      routineState.setAutosaveEnabled(false);

      final exercises = await repo.getExercises();
      await routineState.createNewRoutine('Timed No Duration');
      await routineState.addExerciseToRoutine(exercises.first, 'timed');
      await routineState.saveRoutine();
      final templateId = routineState.currentTemplate!.id;

      await tester.pumpWidget(
        MaterialApp(
          home: RoutineSetupScreen(
            routineState: routineState,
            workoutState: workoutState,
            templateId: templateId,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text(exercises.first.name).first);
      await tester.pumpAndSettle();

      // The duration unit label 'TIME' must be absent.
      expect(find.text('TIME'), findsNothing);
      // The set-count label for a timed effort is still visible.
      expect(find.text('Interval 1 of 1'), findsOneWidget);
    });

    testWidgets('drill effort detail view shows no hold-time editor', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(600, 1200));
      final repo = await _freshRepo();
      final workoutState = WorkoutState(repo);
      final routineState = RoutineState(repo);
      routineState.setAutosaveEnabled(false);

      final exercises = await repo.getExercises();
      await routineState.createNewRoutine('Drill No Hold');
      await routineState.addExerciseToRoutine(exercises.first, 'drill');
      await routineState.saveRoutine();
      final templateId = routineState.currentTemplate!.id;

      await tester.pumpWidget(
        MaterialApp(
          home: RoutineSetupScreen(
            routineState: routineState,
            workoutState: workoutState,
            templateId: templateId,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text(exercises.first.name).first);
      await tester.pumpAndSettle();

      // The hold-time unit label 'HOLD TIME' must be absent.
      expect(find.text('HOLD TIME'), findsNothing);
      // A4: a hold shows exactly one boxed weight row — the extraWeight
      // target — with the plain unit label and no EXTRA prefix.
      expect(find.byType(ValueStepperRow), findsOneWidget);
      expect(find.text('KG'), findsOneWidget);
      expect(find.text('EXTRA KG'), findsNothing);
      // The set-count label for a drill effort is still visible.
      expect(find.text('Hold 1 of 1'), findsOneWidget);
    });

    testWidgets(
      'round effort detail view still renders round-duration editor',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(600, 1200));
        final repo = await _freshRepo();
        final workoutState = WorkoutState(repo);
        final routineState = RoutineState(repo);
        routineState.setAutosaveEnabled(false);

        final exercises = await repo.getExercises();
        await routineState.createNewRoutine('Round Duration');
        final roundEffortId = await routineState.addExerciseToRoutine(
          exercises.first,
          'round',
        );
        // Seed a stored round length so the row reads a target, not a default.
        await routineState.setTargetValue(
          roundEffortId,
          MetricIds.roundDuration,
          MetricIds.unitSeconds,
          setIndex: 0,
          targetInt: 180,
        );
        await routineState.saveRoutine();
        final templateId = routineState.currentTemplate!.id;

        await tester.pumpWidget(
          MaterialApp(
            home: RoutineSetupScreen(
              routineState: routineState,
              workoutState: workoutState,
              templateId: templateId,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text(exercises.first.name).first);
        await tester.pumpAndSettle();

        // A6: one round-length row captioned ROUND LENGTH, showing the stored
        // 180 s as mm:ss; the big ROUND n heading is gone.
        expect(
          find.byKey(ValueKey('$roundEffortId-0-round-length')),
          findsOneWidget,
        );
        expect(find.byType(ValueStepperRow), findsOneWidget);
        expect(find.text('ROUND LENGTH'), findsOneWidget);
        expect(find.text('03:00'), findsOneWidget);
        expect(find.text('ROUND 1'), findsNothing);
      },
    );

    testWidgets(
      'timed effort with no extra-weight target still shows its weight row',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(600, 1200));
        final repo = await _freshRepo();
        final workoutState = WorkoutState(repo);
        final routineState = RoutineState(repo);
        routineState.setAutosaveEnabled(false);

        // No extra-weight target seeded — the row still shows, at 0.0.
        final exercises = await repo.getExercises();
        await routineState.createNewRoutine('Timed No Extra');
        await routineState.addExerciseToRoutine(exercises.first, 'timed');
        await routineState.saveRoutine();
        final templateId = routineState.currentTemplate!.id;

        await tester.pumpWidget(
          MaterialApp(
            home: RoutineSetupScreen(
              routineState: routineState,
              workoutState: workoutState,
              templateId: templateId,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text(exercises.first.name).first);
        await tester.pumpAndSettle();

        // Plan 39 (D-5): an interval renders the weight row whether or not a
        // stored extraWeight target exists.
        expect(find.byType(ValueStepperRow), findsOneWidget);
        expect(find.byType(InlineMetricEditor), findsOneWidget);
        expect(find.text('0.0'), findsOneWidget);
        expect(find.text('EXTRA KG'), findsNothing);
        // Set count row is still visible.
        expect(find.text('Interval 1 of 1'), findsOneWidget);
      },
    );

    test(
      'building session from routine with timed and drill efforts succeeds',
      () async {
        final repo = await _freshRepo();
        final exercises = await repo.getExercises();

        // Build the template hierarchy directly so IDs are stable and unique
        // (avoids timestamp-collision in RoutineState.addExerciseToRoutine).
        const templateId = 'tmpl-cardio-drill';
        await repo.createTemplate(
          WorkoutTemplate(
            id: templateId,
            name: 'Mixed Cardio Drill',
            createdAtMs: 1000,
            updatedAtMs: 1000,
          ),
        );
        await repo.createTemplateSegment(
          TemplateSegment(
            id: 'tseg-mixed',
            templateId: templateId,
            orderIndex: 0,
            segmentType: 'main',
            createdAtMs: 1000,
            updatedAtMs: 1000,
          ),
        );

        // Timed exercise: 3 intervals encoded via extra-weight targets
        // at setIndex 0-2.
        const timedEffortId = 'teff-timed-001';
        await repo.createTemplateEffort(
          TemplateEffort(
            id: timedEffortId,
            templateSegmentId: 'tseg-mixed',
            orderIndex: 0,
            effortKind: 'timed',
            exerciseId: exercises.first.id,
            createdAtMs: 1000,
          ),
        );
        for (int i = 0; i < 3; i++) {
          await repo.createTemplateTarget(
            TemplateTarget(
              id: 'ttgt-timed-ew-$i',
              templateEffortId: timedEffortId,
              metricId: MetricIds.extraWeight,
              setIndex: i,
              targetMin: 0.0,
              createdAtMs: 1000,
              updatedAtMs: 1000,
            ),
          );
        }

        // Drill exercise: 3 holds encoded via extra-weight targets at
        // setIndex 0-2.
        final drillExercise = exercises.length > 1
            ? exercises[1]
            : exercises.first;
        const drillEffortId = 'teff-drill-001';
        await repo.createTemplateEffort(
          TemplateEffort(
            id: drillEffortId,
            templateSegmentId: 'tseg-mixed',
            orderIndex: 1,
            effortKind: 'drill',
            exerciseId: drillExercise.id,
            createdAtMs: 1001,
          ),
        );
        for (int i = 0; i < 3; i++) {
          await repo.createTemplateTarget(
            TemplateTarget(
              id: 'ttgt-drill-ew-$i',
              templateEffortId: drillEffortId,
              metricId: MetricIds.extraWeight,
              setIndex: i,
              targetMin: 0.0,
              createdAtMs: 1001,
              updatedAtMs: 1001,
            ),
          );
        }

        // Build manifest — must not throw.
        final service = RoutineSessionService(repo);
        final manifest = await service.buildSessionFromTemplate(templateId);

        final timedEntry = manifest.exercises.firstWhere(
          (e) => e.effortKind == 'timed',
        );
        final drillEntry = manifest.exercises.firstWhere(
          (e) => e.effortKind == 'drill',
        );
        expect(timedEntry.effortKind, 'timed');
        expect(drillEntry.effortKind, 'drill');
        expect(timedEntry.setCount, 3);
        expect(drillEntry.setCount, 3);

        // Populate a session and verify timer instances start in notStarted
        // state with no elapsed time.
        final workoutState = WorkoutState(repo);
        await workoutState.createNewSession();
        await workoutState.populateSessionFromManifest(manifest);

        final sessionExercises = workoutState.getExercisesWithEntries();
        final timedEx = sessionExercises.firstWhere(
          (e) => e['effortKind'] == 'timed',
        );
        final drillEx = sessionExercises.firstWhere(
          (e) => e['effortKind'] == 'drill',
        );

        final timedInstances = workoutState.getTimedInstancesForEffort(
          timedEx['id'] as String,
        );
        expect(timedInstances, hasLength(3));
        expect(
          timedInstances.every((t) => t.state == TimedState.notStarted),
          isTrue,
        );
        expect(timedInstances.every((t) => t.elapsedMs == 0), isTrue);

        final drillInstances = workoutState.getTimedInstancesForEffort(
          drillEx['id'] as String,
        );
        expect(drillInstances, hasLength(3));
        expect(
          drillInstances.every((t) => t.state == TimedState.notStarted),
          isTrue,
        );
        expect(drillInstances.every((t) => t.elapsedMs == 0), isTrue);
      },
    );

    // ── Focus-modality inheritance in add-exercise flow ───────────────
    // When a routine's Focus Modality is set, adding an exercise must
    // silently inherit the modality — no ModalityPickerDialog. When
    // Focus Modality is "Mixed / Not set" (null), the existing picker
    // flow must still be shown.

    testWidgets(
      'focus-set routine: add exercise skips modality picker (resistance)',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(600, 1200));
        final repo = await _freshRepo();
        final workoutState = WorkoutState(repo);
        final routineState = RoutineState(repo);
        routineState.setAutosaveEnabled(false);

        await routineState.createNewRoutine('Push Day');
        await routineState.updateRoutineFocusModality('resistance_lifting');
        await routineState.saveRoutine();
        final templateId = routineState.currentTemplate!.id;

        await tester.pumpWidget(
          MaterialApp(
            home: RoutineSetupScreen(
              routineState: routineState,
              workoutState: workoutState,
              templateId: templateId,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Open the picker via the block "+" icon.
        await tester.tap(find.byTooltip('Add exercise to block').first);
        await tester.pumpAndSettle();

        expect(find.byType(ExercisePickerScreen), findsOneWidget);
        // Picker must NOT auto-advance to the modality picker.
        expect(find.byType(ModalityPickerDialog), findsNothing);

        // Select an exercise from the picker (ListTile is the row).
        await tester.tap(find.byType(ListTile).first);
        await tester.pumpAndSettle();

        // Modality picker must remain hidden — focus modality was inherited.
        expect(find.byType(ModalityPickerDialog), findsNothing);
        expect(find.byType(ExercisePickerScreen), findsNothing);

        // The exercise was added with the focus modality's effort kind.
        expect(routineState.currentEfforts, hasLength(1));
        expect(routineState.currentEfforts.first.effortKind, 'set');
      },
    );

    testWidgets(
      'focus-set routine: add exercise skips modality picker (sports)',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(600, 1200));
        final repo = await _freshRepo();
        final workoutState = WorkoutState(repo);
        final routineState = RoutineState(repo);
        routineState.setAutosaveEnabled(false);

        await routineState.createNewRoutine('Game Day');
        await routineState.updateRoutineFocusModality('sports');
        await routineState.saveRoutine();
        final templateId = routineState.currentTemplate!.id;

        await tester.pumpWidget(
          MaterialApp(
            home: RoutineSetupScreen(
              routineState: routineState,
              workoutState: workoutState,
              templateId: templateId,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('Add exercise to block').first);
        await tester.pumpAndSettle();
        await tester.tap(find.byType(ListTile).first);
        await tester.pumpAndSettle();

        expect(find.byType(ModalityPickerDialog), findsNothing);
        expect(routineState.currentEfforts, hasLength(1));
        // 'sports' → effortKind 'round'.
        expect(routineState.currentEfforts.first.effortKind, 'round');
      },
    );

    testWidgets('Mixed routine: add exercise still shows modality picker', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(600, 1200));
      final repo = await _freshRepo();
      final workoutState = WorkoutState(repo);
      final routineState = RoutineState(repo);
      routineState.setAutosaveEnabled(false);

      // focusModality left null (the "Mixed / Not set" default).
      await routineState.createNewRoutine('Mixed Day');
      await routineState.saveRoutine();
      final templateId = routineState.currentTemplate!.id;

      await tester.pumpWidget(
        MaterialApp(
          home: RoutineSetupScreen(
            routineState: routineState,
            workoutState: workoutState,
            templateId: templateId,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Add exercise to block').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(ListTile).first);
      await tester.pumpAndSettle();

      // Preserved path: the modality picker appears after exercise pick.
      expect(find.byType(ModalityPickerDialog), findsOneWidget);
      expect(routineState.currentEfforts, isEmpty);
    });

    testWidgets(
      'focus-set routine: cancelling picker does not show modality picker',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(600, 1200));
        final repo = await _freshRepo();
        final workoutState = WorkoutState(repo);
        final routineState = RoutineState(repo);
        routineState.setAutosaveEnabled(false);

        await routineState.createNewRoutine('Cancel Focus');
        await routineState.updateRoutineFocusModality('cardio_endurance');
        await routineState.saveRoutine();
        final templateId = routineState.currentTemplate!.id;

        await tester.pumpWidget(
          MaterialApp(
            home: RoutineSetupScreen(
              routineState: routineState,
              workoutState: workoutState,
              templateId: templateId,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('Add exercise to block').first);
        await tester.pumpAndSettle();
        expect(find.byType(ExercisePickerScreen), findsOneWidget);

        // Dismiss the picker via the back arrow.
        await tester.tap(find.byIcon(Icons.arrow_back).first);
        await tester.pumpAndSettle();

        expect(find.byType(ExercisePickerScreen), findsNothing);
        expect(find.byType(ModalityPickerDialog), findsNothing);
        expect(routineState.currentEfforts, isEmpty);
      },
    );

    testWidgets(
      'Mixed routine: cancelling picker does not show modality picker',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(600, 1200));
        final repo = await _freshRepo();
        final workoutState = WorkoutState(repo);
        final routineState = RoutineState(repo);
        routineState.setAutosaveEnabled(false);

        await routineState.createNewRoutine('Cancel Mixed');
        await routineState.saveRoutine();
        final templateId = routineState.currentTemplate!.id;

        await tester.pumpWidget(
          MaterialApp(
            home: RoutineSetupScreen(
              routineState: routineState,
              workoutState: workoutState,
              templateId: templateId,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('Add exercise to block').first);
        await tester.pumpAndSettle();
        await tester.tap(find.byIcon(Icons.arrow_back).first);
        await tester.pumpAndSettle();

        expect(find.byType(ExercisePickerScreen), findsNothing);
        expect(find.byType(ModalityPickerDialog), findsNothing);
        expect(routineState.currentEfforts, isEmpty);
      },
    );

    test(
      'changing focus modality does not retroactively alter existing efforts',
      () async {
        final repo = await _freshRepo();
        final exercises = await repo.getExercises();
        final routineState = RoutineState(repo);
        routineState.setAutosaveEnabled(false);

        // Build a routine with resistance focus and add an exercise under it.
        await routineState.createNewRoutine('Shift Focus');
        await routineState.updateRoutineFocusModality('resistance_lifting');
        final firstEffortId = await routineState.addExerciseToRoutine(
          exercises.first,
          // Inherited from focus: effortKind 'set'.
          'set',
        );
        expect(routineState.currentEfforts.first.effortKind, 'set');

        // Change the focus to sports AFTER the first exercise exists.
        await routineState.updateRoutineFocusModality('sports');

        // Existing effort must be untouched.
        expect(
          routineState.currentEfforts
              .firstWhere((e) => e.id == firstEffortId)
              .effortKind,
          'set',
          reason: 'changing focus must not rewrite already-added efforts',
        );

        // Adding a new exercise should adopt the new focus modality.
        final next = exercises.length > 1 ? exercises[1] : exercises.first;
        final secondEffortId = await routineState.addExerciseToRoutine(
          next,
          // Inherited from the NEW focus: 'sports' → 'round'.
          'round',
        );
        expect(routineState.currentEfforts, hasLength(2));
        expect(
          routineState.currentEfforts
              .firstWhere((e) => e.id == secondEffortId)
              .effortKind,
          'round',
        );
      },
    );
  });
}
