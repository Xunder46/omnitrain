// A round Wear watch lays its four Start buttons out as a diamond; a square or
// unknown screen keeps the 2 x 2 grid (plan 353a, S-35301..S-35305).
//
// Mock-first: an in-memory store, no real `Future.delayed`.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:omnitrain/watch/session/in_memory_watch_session_store.dart';
import 'package:omnitrain/watch/session/watch_session_engine.dart';
import 'package:omnitrain/watch/start/watch_modality_grid.dart';
import 'package:omnitrain/watch/start/watch_modality_start.dart';
import 'package:omnitrain/watch/start/watch_session_start_paths.dart';
import 'package:omnitrain/watch/start/watch_start_screen.dart';
import 'package:omnitrain/watch/widgets/watch_screen_shape.dart';

const List<String> _labels = ['Cardio', 'Resistance', 'Sports', 'Isometric'];

void _size(WidgetTester tester, double side) {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = Size(side, side);
  addTearDown(tester.view.reset);
}

/// The real Start screen on a [side] x [side] watch, round when [round] is set,
/// with no [WatchScreenShape] at all when [round] is null.
Future<void> _openStart(
  WidgetTester tester, {
  required bool? round,
  double side = 192,
}) async {
  _size(tester, side);
  final store = InMemoryWatchSessionStore();
  final engine = WatchSessionEngine(store, onEmit: (_) {});
  final paths = WatchSessionStartPaths(engine: engine, store: store);
  final Widget app = MaterialApp(
    theme: ThemeData(useMaterial3: true, brightness: Brightness.dark),
    home: WatchStartScreen(paths: paths),
  );
  await tester.pumpWidget(
    round == null ? app : WatchScreenShape(isRound: round, child: app),
  );
  await tester.pump();
}

/// The Material that paints the button whose label is [label].
Material _materialOf(WidgetTester tester, String label) =>
    tester.widget<Material>(
      find
          .ancestor(of: find.text(label), matching: find.byType(Material))
          .first,
    );

Rect _rectOf(WidgetTester tester, String label) => tester.getRect(
  find.ancestor(of: find.text(label), matching: find.byType(Material)).first,
);

void main() {
  group('S-35301 a round watch shows the diamond inside the circle', () {
    for (final side in <double>[192, 227]) {
      testWidgets('at $side dp', (tester) async {
        await _openStart(tester, round: true, side: side);

        for (final label in _labels) {
          expect(
            _materialOf(tester, label).shape,
            isA<CircleBorder>(),
            reason: '$label is a round button',
          );
        }
        final cardio = _rectOf(tester, 'Cardio').center;
        final resistance = _rectOf(tester, 'Resistance').center;
        final sports = _rectOf(tester, 'Sports').center;
        final isometric = _rectOf(tester, 'Isometric').center;
        expect(cardio.dy, lessThan(resistance.dy));
        expect(cardio.dy, lessThan(sports.dy));
        expect(resistance.dx, lessThan(cardio.dx));
        expect(sports.dx, greaterThan(cardio.dx));
        expect(isometric.dy, greaterThan(resistance.dy));
        expect((resistance.dy - sports.dy).abs(), lessThan(0.5));
        expect((cardio.dx - isometric.dx).abs(), lessThan(0.5));

        final face = Offset(side / 2, side / 2);
        for (final label in _labels) {
          final rect = _rectOf(tester, label);
          final farthest = (rect.center - face).distance + rect.width / 2;
          expect(
            farthest,
            lessThanOrEqualTo(side / 2),
            reason: '$label stays inside the $side dp circle',
          );
        }
        // Neighbours never touch.
        final diameter = _rectOf(tester, 'Cardio').width;
        expect((cardio - resistance).distance, greaterThan(diameter));
        expect(tester.takeException(), isNull);
      });
    }
  });

  testWidgets('S-35302 round: each button picks its own modality', (
    tester,
  ) async {
    _size(tester, 192);
    final picked = <WatchModalityCell>[];
    await tester.pumpWidget(
      WatchScreenShape(
        isRound: true,
        child: MaterialApp(
          home: Scaffold(body: WatchModalityStartGrid(onPick: picked.add)),
        ),
      ),
    );
    for (final label in _labels) {
      await tester.tap(find.text(label));
    }
    expect(picked, WatchModalityStart.cells);
  });

  testWidgets('S-35303 round: the buttons read the grid\'s sentences', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _openStart(tester, round: true);
    for (final label in _labels) {
      expect(
        find.bySemanticsLabel(WatchModalityStart.startSentence(label)),
        findsOneWidget,
      );
    }
    semantics.dispose();
  });

  group('S-35304 a square or unknown screen keeps the grid', () {
    for (final round in <bool?>[null, false]) {
      testWidgets('shape ${round ?? 'unknown'}', (tester) async {
        await _openStart(tester, round: round);
        for (final label in _labels) {
          final shape = _materialOf(tester, label).shape;
          expect(shape, isA<RoundedRectangleBorder>());
          expect(
            (shape! as RoundedRectangleBorder).borderRadius,
            BorderRadius.circular(WatchModalityStartGrid.cellCornerRadius),
          );
        }
        final cardio = _rectOf(tester, 'Cardio');
        final resistance = _rectOf(tester, 'Resistance');
        final sports = _rectOf(tester, 'Sports');
        // Two rows of two: Cardio beside Resistance, Sports under Cardio.
        expect(cardio.top, resistance.top);
        expect(sports.left, cardio.left);
        expect(sports.top, greaterThan(cardio.bottom));
        expect(cardio.width, greaterThan(cardio.height));
      });
    }
  });

  group('S-35305 unknown means square', () {
    testWidgets('no WatchScreenShape above reads as square', (tester) async {
      late bool round;
      await tester.pumpWidget(
        Builder(
          builder: (context) {
            round = WatchScreenShape.isRoundOf(context);
            return const SizedBox();
          },
        ),
      );
      expect(round, isFalse);
    });

    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel('test/wear_screen');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    test('a platform error reads as square', () async {
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => throw PlatformException(code: 'boom'),
      );
      expect(await readWearScreenRound(channel: channel), isFalse);
    });

    test('a missing plugin reads as square', () async {
      expect(await readWearScreenRound(channel: channel), isFalse);
    });

    test('the platform saying round reads as round', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'isRound');
        return true;
      });
      expect(await readWearScreenRound(channel: channel), isTrue);
    });
  });

  test('the diamond geometry at 192 dp is the plan\'s (D-35304)', () {
    expect(192 * WatchModalityStartGrid.diamondButtonShare, closeTo(64, 0.01));
    expect(192 * WatchModalityStartGrid.diamondOffsetShare, closeTo(49, 0.01));
    // Neighbours' centres are offset * sqrt(2) apart, more than a diameter.
    expect(49 * math.sqrt2, greaterThan(64));
  });
}
