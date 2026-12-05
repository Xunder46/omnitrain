// The one exercise card of the app renders and behaves on its own (plan 342).
//
// Plan: `docs/plans/2026-11-28-342-shared-exercise-row-block-card-plan/2026-11-28-342-shared-exercise-row-block-card-plan.md`
//   S-34201 a row with title, subtitle, detail, a `leading`, a `status` and
//           three menu items: the texts render; `leading` is left of the title
//           and absent when null; tap calls `onTap`; `status` sits left of the
//           menu button; the menu opens with the passed items and
//           `onMenuSelected` gets the chosen value
//
// Plain `testWidgets` on a bare `MaterialApp` — the widget needs no state
// object, only a Material ancestor for the ink and the menu.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:omnitrain/widgets/exercise/omni_exercise_row.dart';

Widget _host(Widget child) {
  return MaterialApp(
    theme: ThemeData.dark(),
    home: Scaffold(body: child),
  );
}

List<PopupMenuEntry<String>> _menuItems(BuildContext context) => const [
  PopupMenuItem(value: 'edit', child: Text('Edit')),
  PopupMenuItem(value: 'clone', child: Text('Clone')),
  PopupMenuItem(value: 'delete', child: Text('Delete')),
];

void main() {
  testWidgets('renders title, subtitle and detail', (tester) async {
    await tester.pumpWidget(
      _host(
        OmniExerciseRow(
          title: 'Bench Press',
          subtitle: '4 sets x 8 reps',
          detail: 'Last: 80 kg',
          menuItems: _menuItems,
        ),
      ),
    );

    expect(find.text('Bench Press'), findsOneWidget);
    expect(find.text('4 sets x 8 reps'), findsOneWidget);
    expect(find.text('Last: 80 kg'), findsOneWidget);
  });

  testWidgets('leading sits left of the title; absent when null', (
    tester,
  ) async {
    const handle = Key('drag-handle');
    await tester.pumpWidget(
      _host(
        OmniExerciseRow(
          title: 'Bench Press',
          leading: SizedBox(key: handle, width: 20, height: 20),
          menuItems: _menuItems,
        ),
      ),
    );

    final leadingX = tester.getTopLeft(find.byKey(handle)).dx;
    final titleX = tester.getTopLeft(find.text('Bench Press')).dx;
    expect(leadingX, lessThan(titleX));

    await tester.pumpWidget(
      _host(OmniExerciseRow(title: 'Bench Press', menuItems: _menuItems)),
    );

    expect(find.byKey(handle), findsNothing);
  });

  testWidgets('tap calls onTap', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      _host(
        OmniExerciseRow(
          title: 'Bench Press',
          onTap: () => taps++,
          menuItems: _menuItems,
        ),
      ),
    );

    await tester.tap(find.text('Bench Press'));
    expect(taps, 1);
  });

  testWidgets('status sits left of the menu button', (tester) async {
    const check = Key('done-check');
    await tester.pumpWidget(
      _host(
        OmniExerciseRow(
          title: 'Bench Press',
          status: Icon(Icons.check_circle_outline, key: check),
          menuItems: _menuItems,
        ),
      ),
    );

    final menuFinder = find.byType(PopupMenuButton<String>);
    expect(menuFinder, findsOneWidget);

    final statusX = tester.getTopLeft(find.byKey(check)).dx;
    final menuX = tester.getTopLeft(menuFinder).dx;
    expect(statusX, lessThan(menuX));
  });

  testWidgets(
    'opening the menu shows the passed items; selection is reported',
    (tester) async {
      const menuKey = Key('row-menu');
      String? selected;
      await tester.pumpWidget(
        _host(
          OmniExerciseRow(
            title: 'Bench Press',
            menuItems: _menuItems,
            onMenuSelected: (value) => selected = value,
            menuKey: menuKey,
          ),
        ),
      );

      // `menuKey` is applied to the menu button itself.
      final menuFinder = find.byKey(menuKey);
      expect(menuFinder, findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(OmniExerciseRow),
          matching: find.byType(PopupMenuButton<String>),
        ),
        findsOneWidget,
      );

      await tester.tap(menuFinder);
      await tester.pumpAndSettle();

      expect(find.text('Edit'), findsOneWidget);
      expect(find.text('Clone'), findsOneWidget);
      expect(find.text('Delete'), findsOneWidget);

      await tester.tap(find.text('Clone').last);
      await tester.pumpAndSettle();

      expect(selected, 'clone');
    },
  );
}
