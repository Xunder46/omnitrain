// The Start screen's one line about the phone (plan 322, S-32202).
//
// Scenario mapping:
//   S-32202 300 dp, unknown or null: no status line, neither sentence
//   S-32202 300 dp, reachable: `Phone connected` (and the mirror)
//   S-32202 192 dp: the line fits, sits above the phone hint, Sync still taps
//   S-32202 300 dp: the status line is the last list item of the roomy layout
//   S-32208 300 dp: the waiting line reads the count and sits after the
//            problem line; without a waiting entry there is no line
//   S-32208 192 dp: the waiting line fits with everything at once
//
// Mock-first: a plain screen build, no channels, no real `Future.delayed`
// inside `testWidgets` (FakeAsync would hang on it). Explicit pumps only.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:omnitrain/watch/session/in_memory_watch_session_store.dart';
import 'package:omnitrain/watch/session/watch_session_engine.dart';
import 'package:omnitrain/watch/start/watch_phone_status.dart';
import 'package:omnitrain/watch/start/watch_routine_catalog.dart';
import 'package:omnitrain/watch/start/watch_session_start_paths.dart';
import 'package:omnitrain/watch/start/watch_start_screen.dart';

class _Paths extends WatchSessionStartPaths {
  _Paths(this._list, {required super.engine, required super.store});

  final List<WatchRoutine> _list;

  @override
  List<WatchRoutine> get routines => _list;
}

WatchRoutine _routine(String name) => WatchRoutine(
  routineId: name,
  name: name,
  updatedAt: DateTime.utc(2026),
  segments: const [],
);

class _Taps {
  int sync = 0;
  int nutrition = 0;
  int diagnostics = 0;
}

Future<_Taps> _open(
  WidgetTester tester,
  double side, {
  int routines = 4,
  bool everything = true,
  WatchPhoneStatus? phoneStatus,
  bool isSyncing = false,
  String? phoneProblem,
  String? syncNotice,
}) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = Size(side, side);
  addTearDown(tester.view.reset);
  final store = InMemoryWatchSessionStore();
  final engine = WatchSessionEngine(store, onEmit: (_) async {});
  final paths = _Paths(
    [for (var i = 0; i < routines; i++) _routine('Routine $i')],
    engine: engine,
    store: store,
  )..phoneReachable = everything;
  final taps = _Taps();
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(useMaterial3: true, brightness: Brightness.dark),
      home: WatchStartScreen(
        paths: paths,
        onRequestSync: () => taps.sync++,
        onOpenNutrition: () => taps.nutrition++,
        onOpenDiagnostics: everything ? () => taps.diagnostics++ : null,
        phoneStatus: phoneStatus,
        isSyncing: isSyncing,
        phoneProblem: phoneProblem,
        syncNotice: syncNotice,
      ),
    ),
  );
  await tester.pump();
  return taps;
}

Finder _button(String label) => find.ancestor(
  of: find.text(label),
  matching: find.byWidgetPredicate(
    (widget) => widget is FilledButton || widget is OutlinedButton,
  ),
);

/// True when [target] is built and its rect is fully inside the test's window
/// (the list builds cached items too, so "found" does not mean "on screen").
bool _onScreen(WidgetTester tester, Finder target) {
  final hits = target.evaluate();
  if (hits.isEmpty) return false;
  final side = tester.view.physicalSize.height / tester.view.devicePixelRatio;
  final rect = tester.getRect(target);
  return rect.top >= 0 && rect.bottom <= side;
}

/// Lets a scroll animation run out on the fake clock: a drag starts a ballistic
/// scroll that needs simulated time, never `pumpAndSettle`.
Future<void> _letScrollRest(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

/// Scrolls [target] into the list's viewport and then fully on screen: a
/// partly visible line can still be read, but a position comparison wants
/// everything measured the same way. Scrolls down first, then back up, so a
/// target above the current scroll reads again too.
Future<void> _reveal(WidgetTester tester, Finder target) async {
  for (var i = 0; i < 30 && !_onScreen(tester, target); i++) {
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -60));
    await _letScrollRest(tester);
  }
  for (var i = 0; i < 30 && !_onScreen(tester, target); i++) {
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 60));
    await _letScrollRest(tester);
  }
}

void main() {
  testWidgets('S-32202 300dp unknown and null say nothing', (tester) async {
    for (final status in const <WatchPhoneStatus?>[
      null,
      WatchPhoneStatus(WatchPhoneReachability.unknown),
    ]) {
      await _open(tester, 300, routines: 1, phoneStatus: status);
      expect(find.byKey(WatchStartScreen.phoneStatusKey), findsNothing);
      expect(find.text(WatchStartConnectionCopy.connectedLabel), findsNothing);
      expect(
        find.text(WatchStartConnectionCopy.unreachableLabel),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('S-32202 300dp reachable says Phone connected', (tester) async {
    await _open(
      tester,
      300,
      routines: 2,
      phoneStatus: const WatchPhoneStatus(WatchPhoneReachability.reachable),
    );

    await _reveal(tester, find.byKey(WatchStartScreen.phoneStatusKey));
    expect(find.byKey(WatchStartScreen.phoneStatusKey), findsOneWidget);
    expect(find.text(WatchStartConnectionCopy.connectedLabel), findsOneWidget);
    expect(find.text(WatchStartConnectionCopy.unreachableLabel), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('S-32202 300dp unreachable says Phone not reachable', (
    tester,
  ) async {
    await _open(
      tester,
      300,
      routines: 2,
      phoneStatus: const WatchPhoneStatus(WatchPhoneReachability.unreachable),
    );

    await _reveal(tester, find.byKey(WatchStartScreen.phoneStatusKey));
    expect(find.byKey(WatchStartScreen.phoneStatusKey), findsOneWidget);
    expect(
      find.text(WatchStartConnectionCopy.unreachableLabel),
      findsOneWidget,
    );
    expect(find.text(WatchStartConnectionCopy.connectedLabel), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'S-32202 192dp status line plus Sync, Log food, Diagnostics and the phone '
    'hint; the line is above the hint and Sync still taps',
    (tester) async {
      final taps = await _open(
        tester,
        192,
        everything: true,
        phoneStatus: const WatchPhoneStatus(WatchPhoneReachability.reachable),
      );

      expect(tester.takeException(), isNull, reason: 'no overflow');
      await _reveal(tester, find.byKey(WatchStartScreen.phoneStatusKey));
      await _reveal(tester, find.text(SearchOnPhoneHint.label));
      expect(
        tester.getTopLeft(find.byKey(WatchStartScreen.phoneStatusKey)).dy,
        lessThan(tester.getTopLeft(find.text(SearchOnPhoneHint.label)).dy),
        reason: 'the status line sits before the hint in the list',
      );
      expect(tester.takeException(), isNull);

      await _reveal(tester, _button(WatchStartScreen.syncLabel));
      await tester.tap(_button(WatchStartScreen.syncLabel));
      await tester.pump();
      expect(taps.sync, 1, reason: 'the status line does not cover it');
    },
  );

  testWidgets(
    'S-32202 300dp the status line is the last list item of the roomy layout',
    (tester) async {
      await _open(
        tester,
        300,
        routines: 2,
        phoneStatus: const WatchPhoneStatus(WatchPhoneReachability.reachable),
      );

      await _reveal(tester, find.byKey(WatchStartScreen.phoneStatusKey));
      expect(
        tester.getTopLeft(find.byKey(WatchStartScreen.phoneStatusKey)).dy,
        greaterThan(tester.getTopLeft(_button('Routine 1')).dy),
        reason: 'the status line comes after the second routine',
      );
      expect(tester.takeException(), isNull);
    },
  );

  group('S-32205 the Syncing row and the no-answer line (plan 322b)', () {
    testWidgets('S-32205 300dp syncing replaces the Sync button', (
      tester,
    ) async {
      await _open(tester, 300, routines: 2, isSyncing: true);

      final row = find.byKey(WatchStartScreen.syncingKey);
      // Plan 340 D-34005: the row is a lazy list item now, not a pinned
      // control — scroll it into view before reading it.
      await _reveal(tester, row);
      expect(row, findsOneWidget);
      expect(find.text(WatchStartConnectionCopy.syncingLabel), findsOneWidget);
      expect(
        find.text(WatchStartScreen.syncLabel),
        findsNothing,
        reason: 'the row takes the button’s place',
      );
      expect(
        find.descendant(
          of: row,
          matching: find.byType(CircularProgressIndicator),
        ),
        findsOneWidget,
        reason: 'the row carries its own spinner',
      );
      expect(tester.takeException(), isNull);

      final taps = await _open(tester, 300, routines: 2);
      expect(find.byKey(WatchStartScreen.syncingKey), findsNothing);
      await _reveal(tester, _button(WatchStartScreen.syncLabel));
      expect(_button(WatchStartScreen.syncLabel), findsOneWidget);
      await tester.tap(_button(WatchStartScreen.syncLabel));
      await tester.pump();
      expect(taps.sync, 1, reason: 'the button asks again once');
    });

    testWidgets(
      'S-32205 192dp the row and the button each appear in their state',
      (tester) async {
        await _open(tester, 192, routines: 2, isSyncing: true);
        expect(tester.takeException(), isNull, reason: 'no overflow');

        await _reveal(tester, find.byKey(WatchStartScreen.syncingKey));
        expect(find.byKey(WatchStartScreen.syncingKey), findsOneWidget);
        expect(find.text(WatchStartScreen.syncLabel), findsNothing);
        expect(tester.takeException(), isNull, reason: 'no overflow');

        await _open(tester, 192, routines: 2);
        await _reveal(tester, _button(WatchStartScreen.syncLabel));
        expect(_button(WatchStartScreen.syncLabel), findsOneWidget);
        expect(find.byKey(WatchStartScreen.syncingKey), findsNothing);
        expect(tester.takeException(), isNull, reason: 'no overflow');
      },
    );

    testWidgets('S-32205 the problem line, with and beside the status line', (
      tester,
    ) async {
      await _open(
        tester,
        300,
        routines: 2,
        phoneStatus: const WatchPhoneStatus(WatchPhoneReachability.reachable),
        phoneProblem: WatchStartConnectionCopy.syncNoAnswerLabel,
      );

      await _reveal(tester, find.byKey(WatchStartScreen.phoneProblemKey));
      expect(find.byKey(WatchStartScreen.phoneProblemKey), findsOneWidget);
      expect(
        find.text(WatchStartConnectionCopy.syncNoAnswerLabel),
        findsOneWidget,
      );
      await _reveal(tester, find.byKey(WatchStartScreen.phoneStatusKey));
      expect(
        tester.getTopLeft(find.byKey(WatchStartScreen.phoneProblemKey)).dy,
        greaterThan(
          tester.getTopLeft(find.byKey(WatchStartScreen.phoneStatusKey)).dy,
        ),
        reason: 'the problem line comes after the status line in the list',
      );
      expect(tester.takeException(), isNull);

      await _open(tester, 300, routines: 2);
      expect(find.byKey(WatchStartScreen.phoneProblemKey), findsNothing);
    });

    testWidgets('S-32205 everything at once, 192dp, no overflow', (
      tester,
    ) async {
      await _open(
        tester,
        192,
        everything: true,
        phoneStatus: const WatchPhoneStatus(WatchPhoneReachability.reachable),
        phoneProblem: WatchStartConnectionCopy.syncNoAnswerLabel,
        isSyncing: true,
      );
      expect(tester.takeException(), isNull, reason: 'no overflow');

      for (final line in [
        find.byKey(WatchStartScreen.phoneStatusKey),
        find.byKey(WatchStartScreen.phoneProblemKey),
        find.byKey(WatchStartScreen.syncingKey),
        find.text(WatchStartScreen.logFoodLabel),
        find.text(WatchStartScreen.diagnosticsLabel),
        find.text(SearchOnPhoneHint.label),
      ]) {
        await _reveal(tester, line);
        expect(line, findsOneWidget, reason: 'it can be scrolled into view');
      }
      expect(tester.takeException(), isNull, reason: 'no overflow');
    });

    testWidgets('S-32205 the row exposes one Syncing semantics label', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await _open(tester, 300, routines: 2, isSyncing: true);

      // Plan 340 D-34005: the row is a lazy list item now — reveal it first.
      await _reveal(tester, find.byKey(WatchStartScreen.syncingKey));
      final node = tester.getSemantics(find.byKey(WatchStartScreen.syncingKey));
      expect(node.label, 'Syncing');
      expect(
        find.bySemanticsLabel(RegExp(r'^Syncing…$')),
        findsNothing,
        reason: 'the spinner carries no separate reading',
      );
      semantics.dispose();
    });
  });

  group('S-32208 the waiting line (plan 322c)', () {
    testWidgets(
      'S-32208 300dp the line reads the count and sits after the problem '
      'line',
      (tester) async {
        await _open(
          tester,
          300,
          routines: 2,
          phoneStatus: const WatchPhoneStatus(WatchPhoneReachability.reachable),
          phoneProblem: WatchStartConnectionCopy.syncNoAnswerLabel,
          syncNotice: WatchStartConnectionCopy.waiting(2),
        );

        await _reveal(tester, find.byKey(WatchStartScreen.syncNoticeKey));
        expect(find.byKey(WatchStartScreen.syncNoticeKey), findsOneWidget);
        expect(
          find.text(WatchStartConnectionCopy.waiting(2)),
          findsOneWidget,
          reason: 'two logged sets are two entries waiting',
        );
        expect(
          tester.getTopLeft(find.byKey(WatchStartScreen.phoneProblemKey)).dy,
          lessThan(
            tester.getTopLeft(find.byKey(WatchStartScreen.syncNoticeKey)).dy,
          ),
          reason: 'the notice line comes after the problem line in the list',
        );
        await _reveal(tester, find.byKey(WatchStartScreen.phoneStatusKey));
        expect(
          tester.getTopLeft(find.byKey(WatchStartScreen.phoneStatusKey)).dy,
          lessThan(
            tester.getTopLeft(find.byKey(WatchStartScreen.phoneProblemKey)).dy,
          ),
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('S-32208 300dp nothing waiting says nothing', (tester) async {
      await _open(tester, 300, routines: 1);
      expect(find.byKey(WatchStartScreen.syncNoticeKey), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('S-32208 192dp the line fits with everything at once', (
      tester,
    ) async {
      await _open(
        tester,
        192,
        everything: true,
        phoneStatus: const WatchPhoneStatus(WatchPhoneReachability.reachable),
        phoneProblem: WatchStartConnectionCopy.syncNoAnswerLabel,
        isSyncing: true,
        syncNotice: WatchStartConnectionCopy.waiting(2),
      );
      expect(tester.takeException(), isNull, reason: 'no overflow');

      for (final line in [
        find.byKey(WatchStartScreen.phoneStatusKey),
        find.byKey(WatchStartScreen.phoneProblemKey),
        find.byKey(WatchStartScreen.syncNoticeKey),
        find.byKey(WatchStartScreen.syncingKey),
        find.text(WatchStartScreen.logFoodLabel),
        find.text(WatchStartScreen.diagnosticsLabel),
        find.text(SearchOnPhoneHint.label),
      ]) {
        await _reveal(tester, line);
        expect(line, findsOneWidget, reason: 'it can be scrolled into view');
      }
      expect(
        tester.getTopLeft(find.byKey(WatchStartScreen.syncNoticeKey)).dy,
        lessThan(tester.getTopLeft(find.text(SearchOnPhoneHint.label)).dy),
        reason: 'the notice line sits before the hint in the list',
      );
      expect(tester.takeException(), isNull, reason: 'no overflow');
    });
  });
}
