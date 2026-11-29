// S-34501 (plan 345): while an exercise-card row is held in a drag, the shared
// `omniReorderProxyDecorator` must draw it without any elevated Material
// ancestor (no "band" behind the card) and lift it by a scale of at most 1.02.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:omnitrain/widgets/layout/omni_reorder_proxy.dart';

Widget _buildList({
  Widget Function(Widget, int, Animation<double>)? proxyDecorator,
}) {
  return MaterialApp(
    theme: ThemeData.dark(),
    home: Scaffold(
      body: ReorderableListView(
        buildDefaultDragHandles: false,
        proxyDecorator: proxyDecorator,
        onReorder: (a, b) {},
        children: [
          for (var i = 0; i < 3; i++)
            Container(
              key: ValueKey('row$i'),
              height: 60,
              color: Colors.blue.withAlpha(40),
              child: ReorderableDragStartListener(
                index: i,
                child: Center(child: Text('Row $i')),
              ),
            ),
        ],
      ),
    ),
  );
}

Future<TestGesture> _holdDragOnRow1(WidgetTester tester) async {
  final gesture = await tester.startGesture(
    tester.getCenter(find.text('Row 1')),
  );
  await tester.pump(const Duration(milliseconds: 50));
  await gesture.moveBy(const Offset(0, 30));
  await tester.pump(const Duration(milliseconds: 100));
  await gesture.moveBy(const Offset(0, 30));
  await tester.pump(const Duration(milliseconds: 100));
  return gesture;
}

void main() {
  testWidgets(
    'held drag with omniReorderProxyDecorator has no elevated Material and lifts up to 1.02',
    (tester) async {
      await tester.pumpWidget(
        _buildList(proxyDecorator: omniReorderProxyDecorator),
      );

      final gesture = await _holdDragOnRow1(tester);

      final materials = tester
          .widgetList<Material>(
            find.ancestor(
              of: find.text('Row 1'),
              matching: find.byType(Material),
            ),
          )
          .toList();
      expect(materials, isNotEmpty);
      for (final material in materials) {
        expect(material.elevation, lessThanOrEqualTo(0.0));
      }

      final transforms = tester
          .widgetList<Transform>(
            find.ancestor(
              of: find.text('Row 1'),
              matching: find.byType(Transform),
            ),
          )
          .toList();
      expect(transforms, isNotEmpty);
      for (final transform in transforms) {
        final scale = transform.transform.getMaxScaleOnAxis();
        expect(scale, greaterThanOrEqualTo(1.0));
        expect(scale, lessThanOrEqualTo(1.02));
      }

      await gesture.up();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));
    },
  );

  testWidgets(
    'control: default proxy (no proxyDecorator) lifts with an elevated Material',
    (tester) async {
      await tester.pumpWidget(_buildList());

      final gesture = await _holdDragOnRow1(tester);

      final materials = tester
          .widgetList<Material>(
            find.ancestor(
              of: find.text('Row 1'),
              matching: find.byType(Material),
            ),
          )
          .toList();
      expect(materials, isNotEmpty);
      expect(
        materials.any((m) => m.elevation > 0),
        isTrue,
        reason:
            "Flutter's default drag proxy is expected to wrap the held row in a Material with elevation",
      );

      await gesture.up();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));
    },
  );
}
