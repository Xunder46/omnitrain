// The Wear rest screen's always-on (ambient) look and the shell that feeds it,
// plan 336b (D-33610 and D-33611).
//
//   S-33618 the rest screen: `ambient` null keeps the m:ss clock and the filled
//     Next; a true flag dims to `N min` on black with an outlined Next; a flip
//     back restores the clock; Next still ends the rest; a tick inside one
//     minute does not redraw the minute; the spoken value is unchanged
//   S-33619 the shell: a source answering true dims the shell's rest; no
//     source keeps it as before; a stream change false brings the clock back
//
// Mock-first: an in-memory store, a fake clock, a fake source and a fake
// haptics; never a real-clock threshold. The harness is copied from
// `test/wear_rest_ping_cap_test.dart` and `test/wear_rest_alarm_test.dart`,
// not imported from them. `testWidgets` with explicit pumps only — the screen
// owns a 1 s periodic ticker, so `pumpAndSettle` is never used, and the
// harness is built inside each test body, never in `setUp`: a harness made
// outside the fake-async zone has futures that never complete under
// `testWidgets`. Each screen or shell is disposed at the end of its test with
// a `SizedBox` pump so its ticker does not outlive the test.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain_watch_link/omnitrain_watch_link.dart';

import 'package:omnitrain/core/services/diagnostics_log.dart';
import 'package:omnitrain/core/services/diagnostics_storage.dart';
import 'package:omnitrain/watch/ambient/watch_ambient.dart';
import 'package:omnitrain/watch/app/wear_app.dart';
import 'package:omnitrain/watch/app/wear_watch_transport.dart';
import 'package:omnitrain/watch/logging/watch_logging_screen.dart';
import 'package:omnitrain/watch/logging/watch_logging_state.dart';
import 'package:omnitrain/watch/logging/watch_metric_stepping.dart';
import 'package:omnitrain/watch/logging/watch_rest_labels.dart';
import 'package:omnitrain/watch/logging/watch_rest_screen.dart';
import 'package:omnitrain/watch/logging/watch_timer_haptics.dart';
import 'package:omnitrain/watch/nutrition/watch_nutrition_state.dart';
import 'package:omnitrain/watch/session/in_memory_watch_session_store.dart';
import 'package:omnitrain/watch/session/watch_records.dart';
import 'package:omnitrain/watch/session/watch_session_engine.dart';
import 'package:omnitrain/watch/start/watch_session_start_paths.dart';
import 'package:omnitrain/watch/start/watch_sync_orchestrator.dart';
import 'package:omnitrain/watch/widgets/watch_personal_record_banner.dart';
import 'package:omnitrain/watch/widgets/watch_spoken_text.dart';

const MethodChannel _methods = MethodChannel('omnitrain/watch_link/methods');
const EventChannel _events = EventChannel('omnitrain/watch_link/events');

TestDefaultBinaryMessenger get _messenger =>
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

/// Deterministic clock. The rest's elapsed is derived from this, so the count
/// up moves only when the test moves it — never a real-clock threshold.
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

DiagnosticsLog _log(_Clock clock) =>
    DiagnosticsLog(storage: InMemoryDiagnosticsStorage(), clock: clock.call);

/// Records what the surface asked the haptic channel to play, so the Next tap's
/// cue is counted rather than played at a real device.
class _RecordingHaptics implements WatchHaptics {
  final List<WatchTimerMilestone> played = [];

  int restPings = 0;

  @override
  void play(WatchTimerMilestone milestone) {
    played.add(milestone);
  }

  @override
  void playRestPing() {
    restPings++;
  }

  @override
  void playPersonalRecord() {}

  int logged = 0;
  int nexts = 0;
  int finishes = 0;

  @override
  void playLogged() => logged++;

  @override
  void playNext() => nexts++;

  @override
  void playFinished() => finishes++;

  @override
  void playDetent() {}
}

/// A fake ambient source for the shell: `current` answers a settable bool at
/// once, and the test pushes changes onto the broadcast stream.
class _FakeAmbient implements WatchAmbientSource {
  _FakeAmbient(this.answer);

  bool answer;

  final StreamController<bool> _controller = StreamController<bool>.broadcast();

  @override
  Future<bool> current() => Future<bool>.value(answer);

  @override
  Stream<bool> changes() => _controller.stream;

  void change(bool value) => _controller.add(value);
}

/// A `ValueListenable<bool>` the test drives, which counts the listeners the
/// screen adds and drops, so a listener never moved on and a listener left
/// behind on dispose are both visible (plan 336b, the didUpdateWidget and
/// dispose mutants).
class _CountedNotifiers implements ValueListenable<bool> {
  _CountedNotifiers(this.value);

  @override
  bool value;

  final List<VoidCallback> _listeners = [];
  int added = 0;
  int removed = 0;

  /// Notifies the listeners still held, as a flag change would.
  void set(bool newValue) {
    value = newValue;
    for (final listener in List<VoidCallback>.of(_listeners)) {
      listener();
    }
  }

  @override
  void addListener(VoidCallback listener) {
    added++;
    _listeners.add(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    if (_listeners.remove(listener)) removed++;
  }
}

/// A shell ambient source whose stream counts its cancellations, so a shell
/// that never drops the ambient subscription is visible (plan 336b).
class _CancelCountingAmbient implements WatchAmbientSource {
  int cancels = 0;

  late final StreamController<bool> _changes =
      StreamController<bool>.broadcast(onCancel: () => cancels++);

  @override
  Future<bool> current() async => true;

  @override
  Stream<bool> changes() => _changes.stream;
}

/// A rest state that counts how often the screen read `restLabels`, so a build
/// of the rest screen is counted without touching the widget tree (plan 336b,
/// the redraw-rule mutants).
class _CountingState extends WatchLoggingState {
  _CountingState({
    required super.engine,
    super.clock,
    super.units,
    super.diagnostics,
  });

  int reads = 0;

  @override
  WatchRestLabels get restLabels {
    reads++;
    return super.restLabels;
  }
}

void main() {
  setUp(() {
    _messenger.setMockMethodCallHandler(_methods, (call) async {
      return switch (call.method) {
        'status' => <String, Object?>{
          'supported': true,
          'paired': true,
          'appInstalled': true,
          'activated': true,
          'reachable': false,
        },
        _ => null,
      };
    });
    _messenger.setMockStreamHandler(
      _events,
      MockStreamHandler.inline(
        onListen: (arguments, events) {},
        onCancel: (arguments) {},
      ),
    );
  });

  tearDown(() {
    _messenger.setMockMethodCallHandler(_methods, null);
    _messenger.setMockStreamHandler(_events, null);
  });

  group('S-33618 the dimmed rest screen', () {
    late _Clock clock;
    late _RecordingHaptics haptics;
    late DiagnosticsLog log;
    late WatchLoggingState surface;

    /// Logs one set, moves the clock so the rest has run [seconds], and pumps
    /// the rest screen with the given ambient flag.
    Future<void> restAt(
      WidgetTester tester,
      int seconds, {
      ValueListenable<bool>? ambient,
      VoidCallback? onNext,
      ThemeData? theme,
    }) async {
      final engine = WatchSessionEngine(
        InMemoryWatchSessionStore(),
        clock: clock.call,
      );
      await engine.createSession(
        modality: 'resistance_lifting',
        exercises: [_slot('sx-bench', ['reps', 'sets', 'load'])],
      );
      surface = WatchLoggingState(
        engine: engine,
        clock: clock.call,
        units: const WatchUnitPreferences(restPingSeconds: 30),
        diagnostics: log,
      );
      await surface.log();
      clock.advance(Duration(seconds: seconds));
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: WatchRestScreen(
            state: surface,
            haptics: haptics,
            onNext: onNext ?? () {},
            ambient: ambient,
          ),
        ),
      );
      await tester.pump();
    }

    setUp(() {
      clock = _Clock(DateTime.utc(2026, 11, 29, 9));
      haptics = _RecordingHaptics();
      log = _log(clock);
    });

    testWidgets('S-33618: with no ambient flag the clock reads m:ss with a '
        'filled Next', (tester) async {
      await restAt(tester, 125);

      expect(find.text('2:05'), findsOneWidget, reason: 'S-33618');
      expect(find.byType(FilledButton), findsOneWidget, reason: 'S-33618');
      expect(find.byType(OutlinedButton), findsNothing, reason: 'S-33618');

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('S-33618: a true flag dims to `2 min` on black with an '
        'outlined Next', (tester) async {
      final ambient = ValueNotifier<bool>(true);
      await restAt(tester, 125, ambient: ambient);

      expect(find.text('2 min'), findsOneWidget, reason: 'S-33618');
      expect(find.text('2:05'), findsNothing, reason: 'S-33618');
      expect(find.byType(FilledButton), findsNothing, reason: 'S-33618');
      expect(find.widgetWithText(OutlinedButton, 'Next'), findsOneWidget,
          reason: 'S-33618');
      final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
      expect(scaffold.backgroundColor, Colors.black, reason: 'S-33618');

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('S-33618: the flag going false restores the clock, the filled '
        'button and the theme surface, and true dims again', (tester) async {
      final ambient = ValueNotifier<bool>(true);
      await restAt(tester, 125, ambient: ambient);
      expect(find.text('2 min'), findsOneWidget, reason: 'S-33618');

      ambient.value = false;
      await tester.pump();

      expect(find.text('2:05'), findsOneWidget, reason: 'S-33618');
      expect(find.byType(FilledButton), findsOneWidget, reason: 'S-33618');
      expect(find.byType(OutlinedButton), findsNothing, reason: 'S-33618');
      final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
      expect(
        scaffold.backgroundColor,
        Theme.of(tester.element(find.byType(Scaffold))).colorScheme.surface,
        reason: 'S-33618',
      );

      ambient.value = true;
      await tester.pump();

      expect(find.text('2 min'), findsOneWidget, reason: 'S-33618');
      expect(tester.widget<Scaffold>(find.byType(Scaffold)).backgroundColor,
          Colors.black, reason: 'S-33618');
      expect(find.byType(OutlinedButton), findsOneWidget, reason: 'S-33618');

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('S-33618: in ambient, Next still ends the rest',
        (tester) async {
      var nexts = 0;
      final ambient = ValueNotifier<bool>(true);
      await restAt(
        tester,
        125,
        ambient: ambient,
        onNext: () => nexts++,
      );

      await tester.tap(find.byType(OutlinedButton));
      await tester.pump();
      await tester.pump();

      expect(nexts, 1, reason: 'S-33618');
      expect(surface.isResting, isFalse, reason: 'S-33618');

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('S-33618: in ambient, a tick inside one minute redraws no '
        'new minute and the minute boundary does', (tester) async {
      final ambient = ValueNotifier<bool>(true);
      await restAt(tester, 125, ambient: ambient);

      // Ten one-second ticks inside the same minute (125 s .. 134 s): the
      // clock keeps its whole minutes and nothing throws.
      for (var i = 0; i < 10; i++) {
        clock.advance(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
      }
      expect(find.text('2 min'), findsOneWidget, reason: 'S-33618');
      expect(tester.takeException(), isNull, reason: 'S-33618');

      // On to 179 s, still minute 2.
      clock.advance(const Duration(seconds: 44));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('2 min'), findsOneWidget, reason: 'S-33618');

      // Across the boundary, 179 s -> 180 s: minute 3.
      clock.advance(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('3 min'), findsOneWidget, reason: 'S-33618');

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('S-33618: in ambient the spoken value is unchanged',
        (tester) async {
      final ambient = ValueNotifier<bool>(true);
      await restAt(tester, 125, ambient: ambient);

      final semantics = tester.widget<Semantics>(
        find.byWidgetPredicate(
          (widget) => widget is Semantics && widget.properties.label == 'Rest time',
        ),
      );
      expect(
        semantics.properties.value,
        WatchSpokenText.duration(seconds: 125),
        reason: 'S-33618',
      );

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('S-33618: a replaced ambient notifier is dropped by the screen '
        'and the new one is the one listened to', (tester) async {
      final old = _CountedNotifiers(false);
      await restAt(tester, 125, ambient: old);
      expect(find.text('2:05'), findsOneWidget, reason: 'S-33618');

      // The same position gets a new notifier, so the same State is reused and
      // `didUpdateWidget` decides who is listened to.
      final fresh = _CountedNotifiers(true);
      await tester.pumpWidget(
        MaterialApp(
          home: WatchRestScreen(
            state: surface,
            haptics: haptics,
            onNext: () {},
            ambient: fresh,
          ),
        ),
      );
      await tester.pump();

      expect(find.text('2 min'), findsOneWidget, reason: 'S-33618');
      expect(find.text('2:05'), findsNothing, reason: 'S-33618');
      expect(find.byType(FilledButton), findsNothing, reason: 'S-33618');
      expect(old.added - old.removed, 0, reason: 'S-33618');
      expect(fresh.added - fresh.removed, 1, reason: 'S-33618');

      // The old notifier's changes move nothing: the new one is listened to.
      old.set(true);
      await tester.pump();
      expect(find.text('2 min'), findsOneWidget, reason: 'S-33618');
      old.set(false);
      await tester.pump();
      expect(find.text('2 min'), findsOneWidget, reason: 'S-33618');

      // The new one going false restores the clock.
      fresh.set(false);
      await tester.pump();
      expect(find.text('2:05'), findsOneWidget, reason: 'S-33618');

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });

    testWidgets('S-33618: the screen leaves no ambient listener behind on '
        'dispose', (tester) async {
      final ambient = _CountedNotifiers(false);
      await restAt(tester, 125, ambient: ambient);
      expect(ambient.added - ambient.removed, 1, reason: 'S-33618');

      await tester.pumpWidget(const SizedBox());
      await tester.pump();

      expect(ambient.added, greaterThan(0), reason: 'S-33618');
      expect(ambient.added, ambient.removed, reason: 'S-33618');
    });

    testWidgets('S-33618: the label keeps the theme colour when lit and the '
        'variant colour when dimmed', (tester) async {
      final theme = ThemeData(
        colorScheme: const ColorScheme.dark(
          onSurface: Color(0xFFFFFFFF),
          onSurfaceVariant: Color(0xFF888888),
        ),
      );
      final ambient = ValueNotifier<bool>(false);
      await restAt(tester, 125, ambient: ambient, theme: theme);
      final context = tester.element(find.byType(WatchRestScreen));
      final styles = Theme.of(context).textTheme;
      final variant = Theme.of(context).colorScheme.onSurfaceVariant;
      final label = surface.restLabels.now;
      expect(find.text(label), findsOneWidget, reason: 'S-33618');
      Color? labelColour() =>
          tester.widget<Text>(find.text(label)).style?.color;

      expect(labelColour(), styles.labelMedium?.color, reason: 'S-33618');
      expect(labelColour(), isNot(variant), reason: 'S-33618');

      ambient.value = true;
      await tester.pump();
      expect(labelColour(), variant, reason: 'S-33618');

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });

    testWidgets('S-33618: the clock is onSurface when lit and '
        'onSurfaceVariant when dimmed', (tester) async {
      final theme = ThemeData(
        colorScheme: const ColorScheme.dark(
          onSurface: Color(0xFFFFFFFF),
          onSurfaceVariant: Color(0xFF888888),
        ),
      );
      final ambient = ValueNotifier<bool>(false);
      await restAt(tester, 125, ambient: ambient, theme: theme);
      final context = tester.element(find.byType(WatchRestScreen));
      final scheme = Theme.of(context).colorScheme;
      expect(scheme.onSurface, isNot(scheme.onSurfaceVariant), reason: 'S-33618');
      Color? clockColour() =>
          tester.widget<Text>(find.text('2:05')).style?.color;
      expect(clockColour(), scheme.onSurface, reason: 'S-33618');

      ambient.value = true;
      await tester.pump();
      expect(find.text('2 min'), findsOneWidget, reason: 'S-33618');
      expect(
        tester.widget<Text>(find.text('2 min')).style?.color,
        scheme.onSurfaceVariant,
        reason: 'S-33618',
      );

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });

    testWidgets('S-33618: dimmed, the ticks inside one minute build nothing '
        'and the minute boundary builds exactly once', (tester) async {
      final engine = WatchSessionEngine(
        InMemoryWatchSessionStore(),
        clock: clock.call,
      );
      await engine.createSession(
        modality: 'resistance_lifting',
        exercises: [_slot('sx-bench', ['reps', 'sets', 'load'])],
      );
      final counting = _CountingState(
        engine: engine,
        clock: clock.call,
        units: const WatchUnitPreferences(restPingSeconds: 30),
        diagnostics: log,
      );
      await counting.log();
      clock.advance(const Duration(seconds: 125));
      final ambient = ValueNotifier<bool>(true);
      await tester.pumpWidget(
        MaterialApp(
          home: WatchRestScreen(
            state: counting,
            haptics: haptics,
            onNext: () {},
            ambient: ambient,
          ),
        ),
      );
      await tester.pump();
      expect(find.text('2 min'), findsOneWidget, reason: 'S-33618');
      final built = counting.reads;
      expect(built, greaterThan(0), reason: 'S-33618');

      // Rest 126 s .. 135 s: ten ticks, none crosses the minute.
      for (var i = 0; i < 10; i++) {
        clock.advance(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
      }
      expect(counting.reads, built, reason: 'S-33618');

      // Rest 136 s .. 179 s: still minute 2.
      for (var i = 0; i < 44; i++) {
        clock.advance(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
      }
      expect(counting.reads, built, reason: 'S-33618');
      expect(find.text('2 min'), findsOneWidget, reason: 'S-33618');

      // Rest 180 s: minute 3, one build, new text.
      clock.advance(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(counting.reads, built + 1, reason: 'S-33618');
      expect(find.text('3 min'), findsOneWidget, reason: 'S-33618');

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });

    testWidgets('S-33618: not dimmed, every tick builds the clock',
        (tester) async {
      final engine = WatchSessionEngine(
        InMemoryWatchSessionStore(),
        clock: clock.call,
      );
      await engine.createSession(
        modality: 'resistance_lifting',
        exercises: [_slot('sx-bench', ['reps', 'sets', 'load'])],
      );
      final counting = _CountingState(
        engine: engine,
        clock: clock.call,
        units: const WatchUnitPreferences(restPingSeconds: 30),
        diagnostics: log,
      );
      await counting.log();
      clock.advance(const Duration(seconds: 125));
      final ambient = ValueNotifier<bool>(false);
      await tester.pumpWidget(
        MaterialApp(
          home: WatchRestScreen(
            state: counting,
            haptics: haptics,
            onNext: () {},
            ambient: ambient,
          ),
        ),
      );
      await tester.pump();
      final built = counting.reads;
      expect(built, greaterThan(0), reason: 'S-33618');

      for (var i = 0; i < 10; i++) {
        clock.advance(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
      }
      expect(counting.reads, built + 10, reason: 'S-33618');
      expect(find.text('2:15'), findsOneWidget, reason: 'S-33618');

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });

    testWidgets('S-33618: the record banner is built only while not dimmed',
        (tester) async {
      // No ambient flag at all: the banner is in the tree.
      await restAt(tester, 125);
      expect(find.byType(WatchPersonalRecordBanner), findsOneWidget,
          reason: 'S-33618');

      // A false flag: still lit, still there.
      final ambient = ValueNotifier<bool>(false);
      await restAt(tester, 125, ambient: ambient);
      expect(find.byType(WatchPersonalRecordBanner), findsOneWidget,
          reason: 'S-33618');

      // Dimmed: an accent fill has no place in the always-on display.
      ambient.value = true;
      await tester.pump();
      expect(find.byType(WatchPersonalRecordBanner), findsNothing,
          reason: 'S-33618');

      // Lit again: the banner is back.
      ambient.value = false;
      await tester.pump();
      expect(find.byType(WatchPersonalRecordBanner), findsOneWidget,
          reason: 'S-33618');

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });

    testWidgets('S-34002 the rest screen shows the Rest caption above the '
        'effort name', (tester) async {
      await restAt(tester, 125);

      final caption = tester.widget<Text>(
        find.byKey(WatchRestScreen.restCaptionKey),
      );
      expect(caption.data, WatchRestSurfaceCopy.restCaption,
          reason: 'S-34002');
      // Apple's own word, spelled out so the constant cannot drift with it.
      expect(find.text('Rest'), findsOneWidget, reason: 'S-34002');
      final label = surface.restLabels.now;
      expect(find.text(label), findsOneWidget, reason: 'S-34002');
      final captionTop =
          tester.getRect(find.byKey(WatchRestScreen.restCaptionKey)).top;
      final labelTop = tester.getRect(find.text(label)).top;
      expect(captionTop, lessThan(labelTop), reason: 'S-34002');

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });

    testWidgets('S-34002 the Rest caption stays in the always-on look',
        (tester) async {
      final theme = ThemeData(
        colorScheme: const ColorScheme.dark(
          onSurface: Color(0xFFFFFFFF),
          onSurfaceVariant: Color(0xFF888888),
        ),
      );
      final ambient = ValueNotifier<bool>(true);
      await restAt(tester, 125, ambient: ambient, theme: theme);
      expect(find.text('2 min'), findsOneWidget, reason: 'S-34002');

      final caption = tester.widget<Text>(
        find.byKey(WatchRestScreen.restCaptionKey),
      );
      expect(caption.data, WatchRestSurfaceCopy.restCaption,
          reason: 'S-34002');
      final scheme =
          Theme.of(tester.element(find.byType(WatchRestScreen))).colorScheme;
      expect(caption.style?.color, scheme.onSurfaceVariant, reason: 'S-34002');

      ambient.value = false;
      await tester.pump();
      expect(find.byKey(WatchRestScreen.restCaptionKey), findsOneWidget,
          reason: 'S-34002');
      expect(find.text('2:05'), findsOneWidget, reason: 'S-34002');

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });

    testWidgets('S-34002 the caption colour is the muted one when not dimmed',
        (tester) async {
      final theme = ThemeData(
        colorScheme: const ColorScheme.dark(
          onSurface: Color(0xFFFFFFFF),
          onSurfaceVariant: Color(0xFF888888),
        ),
      );
      final ambient = ValueNotifier<bool>(false);
      await restAt(tester, 125, ambient: ambient, theme: theme);

      final caption = tester.widget<Text>(
        find.byKey(WatchRestScreen.restCaptionKey),
      );
      final scheme =
          Theme.of(tester.element(find.byType(WatchRestScreen))).colorScheme;
      expect(scheme.onSurface, isNot(scheme.onSurfaceVariant),
          reason: 'S-34002');
      expect(caption.style?.color, scheme.onSurfaceVariant, reason: 'S-34002');

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });
  });

  group('S-33619 the shell', () {
    // Built inside the test body, never in `setUp`: a harness made outside the
    // fake-async zone has futures that never complete under `testWidgets`.
    late _ShellHarness harness;

    Future<void> open(WidgetTester tester, {WatchAmbientSource? ambient}) async {
      harness = _ShellHarness();
      await tester.pumpWidget(harness.app(ambient: ambient));
      await _pumpSome(tester);
    }

    /// Opens the shell with a rest whose elapsed is exactly [seconds], held
    /// there by the injected clock: the row is paused, so its elapsed is
    /// `pausedAt - startedAt` off the clock alone, and it moves only when the
    /// test moves it — never a real-clock threshold. The row is never stopped,
    /// so the shell still reads a rest that is open. The rest ping is Off, so
    /// the shell's default haptics never arm the pending cue timers a ping
    /// would leave behind.
    Future<void> openResting(
      WidgetTester tester, {
      required _FakeAmbient source,
      required _Clock clock,
      required int seconds,
    }) async {
      harness = _ShellHarness(clock: clock.call);
      await tester.pumpWidget(harness.app(ambient: source, restPingSeconds: 0));
      await _pumpSome(tester);
      await harness.startSession();
      await harness.engine.startTimer(WatchTimerKind.rest);
      await harness.engine.pauseTimer(kind: WatchTimerKind.rest);
      await _holdRestAt(clock, harness, to: seconds, from: 0);
      await harness.poke(tester);
      await _pumpSome(tester);
    }

    testWidgets('S-33619: a source answering true dims the shell rest',
        (tester) async {
      await open(tester, ambient: _FakeAmbient(true));
      await harness.startSession();
      await harness.engine.startTimer(WatchTimerKind.rest);
      await harness.poke(tester);
      await _pumpSome(tester);

      expect(find.byType(WatchRestScreen), findsOneWidget, reason: 'S-33619');
      expect(find.widgetWithText(OutlinedButton, 'Next'), findsOneWidget,
          reason: 'S-33619');
      expect(find.byType(FilledButton), findsNothing, reason: 'S-33619');
      final clock = find.byWidgetPredicate(
        (widget) =>
            widget is Text &&
            RegExp(r'^\d+ min$').hasMatch(widget.data ?? ''),
      );
      expect(clock, findsOneWidget, reason: 'S-33619');

      await tester.pumpWidget(const SizedBox());
      await _pumpSome(tester);
    });

    testWidgets('S-33619: with no source the shell rest looks as before',
        (tester) async {
      await open(tester);
      await harness.startSession();
      await harness.engine.startTimer(WatchTimerKind.rest);
      await harness.poke(tester);
      await _pumpSome(tester);

      expect(find.byType(WatchRestScreen), findsOneWidget, reason: 'S-33619');
      expect(find.byType(FilledButton), findsOneWidget, reason: 'S-33619');
      expect(find.byType(OutlinedButton), findsNothing, reason: 'S-33619');
      final clock = find.byWidgetPredicate(
        (widget) =>
            widget is Text &&
            RegExp(r'^\d+:\d\d$').hasMatch(widget.data ?? ''),
      );
      expect(clock, findsOneWidget, reason: 'S-33619');

      await tester.pumpWidget(const SizedBox());
      await _pumpSome(tester);
    });

    testWidgets('S-33619: a stream change to false brings the clock back',
        (tester) async {
      final source = _FakeAmbient(true);
      await open(tester, ambient: source);
      await harness.startSession();
      await harness.engine.startTimer(WatchTimerKind.rest);
      await harness.poke(tester);
      await _pumpSome(tester);
      expect(find.byType(FilledButton), findsNothing, reason: 'S-33619');

      source.change(false);
      await _pumpSome(tester);

      expect(find.byType(FilledButton), findsOneWidget, reason: 'S-33619');
      expect(find.byType(OutlinedButton), findsNothing, reason: 'S-33619');
      final clock = find.byWidgetPredicate(
        (widget) =>
            widget is Text &&
            RegExp(r'^\d+:\d\d$').hasMatch(widget.data ?? ''),
      );
      expect(clock, findsOneWidget, reason: 'S-33619');

      await tester.pumpWidget(const SizedBox());
      await _pumpSome(tester);
    });

    testWidgets('S-33619: the shell stops listening to the source when it is '
        'torn down', (tester) async {
      final source = _CancelCountingAmbient();
      await open(tester, ambient: source);
      await harness.startSession();
      await harness.engine.startTimer(WatchTimerKind.rest);
      await harness.poke(tester);
      await _pumpSome(tester);
      expect(find.byType(WatchRestScreen), findsOneWidget, reason: 'S-33619');

      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();

      expect(source.cancels, 1, reason: 'S-33619');
    });

    testWidgets('S-33619: dimmed with a rest open, the one-second tick '
        'schedules no frame until the whole minute moves', (tester) async {
      final clock = _Clock(DateTime.utc(2026, 11, 29, 9));
      await openResting(
        tester,
        source: _FakeAmbient(true),
        clock: clock,
        seconds: 125,
      );
      expect(find.text('2 min'), findsOneWidget, reason: 'S-33619');

      // The first tick after the rest opened is the one that writes the whole
      // minute the shell holds while dimmed.
      await tester.binding.delayed(const Duration(seconds: 1));
      await tester.pump();

      // Rest 126 s .. 134 s, one second at a time: the minute is still 2, so
      // the shell's tick rebuilds nothing and schedules no frame.
      var elapsed = 125;
      for (var i = 0; i < 9; i++) {
        elapsed++;
        await _holdRestAt(clock, harness, to: elapsed, from: elapsed - 1);
        await tester.binding.delayed(const Duration(seconds: 1));
        expect(tester.binding.hasScheduledFrame, isFalse,
            reason: 'S-33619: the rest is at $elapsed s, still minute 2');
        await tester.pump();
      }
      expect(find.text('2 min'), findsOneWidget, reason: 'S-33619');

      // Across the boundary, 134 s -> 180 s: minute 3, the shell rebuilds.
      await _holdRestAt(clock, harness, to: 180, from: 134);
      await tester.binding.delayed(const Duration(seconds: 1));
      expect(tester.binding.hasScheduledFrame, isTrue,
          reason: 'S-33619: the whole minute moved to 3');
      await tester.pump();
      expect(find.text('3 min'), findsOneWidget, reason: 'S-33619');

      await tester.pumpWidget(const SizedBox());
      await _pumpSome(tester);
    });

    testWidgets('S-33619: not dimmed, the one-second tick schedules a frame '
        'every time and the clock keeps moving', (tester) async {
      final clock = _Clock(DateTime.utc(2026, 11, 29, 9));
      await openResting(
        tester,
        source: _FakeAmbient(false),
        clock: clock,
        seconds: 125,
      );
      expect(find.text('2:05'), findsOneWidget, reason: 'S-33619');

      await tester.binding.delayed(const Duration(seconds: 1));
      await tester.pump();

      var elapsed = 125;
      for (var i = 0; i < 9; i++) {
        elapsed++;
        await _holdRestAt(clock, harness, to: elapsed, from: elapsed - 1);
        await tester.binding.delayed(const Duration(seconds: 1));
        expect(tester.binding.hasScheduledFrame, isTrue,
            reason: 'S-33619: the rest is at $elapsed s, not dimmed');
        await tester.pump();
      }
      expect(find.text('2:14'), findsOneWidget, reason: 'S-33619');

      await tester.pumpWidget(const SizedBox());
      await _pumpSome(tester);
    });

    testWidgets('S-33619: after the dimmed shell leaves ambient the next tick '
        'schedules a frame again and the clock is back', (tester) async {
      final clock = _Clock(DateTime.utc(2026, 11, 29, 9));
      final source = _FakeAmbient(true);
      await openResting(
        tester,
        source: source,
        clock: clock,
        seconds: 125,
      );
      expect(find.text('2 min'), findsOneWidget, reason: 'S-33619');

      await tester.binding.delayed(const Duration(seconds: 1));
      await tester.pump();

      source.change(false);
      await _pumpSome(tester);
      expect(find.text('2:05'), findsOneWidget, reason: 'S-33619');

      await _holdRestAt(clock, harness, to: 126, from: 125);
      await tester.binding.delayed(const Duration(seconds: 1));
      expect(tester.binding.hasScheduledFrame, isTrue, reason: 'S-33619');
      await tester.pump();
      expect(find.text('2:06'), findsOneWidget, reason: 'S-33619');

      await tester.pumpWidget(const SizedBox());
      await _pumpSome(tester);
    });
  });
}

/// Moves the open rest's elapsed to exactly [to] seconds: the row is resumed,
/// the injected clock moves [to]-[from], and the row is paused again, so the
/// new `pausedAt - startedAt` is the elapsed — every stamp off the injected
/// clock, none off the real one.
Future<void> _holdRestAt(
  _Clock clock,
  _ShellHarness harness, {
  required int to,
  required int from,
}) async {
  await harness.engine.resumeTimer(kind: WatchTimerKind.rest);
  clock.advance(Duration(seconds: to - from));
  await harness.engine.pauseTimer(kind: WatchTimerKind.rest);
}

/// The shell harness: an in-memory store, a fake link and nothing else, so the
/// shell runs without Hive, a paired watch or sensors (copied from
/// `test/wear_rest_alarm_test.dart`, with sensors left null and an ambient
/// source in place of a rest alarm channel).
class _ShellHarness {
  _ShellHarness({DateTime Function()? clock})
    : store = InMemoryWatchSessionStore(),
      transport = WearWatchTransport(link: WatchLink()) {
    engine = WatchSessionEngine(store, onEmit: transport.send, clock: clock);
    paths = WatchSessionStartPaths(engine: engine, store: store);
    nutrition = WatchNutritionState(engine: engine, store: store);
    orchestrator = WatchSyncOrchestrator(
      transport: transport,
      paths: paths,
      engine: engine,
      nutrition: nutrition,
    );
  }

  final InMemoryWatchSessionStore store;
  final WearWatchTransport transport;
  late final WatchSessionEngine engine;
  late final WatchSessionStartPaths paths;
  late final WatchNutritionState nutrition;
  late final WatchSyncOrchestrator orchestrator;

  Widget app({WatchAmbientSource? ambient, int restPingSeconds = 30}) => WearApp(
    engine: engine,
    paths: paths,
    nutrition: nutrition,
    orchestrator: orchestrator,
    transport: transport,
    units: WatchUnitPreferences(restPingSeconds: restPingSeconds),
    ambient: ambient,
  );

  Future<void> startSession() => engine.createSession(
    modality: 'resistance_lifting',
    exercises: <Map<String, Object?>>[
      _slot('sx-bench', ['reps', 'sets', 'load']),
    ],
  );

  /// Hands the shell a frame the way the radio does, so it re-reads the engine
  /// (a type nobody handles is the smallest one).
  Future<void> poke(WidgetTester tester) async {
    final turn = transport.deliver(<String, Object?>{'type': 'probe_down'});
    await _pumpSome(tester);
    await turn;
    await _pumpSome(tester);
  }
}

Future<void> _pumpSome(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 10));
  }
}
