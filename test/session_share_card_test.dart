import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/core/constants/omni_theme.dart';
import 'package:omnitrain/core/utils/share_card_content.dart';
import 'package:omnitrain/widgets/share/session_share_card.dart';

/// Widget tests for the themed share card (plan 351a S-35127, S-35130,
/// S-35132..S-35134). No repository: the card is built from hand-made
/// [ShareCardContent] values.
void main() {
  const longName =
      'Single-Arm Dumbbell Romanian Deadlift to Overhead Press Complex';

  ShareCardContent s35110Content() => const ShareCardContent(
    title: 'Push Day',
    dateLine: 'Nov 29 at 6:05 PM',
    tiles: [
      ShareCardTile('TIME', '1h 2m'),
      ShareCardTile('SETS', '2'),
      ShareCardTile('VOLUME', '1080 kg'),
    ],
    rows: [
      ShareCardRow('Bench Press', '10×60 kg  8×60 kg'),
      ShareCardRow('Plank', '01:00'),
    ],
    moreLine: null,
    footer: 'OmniTrain',
    hasLoggedWork: true,
    heroIndex: 2,
  );

  ShareCardContent worstCaseContent() {
    final items = List.filled(12, '10×132.3 lbs').join('  ');
    return ShareCardContent(
      title: 'Push Day',
      dateLine: 'Nov 29 at 6:05 PM',
      tiles: const [
        ShareCardTile('TIME', '10h 59m'),
        ShareCardTile('SETS', '999'),
        ShareCardTile('VOLUME', '99999.9 lbs'),
      ],
      rows: [for (var i = 0; i < 4; i++) ShareCardRow(longName, items)],
      moreLine: '+3 more',
      footer: 'OmniTrain',
      hasLoggedWork: true,
      heroIndex: 2,
    );
  }

  Future<void> pumpCard(
    WidgetTester tester,
    ShareCardContent content, {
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
                SessionShareCard(content: content, boundaryKey: boundaryKey),
          ),
        ),
      ),
    );
  }

  testWidgets(
    'S-35127: a 62-char exercise name is one line, ellipsised, with no overflow',
    (tester) async {
      await pumpCard(
        tester,
        const ShareCardContent(
          title: 'Push Day',
          dateLine: 'Nov 29 at 6:05 PM',
          tiles: [
            ShareCardTile('TIME', '1h 2m'),
            ShareCardTile('SETS', '2'),
            ShareCardTile('VOLUME', '1080 kg'),
          ],
          rows: [
            ShareCardRow(longName, '10×60 kg  8×60 kg'),
            ShareCardRow('Plank', '01:00'),
          ],
          moreLine: null,
          footer: 'OmniTrain',
          hasLoggedWork: true,
        ),
      );
      expect(tester.takeException(), isNull);
      final name = tester.widget<Text>(find.text(longName));
      expect(name.maxLines, 1);
      expect(name.overflow, TextOverflow.ellipsis);
    },
  );

  testWidgets('S-35130: the card follows all six themes', (tester) async {
    addTearDown(() => OmniTheme.activeTheme = AppTheme.abyssalNeon);
    final backgrounds = <Color>{};
    for (final theme in AppTheme.values) {
      OmniTheme.activeTheme = theme;
      await pumpCard(tester, s35110Content());
      expect(tester.takeException(), isNull, reason: theme.name);

      final colors = OmniTheme.colorsForTheme(theme);
      final cardColoredBoxes = find
          .descendant(
            of: find.byType(SessionShareCard),
            matching: find.byType(ColoredBox),
          )
          .first;
      final coloredBox = tester.widget<ColoredBox>(cardColoredBoxes);
      expect(
        coloredBox.color,
        colors.surface,
        reason: 'S-35130 (${theme.name}): card background must be surface',
      );
      backgrounds.add(coloredBox.color);

      expect(
        tester.widget<Text>(find.text('1080 kg')).style?.color,
        colors.primary,
        reason: 'S-35130 (${theme.name}): the hero value must be primary',
      );
      expect(
        tester.widget<Text>(find.text('Push Day')).style?.color,
        colors.textDominant,
        reason: 'S-35130 (${theme.name}): title must be textDominant',
      );
      expect(
        tester.widget<Text>(find.text('VOLUME')).style?.color,
        colors.textMuted,
        reason: 'S-35130 (${theme.name}): tile label must be textMuted',
      );
    }
    expect(
      backgrounds.length,
      AppTheme.values.length,
      reason: 'the six backgrounds must be pairwise distinct',
    );
  });

  testWidgets('S-35132: phone text size does not change the card', (
    tester,
  ) async {
    await pumpCard(
      tester,
      s35110Content(),
      child: MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
        child: SessionShareCard(content: s35110Content()),
      ),
    );
    expect(tester.takeException(), isNull);
    final scaler = MediaQuery.textScalerOf(
      tester.element(find.text('Push Day')),
    );
    expect(scaler.scale(10), 10);
    expect(
      tester.getSize(find.byType(SessionShareCard)),
      const Size(SessionShareCard.logicalWidth, SessionShareCard.logicalHeight),
    );
  });

  testWidgets('S-35133: worst-case content fits on every theme', (
    tester,
  ) async {
    addTearDown(() => OmniTheme.activeTheme = AppTheme.abyssalNeon);
    for (final theme in AppTheme.values) {
      OmniTheme.activeTheme = theme;
      await pumpCard(tester, worstCaseContent());
      expect(tester.takeException(), isNull, reason: theme.name);
      expect(
        tester.getSize(find.byType(SessionShareCard)),
        const Size(
          SessionShareCard.logicalWidth,
          SessionShareCard.logicalHeight,
        ),
        reason: theme.name,
      );
    }
  });

  testWidgets('S-35134: the card prints no record text', (tester) async {
    for (final content in [s35110Content(), worstCaseContent()]) {
      await pumpCard(tester, content);
      expect(tester.takeException(), isNull);
      expect(find.textContaining('New best'), findsNothing);
      expect(find.textContaining('est. 1RM'), findsNothing);
      expect(find.textContaining('record'), findsNothing);
    }
  });

  testWidgets('S-35161: hero, small figures, accent bar and centred header '
      'on every theme', (tester) async {
    addTearDown(() => OmniTheme.activeTheme = AppTheme.abyssalNeon);
    for (final theme in AppTheme.values) {
      OmniTheme.activeTheme = theme;
      await pumpCard(tester, s35110Content());
      expect(tester.takeException(), isNull, reason: theme.name);
      final colors = OmniTheme.colorsForTheme(theme);

      final hero = tester.widget<Text>(find.text('1080 kg'));
      expect(hero.style?.color, colors.primary, reason: theme.name);
      final heroSize = hero.style!.fontSize!;
      for (final small in ['1h 2m', '2']) {
        final text = tester.widget<Text>(find.text(small));
        expect(
          text.style?.color,
          colors.textDominant,
          reason: '${theme.name}: $small is a small figure',
        );
        expect(
          text.style!.fontSize!,
          lessThan(heroSize),
          reason: '${theme.name}: the hero is the biggest figure',
        );
      }
      // The hero is drawn once: its tile is not repeated among the small ones.
      expect(find.text('1080 kg'), findsOneWidget);

      for (final label in ['TIME', 'SETS']) {
        expect(
          tester.widget<Text>(find.text(label)).style?.color,
          colors.textMuted,
          reason: '${theme.name}: small label $label',
        );
      }
      // The hero's own label sits under it.
      expect(find.text('VOLUME'), findsOneWidget);

      final bar = find.byKey(const Key('share_card_accent_bar'));
      expect(
        tester.getSize(bar),
        const Size(
          SessionShareCard.logicalWidth,
          SessionShareCard.accentBarHeight,
        ),
        reason: theme.name,
      );
      expect(
        tester.getTopLeft(bar),
        tester.getTopLeft(find.byType(SessionShareCard)),
      );
      expect(tester.widget<Container>(bar).color, colors.primary);

      expect(
        tester.widget<Text>(find.text('Push Day')).textAlign,
        TextAlign.center,
        reason: theme.name,
      );
      expect(
        tester.widget<Text>(find.text('Nov 29 at 6:05 PM')).textAlign,
        TextAlign.center,
        reason: theme.name,
      );
    }
  });

  testWidgets('S-35162: the footer has the themed logo and the app name, '
      'centred', (tester) async {
    addTearDown(() => OmniTheme.activeTheme = AppTheme.abyssalNeon);
    for (final theme in AppTheme.values) {
      OmniTheme.activeTheme = theme;
      await pumpCard(tester, s35110Content());
      final logo = find.byKey(const Key('share_card_logo'));
      expect(logo, findsOneWidget, reason: theme.name);
      expect(find.text('OmniTrain'), findsOneWidget, reason: theme.name);

      final tint = find.ancestor(
        of: logo,
        matching: find.byType(ColorFiltered),
      );
      if (theme == AppTheme.abyssalNeon) {
        expect(tint, findsNothing, reason: 'Abyssal Neon keeps its own aqua');
      } else {
        expect(tint, findsOneWidget, reason: theme.name);
      }

      // Logo and name sit together, centred on the card.
      final left = tester.getTopLeft(logo).dx;
      final right = tester.getTopRight(find.text('OmniTrain')).dx;
      final cardCentre = tester.getCenter(find.byType(SessionShareCard)).dx;
      expect((left + right) / 2, closeTo(cardCentre, 1.0), reason: theme.name);
    }
  });

  testWidgets('S-35163: a hero that cannot fit shrinks, and a card with no '
      'figures still builds', (tester) async {
    await pumpCard(tester, worstCaseContent());
    expect(tester.takeException(), isNull);
    // 99999.9 lbs at 64 pt is wider than the card: it is scaled down, not
    // wrapped or clipped.
    expect(find.text('99999.9 lbs'), findsOneWidget);
    expect(
      tester.getRect(find.text('99999.9 lbs')).width,
      lessThanOrEqualTo(SessionShareCard.logicalWidth - 48),
    );

    await pumpCard(
      tester,
      const ShareCardContent(
        title: 'Push Day',
        dateLine: 'Nov 29 at 6:05 PM',
        tiles: [],
        rows: [],
        moreLine: null,
        footer: 'OmniTrain',
        hasLoggedWork: false,
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('Push Day'), findsOneWidget);
  });

  ShareCardContent withRows(int count, {String? name, String? items}) =>
      ShareCardContent(
        title: 'Push Day',
        dateLine: 'Nov 29 at 6:05 PM',
        tiles: const [
          ShareCardTile('TIME', '1h 2m'),
          ShareCardTile('SETS', '12'),
          ShareCardTile('VOLUME', '1080 kg'),
        ],
        rows: [
          for (var i = 1; i <= count; i++)
            ShareCardRow(name ?? 'Exercise $i', items ?? '10×60 kg  8×60 kg'),
        ],
        moreLine: count > 8 ? '+${count - 8} more' : null,
        footer: 'OmniTrain',
        hasLoggedWork: true,
        heroIndex: 2,
      );

  testWidgets('S-35401: the card grows one row slot per exercise past four', (
    tester,
  ) async {
    const expected = {
      0: 450.0,
      1: 450.0,
      4: 450.0,
      5: 493.0,
      6: 536.0,
      8: 622.0,
    };
    for (final entry in expected.entries) {
      final content = withRows(entry.key);
      expect(
        SessionShareCard.heightFor(content),
        entry.value,
        reason: '${entry.key} rows',
      );
      await pumpCard(tester, content);
      expect(tester.takeException(), isNull, reason: '${entry.key} rows');
      expect(
        tester.getSize(find.byType(SessionShareCard)),
        Size(SessionShareCard.logicalWidth, entry.value),
        reason: '${entry.key} rows: the rendered card is that tall',
      );
    }
  });

  testWidgets('S-35403: eight long rows and a long hero fit on every theme', (
    tester,
  ) async {
    addTearDown(() => OmniTheme.activeTheme = AppTheme.abyssalNeon);
    final items = List.filled(12, '10×132.3 lbs').join('  ');
    for (final theme in AppTheme.values) {
      OmniTheme.activeTheme = theme;
      final content = ShareCardContent(
        title: 'Push Day',
        dateLine: 'Nov 29 at 6:05 PM',
        tiles: const [
          ShareCardTile('TIME', '10h 59m'),
          ShareCardTile('SETS', '999'),
          ShareCardTile('VOLUME', '99999.9 lbs'),
        ],
        rows: [for (var i = 0; i < 8; i++) ShareCardRow(longName, items)],
        moreLine: '+3 more',
        footer: 'OmniTrain',
        hasLoggedWork: true,
        heroIndex: 2,
      );
      await pumpCard(tester, content);
      expect(tester.takeException(), isNull, reason: theme.name);
      expect(
        tester.getSize(find.byType(SessionShareCard)),
        const Size(SessionShareCard.logicalWidth, 622),
        reason: theme.name,
      );
    }
  });
}
