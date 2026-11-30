import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/core/constants/omni_theme.dart';
import 'package:omnitrain/widgets/layout/omni_gradient_background.dart';
import 'package:omnitrain/widgets/layout/omni_bottom_cta.dart';
import 'helpers/test_content_column.dart';

void main() {
  // ══════════════════════════════════════════════════════════════════════
  // Large-screen content column
  // ══════════════════════════════════════════════════════════════════════

  group('Large-screen content column', () {
    testWidgets(
      'S-001: phone-class surface — column is inert, content fills the width',
      (WidgetTester tester) async {
        // 400 × 800 = typical large phone (e.g. iPhone 13/14). Below
        // `kColumnMinActivationWidth` the centered column must be
        // fully inert.
        const surface = Size(400, 800);
        await tester.binding.setSurfaceSize(surface);
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          MaterialApp(
            home: OmniGradientBackground(
              child: Scaffold(
                appBar: AppBar(title: const Text('Phone')),
                body: const Center(child: Text('Body')),
                bottomNavigationBar: OmniBottomCTA(
                  label: 'Log Set',
                  onPressed: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // The Scaffold (and therefore the CTA) fills the surface
        // width: the button's left edge sits at the shared horizontal
        // padding from the screen edge, and its right edge sits at
        // `surface.width - bottomCTAHorizontalPadding`. There is no
        // extra side margin.
        final buttonRect = tester.getRect(
          find.descendant(
            of: find.byType(OmniBottomCTA),
            matching: find.byType(FilledButton),
          ),
        );
        expect(
          buttonRect.left,
          closeTo(OmniTheme.bottomCTAHorizontalPadding, 0.5),
          reason:
              'on a phone-class surface the CTA must be inset only by '
              'bottomCTAHorizontalPadding from the screen edge',
        );
        expect(
          buttonRect.right,
          closeTo(surface.width - OmniTheme.bottomCTAHorizontalPadding, 0.5),
          reason:
              'on a phone-class surface the CTA must reach to '
              '`surface.width - bottomCTAHorizontalPadding`',
        );
        // Sanity check: the button is exactly `surface.width -
        // 2 × padding` wide. The cap is fully inert on this surface.
        expect(
          buttonRect.width,
          closeTo(
            surface.width - 2 * OmniTheme.bottomCTAHorizontalPadding,
            0.5,
          ),
          reason: 'on a phone-class surface the CTA must fill the width',
        );
      },
    );

    testWidgets(
      'S-002: phone-class surface — column CTA still spans the full width',
      (WidgetTester tester) async {
        // 360 × 780 = a smaller / foldable-folded phone-class surface.
        // The cap must be fully inert here too.
        const surface = Size(360, 780);
        await tester.binding.setSurfaceSize(surface);
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          MaterialApp(
            home: OmniGradientBackground(
              child: Scaffold(
                bottomNavigationBar: OmniBottomCTA(
                  label: 'Finish Workout',
                  onPressed: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final buttonRect = tester.getRect(find.byType(FilledButton));
        expect(
          buttonRect.left,
          closeTo(OmniTheme.bottomCTAHorizontalPadding, 0.5),
        );
        expect(
          buttonRect.right,
          closeTo(surface.width - OmniTheme.bottomCTAHorizontalPadding, 0.5),
        );
        expect(
          buttonRect.width,
          surface.width - 2 * OmniTheme.bottomCTAHorizontalPadding,
          reason: 'CTA width on a phone is surface.width minus 2× padding',
        );
      },
    );

    testWidgets(
      'S-003: tablet-class surface — content sits in a centered column with margins',
      (WidgetTester tester) async {
        // 1024 × 1366 = iPad Pro 12.9 landscape, the canonical
        // "largest supported tablet" target. The cap must engage:
        // the Scaffold (and therefore the CTA) sits in a column of
        // `kColumnMaxWidth` dp centered in the surface, with
        // non-zero equal side margins.
        const surface = Size(1024, 1366);
        await tester.binding.setSurfaceSize(surface);
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          MaterialApp(
            home: OmniGradientBackground(
              child: Scaffold(
                appBar: AppBar(title: const Text('Tablet')),
                body: const Center(child: Text('Body')),
                bottomNavigationBar: OmniBottomCTA(
                  label: 'Log Set',
                  onPressed: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // The Scaffold's render box is the centered column.
        final scaffoldRect = tester.getRect(find.byType(Scaffold));
        expect(
          scaffoldRect.width,
          closeTo(OmniTheme.kColumnMaxWidth, 0.5),
          reason:
              'on a tablet-class surface the Scaffold must occupy a '
              'column of `kColumnMaxWidth` dp',
        );
        // Equal side margins, both non-zero.
        final leftMargin = scaffoldRect.left;
        final rightMargin = surface.width - scaffoldRect.right;
        expect(
          leftMargin,
          closeTo(rightMargin, 0.5),
          reason: 'centered column must have equal side margins',
        );
        expect(
          leftMargin,
          greaterThan(0.0),
          reason: 'centered column must not touch either screen edge',
        );
        // And the column must be measurably narrower than the
        // surface — the cap is engaged.
        expect(
          scaffoldRect.width,
          lessThan(surface.width),
          reason: 'content column must be narrower than the surface',
        );
        // The body content sits within the centered column.
        final bodyFinder = find.text('Body');
        expect(bodyFinder, findsOneWidget);
        final bodyRect = tester.getRect(bodyFinder);
        expect(
          bodyRect.left,
          greaterThanOrEqualTo(scaffoldRect.left),
          reason: 'body content must sit inside the centered column',
        );
        expect(bodyRect.right, lessThanOrEqualTo(scaffoldRect.right));
      },
    );

    testWidgets(
      'S-004: tablet-class surface — bottom CTA is centered and capped',
      (WidgetTester tester) async {
        const surface = Size(1024, 1366);
        await tester.binding.setSurfaceSize(surface);
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          MaterialApp(
            home: OmniGradientBackground(
              child: Scaffold(
                bottomNavigationBar: OmniBottomCTA(
                  label: 'Finish Workout',
                  onPressed: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // The button's left edge is inset from the screen edge by
        //   (columnLeftMargin) + (columnPadding)
        // = ((surface.width - kColumnMaxWidth) / 2)
        //   + bottomCTAHorizontalPadding,
        // and its right edge is mirrored.
        final column = contentColumnRectFor(surface.width);
        final expectedLeft = column.left + OmniTheme.bottomCTAHorizontalPadding;
        final expectedRight =
            column.left + column.width - OmniTheme.bottomCTAHorizontalPadding;
        final buttonRect = tester.getRect(
          find.descendant(
            of: find.byType(OmniBottomCTA),
            matching: find.byType(FilledButton),
          ),
        );
        expect(buttonRect.left, closeTo(expectedLeft, 0.5));
        expect(buttonRect.right, closeTo(expectedRight, 0.5));
        // The button does not reach either screen edge.
        expect(
          buttonRect.left,
          greaterThan(0.0),
          reason: 'CTA must not touch the left screen edge on a tablet',
        );
        expect(
          buttonRect.right,
          lessThan(surface.width),
          reason: 'CTA must not touch the right screen edge on a tablet',
        );
        // The side margins are non-zero and equal — the CTA is
        // centered within the surface.
        final leftMargin = buttonRect.left;
        final rightMargin = surface.width - buttonRect.right;
        expect(
          leftMargin,
          closeTo(rightMargin, 0.5),
          reason: 'CTA side margins must be equal on a tablet',
        );
        expect(leftMargin, greaterThan(0.0));
        // Heights are unchanged.
        expect(buttonRect.height, closeTo(OmniTheme.buttonPrimaryHeight, 0.5));
        // Vertical anchor is unchanged — the button clears the
        // device safe area by `bottomCTAVerticalBottomPadding`.
        final expectedBottom =
            surface.height -
            tester.view.padding.bottom / tester.view.devicePixelRatio -
            OmniTheme.bottomCTAVerticalBottomPadding;
        expect(buttonRect.bottom, closeTo(expectedBottom, 0.5));
      },
    );

    testWidgets(
      'S-005: tablet-class surface — column does not grow with the surface',
      (WidgetTester tester) async {
        // Two different tablet-class surfaces — landscape and
        // portrait. The column width must be the same in both; only
        // the side margins grow.
        addTearDown(() => tester.binding.setSurfaceSize(null));
        for (final surface in const [
          Size(1024, 1366), // iPad Pro 12.9 landscape
          Size(1366, 1024), // iPad Pro 12.9 portrait
        ]) {
          await tester.binding.setSurfaceSize(surface);

          await tester.pumpWidget(
            MaterialApp(
              home: OmniGradientBackground(
                child: Scaffold(
                  body: const Center(child: Text('Body')),
                  bottomNavigationBar: OmniBottomCTA(
                    label: 'Log Set',
                    onPressed: () {},
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final scaffoldRect = tester.getRect(find.byType(Scaffold));
          expect(
            scaffoldRect.width,
            closeTo(OmniTheme.kColumnMaxWidth, 0.5),
            reason:
                'content column must stay at kColumnMaxWidth on a '
                '$surface surface (must not grow with the surface)',
          );
          // And it is measurably narrower than the surface.
          expect(
            scaffoldRect.width,
            lessThan(surface.width),
            reason:
                'content column must be narrower than the surface '
                'on $surface',
          );
        }
      },
    );

    testWidgets('S-006: threshold is exactly kColumnMinActivationWidth', (
      WidgetTester tester,
    ) async {
      // 500 dp is the activation threshold itself — the cap must
      // engage (the column width is `kColumnMaxWidth`).
      // 499 dp is one dp below the threshold — the cap must be
      // fully inert (the column fills the surface).
      for (final entry in const <({double width, bool shouldCap})>[
        (width: 499, shouldCap: false),
        (width: 500, shouldCap: true),
      ]) {
        final surface = Size(entry.width, 800);
        await tester.binding.setSurfaceSize(surface);
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          MaterialApp(
            home: OmniGradientBackground(
              child: Scaffold(
                bottomNavigationBar: OmniBottomCTA(
                  label: 'Log Set',
                  onPressed: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final buttonRect = tester.getRect(find.byType(FilledButton));
        if (entry.shouldCap) {
          // Cap engaged: button is narrower than the surface.
          expect(
            buttonRect.width,
            closeTo(
              OmniTheme.kColumnMaxWidth -
                  2 * OmniTheme.bottomCTAHorizontalPadding,
              0.5,
            ),
            reason:
                'at ${entry.width} dp wide the cap must engage and the '
                'CTA must be inset within the centered column',
          );
        } else {
          // Cap inert: button fills the surface.
          expect(
            buttonRect.width,
            closeTo(
              surface.width - 2 * OmniTheme.bottomCTAHorizontalPadding,
              0.5,
            ),
            reason:
                'at ${entry.width} dp wide the cap must be inert and '
                'the CTA must fill the available width',
          );
        }
      }
    });
  });
}
