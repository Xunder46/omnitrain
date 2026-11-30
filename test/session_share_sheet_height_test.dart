import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/core/constants/omni_theme.dart';
import 'package:omnitrain/core/services/share_image_gateway.dart';
import 'package:omnitrain/core/utils/share_card_content.dart';
import 'package:omnitrain/core/utils/share_card_new_best.dart';
import 'package:omnitrain/widgets/share/session_new_best_card.dart';
import 'package:omnitrain/widgets/share/session_share_card.dart';
import 'package:omnitrain/widgets/share/session_share_sheet.dart';

/// Plan 351d S-35404 and S-35406: the sheet captures the readout card at its
/// own height, and its preview ratio follows the card on show. No repository:
/// the sheet is built from hand-made content.

class _Gateway implements ShareImageGateway {
  final calls = <Uint8List>[];
  @override
  Future<bool> sharePng({
    required String fileName,
    required Uint8List bytes,
    Rect? origin,
  }) async {
    calls.add(bytes);
    return true;
  }
}

ShareCardContent _content(int rows) => ShareCardContent(
  title: 'Push Day',
  dateLine: 'Nov 29 at 6:05 PM',
  tiles: const [
    ShareCardTile('TIME', '1h 2m'),
    ShareCardTile('SETS', '12'),
    ShareCardTile('VOLUME', '1080 kg'),
  ],
  rows: [
    for (var i = 1; i <= rows; i++) ShareCardRow('Exercise $i', '10×60 kg'),
  ],
  moreLine: null,
  footer: 'OmniTrain',
  hasLoggedWork: true,
  heroIndex: 2,
);

const _newBest = NewBestContent(
  title: 'Push Day',
  dateLine: 'Nov 29 at 6:05 PM',
  badge: 'New best',
  exerciseName: 'Bench Press',
  heroValue: '132 kg',
  heroLabel: 'est. 1RM',
  wasLine: 'was 120 kg',
  alsoLine: null,
  tiles: [ShareCardTile('TIME', '1h 2m'), ShareCardTile('SETS', '12')],
  footer: 'OmniTrain',
);

Future<void> _pumpSheet(
  WidgetTester tester,
  _Gateway gateway,
  ShareCardContent content, {
  NewBestContent? newBest,
}) async {
  tester.view.physicalSize = const Size(1170, 2532);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SessionShareSheet(
          content: content,
          newBestContent: newBest,
          gateway: gateway,
          fileName: 'omnitrain-workout.png',
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => OmniTheme.activeTheme = AppTheme.obsidianVolt);
  tearDown(() => OmniTheme.activeTheme = AppTheme.abyssalNeon);

  testWidgets('S-35404 a six-exercise card is captured 1080 x 1608', (
    tester,
  ) async {
    final gateway = _Gateway();
    await _pumpSheet(tester, gateway, _content(6));
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const Key('share_sheet_share_image')));
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 1500));
    });
    await tester.pumpAndSettle();
    expect(gateway.calls, hasLength(1));
    late ui.Image image;
    await tester.runAsync(() async {
      final codec = await ui.instantiateImageCodec(gateway.calls.single);
      image = (await codec.getNextFrame()).image;
    });
    // 450 + 2 rows x 43 = 536 logical px, at 3x.
    expect(image.width, 1080);
    expect(image.height, 1608);
    image.dispose();
  });

  testWidgets('S-35406 the preview ratio follows the card on show', (
    tester,
  ) async {
    final gateway = _Gateway();
    await _pumpSheet(tester, gateway, _content(6), newBest: _newBest);

    // The preview box (not the scaled card inside it) sets the ratio.
    double previewRatio(Type card) {
      final box = tester.getSize(
        find.ancestor(
          of: find.byType(card),
          matching: find.byType(AspectRatio),
        ),
      );
      return box.height / box.width;
    }

    // Opens on New best: the fixed 4:5 card.
    expect(
      previewRatio(SessionNewBestCard),
      closeTo(
        SessionNewBestCard.logicalHeight / SessionNewBestCard.logicalWidth,
        0.001,
      ),
    );

    await tester.tap(find.text('Workout'));
    await tester.pumpAndSettle();
    expect(
      previewRatio(SessionShareCard),
      closeTo(
        SessionShareCard.heightFor(_content(6)) / SessionShareCard.logicalWidth,
        0.001,
      ),
    );
    expect(tester.takeException(), isNull);
  });
}
