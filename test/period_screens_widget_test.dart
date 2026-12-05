import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/core/constants/omni_theme.dart';
import 'package:omnitrain/data/models/models.dart';
import 'package:omnitrain/data/repositories/mock_workout_repository.dart';
import 'package:omnitrain/features/period/create_period_screen.dart';
import 'package:omnitrain/features/period/period_list_screen.dart';
import 'package:omnitrain/state/period/period_state.dart';
import 'package:omnitrain/widgets/layout/omni_back_header.dart';
import 'package:omnitrain/widgets/layout/omni_gradient_background.dart';
import 'package:omnitrain/widgets/layout/omni_bottom_cta.dart';
import 'package:omnitrain/widgets/common/omni_empty_state.dart';
import 'helpers/test_content_column.dart';

// ── Helpers ──────────────────────────────────────────────────────────────

Future<MockWorkoutRepository> _freshRepo() async {
  final repo = MockWorkoutRepository();
  await repo.initialize();
  return repo;
}

void main() {
  // ══════════════════════════════════════════════════════════════════════════
  // PeriodListScreen
  // ══════════════════════════════════════════════════════════════════════════

  group('PeriodListScreen', () {
    testWidgets('renders title and empty state', (WidgetTester tester) async {
      final repo = await _freshRepo();
      final periodState = PeriodState(repo);

      await tester.pumpWidget(
        MaterialApp(home: PeriodListScreen(periodState: periodState)),
      );
      await tester.pumpAndSettle();

      expect(find.byType(OmniBackHeader), findsOneWidget);
      expect(find.text('Training periods'), findsOneWidget);
      expect(find.text('No training periods yet.'), findsOneWidget);
    });

    testWidgets('empty list renders the shared OmniEmptyState (S-2802)', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(400, 1000));
      final repo = await _freshRepo();
      final periodState = PeriodState(repo);

      await tester.pumpWidget(
        MaterialApp(home: PeriodListScreen(periodState: periodState)),
      );
      await tester.pumpAndSettle();

      expect(find.byType(OmniEmptyState), findsOneWidget);
      expect(
        find.widgetWithText(OmniEmptyState, 'No training periods yet.'),
        findsOneWidget,
      );
      expect(
        find.widgetWithText(OmniEmptyState, 'Add one with the button below.'),
        findsOneWidget,
      );
    });

    testWidgets('shows period when data exists', (WidgetTester tester) async {
      final repo = await _freshRepo();
      await repo.createPeriod(
        TrainingPeriod(
          id: 'p-1',
          ownerUserId: 'u-1',
          name: 'Bulk Phase',
          startDateMs: DateTime(2025, 1, 1).millisecondsSinceEpoch,
          endDateMs: DateTime(2025, 3, 31).millisecondsSinceEpoch,
          createdAtMs: 100,
          updatedAtMs: 100,
        ),
      );

      final periodState = PeriodState(repo);

      await tester.pumpWidget(
        MaterialApp(home: PeriodListScreen(periodState: periodState)),
      );
      await tester.pumpAndSettle();

      expect(find.text('Bulk Phase'), findsOneWidget);
      expect(find.text('No training periods yet.'), findsNothing);
    });

    testWidgets('uses compliant shared bottom CTA', (
      WidgetTester tester,
    ) async {
      final repo = await _freshRepo();
      final periodState = PeriodState(repo);

      await tester.pumpWidget(
        MaterialApp(home: PeriodListScreen(periodState: periodState)),
      );
      await tester.pumpAndSettle();

      final scaffold = tester.widget<Scaffold>(find.byType(Scaffold).first);
      expect(scaffold.bottomNavigationBar, isA<OmniBottomCTA>());
      expect(scaffold.bottomSheet, isNull);
      expect(find.text('+ New Period'), findsOneWidget);
    });

    testWidgets(
      'anchors the primary bottom CTA at the shared width and vertical anchor (S-003)',
      (WidgetTester tester) async {
        // Fixed surface so the test can assert exact pixel math.
        const surface = Size(400, 800);
        await tester.binding.setSurfaceSize(surface);
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final repo = await _freshRepo();
        final periodState = PeriodState(repo);

        // Production pushes this screen via OmniRoute, which wraps
        // it in OmniGradientBackground — we mirror that here so
        // the large-screen content column cap is exercised.
        await tester.pumpWidget(
          MaterialApp(
            home: OmniGradientBackground(
              child: PeriodListScreen(periodState: periodState),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // The CTA is the FilledButton inside OmniBottomCTA — find
        // the button (not the text inside it) so the rect covers
        // the whole button, not just the text glyphs.
        final buttonRect = tester.getRect(
          find.descendant(
            of: find.byType(OmniBottomCTA),
            matching: find.byType(FilledButton),
          ),
        );
        // Shared horizontal margin: the button's left edge is inset
        // by OmniTheme.bottomCTAHorizontalPadding from the
        // **centered content column's** edges, not the surface's.
        // On a phone-class surface the column fills the surface and
        // the assertion matches the pre-large-screen contract; on
        // a tablet-class surface the column is narrower and the
        // assertion still holds.
        final column = contentColumnRectFor(surface.width);
        final expectedLeft = column.left + OmniTheme.bottomCTAHorizontalPadding;
        final expectedRight =
            column.left + column.width - OmniTheme.bottomCTAHorizontalPadding;
        expect(buttonRect.left, closeTo(expectedLeft, 0.5));
        expect(buttonRect.right, closeTo(expectedRight, 0.5));
        // Shared height.
        expect(buttonRect.height, closeTo(OmniTheme.buttonPrimaryHeight, 0.5));
        // Shared vertical anchor: button bottom is offset above the
        // device safe area by OmniTheme.bottomCTAVerticalBottomPadding.
        final expectedBottom =
            surface.height -
            tester.view.padding.bottom / tester.view.devicePixelRatio -
            OmniTheme.bottomCTAVerticalBottomPadding;
        expect(buttonRect.bottom, closeTo(expectedBottom, 0.5));
      },
    );
  });

  // ══════════════════════════════════════════════════════════════════════════
  // CreatePeriodScreen
  // ══════════════════════════════════════════════════════════════════════════

  group('CreatePeriodScreen', () {
    testWidgets('shows "Create Period" title for new period', (
      WidgetTester tester,
    ) async {
      final repo = await _freshRepo();
      final periodState = PeriodState(repo);

      await tester.pumpWidget(
        MaterialApp(home: CreatePeriodScreen(periodState: periodState)),
      );
      await tester.pumpAndSettle();

      expect(find.byType(OmniBackHeader), findsOneWidget);
      expect(find.text('Create Period'), findsOneWidget);
    });

    testWidgets('shows "Edit Period" title when editing existing', (
      WidgetTester tester,
    ) async {
      final repo = await _freshRepo();
      final periodState = PeriodState(repo);

      final existing = TrainingPeriod(
        id: 'p-edit',
        ownerUserId: 'u-1',
        name: 'My Period',
        startDateMs: DateTime(2025, 1, 1).millisecondsSinceEpoch,
        endDateMs: DateTime(2025, 3, 31).millisecondsSinceEpoch,
        createdAtMs: 100,
        updatedAtMs: 100,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: CreatePeriodScreen(
            periodState: periodState,
            existingPeriod: existing,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Edit Period'), findsOneWidget);
    });

    testWidgets('pre-fills name when editing existing period', (
      WidgetTester tester,
    ) async {
      final repo = await _freshRepo();
      final periodState = PeriodState(repo);

      final existing = TrainingPeriod(
        id: 'p-edit',
        ownerUserId: 'u-1',
        name: 'Bulk Phase',
        startDateMs: DateTime(2025, 1, 1).millisecondsSinceEpoch,
        endDateMs: DateTime(2025, 3, 31).millisecondsSinceEpoch,
        createdAtMs: 100,
        updatedAtMs: 100,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: CreatePeriodScreen(
            periodState: periodState,
            existingPeriod: existing,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // The name field should be pre-filled
      expect(find.text('Bulk Phase'), findsOneWidget);
    });

    testWidgets('has a save button', (WidgetTester tester) async {
      final repo = await _freshRepo();
      final periodState = PeriodState(repo);

      await tester.pumpWidget(
        MaterialApp(home: CreatePeriodScreen(periodState: periodState)),
      );
      await tester.pumpAndSettle();

      final scaffold = tester.widget<Scaffold>(find.byType(Scaffold).first);
      expect(scaffold.bottomNavigationBar, isA<OmniBottomCTA>());
      expect(scaffold.bottomSheet, isNull);
      expect(find.byType(OmniBottomCTA), findsOneWidget);
      expect(find.text('Save'), findsWidgets);
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // CreatePeriodScreen — unsaved-changes guard (S-2901)
  // ══════════════════════════════════════════════════════════════════════════

  group('CreatePeriodScreen unsaved changes guard (S-2901)', () {
    final Finder nameField = find.byType(TextField).first;

    Finder dialog() => find.byType(AlertDialog);

    Finder inDialog(String text) =>
        find.descendant(of: dialog(), matching: find.text(text));

    Future<({MockWorkoutRepository repo, PeriodState periodState})> pumpScreen(
      WidgetTester tester, {
      TrainingPeriod? existing,
      bool pushed = false,
    }) async {
      final repo = await _freshRepo();
      final periodState = PeriodState(repo);
      final screen = CreatePeriodScreen(
        periodState: periodState,
        existingPeriod: existing,
      );
      await tester.pumpWidget(
        pushed
            // Pushed behind a route: system back then has somewhere to pop
            // to, which is what the guard decides about.
            ? MaterialApp(
                home: Builder(
                  builder: (context) => Scaffold(
                    body: TextButton(
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(builder: (_) => screen),
                      ),
                      child: const Text('open period form'),
                    ),
                  ),
                ),
              )
            : MaterialApp(home: screen),
      );
      if (pushed) {
        await tester.tap(find.text('open period form'));
      }
      await tester.pumpAndSettle();
      return (repo: repo, periodState: periodState);
    }

    TrainingPeriod storedPeriod() => TrainingPeriod(
      id: 'p-guard',
      ownerUserId: 'u-1',
      name: 'Base Period',
      startDateMs: DateTime(2025, 1, 1).millisecondsSinceEpoch,
      endDateMs: DateTime(2025, 3, 31, 23, 59, 59, 999).millisecondsSinceEpoch,
      createdAtMs: 100,
      updatedAtMs: 100,
    );

    Future<void> keepEditing(WidgetTester tester) async {
      await tester.tap(
        find.descendant(of: dialog(), matching: find.text('Keep editing')),
      );
      await tester.pumpAndSettle();
    }

    /// Taps the header's back control. `tester.pageBack()` needs the 'Back'
    /// tooltip, which older OmniBackHeader revisions did not set; the icon is
    /// stable across them.
    Future<void> tapHeaderBack(WidgetTester tester) async {
      final back = find.widgetWithIcon(IconButton, Icons.arrow_back);
      expect(back, findsOneWidget);
      await tester.tap(back);
      await tester.pumpAndSettle();
    }

    /// Taps a date field and confirms the picker's pre-selected date.
    Future<void> pickDate(WidgetTester tester, String label) async {
      await tester.tap(
        find
            .ancestor(
              of: find.text(label),
              matching: find.byType(GestureDetector),
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(find.byType(DatePickerDialog), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.byType(DatePickerDialog), findsNothing);
    }

    testWidgets('typed name + system back shows the Unsaved changes dialog', (
      WidgetTester tester,
    ) async {
      await pumpScreen(tester);
      await tester.enterText(nameField, 'Spring Bulk');
      await tester.pumpAndSettle();

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(dialog(), findsOneWidget);
      expect(inDialog('Unsaved changes'), findsOneWidget);
      expect(inDialog('Discard'), findsOneWidget);
      expect(inDialog('Save'), findsNothing);

      // Keep editing stays on the screen with the typed value intact.
      await keepEditing(tester);
      expect(dialog(), findsNothing);
      expect(find.byType(CreatePeriodScreen), findsOneWidget);
      expect(find.text('Spring Bulk'), findsOneWidget);
    });

    testWidgets('header back on a dirty form shows the same dialog', (
      WidgetTester tester,
    ) async {
      await pumpScreen(tester);
      await tester.enterText(nameField, 'Spring Bulk');
      await tester.pumpAndSettle();

      await tapHeaderBack(tester);
      await tester.pumpAndSettle();

      expect(inDialog('Unsaved changes'), findsOneWidget);
    });

    testWidgets('a typed note alone marks the form dirty', (
      WidgetTester tester,
    ) async {
      await pumpScreen(tester);
      await tester.enterText(
        find.widgetWithText(TextField, 'Notes (optional)'),
        'Deload week',
      );
      await tester.pumpAndSettle();

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(inDialog('Unsaved changes'), findsOneWidget);
    });

    testWidgets('a picked date alone marks the form dirty', (
      WidgetTester tester,
    ) async {
      await pumpScreen(tester);
      await pickDate(tester, 'Start Date');

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(inDialog('Unsaved changes'), findsOneWidget);
    });

    testWidgets('untouched form: back pops with no dialog', (
      WidgetTester tester,
    ) async {
      await pumpScreen(tester, pushed: true);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(dialog(), findsNothing);
      expect(find.byType(CreatePeriodScreen), findsNothing);
    });

    testWidgets('Discard pops and persists nothing', (
      WidgetTester tester,
    ) async {
      final deps = await pumpScreen(tester);
      await tester.enterText(nameField, 'Spring Bulk');
      await tester.pumpAndSettle();

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(inDialog('Discard'));
      await tester.pumpAndSettle();

      expect(find.byType(CreatePeriodScreen), findsNothing);
      expect(await deps.repo.getPeriods(), isEmpty);
    });

    testWidgets('edit mode: an untouched stored period pops with no dialog', (
      WidgetTester tester,
    ) async {
      await pumpScreen(tester, existing: storedPeriod());

      await tapHeaderBack(tester);
      await tester.pumpAndSettle();

      expect(dialog(), findsNothing);
      expect(find.byType(CreatePeriodScreen), findsNothing);
    });

    testWidgets('edit mode: Discard leaves the stored period unchanged', (
      WidgetTester tester,
    ) async {
      final existing = storedPeriod();
      final deps = await pumpScreen(tester, existing: existing);
      await tester.enterText(nameField, 'Renamed Period');
      await tester.pumpAndSettle();

      await tapHeaderBack(tester);
      await tester.pumpAndSettle();
      await tester.tap(inDialog('Discard'));
      await tester.pumpAndSettle();

      expect(find.byType(CreatePeriodScreen), findsNothing);
      expect(await deps.repo.getPeriodById(existing.id), isNull);
    });
  });
}
