// filepath: test/omni_bottom_cta_side_action_test.dart
//
// S-35101..S-35105 — the optional side action of `OmniBottomCTA`: an
// icon-only square (Share) right of the primary button, at Done's height.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/core/constants/omni_theme.dart';
import 'package:omnitrain/widgets/layout/omni_bottom_cta.dart';

void _setSurface(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

Widget _host({
  String? secondaryLabel,
  bool hasSide = true,
  VoidCallback? onSidePressed,
  VoidCallback? onPressed,
}) {
  return MaterialApp(
    home: Scaffold(
      body: const SizedBox.expand(),
      bottomNavigationBar: OmniBottomCTA(
        label: 'Done',
        buttonKey: const Key('primary'),
        onPressed: onPressed ?? () {},
        secondaryLabel: secondaryLabel,
        secondaryButtonKey: const Key('secondary'),
        sideIcon: hasSide ? Icons.ios_share : null,
        sideTooltip: hasSide ? 'Share workout' : null,
        onSidePressed: onSidePressed,
        sideButtonKey: const Key('side'),
      ),
    ),
  );
}

void main() {
  testWidgets(
    'S-35101: the side button is a primary-height square right of Done, '
    'inside the shared margins',
    (tester) async {
      var sideTaps = 0;
      _setSurface(tester, const Size(390, 844));
      await tester.pumpWidget(_host(onSidePressed: () => sideTaps++));

      final side = tester.getRect(find.byKey(const Key('side')));
      final done = tester.getRect(find.byKey(const Key('primary')));

      expect(side.size, Size.square(OmniTheme.buttonPrimaryHeight));
      expect(side.right, 390 - OmniTheme.bottomCTAHorizontalPadding);
      expect(done.right, side.left - OmniTheme.bottomCTASecondaryGap);
      expect(done.left, OmniTheme.bottomCTAHorizontalPadding);
      expect(done.height, OmniTheme.buttonPrimaryHeight);

      final shape =
          tester
                  .widget<OutlinedButton>(find.byKey(const Key('side')))
                  .style!
                  .shape!
                  .resolve(<WidgetState>{})
              as RoundedRectangleBorder;
      expect(
        shape.borderRadius,
        BorderRadius.circular(OmniTheme.buttonUtilityRadius),
      );
      expect(find.byTooltip('Share workout'), findsOneWidget);

      await tester.tap(find.byKey(const Key('side')));
      expect(sideTaps, 1);
    },
  );

  testWidgets(
    'S-35102: no side action renders exactly today\'s layout, also with a '
    'secondary',
    (tester) async {
      _setSurface(tester, const Size(390, 844));
      await tester.pumpWidget(_host(hasSide: false));
      expect(
        find.byKey(const Key('side')),
        findsNothing,
        reason: 'no side button without side props',
      );
      final done = tester.getRect(find.byKey(const Key('primary')));
      expect(done.width, 390 - 2 * OmniTheme.bottomCTAHorizontalPadding);

      await tester.pumpWidget(
        _host(hasSide: false, secondaryLabel: 'Delete food'),
      );
      final secondary = tester.getRect(find.byKey(const Key('secondary')));
      final doneWithSecondary = tester.getRect(
        find.byKey(const Key('primary')),
      );
      expect(secondary.bottom, lessThanOrEqualTo(doneWithSecondary.top));
      expect(
        doneWithSecondary.width,
        390 - 2 * OmniTheme.bottomCTAHorizontalPadding,
      );
    },
  );

  testWidgets('S-35103: a null onSidePressed disables only the side button', (
    tester,
  ) async {
    var doneTaps = 0;
    _setSurface(tester, const Size(390, 844));
    await tester.pumpWidget(_host(onPressed: () => doneTaps++));

    expect(
      tester.widget<OutlinedButton>(find.byKey(const Key('side'))).enabled,
      isFalse,
    );
    await tester.tap(find.byKey(const Key('side')));
    expect(doneTaps, 0);

    await tester.tap(find.byKey(const Key('primary')));
    expect(doneTaps, 1);
  });

  testWidgets(
    'S-35104: narrow screen at large text shows no overflow and Done keeps '
    'the remaining width',
    (tester) async {
      _setSurface(tester, const Size(280, 653));
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
          child: _host(),
        ),
      );
      expect(tester.takeException(), isNull);

      final side = tester.getRect(find.byKey(const Key('side')));
      final done = tester.getRect(find.byKey(const Key('primary')));
      expect(side.size, Size.square(OmniTheme.buttonPrimaryHeight));
      expect(
        done.width,
        280 -
            2 * OmniTheme.bottomCTAHorizontalPadding -
            OmniTheme.buttonPrimaryHeight -
            OmniTheme.bottomCTASecondaryGap,
      );
    },
  );

  testWidgets(
    'S-35105: with a secondary too, it is full width above the Done + side '
    'row',
    (tester) async {
      _setSurface(tester, const Size(390, 844));
      await tester.pumpWidget(_host(secondaryLabel: 'Delete food'));

      final secondary = tester.getRect(find.byKey(const Key('secondary')));
      final side = tester.getRect(find.byKey(const Key('side')));
      final done = tester.getRect(find.byKey(const Key('primary')));

      expect(secondary.width, 390 - 2 * OmniTheme.bottomCTAHorizontalPadding);
      expect(secondary.bottom, lessThanOrEqualTo(done.top));
      expect(done.right, side.left - OmniTheme.bottomCTASecondaryGap);
      expect(side.right, 390 - OmniTheme.bottomCTAHorizontalPadding);
    },
  );
}
