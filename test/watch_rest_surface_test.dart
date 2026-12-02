// Watch rest surface — the count-up, one Next, and the twin of the watchOS
// `WatchRestSurfaceTests.swift`.
//
// Plan: `docs/plans/2026-10-08-18b-watch-rest-count-up-plan.md`.
// Scenario mapping:
//   S-161 a rest counts up and survives the screen turning off → `S-161 ...`
//   S-162 Next ends the rest and returns to logging            → `S-162 ...`
//   S-163 logging ends a running rest first                    → `S-163 ...`
//
// A rest is a count-up with no length, and its elapsed is derived from the
// persisted row at the instant it is read: every case below moves a clock,
// never a ticker, which is what makes the screen-off case the same case as the
// on-screen one. The surface is built and pumped with `tester.pump`, never a
// real delay — FakeAsync never advances real time.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/core/sync_protocol/message_validator.dart';
import 'package:omnitrain/watch/logging/watch_logging_state.dart';
import 'package:omnitrain/watch/logging/watch_logging_screen.dart';
import 'package:omnitrain/watch/logging/watch_rest_screen.dart';
import 'package:omnitrain/watch/session/in_memory_watch_session_store.dart';
import 'package:omnitrain/watch/session/watch_records.dart';
import 'package:omnitrain/watch/session/watch_session_engine.dart';
import 'package:omnitrain/watch/session/watch_session_store.dart';
import 'package:omnitrain/watch/session/watch_timer_math.dart';
import 'package:omnitrain/watch/widgets/watch_controls.dart';
import 'package:omnitrain/watch/widgets/watch_screen_shape.dart';

/// Deterministic clock: the engine and the surface read time only through an
/// injected clock, so a "backgrounded" minute is a value, not a wait.
class _Clock {
  _Clock(this.now);

  DateTime now;

  DateTime call() => now;

  void advance(Duration delta) => now = now.add(delta);
}

Map<String, Object?> _slot(String id, List<String> capabilities) => {
  'sessionExerciseId': id,
  'exerciseId': 'ex-$id',
  'name': id,
  'capabilities': capabilities,
};

/// A running `rest` timer as the wire spells one: rest is a count-up, so it
/// carries no planned length (D-160).
Map<String, Object?> _runningRest(DateTime startedAt) => {
  'kind': 'rest',
  'state': 'running',
  'startedAt': utcIso(startedAt),
  'accumulatedPauseMs': 0,
};

/// One `timer_state` from the phone.
Map<String, Object?> _timerState(
  String sessionId, {
  required String messageId,
  required DateTime sentAt,
  required Map<String, Object?> timers,
}) => {
  'protocolVersion': SyncProtocolValidator.protocolVersion,
  'messageId': messageId,
  'sessionId': sessionId,
  'type': 'timer_state',
  'origin': 'phone',
  'sentAt': utcIso(sentAt),
  'payload': <String, Object?>{'timers': timers},
};

/// The rest events the surface's stops have emitted.
List<Map<String, Object?>> _emittedRests(List<Map<String, Object?>> emitted) {
  final rests = <Map<String, Object?>>[];
  for (final envelope in emitted) {
    if (envelope['type'] != 'observations_up') continue;
    final payload = (envelope['payload']! as Map).cast<String, Object?>();
    for (final event in payload['events']! as List) {
      final map = (event! as Map).cast<String, Object?>();
      if (map['kind'] == 'rest') rests.add(map);
    }
  }
  return rests;
}

void main() {
  late _Clock clock;
  late WatchSessionStore store;
  late WatchSessionEngine engine;
  late WatchLoggingState surface;
  late List<Map<String, Object?>> emitted;

  setUp(() async {
    clock = _Clock(DateTime.utc(2026, 10, 8, 10));
    store = InMemoryWatchSessionStore();
    emitted = <Map<String, Object?>>[];
    engine = WatchSessionEngine(store, clock: clock.call, onEmit: emitted.add);
    await engine.createSession(
      modality: 'resistance_lifting',
      exercises: [
        _slot('sx-bench', ['reps', 'sets', 'load']),
      ],
    );
    surface = WatchLoggingState(engine: engine, clock: clock.call);
  });

  group("S-161 / S-162 / S-163 the wrist's rest surface", () {
    test(
      'S-161 the rest elapsed counts up and survives the screen turning off',
      () async {
        await surface.log();
        expect(
          surface.isResting,
          isTrue,
          reason: 'logging a set starts a rest',
        );
        expect(
          surface.restElapsedSeconds(),
          0,
          reason: 'the rest starts at 0:00',
        );

        clock.advance(const Duration(seconds: 7));
        expect(
          surface.restElapsedSeconds(),
          7,
          reason: 'a count-up, not a countdown',
        );

        // Four minutes with the screen off, then a relaunch over the same store.
        clock.advance(const Duration(minutes: 3, seconds: 53));
        final relaunched = WatchSessionEngine(store, clock: clock.call);
        await relaunched.restore();
        final restored = WatchLoggingState(
          engine: relaunched,
          clock: clock.call,
        );

        expect(
          restored.isResting,
          isTrue,
          reason: 'the restore keeps the rest',
        );
        expect(
          restored.restElapsedSeconds(),
          240,
          reason: 'the elapsed is derived from the row, not from a ticker',
        );
      },
    );

    test('S-162 Next ends the rest at the tap instant', () async {
      await surface.log();
      clock.advance(const Duration(seconds: 30));
      expect(surface.restElapsedSeconds(), 30);

      await surface.endRest();

      expect(surface.isResting, isFalse, reason: 'Next returns to logging');
      expect(surface.restElapsedSeconds(), isNull);
      final rest = engine.timerFor(WatchTimerKind.rest)!;
      expect(
        rest.stoppedAt,
        clock.now,
        reason: 'the tap instant ends the rest',
      );
      expect(
        activeElapsedMs(rest, clock.now.add(const Duration(seconds: 40))),
        30000,
        reason: 'a stopped timer keeps the time it had reached',
      );
    });

    test('S-163 logging ends a running rest first', () async {
      await surface.log(); // set #1, rest #1 starts
      clock.advance(const Duration(seconds: 30));
      await surface.endRest(); // Next ends rest #1

      clock.advance(const Duration(seconds: 40)); // 10:01:10
      await surface.log(); // set #2, rest #2 starts
      final rest2StartedAt = engine.timerFor(WatchTimerKind.rest)!.startedAt;

      clock.advance(const Duration(seconds: 50)); // 10:02:00
      await surface.log(); // set #3, ends rest #2 first, starts rest #3

      final restRows = (await store.readAll()).timers
          .where((row) => row.kind == WatchTimerKind.rest)
          .toList();
      final stoppedRest2 = restRows.firstWhere(
        (row) => row.startedAt == rest2StartedAt && row.stoppedAt != null,
      );
      expect(
        stoppedRest2.stoppedAt,
        clock.now,
        reason:
            "logging the next set ends the running rest at that log's "
            'instant',
      );
      final newest = engine.timerFor(WatchTimerKind.rest)!;
      expect(newest.stoppedAt, isNull, reason: 'the follow-on rest is running');
      expect(newest.startedAt, isNot(rest2StartedAt));
      expect(
        restRows.map((row) => row.startedAt).toSet().length,
        3,
        reason: 'one rest per logged set',
      );
      expect(
        engine.entries.length,
        5,
        reason:
            'three sets, plus the two rests their logs ended (D-219): the '
            'third rest is still running',
      );
    });

    test('a rest left over from a finished session shows nothing', () async {
      await surface.log();
      expect(surface.isResting, isTrue);

      await engine.finishSession();

      expect(surface.isResting, isFalse);
      expect(surface.restElapsedSeconds(), isNull);
    });
  });

  group("S-332 / S-336 the surface's own stop emits", () {
    test('S-332 Next emits once, and the stop again is silent', () async {
      await surface.log();
      clock.advance(const Duration(seconds: 70));
      await surface.endRest();

      final first = _emittedRests(emitted);
      expect(first, hasLength(1), reason: 'Next reports the rest it ended');
      expect(
        first.single['entryId'],
        endsWith('-rest'),
        reason: 'D-224 the row it was built from names it',
      );

      await surface.endRest();

      expect(
        _emittedRests(emitted),
        hasLength(1),
        reason: 'a rest that has already ended ends once',
      );
      expect(
        (await store.readAll()).observations.where(
          (row) => row.kind == WatchObservationKind.rest,
        ),
        hasLength(1),
        reason: 'and nothing was written a second time',
      );
    });

    test(
      'S-336 a rest the phone started and the wrist ends still travels',
      () async {
        await surface.log(); // A at T0, and the wrist's own rest with it
        final entryId = engine.observations.single.entryId;
        final sessionId = engine.session!.sessionId;
        final t0 = clock.now;

        // The phone's rest, started at T0+8s, arriving at T0+10s: the wrist's own
        // row is superseded by the row the phone owns.
        clock.advance(const Duration(seconds: 10));
        await engine.applyMessage(
          _timerState(
            sessionId,
            messageId: 'msg-phone-rest',
            sentAt: clock.now,
            timers: {'rest': _runningRest(t0.add(const Duration(seconds: 8)))},
          ),
        );
        emitted.clear();

        clock.advance(const Duration(seconds: 30));
        await surface.endRest();

        final rests = _emittedRests(emitted);
        expect(
          rests,
          hasLength(1),
          reason: 'the wrist ended it, so it travels',
        );
        expect(
          rests.single['afterEntryId'],
          entryId,
          reason: 'D-221 is positional: it does not care who started the rest',
        );
        expect(
          rests.single['startedAt'],
          utcIso(t0.add(const Duration(seconds: 8))),
          reason: "the adopted row's own start",
        );
        expect(
          rests.single['endedAt'],
          utcIso(t0.add(const Duration(seconds: 40))),
        );
      },
    );
  });

  group('the rest surface renders', () {
    testWidgets('the elapsed and exactly one control, Next', (tester) async {
      await surface.log();
      var nextTapped = false;

      await tester.pumpWidget(
        MaterialApp(
          home: WatchRestScreen(
            state: surface,
            onNext: () => nextTapped = true,
          ),
        ),
      );
      await tester.pump();

      expect(find.text('sx-bench · Set 1 done'), findsOneWidget);
      expect(find.text('0:00'), findsOneWidget);
      expect(find.text('Next'), findsOneWidget);
      expect(find.byType(FilledButton), findsOneWidget);
      expect(find.byType(OutlinedButton), findsNothing);
      expect(find.byType(TextButton), findsNothing);
      expect(find.byType(IconButton), findsNothing);

      clock.advance(const Duration(seconds: 7));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('0:07'), findsOneWidget);

      await tester.tap(find.text('Next'));
      await tester.pump();
      await tester.pump();
      expect(surface.isResting, isFalse);
      expect(nextTapped, isTrue);

      // Dispose the screen so its ticker does not outlive the test.
      await tester.pumpWidget(const SizedBox());
    });
  });

  // Plan 353b: on a round watch the primary button and the rest's top line sit
  // inside the face's inscribed square; a square or unknown screen is as before.
  group(
    'S-35310 a round watch keeps Log, Next and the rest line inside the circle',
    () {
      Future<void> open(
        WidgetTester tester,
        Widget screen, {
        bool? round,
      }) async {
        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(192, 192);
        addTearDown(tester.view.reset);
        final app = MaterialApp(home: screen);
        await tester.pumpWidget(
          round == null ? app : WatchScreenShape(isRound: round, child: app),
        );
        await tester.pump();
      }

      // 192 x 0.1464 = 28.1 dp from each edge on a round watch; the screens'
      // own 8 dp side padding on a square one.
      const roundWidth = 192 - 2 * 192 * WatchRoundInset.inscribedSideShare;
      const squareWidth = 192 - 2 * 8.0;

      for (final round in <bool?>[true, false, null]) {
        final width = round == true ? roundWidth : squareWidth;

        testWidgets('Log, shape ${round ?? 'unknown'}', (tester) async {
          await open(tester, WatchLoggingScreen(state: surface), round: round);
          final log = tester.getRect(find.byType(FilledButton));
          expect(log.width, closeTo(width, 0.5));
          expect(log.center.dx, closeTo(96, 0.5));
          await tester.pumpWidget(const SizedBox());
        });

        testWidgets('Next and the rest line, shape ${round ?? 'unknown'}', (
          tester,
        ) async {
          await surface.log();
          await open(
            tester,
            WatchRestScreen(state: surface, onNext: () {}),
            round: round,
          );
          final next = tester.getRect(find.byType(FilledButton));
          expect(next.width, closeTo(width, 0.5));
          final line = tester.getRect(find.text('sx-bench · Set 1 done'));
          expect(line.left, greaterThanOrEqualTo(96 - width / 2 - 0.5));
          expect(line.right, lessThanOrEqualTo(96 + width / 2 + 0.5));
          await tester.pumpWidget(const SizedBox());
        });
      }

      test('the round inset counts the side room a screen already gives', () {
        expect(192 * WatchRoundInset.inscribedSideShare, closeTo(28.1, 0.05));
        expect(
          (1 - 1 / math.sqrt2) / 2,
          closeTo(WatchRoundInset.inscribedSideShare, 0.0001),
        );
      });
    },
  );
}
