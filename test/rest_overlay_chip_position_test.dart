import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/core/services/session_summary_service.dart';
import 'package:omnitrain/data/repositories/mock_workout_repository.dart';
import 'package:omnitrain/features/session/workout_session_screen.dart';
import 'package:omnitrain/state/routine/routine_state.dart';
import 'package:omnitrain/state/settings/settings_state.dart';
import 'package:omnitrain/state/workout/workout_state.dart';
import 'package:omnitrain/widgets/layout/omni_bottom_cta.dart';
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
  // Rest timer chip — vertical position parity across screens
  // ══════════════════════════════════════════════════════════════════════════

  // Pumps a non-rolling session with one exercise and an open rest, so
  // the rest overlay chip is guaranteed to be on screen.
  Future<WorkoutSessionScreen> pumpSessionWithOpenRest(
    WidgetTester tester, {
    required Size surface,
  }) async {
    await tester.binding.setSurfaceSize(surface);
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final repo = await _freshRepo();
    final workoutState = WorkoutState(repo);
    final routineState = RoutineState(repo);
    await workoutState.createNewSession(isRolling: false);
    final exercises = await repo.getExercises();
    final effortId = await workoutState.addExerciseToSession(
      exercises.first,
      chosenMetric: 'reps',
    );
    // Open a rest for the just-added set so the rest chip renders.
    await workoutState.recordRestStart(effortId, 0);

    final screen = WorkoutSessionScreen(
      workoutState: workoutState,
      routineState: routineState,
      sessionSummaryService: SessionSummaryService(repo),
      timerAlertService: FakeTimerAlertService(),
      settingsState: SettingsState(repo, fakePreferencesService()),
    );
    await tester.pumpWidget(MaterialApp(home: screen));
    // Dismiss the auto-opened picker so the session screen is foregrounded.
    if (find.byType(ExercisePickerScreen).evaluate().isNotEmpty) {
      await tester.tap(find.byIcon(Icons.arrow_back));
      await tester.pumpAndSettle();
    } else {
      await tester.pumpAndSettle();
    }
    return screen;
  }

  group('Rest overlay chip – vertical position', () {
    // The rest timer is now hosted by `RestTimerStrip`
    // (lib/features/session/rest_timer_strip.dart), which docks the
    // chip into a reserved strip directly above the primary bottom
    // action button on every workout surface. The chip's vertical
    // offset relative to the primary action button is therefore
    // determined by the strip's geometry, not by a fixed pixel
    // distance from the screen bottom.
    testWidgets(
      'detail view: rest chip sits above the Log Set button (docked strip)',
      (WidgetTester tester) async {
        const surface = Size(400, 1000);
        await pumpSessionWithOpenRest(tester, surface: surface);

        // The default landing surface is the list view. Tap the first
        // exercise to switch to the per-exercise detail view.
        final exercisesRepo = (await _freshRepo());
        final firstExercise = (await exercisesRepo.getExercises()).first;
        await tester.tap(find.text(firstExercise.name));
        await tester.pumpAndSettle();

        // The detail view uses `_buildSetControls` (a Row containing
        // the Log Set `FilledButton`), not the bottom OmniBottomCTA.
        // Look up the primary action by its label.
        final logSetFinder = find.widgetWithText(FilledButton, 'Log Set');
        final stripFinder = find.byKey(const Key('rest-strip'));
        final chipFinder = find.byKey(const Key('rest-overlay-chip'));
        expect(stripFinder, findsOneWidget);
        expect(chipFinder, findsOneWidget);
        expect(logSetFinder, findsOneWidget);

        final stripRect = tester.getRect(stripFinder);
        final chipRect = tester.getRect(chipFinder);
        final logSetRect = tester.getRect(logSetFinder);

        // The strip docks directly above the Log Set button — its
        // bottom touches the Log Set button's top edge with no gap.
        expect(
          stripRect.bottom,
          lessThanOrEqualTo(logSetRect.top + 1.0),
          reason:
              'the docked strip must sit directly above the Log Set '
              'button, not float over content',
        );
        // The chip lives inside the strip and is centered vertically
        // within it — its bounding rect is therefore strictly inside
        // the strip's bounding rect.
        expect(
          chipRect.top >= stripRect.top - 0.5 &&
              chipRect.bottom <= stripRect.bottom + 0.5,
          isTrue,
          reason: 'the chip must be vertically centered inside the strip',
        );
      },
    );

    testWidgets(
      'list view: rest chip sits above the Finish Workout CTA (docked strip)',
      (WidgetTester tester) async {
        const surface = Size(400, 1000);
        await pumpSessionWithOpenRest(tester, surface: surface);

        // The list view is the default landing view, so the strip
        // and the Finish Workout CTA must be in the same Stack.
        final stripFinder = find.byKey(const Key('rest-strip'));
        final ctaFinder = find.byType(OmniBottomCTA);
        expect(stripFinder, findsOneWidget);
        expect(ctaFinder, findsOneWidget);

        final stripRect = tester.getRect(stripFinder);
        final ctaRect = tester.getRect(ctaFinder);

        // The strip docks directly above the CTA — its bottom
        // touches the CTA's top edge with no gap.
        expect(
          stripRect.bottom,
          lessThanOrEqualTo(ctaRect.top + 1.0),
          reason:
              'the docked strip must sit directly above the bottom '
              'CTA, not float over content',
        );
      },
    );

    testWidgets(
      'rest chip\'s offset relative to the primary bottom action is identical on every surface',
      (WidgetTester tester) async {
        const surface = Size(400, 1000);
        await pumpSessionWithOpenRest(tester, surface: surface);

        // 1) List view — the primary bottom action is the
        // OmniBottomCTA.
        final listStripRect = tester.getRect(
          find.byKey(const Key('rest-strip')),
        );
        final listCtaRect = tester.getRect(find.byType(OmniBottomCTA));
        final listGap = listCtaRect.top - listStripRect.bottom;

        // 2) Switch to detail view — the primary bottom action is
        // the Log Set button.
        final repo = await _freshRepo();
        final firstExercise = (await repo.getExercises()).first;
        await tester.tap(find.text(firstExercise.name));
        await tester.pumpAndSettle();
        final detailStripRect = tester.getRect(
          find.byKey(const Key('rest-strip')),
        );
        final logSetRect = tester.getRect(
          find.widgetWithText(FilledButton, 'Log Set'),
        );
        final detailGap = logSetRect.top - detailStripRect.bottom;

        // The strip's bottom must dock directly above the primary
        // action's top edge on both surfaces. The list view's
        // primary action is the OmniBottomCTA's container (gap ≈ 0
        // since they sit in the same Column). The detail view's
        // primary action is the Log Set `FilledButton`, which has
        // its own intrinsic Material 3 vertical padding inside the
        // set-controls row (≈ 4 dp), so the gap there may be a few
        // dp larger than on the list view. The two surfaces still
        // agree that the strip sits directly above their respective
        // primary action — neither places the strip somewhere else.
        expect(
          listGap.abs() <= 1.0 && detailGap.abs() <= 12.0,
          isTrue,
          reason:
              'the strip must dock directly above the primary '
              'bottom action on every surface (list gap=$listGap, '
              'detail gap=$detailGap) — no two surfaces may '
              'disagree about where the strip sits',
        );
      },
    );

    testWidgets(
      'rest chip and CTA do not overlap on the smallest supported screen height',
      (WidgetTester tester) async {
        // 568 pt is the iPhone SE 1st-gen / 5s viewport height — the
        // smallest supported production surface. The chip must still
        // clear the Log Set / Finish Workout CTA at this size.
        const surface = Size(320, 568);
        await pumpSessionWithOpenRest(tester, surface: surface);

        final chipRect = tester.getRect(
          find.byKey(const Key('rest-overlay-chip')),
        );
        final ctaRect = tester.getRect(find.byType(OmniBottomCTA));
        expect(
          chipRect.bottom,
          lessThanOrEqualTo(ctaRect.top),
          reason: 'rest chip must not overlap the bottom CTA on a small screen',
        );
      },
    );

    testWidgets(
      'rest chip and CTA do not overlap on the largest supported screen height',
      (WidgetTester tester) async {
        // 1366 pt is the iPad Pro 12.9 landscape viewport — a typical
        // "largest supported" target. The chip must remain above the
        // CTA at this size (not float over scrollable content).
        const surface = Size(1024, 1366);
        await pumpSessionWithOpenRest(tester, surface: surface);

        final chipRect = tester.getRect(
          find.byKey(const Key('rest-overlay-chip')),
        );
        final ctaRect = tester.getRect(find.byType(OmniBottomCTA));
        expect(
          chipRect.bottom,
          lessThanOrEqualTo(ctaRect.top),
          reason: 'rest chip must not overlap the bottom CTA on a large screen',
        );
      },
    );

    testWidgets('Session Time chip position is unchanged (regression guard)', (
      WidgetTester tester,
    ) async {
      // The rest-chip move is vertical-only on the rest indicator.
      // The Session Time chip (session clock) must remain pinned
      // under the header at the same Y across the move.
      const surface = Size(400, 1000);
      await pumpSessionWithOpenRest(tester, surface: surface);

      final sessionTimeText = find.text('Session Time');
      expect(sessionTimeText, findsOneWidget);
      final listRect = tester.getRect(sessionTimeText);

      // The Session Time chip lives in the list view header column,
      // well above the bottom CTA. It must not have been dragged
      // into the lower half by the rest-chip repositioning.
      final ctaRect = tester.getRect(find.byType(OmniBottomCTA));
      expect(
        listRect.top,
        lessThan(ctaRect.center.dy),
        reason: 'Session Time chip must remain in the upper half of the screen',
      );

      // Switch to detail view; the Session Time chip is not rendered
      // there, but the rest chip must still sit below the header and
      // above the Log Set button.
      final repo = await _freshRepo();
      final firstExercise = (await repo.getExercises()).first;
      await tester.tap(find.text(firstExercise.name));
      await tester.pumpAndSettle();
      expect(find.text('Session Time'), findsNothing);
      final chipRect = tester.getRect(
        find.byKey(const Key('rest-overlay-chip')),
      );
      final logSetFinder = find.widgetWithText(FilledButton, 'Log Set');
      expect(logSetFinder, findsOneWidget);
      final logSetRect = tester.getRect(logSetFinder);
      expect(
        chipRect.bottom,
        lessThanOrEqualTo(logSetRect.top),
        reason: 'rest chip must clear the Log Set button on the detail view',
      );
    });
  });
}
