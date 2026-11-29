// The one block card of the app renders and behaves on its own (plan 342).
//
// Plan: `docs/plans/2026-11-28-342-shared-exercise-row-block-card-plan/2026-11-28-342-shared-exercise-row-block-card-plan.md`
//   S-34202 a block with title, subtitle, two `headerActions` and children,
//           and an empty one: title/subtitle render; actions render before the
//           `+`; `+` calls `onAdd`; the menu shows the passed items and
//           `onMenuSelected` gets the value; `isEmpty` shows 'No exercises in
//           this block yet.' and builds no children; children render in order
//
// Plain `testWidgets` on a bare `MaterialApp` — the widget needs no state
// object, only a Material ancestor for the button and the menu.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:omnitrain/widgets/layout/omni_block_card.dart';

Widget _host(Widget child) {
  return MaterialApp(
    theme: ThemeData.dark(),
    home: Scaffold(body: child),
  );
}

List<PopupMenuEntry<String>> _menuItems(BuildContext context) => const [
  PopupMenuItem(value: 'edit-block', child: Text('Edit Block')),
  PopupMenuItem(value: 'delete-block', child: Text('Delete Block')),
];

Future<Finder> _pumpFilledCard(WidgetTester tester) async {
  const up = Key('block-up');
  const down = Key('block-down');
  await tester.pumpWidget(
    _host(
      OmniBlockCard(
        title: 'Push A',
        subtitle: 'Chest & triceps',
        headerActions: [
          Icon(Icons.arrow_upward, key: up),
          Icon(Icons.arrow_downward, key: down),
        ],
        onAdd: () {},
        menuItems: _menuItems,
        children: const [
          Text('Bench Press', key: Key('child-1')),
          Text('Incline Fly', key: Key('child-2')),
        ],
      ),
    ),
  );
  return find.byIcon(Icons.add);
}

void main() {
  testWidgets('renders title and subtitle', (tester) async {
    await _pumpFilledCard(tester);

    expect(find.text('Push A'), findsOneWidget);
    expect(find.text('Chest & triceps'), findsOneWidget);
  });

  testWidgets('headerActions render before the + button', (tester) async {
    final addFinder = await _pumpFilledCard(tester);

    final upX = tester.getTopLeft(find.byKey(const Key('block-up'))).dx;
    final downX = tester.getTopLeft(find.byKey(const Key('block-down'))).dx;
    final addX = tester.getTopLeft(addFinder).dx;

    expect(upX, lessThan(downX));
    expect(downX, lessThan(addX));
  });

  testWidgets('tapping + calls onAdd', (tester) async {
    var adds = 0;
    await tester.pumpWidget(
      _host(
        OmniBlockCard(
          title: 'Push A',
          onAdd: () => adds++,
          menuItems: _menuItems,
        ),
      ),
    );

    await tester.tap(find.byIcon(Icons.add));
    expect(adds, 1);
  });

  testWidgets('the menu shows the passed items; selection is reported', (
    tester,
  ) async {
    const menuKey = Key('block-menu');
    String? selected;
    await tester.pumpWidget(
      _host(
        OmniBlockCard(
          title: 'Push A',
          onAdd: () {},
          menuItems: _menuItems,
          onMenuSelected: (value) => selected = value,
          menuKey: menuKey,
        ),
      ),
    );

    expect(find.byKey(menuKey), findsOneWidget);

    await tester.tap(find.byKey(menuKey));
    await tester.pumpAndSettle();

    expect(find.text('Edit Block'), findsOneWidget);
    expect(find.text('Delete Block'), findsOneWidget);

    await tester.tap(find.text('Edit Block').last);
    await tester.pumpAndSettle();

    expect(selected, 'edit-block');
  });

  testWidgets('isEmpty shows the empty message and builds no children', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        OmniBlockCard(
          title: 'Push A',
          onAdd: () {},
          menuItems: _menuItems,
          isEmpty: true,
          children: const [Text('Bench Press', key: Key('child-1'))],
        ),
      ),
    );

    expect(find.text('No exercises in this block yet.'), findsOneWidget);
    expect(find.text('Bench Press'), findsNothing);
  });

  testWidgets('children render in order', (tester) async {
    await _pumpFilledCard(tester);

    final child1Y = tester.getTopLeft(find.byKey(const Key('child-1'))).dy;
    final child2Y = tester.getTopLeft(find.byKey(const Key('child-2'))).dy;

    expect(child1Y, lessThan(child2Y));
  });
}
