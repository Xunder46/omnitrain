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
        reason: 'S-35130 (${theme.name}): tile value must be primary',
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
}
