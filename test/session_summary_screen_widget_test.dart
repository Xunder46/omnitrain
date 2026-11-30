import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/core/services/session_summary_service.dart';
import 'package:omnitrain/data/models/models.dart';
import 'package:omnitrain/data/repositories/mock_workout_repository.dart';
import 'package:omnitrain/features/session/session_summary_screen.dart';
import 'package:omnitrain/state/routine/routine_state.dart';
import 'package:omnitrain/state/settings/settings_state.dart';
import 'package:omnitrain/state/workout/workout_state.dart';
import 'package:omnitrain/widgets/layout/omni_back_header.dart';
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
  // SessionSummaryScreen
  // ══════════════════════════════════════════════════════════════════════════

  group('SessionSummaryScreen', () {
    Future<WorkoutState> workoutStateWithActiveSession(
      MockWorkoutRepository repo,
    ) async {
      final workoutState = WorkoutState(repo);
      await workoutState.createNewSession();
      return workoutState;
    }

    Future<void> pumpSessionSummaryScreen(
      WidgetTester tester, {
      required MockWorkoutRepository repo,
      required WorkoutState workoutState,
    }) async {
      final routineState = RoutineState(repo);
      final sessionSummaryService = SessionSummaryService(repo);

      await tester.pumpWidget(
        MaterialApp(
          home: SessionSummaryScreen(
            workoutState: workoutState,
            routineState: routineState,
            sessionSummaryService: sessionSummaryService,
            settingsState: SettingsState(repo, fakePreferencesService()),
            timerAlertService: FakeTimerAlertService(),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('shows feeling modal on mount with five numbered tiles', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(600, 1200));
      final repo = await _freshRepo();
      final workoutState = await workoutStateWithActiveSession(repo);

      await pumpSessionSummaryScreen(
        tester,
        repo: repo,
        workoutState: workoutState,
      );

      expect(find.text('How hard was this session?'), findsOneWidget);

      final sheetFinder = find.byType(BottomSheet);
      expect(sheetFinder, findsOneWidget);

      for (int i = 1; i <= 5; i++) {
        expect(
          find.descendant(of: sheetFinder, matching: find.text(i.toString())),
          findsOneWidget,
        );
      }
    });

    testWidgets(
      'feeling modal is non-dismissible and blocks summary controls',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(600, 1200));
        final repo = await _freshRepo();
        final workoutState = await workoutStateWithActiveSession(repo);

        await pumpSessionSummaryScreen(
          tester,
          repo: repo,
          workoutState: workoutState,
        );

        expect(find.text('How hard was this session?'), findsOneWidget);
        expect(tester.testTextInput.isVisible, isFalse);

        await tester.tapAt(const Offset(24, 24));
        await tester.pumpAndSettle();
        expect(find.text('How hard was this session?'), findsOneWidget);

        await tester.tap(find.text('Done'), warnIfMissed: false);
        await tester.pumpAndSettle();
        expect(find.text('How hard was this session?'), findsOneWidget);
        expect(find.byType(SessionSummaryScreen), findsOneWidget);

        await tester.tapAt(tester.getCenter(find.byType(TextField)));
        await tester.pump();
        expect(tester.testTextInput.isVisible, isFalse);
        expect(find.text('How hard was this session?'), findsOneWidget);
      },
    );

    testWidgets('selecting tile 3 dismisses the feeling modal and persists', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(600, 1200));
      final repo = await _freshRepo();
      final workoutState = await workoutStateWithActiveSession(repo);

      await pumpSessionSummaryScreen(
        tester,
        repo: repo,
        workoutState: workoutState,
      );

      final sheetFinder = find.byType(BottomSheet);
      await tester.tap(
        find.descendant(of: sheetFinder, matching: find.text('3')),
      );
      await tester.pumpAndSettle();

      expect(find.text('How hard was this session?'), findsNothing);
      expect(find.byType(OmniBackHeader), findsOneWidget);
      expect(workoutState.currentSession!.sessionFeeling, 3);
    });

    testWidgets(
      'does not show feeling modal when session feeling already exists',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(600, 1200));
        final repo = await _freshRepo();
        final workoutState = await workoutStateWithActiveSession(repo);
        final sessionId = workoutState.currentSession!.id;
        await workoutState.updateSessionFeeling(sessionId, 4);

        await pumpSessionSummaryScreen(
          tester,
          repo: repo,
          workoutState: workoutState,
        );

        expect(find.text('How hard was this session?'), findsNothing);
        expect(find.text('Done'), findsOneWidget);
        expect(find.byType(TextField), findsOneWidget);

        await tester.tap(find.byType(TextField));
        await tester.pump();
        expect(tester.testTextInput.isVisible, isTrue);
      },
    );

    testWidgets('feeling modal subtitle includes resistance modality name', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(600, 1200));
      final repo = await _freshRepo();
      final workoutState = WorkoutState(repo);
      await workoutState.createNewSession(modality: 'resistance_lifting');

      await pumpSessionSummaryScreen(
        tester,
        repo: repo,
        workoutState: workoutState,
      );

      final sheetFinder = find.byType(BottomSheet);
      expect(
        find.descendant(
          of: sheetFinder,
          matching: find.text('Resistance / Lifting · Today'),
        ),
        findsOneWidget,
      );
    });

    testWidgets(
      'feeling modal renders Free Training subtitle for null modality',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(600, 1200));
        final repo = await _freshRepo();
        final workoutState = await workoutStateWithActiveSession(repo);

        await pumpSessionSummaryScreen(
          tester,
          repo: repo,
          workoutState: workoutState,
        );

        final sheetFinder = find.byType(BottomSheet);
        expect(
          find.descendant(
            of: sheetFinder,
            matching: find.text('Free Training · Today'),
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets('shows Done button', (WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(600, 1200));
      final repo = await _freshRepo();
      final workoutState = await workoutStateWithActiveSession(repo);
      final routineState = RoutineState(repo);
      final sessionSummaryService = SessionSummaryService(repo);

      await tester.pumpWidget(
        MaterialApp(
          home: SessionSummaryScreen(
            workoutState: workoutState,
            routineState: routineState,
            sessionSummaryService: sessionSummaryService,
            settingsState: SettingsState(repo, fakePreferencesService()),
            timerAlertService: FakeTimerAlertService(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Done'), findsOneWidget);
    });

    testWidgets('has overflow menu with session actions', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(600, 1200));
      final repo = await _freshRepo();
      final workoutState = await workoutStateWithActiveSession(repo);
      final routineState = RoutineState(repo);
      final sessionSummaryService = SessionSummaryService(repo);

      await tester.pumpWidget(
        MaterialApp(
          home: SessionSummaryScreen(
            workoutState: workoutState,
            routineState: routineState,
            sessionSummaryService: sessionSummaryService,
            settingsState: SettingsState(repo, fakePreferencesService()),
            timerAlertService: FakeTimerAlertService(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // The SliverAppBar has a popup menu button for session actions
      expect(find.byType(PopupMenuButton<String>), findsOneWidget);
    });

    testWidgets('shows strength group card when session has set effort', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(600, 1200));
      final repo = await _freshRepo();
      final workoutState = await workoutStateWithActiveSession(repo);
      final exercises = await repo.getExercises();
      await workoutState.addExerciseToSession(
        exercises.first,
        chosenMetric: 'reps',
      );
      final routineState = RoutineState(repo);
      final sessionSummaryService = SessionSummaryService(repo);

      await tester.pumpWidget(
        MaterialApp(
          home: SessionSummaryScreen(
            workoutState: workoutState,
            routineState: routineState,
            sessionSummaryService: sessionSummaryService,
            settingsState: SettingsState(repo, fakePreferencesService()),
            timerAlertService: FakeTimerAlertService(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Strength'), findsOneWidget);
      expect(find.text('SETS'), findsOneWidget);
    });

    testWidgets('shows the rounds group card when at least one round is finished', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(600, 1200));
      final repo = await _freshRepo();
      final workoutState = await workoutStateWithActiveSession(repo);
      final exercises = await repo.getExercises();
      final roundExercise = exercises.firstWhere(
        (e) => e.capabilities.contains('rounds'),
        orElse: () => exercises.first,
      );

      final effortId = await workoutState.addExerciseToSession(
        roundExercise,
        effortKindOverride: 'round',
      );
      await workoutState.startRound(effortId, 0);
      await workoutState.endRoundEarly(effortId, 0);

      final routineState = RoutineState(repo);
      final sessionSummaryService = SessionSummaryService(repo);

      await tester.pumpWidget(
        MaterialApp(
          home: SessionSummaryScreen(
            workoutState: workoutState,
            routineState: routineState,
            sessionSummaryService: sessionSummaryService,
            settingsState: SettingsState(repo, fakePreferencesService()),
            timerAlertService: FakeTimerAlertService(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // A free session titles the rounds card Rounds (plan 259).
      expect(find.text('Rounds'), findsOneWidget);
    });

    testWidgets('hides Sports group card when rounds are never started', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(600, 1200));
      final repo = await _freshRepo();
      final workoutState = await workoutStateWithActiveSession(repo);
      final exercises = await repo.getExercises();
      final roundExercise = exercises.firstWhere(
        (e) => e.capabilities.contains('rounds'),
        orElse: () => exercises.first,
      );

      await workoutState.addExerciseToSession(
        roundExercise,
        effortKindOverride: 'round',
      );

      final routineState = RoutineState(repo);
      final sessionSummaryService = SessionSummaryService(repo);

      await tester.pumpWidget(
        MaterialApp(
          home: SessionSummaryScreen(
            workoutState: workoutState,
            routineState: routineState,
            sessionSummaryService: sessionSummaryService,
            settingsState: SettingsState(repo, fakePreferencesService()),
            timerAlertService: FakeTimerAlertService(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Sports'), findsNothing);
    });

    testWidgets('rolling session does not show Duration or Rest Time stats', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(600, 1200));
      final repo = await _freshRepo();
      final workoutState = WorkoutState(repo);
      await workoutState.createNewSession(isRolling: true);
      final exercises = await repo.getExercises();
      await workoutState.addExerciseToSession(exercises.first);
      final routineState = RoutineState(repo);
      final sessionSummaryService = SessionSummaryService(repo);

      await tester.pumpWidget(
        MaterialApp(
          home: SessionSummaryScreen(
            workoutState: workoutState,
            routineState: routineState,
            sessionSummaryService: sessionSummaryService,
            settingsState: SettingsState(repo, fakePreferencesService()),
            timerAlertService: FakeTimerAlertService(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('DURATION'), findsNothing);
      expect(find.text('REST TIME'), findsNothing);
      // Plan 245: the added exercise (one entry) is listed in the new
      // EXERCISES card.
      expect(find.text('EXERCISES'), findsOneWidget);
    });

    testWidgets('non-rolling session stats include Duration', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(600, 1200));
      final repo = await _freshRepo();
      final workoutState = WorkoutState(repo);
      await workoutState.createNewSession(isRolling: false);
      final exercises = await repo.getExercises();
      await workoutState.addExerciseToSession(exercises.first);
      final routineState = RoutineState(repo);
      final sessionSummaryService = SessionSummaryService(repo);

      await tester.pumpWidget(
        MaterialApp(
          home: SessionSummaryScreen(
            workoutState: workoutState,
            routineState: routineState,
            sessionSummaryService: sessionSummaryService,
            settingsState: SettingsState(repo, fakePreferencesService()),
            timerAlertService: FakeTimerAlertService(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('DURATION'), findsOneWidget);
    });

    testWidgets('standard session still shows Duration and Rest Time stats', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(600, 1200));
      final repo = await _freshRepo();
      final workoutState = WorkoutState(repo);
      await workoutState.createNewSession(isRolling: false);
      final exercises = await repo.getExercises();
      await workoutState.addExerciseToSession(exercises.first);
      final routineState = RoutineState(repo);
      final sessionSummaryService = SessionSummaryService(repo);

      await tester.pumpWidget(
        MaterialApp(
          home: SessionSummaryScreen(
            workoutState: workoutState,
            routineState: routineState,
            sessionSummaryService: sessionSummaryService,
            settingsState: SettingsState(repo, fakePreferencesService()),
            timerAlertService: FakeTimerAlertService(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('DURATION'), findsOneWidget);
      expect(find.text('REST TIME'), findsOneWidget);
    });

    testWidgets(
      'rolling session still shows group card and note, with no Open Calendar button',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(600, 1200));
        final repo = await _freshRepo();
        final workoutState = WorkoutState(repo);
        await workoutState.createNewSession(isRolling: true);
        final session = workoutState.currentSession!;
        await workoutState.updateSessionFeeling(session.id, 3);
        final exercises = await repo.getExercises();
        await workoutState.addExerciseToSession(
          exercises.first,
          chosenMetric: 'reps',
        );
        final routineState = RoutineState(repo);
        final sessionSummaryService = SessionSummaryService(repo);

        await tester.pumpWidget(
          MaterialApp(
            home: SessionSummaryScreen(
              workoutState: workoutState,
              routineState: routineState,
              sessionSummaryService: sessionSummaryService,
              settingsState: SettingsState(repo, fakePreferencesService()),
              timerAlertService: FakeTimerAlertService(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('DURATION'), findsNothing);
        expect(find.text('REST TIME'), findsNothing);
        expect(find.text('Strength'), findsOneWidget);
        // Phase 2.1: the note title moved to an OmniCardHeader above
        // the card; it is rendered in the canonical D-1 typography
        // (uppercase, letter-spacing 2.0).
        expect(find.text('SESSION NOTE'), findsOneWidget);
        expect(find.text('Open Calendar'), findsNothing);
      },
    );

    testWidgets(
      'rolling summary does not render block headers',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(600, 1200));
        final repo = await _freshRepo();
        final workoutState = WorkoutState(repo);
        await workoutState.createNewSession(isRolling: true);

        final blockId = await workoutState.addSessionBlock();
        final block = workoutState.getSessionBlocks().firstWhere(
          (b) => b.id == blockId,
        );
        await workoutState.updateSessionBlock(
          SessionBlock(
            id: block.id,
            sessionId: block.sessionId,
            name: 'Main Work',
            orderIndex: block.orderIndex,
            createdAtMs: block.createdAtMs,
            updatedAtMs: DateTime.now().millisecondsSinceEpoch,
          ),
        );

        final exercises = await repo.getExercises();
        final effortId = await workoutState.addExerciseToSession(
          exercises.first,
        );
        await workoutState.assignEffortToBlock(effortId, blockId);

        final routineState = RoutineState(repo);
        final sessionSummaryService = SessionSummaryService(repo);

        await tester.pumpWidget(
          MaterialApp(
            home: SessionSummaryScreen(
              workoutState: workoutState,
              routineState: routineState,
              sessionSummaryService: sessionSummaryService,
              settingsState: SettingsState(repo, fakePreferencesService()),
              timerAlertService: FakeTimerAlertService(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Main Work'), findsNothing);
        // Plan 245: the exercise itself is listed in the EXERCISES card;
        // only the block header stays hidden.
        expect(find.text(exercises.first.name), findsOneWidget);
      },
    );

    testWidgets('rolling summary does not render Other fallback section', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(600, 1200));
      final repo = await _freshRepo();
      final workoutState = WorkoutState(repo);
      await workoutState.createNewSession(isRolling: true);

      final exercises = await repo.getExercises();
      await workoutState.addExerciseToSession(exercises.first);

      final routineState = RoutineState(repo);
      final sessionSummaryService = SessionSummaryService(repo);

      await tester.pumpWidget(
        MaterialApp(
          home: SessionSummaryScreen(
            workoutState: workoutState,
            routineState: routineState,
            sessionSummaryService: sessionSummaryService,
            settingsState: SettingsState(repo, fakePreferencesService()),
            timerAlertService: FakeTimerAlertService(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Other'), findsNothing);
      // Plan 245: the exercise is listed in the EXERCISES card; only the
      // Other fallback section stays hidden.
      expect(find.text(exercises.first.name), findsOneWidget);
    });

    testWidgets('top stats show only Duration and Rest Time', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(600, 1200));
      final repo = await _freshRepo();
      final workoutState = await workoutStateWithActiveSession(repo);
      final session = workoutState.currentSession!;
      final now = DateTime.now().millisecondsSinceEpoch;
      final updatedSession = TrainingSession(
        id: session.id,
        ownerUserId: session.ownerUserId,
        routineTemplateId: session.routineTemplateId,
        startedAtMs: now - 180000,
        endedAtMs: now,
        title: session.title,
        note: session.note,
        locationText: session.locationText,
        modality: session.modality,
        intent: session.intent,
        perceivedSessionRpe: session.perceivedSessionRpe,
        sessionFeeling: session.sessionFeeling,
        qualityRating: session.qualityRating,
        isRolling: session.isRolling,
        createdAtMs: session.createdAtMs,
        updatedAtMs: now,
      );
      await repo.updateSession(updatedSession);
      await workoutState.loadHistoricalSession(updatedSession.id);
      await workoutState.updateSessionFeeling(updatedSession.id, 3);

      final exercises = await repo.getExercises();
      final effortId = await workoutState.addExerciseToSession(
        exercises.first,
        chosenMetric: 'reps',
      );

      await repo.createEntryRest(
        EntryRest(
          id: 'rest-closed',
          effortId: effortId,
          entryIndex: 0,
          restStartMs: now - 90000,
          restEndMs: now,
          createdAtMs: now,
          updatedAtMs: now,
        ),
      );

      final routineState = RoutineState(repo);
      final sessionSummaryService = SessionSummaryService(repo);

      await tester.pumpWidget(
        MaterialApp(
          home: SessionSummaryScreen(
            workoutState: workoutState,
            routineState: routineState,
            sessionSummaryService: sessionSummaryService,
            settingsState: SettingsState(repo, fakePreferencesService()),
            timerAlertService: FakeTimerAlertService(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('DURATION'), findsOneWidget);
      expect(find.text('REST TIME'), findsOneWidget);
      // Plan 245: the added exercise (one reps entry) is listed in the new
      // EXERCISES card.
      expect(find.text('EXERCISES'), findsOneWidget);
      expect(find.textContaining('1m 30s'), findsOneWidget);
    });

    testWidgets('top stats render Rest Time as 0s when no rests are closed', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(600, 1200));
      final repo = await _freshRepo();
      final workoutState = await workoutStateWithActiveSession(repo);
      final session = workoutState.currentSession!;
      await workoutState.updateSessionFeeling(session.id, 3);

      final exercises = await repo.getExercises();
      await workoutState.addExerciseToSession(
        exercises.first,
        chosenMetric: 'reps',
      );

      final routineState = RoutineState(repo);
      final sessionSummaryService = SessionSummaryService(repo);

      await tester.pumpWidget(
        MaterialApp(
          home: SessionSummaryScreen(
            workoutState: workoutState,
            routineState: routineState,
            sessionSummaryService: sessionSummaryService,
            settingsState: SettingsState(repo, fakePreferencesService()),
            timerAlertService: FakeTimerAlertService(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('REST TIME'), findsOneWidget);
      expect(find.text('0s'), findsWidgets);
    });

    testWidgets('removes session RPE from summary', (WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(600, 1200));
      final repo = await _freshRepo();
      final workoutState = await workoutStateWithActiveSession(repo);
      final session = workoutState.currentSession!;
      await workoutState.updateSessionFeeling(session.id, 4);

      final exercises = await repo.getExercises();
      await workoutState.addExerciseToSession(
        exercises.first,
        chosenMetric: 'reps',
      );

      final routineState = RoutineState(repo);
      final sessionSummaryService = SessionSummaryService(repo);

      await tester.pumpWidget(
        MaterialApp(
          home: SessionSummaryScreen(
            workoutState: workoutState,
            routineState: routineState,
            sessionSummaryService: sessionSummaryService,
            settingsState: SettingsState(repo, fakePreferencesService()),
            timerAlertService: FakeTimerAlertService(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Session RPE'), findsNothing);
      expect(find.text('PRs achieved'), findsNothing);
      // Plan 245: the exercise is listed in the EXERCISES card; only the
      // session-level RPE rows stay hidden.
      expect(find.text(exercises.first.name), findsOneWidget);
    });

    testWidgets('session note is shown and there is no Open Calendar button', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(600, 1200));
      final repo = await _freshRepo();
      final workoutState = await workoutStateWithActiveSession(repo);
      final session = workoutState.currentSession!;
      await workoutState.updateSessionFeeling(session.id, 5);
      final routineState = RoutineState(repo);
      final sessionSummaryService = SessionSummaryService(repo);

      await tester.pumpWidget(
        MaterialApp(
          home: SessionSummaryScreen(
            workoutState: workoutState,
            routineState: routineState,
            sessionSummaryService: sessionSummaryService,
            settingsState: SettingsState(repo, fakePreferencesService()),
            timerAlertService: FakeTimerAlertService(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('SESSION NOTE'), findsOneWidget);
      expect(find.text('Open Calendar'), findsNothing);
    });
  });
}
