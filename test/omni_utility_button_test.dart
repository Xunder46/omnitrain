// filepath: test/omni_utility_button_test.dart
//
// S-94.1..2 — OmniUtilityButton: the one outlined, icon-led, content-width
// control for an inline secondary action (Change rating, the food form's
// package-serving switch).

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/core/constants/omni_theme.dart';
import 'package:omnitrain/widgets/buttons/omni_utility_button.dart';

void main() {
  testWidgets(
    'S-94.1: it is an outlined button with an icon, the utility radius and '
    'content width',
    (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: OmniUtilityButton(
                buttonKey: const Key('u'),
                label: 'Change rating',
                icon: Icons.edit_outlined,
                onPressed: () => taps++,
              ),
            ),
          ),
        ),
      );
      final finder = find.byKey(const Key('u'));
      final button = tester.widget<OutlinedButton>(finder);
      final shape =
          button.style!.shape!.resolve(<WidgetState>{})
              as RoundedRectangleBorder;
      expect(
        shape.borderRadius,
        BorderRadius.circular(OmniTheme.buttonUtilityRadius),
      );
      expect(find.byIcon(Icons.edit_outlined), findsOneWidget);
      expect(find.text('Change rating'), findsOneWidget);
      expect(
        tester.getSize(finder).width,
        lessThan(300),
        reason: 'content-width, not full-width',
      );

      await tester.tap(finder);
      expect(taps, 1);
    },
  );

  testWidgets('S-94.2: a null onPressed disables it', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: OmniUtilityButton(
            buttonKey: Key('u'),
            label: 'Add rating',
            icon: Icons.add,
            onPressed: null,
          ),
        ),
      ),
    );
    expect(
      tester.widget<OutlinedButton>(find.byKey(const Key('u'))).enabled,
      isFalse,
    );
  });

  testWidgets(
    'the icon-only form is an outlined rounded square with a tooltip',
    (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: OmniUtilityIconButton(
                buttonKey: const Key('i'),
                tooltip: 'Change rating',
                icon: Icons.edit_outlined,
                onPressed: () => taps++,
              ),
            ),
          ),
        ),
      );
      final finder = find.byKey(const Key('i'));
      final button = tester.widget<OutlinedButton>(finder);
      final shape =
          button.style!.shape!.resolve(<WidgetState>{})
              as RoundedRectangleBorder;
      expect(
        shape.borderRadius,
        BorderRadius.circular(OmniTheme.buttonUtilityRadius),
      );
      expect(tester.getSize(finder), const Size.square(48));
      expect(find.byTooltip('Change rating'), findsOneWidget);
      expect(find.byIcon(Icons.edit_outlined), findsOneWidget);

      await tester.tap(finder);
      expect(taps, 1);
    },
  );

  testWidgets(
    'S-35106: dimension sizes the square (48 by default), the radius is '
    'unchanged',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  OmniUtilityIconButton(
                    buttonKey: const Key('i48'),
                    tooltip: 'Default size',
                    icon: Icons.edit_outlined,
                    onPressed: () {},
                  ),
                  OmniUtilityIconButton(
                    buttonKey: const Key('i56'),
                    tooltip: 'Done height',
                    icon: Icons.edit_outlined,
                    onPressed: () {},
                    dimension: OmniTheme.buttonPrimaryHeight,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      expect(tester.getSize(find.byKey(const Key('i48'))), const Size.square(48));
      expect(
        tester.getSize(find.byKey(const Key('i56'))),
        Size.square(OmniTheme.buttonPrimaryHeight),
      );
      for (final key in const [Key('i48'), Key('i56')]) {
        final shape =
            tester
                .widget<OutlinedButton>(find.byKey(key))
                .style!
                .shape!
                .resolve(<WidgetState>{})
                as RoundedRectangleBorder;
        expect(
          shape.borderRadius,
          BorderRadius.circular(OmniTheme.buttonUtilityRadius),
          reason: 'radius unchanged for $key',
        );
      }
    },
  );
}
