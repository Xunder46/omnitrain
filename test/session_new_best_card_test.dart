import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/core/constants/omni_theme.dart';
import 'package:omnitrain/core/utils/share_card_content.dart';
import 'package:omnitrain/core/utils/share_card_new_best.dart';
import 'package:omnitrain/widgets/share/session_new_best_card.dart';

/// Widget tests for the "New best" share card (plan 351b S-35220..S-35224).
/// No repository: the card is built from hand-made [NewBestContent] values.
void main() {
  const longName =
      'Single-Arm Dumbbell Romanian Deadlift to Overhead Press Complex';

  NewBestContent s35220Content() => const NewBestContent(
    title: 'Push Day',
    dateLine: 'Nov 30 at 6:05 PM',
    badge: 'New best',
    exerciseName: 'Pull-Up',
    heroValue: '12',
    heroLabel: 'reps',
    wasLine: 'was 10 reps',
    alsoLine: 'Also new bests: Bench Press, Squat',
    tiles: [
      ShareCardTile('TIME', '1h 2m'),
      ShareCardTile('SETS', '3'),
      ShareCardTile('AVG HEART RATE', '130 bpm'),
    ],
    footer: 'OmniTrain',
  );

  NewBestContent worstCaseContent() {
    final alsoLine = 'Also new bests: ${List.filled(5, longName).join(', ')}';
    return NewBestContent(
      title: 'Push Day',
      dateLine: 'Nov 30 at 6:05 PM',
      badge: 'New best',
      exerciseName: longName,
      heroValue: '99999.9 lbs',
      heroLabel: 'est. 1RM',
      wasLine: 'was 99999.9 lbs',
      alsoLine: alsoLine,
      tiles: const [
        ShareCardTile('TIME', '10h 59m'),
        ShareCardTile('SETS', '999'),
        ShareCardTile('VOLUME', '99999.9 lbs'),
      ],
      footer: 'OmniTrain',
    );
  }

  Future<void> pumpCard(
    WidgetTester tester,
    NewBestContent content, {
    GlobalKey? boundaryKey,
    Widget? child,
  }) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child:
                child ??
                SessionNewBestCard(content: content, boundaryKey: boundaryKey),
          ),
        ),
      ),
    );
  }

  testWidgets('S-35220: the card follows all six themes', (tester) async {
    addTearDown(() => OmniTheme.activeTheme = AppTheme.abyssalNeon);
    for (final theme in AppTheme.values) {
      OmniTheme.activeTheme = theme;
      await pumpCard(tester, s35220Content());
      expect(tester.takeException(), isNull, reason: theme.name);

      final colors = OmniTheme.colorsForTheme(theme);
      final cardColoredBoxes = find
          .descendant(
            of: find.byType(SessionNewBestCard),
            matching: find.byType(ColoredBox),
          )
          .first;
      expect(
        tester.widget<ColoredBox>(cardColoredBoxes).color,
        colors.surface,
        reason: 'S-35220 (${theme.name}): card background must be surface',
      );
      expect(
        tester.widget<Text>(find.text('12')).style?.color,
        colors.primary,
        reason: 'S-35220 (${theme.name}): hero value must be primary',
      );
      expect(
        tester.widget<Text>(find.text('New best')).style?.color,
        colors.primary,
        reason: 'S-35220 (${theme.name}): badge must be primary',
      );
      expect(
        tester.widget<Text>(find.text('Pull-Up')).style?.color,
        colors.textDominant,
        reason: 'S-35220 (${theme.name}): name must be textDominant',
      );
      expect(
        tester.widget<Text>(find.text('Push Day')).style?.color,
        colors.textDominant,
        reason: 'S-35220 (${theme.name}): title must be textDominant',
      );
      expect(
        tester.widget<Text>(find.text('was 10 reps')).style?.color,
        colors.textMuted,
        reason: 'S-35220 (${theme.name}): was-line must be textMuted',
      );
      expect(
        tester
            .widget<Text>(find.text('Also new bests: Bench Press, Squat'))
            .style
            ?.color,
        colors.textMuted,
        reason: 'S-35220 (${theme.name}): also-line must be textMuted',
      );
      expect(
        find.textContaining('Bench Press'),
        findsOneWidget,
        reason: 'S-35220 (${theme.name}): no exercise rows, only the also-line',
      );
    }
  });

  testWidgets('S-35221: every text colour is a Check 20 pairing', (
    tester,
  ) async {
    addTearDown(() => OmniTheme.activeTheme = AppTheme.abyssalNeon);
    for (final theme in AppTheme.values) {
      OmniTheme.activeTheme = theme;
      await pumpCard(tester, s35220Content());
      expect(tester.takeException(), isNull, reason: theme.name);

      final colors = OmniTheme.colorsForTheme(theme);
      final allowed = {colors.textDominant, colors.textMuted, colors.primary};
      final seen = <Color>{};
      final texts = find.descendant(
        of: find.byType(SessionNewBestCard),
        matching: find.byType(Text),
      );
      for (final text in tester.widgetList<Text>(texts)) {
        final color = text.style?.color;
        expect(
          color,
          anyOf(
            equals(colors.textDominant),
            equals(colors.textMuted),
            equals(colors.primary),
          ),
          reason:
              'S-35221 (${theme.name}): text "${text.data}" '
              'colour $color is not a Check 20 pairing',
        );
        if (color != null) seen.add(color);
      }
      expect(
        seen,
        allowed,
        reason: 'S-35221 (${theme.name}): all three pairings must be used',
      );
    }
  });

  testWidgets('S-35222: phone text size does not change the card', (
    tester,
  ) async {
    await pumpCard(
      tester,
      s35220Content(),
      child: MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
        child: SessionNewBestCard(content: s35220Content()),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(
      MediaQuery.textScalerOf(tester.element(find.text('12'))),
      TextScaler.noScaling,
      reason: 'the card must pin TextScaler.noScaling',
    );
    expect(
      tester.getSize(find.byType(SessionNewBestCard)),
      const Size(
        SessionNewBestCard.logicalWidth,
        SessionNewBestCard.logicalHeight,
      ),
    );
  });

  testWidgets('S-35223: worst-case content fits on every theme', (
    tester,
  ) async {
    addTearDown(() => OmniTheme.activeTheme = AppTheme.abyssalNeon);
    for (final theme in AppTheme.values) {
      OmniTheme.activeTheme = theme;
      await pumpCard(tester, worstCaseContent());
      expect(tester.takeException(), isNull, reason: theme.name);
      expect(
        tester.widget<Text>(find.text(longName)).maxLines,
        2,
        reason: 'S-35223 (${theme.name}): the name takes at most 2 lines',
      );
      expect(
        tester.widget<Text>(find.text(longName)).overflow,
        TextOverflow.ellipsis,
        reason: 'S-35223 (${theme.name}): the name ellipsises',
      );
    }
  });

  testWidgets('S-35224: the boundary key marks the card alone', (tester) async {
    final key = GlobalKey();
    await pumpCard(tester, s35220Content(), boundaryKey: key);
    expect(tester.takeException(), isNull);
    final renderObject = key.currentContext!.findRenderObject()!;
    expect(renderObject, isA<RenderRepaintBoundary>());
    final boundary = renderObject as RenderRepaintBoundary;
    expect(
      boundary.size,
      const Size(
        SessionNewBestCard.logicalWidth,
        SessionNewBestCard.logicalHeight,
      ),
    );
  });

  testWidgets('S-35405: the New best card has the readout card\'s look', (
    tester,
  ) async {
    addTearDown(() => OmniTheme.activeTheme = AppTheme.abyssalNeon);
    for (final theme in AppTheme.values) {
      OmniTheme.activeTheme = theme;
      await pumpCard(tester, s35220Content());
      expect(tester.takeException(), isNull, reason: theme.name);
      final colors = OmniTheme.colorsForTheme(theme);

      // The accent bar tops the card.
      final bar = find.byKey(const Key('share_card_accent_bar'));
      expect(bar, findsOneWidget, reason: theme.name);
      expect(tester.widget<Container>(bar).color, colors.primary);
      expect(
        tester.getTopLeft(bar),
        tester.getTopLeft(find.byType(SessionNewBestCard)),
      );

      // Title and date line are centred.
      for (final text in ['Push Day', 'Nov 30 at 6:05 PM']) {
        expect(
          tester.widget<Text>(find.text(text)).textAlign,
          TextAlign.center,
          reason: '${theme.name}: $text',
        );
      }

      // The small figures have no outline box and use the stat colours.
      expect(
        find.descendant(
          of: find.byType(SessionNewBestCard),
          matching: find.byWidgetPredicate(
            (w) =>
                w is Container &&
                w.decoration is BoxDecoration &&
                // A rounded outline (the old tile boxes); a Divider's own
                // hairline has no radius.
                (w.decoration as BoxDecoration).border != null &&
                (w.decoration as BoxDecoration).borderRadius != null,
          ),
        ),
        findsNothing,
        reason: '${theme.name}: no outlined tile boxes',
      );
      expect(
        tester.widget<Text>(find.text('1h 2m')).style?.color,
        colors.textDominant,
        reason: theme.name,
      );
      expect(
        tester.widget<Text>(find.text('TIME')).style?.color,
        colors.textMuted,
        reason: theme.name,
      );

      // The footer carries the themed logo, tinted off Abyssal Neon.
      final logo = find.byKey(const Key('share_card_logo'));
      expect(logo, findsOneWidget, reason: theme.name);
      final tint = find.ancestor(
        of: logo,
        matching: find.byType(ColorFiltered),
      );
      expect(
        tint,
        theme == AppTheme.abyssalNeon ? findsNothing : findsOneWidget,
        reason: theme.name,
      );
      expect(find.text('OmniTrain'), findsOneWidget, reason: theme.name);
    }
  });
}
