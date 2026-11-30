import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/core/services/session_summary_service.dart';
import 'package:omnitrain/core/constants/modality.dart';
import 'package:omnitrain/core/constants/omni_theme.dart';
import 'package:omnitrain/data/models/models.dart';
import 'package:omnitrain/data/repositories/mock_workout_repository.dart';
import 'package:omnitrain/features/exercise/exercise_detail_screen.dart';
import 'package:omnitrain/features/exercise/exercise_editor_screen.dart';
import 'package:omnitrain/state/routine/routine_state.dart';
import 'package:omnitrain/state/settings/settings_state.dart';
import 'package:omnitrain/state/workout/workout_state.dart';
import 'package:omnitrain/widgets/layout/omni_back_header.dart';
import 'package:omnitrain/widgets/layout/omni_bottom_cta.dart';
import 'package:omnitrain/widgets/common/omni_empty_state.dart';
import 'package:omnitrain/features/exercise/exercise_picker_screen.dart';
import 'package:omnitrain/widgets/pickers/metric_chooser_dialog.dart';
import 'package:omnitrain/widgets/pickers/modality_picker_dialog.dart';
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
  // ExerciseEditorScreen
  // ══════════════════════════════════════════════════════════════════════════

  group('ExerciseEditorScreen', () {
    testWidgets('shows New Exercise title', (WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(600, 1200));
      final repo = await _freshRepo();
      final workoutState = WorkoutState(repo);

      await tester.pumpWidget(
        MaterialApp(home: ExerciseEditorScreen(workoutState: workoutState)),
      );
      await tester.pumpAndSettle();

      expect(find.byType(OmniBackHeader), findsOneWidget);
      expect(find.text('New Exercise'), findsOneWidget);
    });

    testWidgets('shows Capabilities section', (WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(600, 1200));
      final repo = await _freshRepo();
      final workoutState = WorkoutState(repo);

      await tester.pumpWidget(
        MaterialApp(home: ExerciseEditorScreen(workoutState: workoutState)),
      );
      await tester.pumpAndSettle();

      expect(find.text('CAPABILITIES'), findsOneWidget);
    });

    testWidgets('shows Save button', (WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(600, 1200));
      final repo = await _freshRepo();
      final workoutState = WorkoutState(repo);

      await tester.pumpWidget(
        MaterialApp(home: ExerciseEditorScreen(workoutState: workoutState)),
      );
      await tester.pumpAndSettle();

      expect(find.text('Save'), findsOneWidget);
    });

    testWidgets('extends body behind bottom CTA to avoid footer banding', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(600, 1200));
      final repo = await _freshRepo();
      final workoutState = WorkoutState(repo);

      await tester.pumpWidget(
        MaterialApp(home: ExerciseEditorScreen(workoutState: workoutState)),
      );
      await tester.pumpAndSettle();

      final scaffold = tester.widget<Scaffold>(find.byType(Scaffold).first);
      expect(scaffold.extendBody, isTrue);
      expect(scaffold.bottomNavigationBar, isA<OmniBottomCTA>());
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // ExerciseDetailScreen
  // ══════════════════════════════════════════════════════════════════════════

  group('ExerciseDetailScreen', () {
    testWidgets('renders workout session for a valid effort', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(400, 1000));
      final repo = await _freshRepo();
      final workoutState = WorkoutState(repo);
      await workoutState.createNewSession();
      final exercises = await repo.getExercises();
      final effortId = await workoutState.addExerciseToSession(
        exercises.first,
        chosenMetric: 'reps',
      );
      final routineState = RoutineState(repo);
      final sessionSummaryService = SessionSummaryService(repo);

      await tester.pumpWidget(
        MaterialApp(
          home: ExerciseDetailScreen(
            workoutState: workoutState,
            routineState: routineState,
            sessionSummaryService: sessionSummaryService,
            effortId: effortId,
            settingsState: SettingsState(repo, fakePreferencesService()),
            timerAlertService: FakeTimerAlertService(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Should render without crash
      expect(find.byType(ExerciseDetailScreen), findsOneWidget);
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // ExercisePickerScreen
  // ══════════════════════════════════════════════════════════════════════════

  group('ExercisePickerScreen', () {
    testWidgets('shows Select Exercise title', (WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1200));
      final repo = await _freshRepo();
      final workoutState = WorkoutState(repo);

      await tester.pumpWidget(
        MaterialApp(home: ExercisePickerScreen(workoutState: workoutState)),
      );
      await tester.pumpAndSettle();

      expect(find.text('Select Exercise'), findsOneWidget);
    });

    testWidgets('header uses OmniBackHeader', (WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1200));
      final repo = await _freshRepo();
      final workoutState = WorkoutState(repo);

      await tester.pumpWidget(
        MaterialApp(home: ExercisePickerScreen(workoutState: workoutState)),
      );
      await tester.pumpAndSettle();

      expect(find.byType(OmniBackHeader), findsOneWidget);
      expect(find.byIcon(Icons.arrow_back), findsOneWidget);
    });

    testWidgets('shows search field', (WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1200));
      final repo = await _freshRepo();
      final workoutState = WorkoutState(repo);

      await tester.pumpWidget(
        MaterialApp(home: ExercisePickerScreen(workoutState: workoutState)),
      );
      await tester.pumpAndSettle();

      expect(find.text('Search exercises...'), findsOneWidget);
    });

    testWidgets('S-4101: no New Exercise button; search field comes first', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(800, 1200));
      final repo = await _freshRepo();
      final workoutState = WorkoutState(repo);

      await tester.pumpWidget(
        MaterialApp(home: ExercisePickerScreen(workoutState: workoutState)),
      );
      await tester.pumpAndSettle();

      // The search field is the first child of the body column: the
      // full-width `New Exercise` button and its 16 dp gap are gone, and
      // creating an exercise now lives on the library header (S-4102).
      final searchField = find.byType(TextField).first;
      final searchWidget = tester.widget<TextField>(searchField);
      final bodyColumn = find
          .ancestor(of: searchField, matching: find.byType(Column))
          .evaluate()
          .map((element) => element.widget)
          .whereType<Column>()
          .firstWhere(
            (column) => column.children.contains(searchWidget),
            orElse: () => throw StateError(
              'No Column directly holds the picker search field',
            ),
          );
      expect(bodyColumn.children.first, same(searchWidget));

      // …and it sits just under the header rather than below the removed
      // button and its 16 dp gap.
      final searchTop = tester.getTopLeft(searchField).dy;
      final headerBottom = tester.getBottomLeft(find.byType(OmniBackHeader)).dy;
      expect(
        searchTop - headerBottom,
        lessThanOrEqualTo(24.0),
        reason:
            'search field top $searchTop must sit within 24 px of the header '
            'bottom $headerBottom',
      );

      expect(find.text('New Exercise'), findsNothing);
      expect(find.byIcon(Icons.add), findsNothing);
    });

    testWidgets(
      'uses subdued styling for recommended label and metadata chips',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(800, 1200));
        final repo = await _freshRepo();
        final workoutState = WorkoutState(repo);

        await tester.pumpWidget(
          MaterialApp(
            home: ExercisePickerScreen(
              workoutState: workoutState,
              sessionModality: Modality.sports,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Recommended'), findsOneWidget);

        final recommendedText = tester.widget<Text>(find.text('Recommended'));
        expect(recommendedText.style?.color, OmniTheme.colors.textSecondary);

        final firstChip = tester.widget<Chip>(find.byType(Chip).first);
        expect(firstChip.backgroundColor, Colors.transparent);
        expect(
          firstChip.side?.color,
          OmniTheme.colorsForTheme(OmniTheme.activeTheme).surfaceBorder,
        );
      },
    );

    testWidgets('sports modality recommends boxing exercises', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(800, 1200));
      final repo = await _freshRepo();
      final workoutState = WorkoutState(repo);

      await tester.pumpWidget(
        MaterialApp(
          home: ExercisePickerScreen(
            workoutState: workoutState,
            sessionModality: Modality.sports,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Recommended'), findsOneWidget);
      // Scroll down to ensure lazy-built list items are rendered
      await tester.dragUntilVisible(
        find.text('Heavy Bag Rounds'),
        find.byType(ListView).first,
        const Offset(0, -200),
      );
      expect(find.text('Heavy Bag Rounds'), findsOneWidget);
    });

    testWidgets('shows exercises from repo', (WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1200));
      final repo = await _freshRepo();
      final workoutState = WorkoutState(repo);

      await tester.pumpWidget(
        MaterialApp(home: ExercisePickerScreen(workoutState: workoutState)),
      );
      await tester.pumpAndSettle();

      // The count label "N exercise(s) found" should be visible
      expect(find.textContaining('found'), findsOneWidget);
    });

    testWidgets('filters exercises by search text', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(800, 1200));
      final repo = await _freshRepo();
      final workoutState = WorkoutState(repo);
      // no need to track firstName — just verify "No exercises found" appears
      await tester.pumpWidget(
        MaterialApp(home: ExercisePickerScreen(workoutState: workoutState)),
      );
      await tester.pump(); // single frame — before exercises load

      // Enter search text before exercises render to avoid exercise-tile overflow
      await tester.enterText(find.byType(TextField).first, 'zzzznotanexercise');
      // Advance past 300ms debounce and let load complete with the search filter
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      expect(find.text('No exercises found'), findsOneWidget);
    });

    testWidgets('empty results render the shared OmniEmptyState (S-2802)', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(800, 1200));
      final repo = await _freshRepo();
      final workoutState = WorkoutState(repo);

      await tester.pumpWidget(
        MaterialApp(home: ExercisePickerScreen(workoutState: workoutState)),
      );
      await tester.pump();

      await tester.enterText(find.byType(TextField).first, 'zzzznotanexercise');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      expect(find.byType(OmniEmptyState), findsOneWidget);
      expect(
        find.widgetWithText(OmniEmptyState, 'No exercises found'),
        findsOneWidget,
      );
      expect(
        find.widgetWithText(OmniEmptyState, 'Try adjusting your filters'),
        findsOneWidget,
      );
    });

    testWidgets(
      'S-4108: empty results offer New Exercise; a populated list does not',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(800, 1200));
        final repo = await _freshRepo();
        final workoutState = WorkoutState(repo);

        await tester.pumpWidget(
          MaterialApp(home: ExercisePickerScreen(workoutState: workoutState)),
        );
        await tester.pumpAndSettle();

        // With the seeded catalog listed there is no empty state, so the
        // create button is absent (S-4101 stays green).
        expect(
          find.byKey(const Key('exercise_picker_new_button')),
          findsNothing,
        );

        await tester.enterText(
          find.byType(TextField).first,
          'zzzznotanexercise',
        );
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pumpAndSettle();

        expect(find.text('No exercises found'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(OmniEmptyState),
            matching: find.byKey(const Key('exercise_picker_new_button')),
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'S-4109: the button opens the editor with the session modality',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(800, 1200));
        final repo = await _freshRepo();
        final workoutState = WorkoutState(repo);

        await tester.pumpWidget(
          MaterialApp(
            home: ExercisePickerScreen(
              workoutState: workoutState,
              sessionModality: Modality.sports,
            ),
          ),
        );
        await tester.pump();

        await tester.enterText(
          find.byType(TextField).first,
          'zzzznotanexercise',
        );
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('exercise_picker_new_button')));
        await tester.pumpAndSettle();

        expect(find.byType(ExerciseEditorScreen), findsOneWidget);
        expect(
          tester
              .widget<ExerciseEditorScreen>(find.byType(ExerciseEditorScreen))
              .contextModality,
          Modality.sports,
        );
      },
    );

    testWidgets(
      'S-4110: a saved exercise lands in the picker search field and list',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(800, 1200));
        final repo = await _freshRepo();
        final workoutState = WorkoutState(repo);

        await tester.pumpWidget(
          MaterialApp(
            home: ExercisePickerScreen(
              workoutState: workoutState,
              sessionModality: Modality.sports,
            ),
          ),
        );
        await tester.pump();

        await tester.enterText(
          find.byType(TextField).first,
          'zzzznotanexercise',
        );
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('exercise_picker_new_button')));
        await tester.pumpAndSettle();

        // Sports is prefilled from the session: one of its required
        // capabilities plus a name make the form valid.
        await tester.tap(find.widgetWithText(FilterChip, 'Time'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextField, 'Exercise name'),
          'Zercher Squat 4110',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Save'));
        await tester.pumpAndSettle();

        expect(find.byType(ExerciseEditorScreen), findsNothing);
        expect(
          tester
              .widget<TextField>(find.byType(TextField).first)
              .controller!
              .text,
          'Zercher Squat 4110',
        );

        // The controller write debounces into a fresh search (300 ms).
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pumpAndSettle();

        expect(
          find.descendant(
            of: find.byType(ListView),
            matching: find.text('Zercher Squat 4110'),
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets('does not overflow when keyboard is open with empty results', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      final repo = await _freshRepo();
      final workoutState = WorkoutState(repo);

      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(viewInsets: EdgeInsets.only(bottom: 320)),
          child: MaterialApp(
            home: ExercisePickerScreen(workoutState: workoutState),
          ),
        ),
      );
      await tester.pump();

      await tester.enterText(find.byType(TextField).first, 'zzzznotanexercise');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      expect(find.text('No exercises found'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'dropdown value text uses a smaller, explicit type role',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(800, 1200));
        final repo = await _freshRepo();
        final workoutState = WorkoutState(repo);

        await tester.pumpWidget(
          MaterialApp(home: ExercisePickerScreen(workoutState: workoutState)),
        );
        await tester.pumpAndSettle();

        // Dropdown 'All' Text has an explicitly small style (bodySmall)
        final allTextWidgets = tester
            .widgetList<Text>(find.text('All'))
            .toList();
        expect(
          allTextWidgets,
          isNotEmpty,
          reason: 'Discipline/Muscle dropdowns should show selected value',
        );
        for (final w in allTextWidgets) {
          expect(
            w.style?.fontSize,
            isNotNull,
            reason: 'Dropdown value text must have an explicit muted style',
          );
          // Pinned to the bodySmall type role, not merely "smaller than 14":
          // the picker builds these texts with
          // `theme.textTheme.bodySmall?.copyWith(...)`.
          final theme = Theme.of(tester.element(find.text('All').first));
          expect(
            w.style!.fontSize,
            theme.textTheme.bodySmall!.fontSize,
            reason: 'Dropdown value text must use the bodySmall type role',
          );
        }
      },
    );

    testWidgets('no ranking sections shown when sessionModality is null', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(800, 1200));
      final repo = await _freshRepo();
      final workoutState = WorkoutState(repo);

      await tester.pumpWidget(
        MaterialApp(home: ExercisePickerScreen(workoutState: workoutState)),
      );
      await tester.pumpAndSettle();

      expect(find.text('Recommended'), findsNothing);
      expect(find.text('Other'), findsNothing);
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // MetricChooserDialog
  // ══════════════════════════════════════════════════════════════════════════

  group('MetricChooserDialog', () {
    testWidgets('shows How to track title with capable exercise', (
      WidgetTester tester,
    ) async {
      final repo = await _freshRepo();
      final exercises = await repo.getExercises();
      // Pick an exercise that has at least one capability
      final exercise = exercises.firstWhere(
        (e) => e.capabilities.isNotEmpty,
        orElse: () => exercises.first,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: MetricChooserDialog(exercise: exercise)),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('How to track?'), findsOneWidget);
    });

    testWidgets('shows Cancel button', (WidgetTester tester) async {
      final repo = await _freshRepo();
      final exercises = await repo.getExercises();
      final exercise = exercises.first;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: MetricChooserDialog(exercise: exercise)),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Cancel'), findsOneWidget);
    });

    testWidgets('shows No Capabilities dialog for exercise with no caps', (
      WidgetTester tester,
    ) async {
      final exercise = Exercise(
        id: 'ex-nocaps',
        name: 'Unknown Exercise',
        createdAtMs: 0,
        updatedAtMs: 0,
        capabilities: const [],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: MetricChooserDialog(exercise: exercise)),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('No Capabilities'), findsOneWidget);
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // ModalityPickerDialog
  // ══════════════════════════════════════════════════════════════════════════

  group('ModalityPickerDialog', () {
    testWidgets('shows Select Exercise Modality title', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: ModalityPickerDialog())),
      );
      await tester.pumpAndSettle();

      expect(find.text('Select Exercise Modality'), findsOneWidget);
    });

    testWidgets('shows all modality options', (WidgetTester tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: ModalityPickerDialog())),
      );
      await tester.pumpAndSettle();

      expect(find.text('Cardio'), findsOneWidget);
      expect(find.text('Resistance'), findsOneWidget);
      expect(find.text('Sports'), findsOneWidget);
      expect(find.text('Isometric'), findsOneWidget);
      expect(find.text('Martial Arts'), findsNothing);
    });

    testWidgets('shows Cancel button', (WidgetTester tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: ModalityPickerDialog())),
      );
      await tester.pumpAndSettle();

      expect(find.text('Cancel'), findsOneWidget);
    });

    testWidgets('pre-selects initialModality when provided', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: ModalityPickerDialog(initialModality: 'cardio')),
        ),
      );
      await tester.pumpAndSettle();

      // Cardio option must still be visible when pre-selected
      expect(find.text('Cardio'), findsOneWidget);
    });
  });
}
