import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/data/models/models.dart';
import 'package:omnitrain/data/repositories/mock_workout_repository.dart';
import 'package:omnitrain/features/stats/records_and_trends_screen.dart';
import 'package:omnitrain/features/stats/stats_screen.dart';
import 'package:omnitrain/state/settings/settings_state.dart';
import 'package:omnitrain/state/workout/workout_state.dart';
import 'package:omnitrain/widgets/layout/omni_back_header.dart';
import 'package:omnitrain/widgets/layout/omni_surface.dart';
import 'helpers/fake_preferences_service.dart';
import 'helpers/repository_harness.dart';

// ── Helpers ──────────────────────────────────────────────────────────────

Future<MockWorkoutRepository> _freshRepo() async {
  final repo = MockWorkoutRepository();
  await repo.initialize();
  return repo;
}

void main() {
  // ══════════════════════════════════════════════════════════════════════════
  // StatsScreen
  // ══════════════════════════════════════════════════════════════════════════

  // Shared by the StatsScreen and Records & Trends groups below.
  Future<void> seedCompletedSession(
    MockWorkoutRepository repo, {
    required String id,
    required DateTime start,
    required Duration duration,
    bool isRolling = false,
    String? modality,
  }) async {
    final startMs = start.millisecondsSinceEpoch;
    final endMs = start.add(duration).millisecondsSinceEpoch;

    await repo.createSession(
      TrainingSession(
        id: id,
        ownerUserId: 'user-1',
        modality: modality,
        startedAtMs: startMs,
        endedAtMs: endMs,
        isRolling: isRolling,
        createdAtMs: startMs,
        updatedAtMs: endMs,
      ),
    );
  }

  Future<void> pumpStatsScreen(
    WidgetTester tester,
    MockWorkoutRepository repo, {
    Future<void> Function(SettingsState settingsState)? configureSettings,
  }) async {
    final workoutState = WorkoutState(repo);
    final settingsState = SettingsState(repo, fakePreferencesService());
    await settingsState.initialize();
    if (configureSettings != null) {
      await configureSettings(settingsState);
    }

    await tester.pumpWidget(
      MaterialApp(
        home: StatsScreen(
          workoutState: workoutState,
          settingsState: settingsState,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> seedFeelingSession(
    MockWorkoutRepository repo, {
    required String id,
    required DateTime start,
    required Duration duration,
    int? feeling,
    String? modality,
  }) async {
    final startMs = start.millisecondsSinceEpoch;
    final endMs = start.add(duration).millisecondsSinceEpoch;
    await repo.createSession(
      TrainingSession(
        id: id,
        ownerUserId: 'user-1',
        modality: modality,
        startedAtMs: startMs,
        endedAtMs: endMs,
        sessionFeeling: feeling,
        createdAtMs: startMs,
        updatedAtMs: endMs,
      ),
    );
  }

  group('StatsScreen', () {
    testWidgets('shows Stats AppBar title', (WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 900));
      final repo = await _freshRepo();

      await pumpStatsScreen(tester, repo);

      expect(find.byType(OmniBackHeader), findsOneWidget);
      expect(find.text('Stats'), findsOneWidget);
    });

    testWidgets('zero state renders without crash or phantom data', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(400, 900));
      final repo = await _freshRepo();

      await pumpStatsScreen(tester, repo);

      expect(find.text('No sessions yet'), findsOneWidget);
      expect(
        find.text('Complete your first session to see stats here.'),
        findsOneWidget,
      );
      expect(find.text('ALL TIME'), findsNothing);
      expect(find.text('STRENGTH'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    // ── Effort rating on Stats (HOW DID IT FEEL removed) ──────────────────────────
    // The HOW DID IT FEEL trend card was removed when the post-session
    // survey was redefined as the session effort rating (Stats redesign
    // PR 1). The tests below guard that no effort/feeling scalar, pill or
    // section appears on the Stats screen.

    testWidgets('HOW DID IT FEEL section is removed (Phase 4)', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(400, 1200));
      final repo = await _freshRepo();
      final now = DateTime.now();
      await seedFeelingSession(
        repo,
        id: 'f-1',
        start: now.subtract(const Duration(days: 2)),
        duration: const Duration(minutes: 30),
        feeling: 3,
      );
      await seedFeelingSession(
        repo,
        id: 'f-2',
        start: now.subtract(const Duration(days: 1)),
        duration: const Duration(minutes: 30),
        feeling: 4,
      );

      await pumpStatsScreen(tester, repo);

      // HOW DID IT FEEL header must not appear (Phase 4 removal)
      expect(
        find.text('HOW DID IT FEEL'),
        findsNothing,
        reason: 'HOW DID IT FEEL section has been removed',
      );
    });

    testWidgets(
      'sessions without effort ratings — HOW DID IT FEEL section not rendered '
      '(Phase 4)',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(400, 1200));
        final repo = await _freshRepo();
        final now = DateTime.now();
        // Sessions exist, but none has a feeling logged.
        await seedFeelingSession(
          repo,
          id: 'no-feel-1',
          start: now.subtract(const Duration(days: 2)),
          duration: const Duration(minutes: 30),
        );
        await seedFeelingSession(
          repo,
          id: 'no-feel-2',
          start: now.subtract(const Duration(days: 1)),
          duration: const Duration(minutes: 30),
        );

        await pumpStatsScreen(tester, repo);

        // HOW DID IT FEEL header must not appear (Phase 4 removal)
        expect(
          find.text('HOW DID IT FEEL'),
          findsNothing,
          reason: 'HOW DID IT FEEL section has been removed in Phase 4',
        );
      },
    );

    testWidgets(
      'no-sessions global guard: HOW DID IT FEEL section is not rendered '
      'when the repository has zero sessions',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(400, 900));
        final repo = await _freshRepo();

        await pumpStatsScreen(tester, repo);

        // The global empty-state card renders; HOW DID IT FEEL (and any
        // other section header) is hidden.
        expect(find.text('No sessions yet'), findsOneWidget);
        expect(find.text('HOW DID IT FEEL'), findsNothing);
      },
    );

    testWidgets(
      'HOW DID IT FEEL section header is not rendered (Phase 4 removal)',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(400, 1400));
        final repo = await _freshRepo();
        final now = DateTime.now();
        await seedFeelingSession(
          repo,
          id: 'no-title-1',
          start: now.subtract(const Duration(days: 2)),
          duration: const Duration(minutes: 30),
          feeling: 4,
        );
        await seedFeelingSession(
          repo,
          id: 'no-title-2',
          start: now.subtract(const Duration(hours: 6)),
          duration: const Duration(minutes: 30),
          feeling: 5,
        );

        await pumpStatsScreen(tester, repo);

        // HOW DID IT FEEL section header must not exist (Phase 4 removal)
        expect(
          find.text('HOW DID IT FEEL'),
          findsNothing,
          reason: 'HOW DID IT FEEL section has been removed in Phase 4',
        );
      },
    );

    testWidgets('Stats renders no SegmentedButton', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(400, 1600));
      final repo = await _freshRepo();

      await pumpStatsScreen(tester, repo);

      // Every segmented toggle this screen rendered belonged to a legacy
      // section (Volume Trends, Consistency, the NUTRITION card); none
      // survives. `find.byType` compares exact runtime types, so match on the
      // widget kind too and catch any `SegmentedButton<T>` instantiation.
      expect(
        find.byWidgetPredicate((widget) => widget is SegmentedButton),
        findsNothing,
      );
      expect(find.byType(SegmentedButton<dynamic>), findsNothing);
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // Records & Trends — the ALL TIME figures moved here when the Stats screen
  // dropped its aggregate card (100 P3d).
  // ══════════════════════════════════════════════════════════════════════════

  group('Records & Trends', () {
    // The aggregate card only renders once the screen has an exercise
    // summary, so each fixture hangs one set effort off one session; the
    // totals themselves count completed sessions whatever they contain.
    Future<void> seedOneSetEffort(
      MockWorkoutRepository repo, {
      required String sessionId,
      required DateTime start,
    }) async {
      await seedExercise(
        repo,
        id: 'ex-$sessionId',
        name: 'Back Squat',
        capabilities: const ['load', 'reps'],
      );
      await repo.createSegment(
        SessionSegment(
          id: 'seg-$sessionId',
          sessionId: sessionId,
          orderIndex: 0,
          segmentType: 'workout',
          name: 'Main Workout',
          createdAtMs: start.millisecondsSinceEpoch,
          updatedAtMs: start.millisecondsSinceEpoch,
        ),
      );
      await seedSetEffort(
        repo,
        segmentId: 'seg-$sessionId',
        effortId: 'eff-$sessionId',
        exerciseId: 'ex-$sessionId',
        entryCount: 1,
        hasExtraWeight: false,
        weightFactor: 100,
        repsBase: 5,
      );
    }

    Future<void> pumpRecordsScreen(
      WidgetTester tester,
      MockWorkoutRepository repo,
    ) async {
      final workoutState = WorkoutState(repo);
      final settingsState = SettingsState(repo, fakePreferencesService());
      await settingsState.initialize();

      await tester.pumpWidget(
        MaterialApp(
          home: RecordsAndTrendsScreen(
            workoutState: workoutState,
            settingsState: settingsState,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('aggregate totals reflect seeded completed sessions', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(400, 1600));
      final repo = await _freshRepo();
      final now = DateTime.now();

      await seedCompletedSession(
        repo,
        id: 'sess-1',
        start: now.subtract(const Duration(days: 1, minutes: 30)),
        duration: const Duration(minutes: 30),
        modality: 'resistance_lifting',
      );
      await seedCompletedSession(
        repo,
        id: 'sess-2',
        start: now.subtract(const Duration(days: 3, minutes: 45)),
        duration: const Duration(minutes: 45),
        modality: 'sports',
      );
      await seedCompletedSession(
        repo,
        id: 'sess-3',
        start: now.subtract(const Duration(days: 8, hours: 1)),
        duration: const Duration(hours: 1),
        modality: 'cardio_endurance',
      );
      await seedOneSetEffort(repo, sessionId: 'sess-1', start: now);

      await pumpRecordsScreen(tester, repo);

      final aggregateCard = find.byType(OmniSurface).first;
      expect(
        find.descendant(of: aggregateCard, matching: find.text('SESSIONS')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: aggregateCard, matching: find.text('3')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: aggregateCard, matching: find.text('2h 15m')),
        findsOneWidget,
      );

      // The Stats screen no longer carries the card these figures moved off.
      await pumpStatsScreen(tester, repo);
      expect(find.text('ALL TIME'), findsNothing);
    });

    testWidgets('rolling sessions are excluded from duration aggregates', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(400, 1600));
      final repo = await _freshRepo();
      final now = DateTime.now();

      await seedCompletedSession(
        repo,
        id: 'rolling-session',
        start: now.subtract(const Duration(days: 2, hours: 2)),
        duration: const Duration(hours: 2),
        isRolling: true,
      );
      await seedCompletedSession(
        repo,
        id: 'standard-session',
        start: now.subtract(const Duration(days: 1, minutes: 45)),
        duration: const Duration(minutes: 45),
        isRolling: false,
      );
      await seedOneSetEffort(repo, sessionId: 'standard-session', start: now);

      await pumpRecordsScreen(tester, repo);

      final aggregateCard = find.byType(OmniSurface).first;
      expect(
        find.descendant(of: aggregateCard, matching: find.text('2')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: aggregateCard, matching: find.text('45m')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: aggregateCard, matching: find.text('2h 45m')),
        findsNothing,
      );
    });

    testWidgets('S-005 guard: no feeling scalar / pill / tile appears in the '
        'ALL TIME summary stat row', (WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 1600));
      final repo = await _freshRepo();
      final now = DateTime.now();
      await seedFeelingSession(
        repo,
        id: 'f-1',
        start: now.subtract(const Duration(days: 1)),
        duration: const Duration(minutes: 30),
        feeling: 4,
      );
      await seedOneSetEffort(repo, sessionId: 'f-1', start: now);

      await pumpRecordsScreen(tester, repo);

      // The ALL TIME row renders inside the aggregate card surface.
      // It must NOT contain any "Feeling"
      // label, no "average feeling" scalar, no pill of any kind
      // referencing feeling.
      final aggregateCard = find.byType(OmniSurface).first;
      expect(
        find.descendant(
          of: aggregateCard,
          matching: find.text('HOW DID IT FEEL'),
        ),
        findsNothing,
        reason: 'HOW DID IT FEEL label must not appear in the ALL TIME row',
      );
      expect(
        find.descendant(
          of: aggregateCard,
          matching: find.textContaining('feeling', findRichText: true),
        ),
        findsNothing,
        reason: 'no "feeling" word anywhere in the ALL TIME row',
      );
      // The three canonical pills are still present and unchanged.
      expect(
        find.descendant(of: aggregateCard, matching: find.text('SESSIONS')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: aggregateCard, matching: find.text('TIME')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: aggregateCard, matching: find.text('STREAK')),
        findsOneWidget,
      );
    });
  });
}
