// The Wear wrist's spoken labels, end to end (plan 323, phase P2). The
// sentences the P1 change built (`WatchSpokenText` and the `Semantics`
// wrappers) are read here the way a screen reader hears them, through the
// screens themselves and through the shell. Production lives in `lib/watch/`;
// this file only guards it.
//
// Scenario mapping:
//   S-32301  the Start screen's food button reads `Nutrition` in both layouts
//            → `S-32301 the food button reads Nutrition ...`
//   S-32304  the logging rows speak one phrase at 390x844 and 192x192, the
//            buttons still carry their labels, and the phone's pounds unit
//            changes the phrase → `S-32304 the value rows speak one phrase ...`
//   S-32305  the pager's page count is spoken `Exercise n of N`, and one
//            exercise shows no page node → `S-32305 ...`
//   S-32306  the rest clock is named, speaks its duration and is not a live
//            region; the calories node beside it is separate
//            → `S-32306 ...`
//   S-32307  the rating numbers read `Rating n of 5`, the picked one is
//            selected, Confirm carries the hint
//            → `S-32307 ...`
//   S-32308  the Finish and Discard question titles are headings
//            → `S-32308 ...`
//   S-32309  a food row is a button named `<name>, <n> kilocalories` whose
//            chosen state is spoken → `S-32309 ...`
//
// The harnesses are copied, not imported: the logging surface from
// `test/wear_logging_layout_test.dart` (`_pumpWorstHeader`, `_setView`,
// `_Clock`, adapted to a set-kind session), the rest surface from
// `test/wear_rest_labels_screen_test.dart` (`_restSurface`, `_ladder`,
// `_pumpRestScreen`, `_stay`, with the clock handed in), the food surface from
// `test/watch_nutrition_quick_log_test.dart` (`_Harness` as `_NutritionRig`,
// `_validator`, `_foodsDown`), the menu/rating shell from
// `test/wear_effort_rating_screen_test.dart` (`_promptSetup`, `_endFromMenu`,
// `_settle`) and the Start screen from
// `test/wear_start_screen_compact_test.dart` (`_Paths`, the view helpers).
//
// Everything here is Mock-first: an in-memory store, a fake link and never a
// real `Future.delayed` inside `testWidgets` (FakeAsync would hang on it). The
// shell and the screens own 1 s periodic timers, so `pumpAndSettle` is never
// used; every wait is an explicit `pump`. Every semantic test opens with
// `tester.ensureSemantics()` and disposes the handle before it ends, and every
// arrange await happens before the first `pumpWidget`.

import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show SemanticsData;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain_watch_link/omnitrain_watch_link.dart';

import 'package:omnitrain/core/sync_protocol/message_validator.dart';
import 'package:omnitrain/watch/app/wear_app.dart';
import 'package:omnitrain/watch/app/wear_watch_transport.dart';
import 'package:omnitrain/watch/logging/watch_effort_rating_state.dart';
import 'package:omnitrain/watch/logging/watch_logging_screen.dart';
import 'package:omnitrain/watch/logging/watch_logging_state.dart';
import 'package:omnitrain/watch/logging/watch_menu_screen.dart';
import 'package:omnitrain/watch/logging/watch_menu_state.dart';
import 'package:omnitrain/watch/logging/watch_rest_screen.dart';
import 'package:omnitrain/watch/logging/watch_metric_stepping.dart';
import 'package:omnitrain/watch/nutrition/watch_nutrition_screen.dart';
import 'package:omnitrain/watch/nutrition/watch_nutrition_state.dart';
import 'package:omnitrain/watch/session/in_memory_watch_session_store.dart';
import 'package:omnitrain/watch/session/watch_records.dart';
import 'package:omnitrain/watch/session/watch_session_engine.dart';
import 'package:omnitrain/watch/sensors/watch_sensor_recording.dart';
import 'package:omnitrain/watch/start/watch_phone_preferences.dart';
import 'package:omnitrain/watch/start/watch_routine_catalog.dart';
import 'package:omnitrain/watch/start/watch_session_start_paths.dart';
import 'package:omnitrain/watch/start/watch_start_screen.dart';
import 'package:omnitrain/watch/start/watch_sync_orchestrator.dart';

// ---------------------------------------------------------------------------
// The shell's radio, as `test/wear_rest_labels_screen_test.dart` mocks it.
// ---------------------------------------------------------------------------

const MethodChannel _methods = MethodChannel('omnitrain/watch_link/methods');
const EventChannel _events = EventChannel('omnitrain/watch_link/events');

TestDefaultBinaryMessenger get _messenger =>
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

void _mockRadio() {
  _messenger.setMockMethodCallHandler(_methods, (call) async {
    return switch (call.method) {
      'status' => <String, Object?>{
        'supported': true,
        'paired': true,
        'appInstalled': true,
        'activated': true,
        'reachable': true,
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
}

// ---------------------------------------------------------------------------
// The deterministic clock, the size helper and the fake sensor source, copied
// from `test/wear_logging_layout_test.dart`.
// ---------------------------------------------------------------------------

/// Deterministic clock. Nothing here is asserted against `DateTime.now()`.
class _Clock {
  _Clock(this.now);

  DateTime now;

  DateTime call() => now;

  void advance(Duration delta) => now = now.add(delta);
}

void _setView(WidgetTester tester, double width, double height) {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = Size(width, height);
  addTearDown(tester.view.reset);
}

/// The sensor hardware, with the permissions the user granted and two streams
/// the test drives. Nothing is subscribed here, so nothing to close.
class _FakeSensorSource implements WatchSensorSource, WatchEnergySource {
  WatchSensorPermission heartRateGrant = WatchSensorPermission.granted;
  WatchSensorPermission locationGrant = WatchSensorPermission.granted;

  @override
  Future<WatchSensorPermission> heartRatePermission() async => heartRateGrant;

  @override
  Future<WatchSensorPermission> locationPermission() async => locationGrant;

  @override
  Stream<double> heartRate() => const Stream<double>.empty();

  @override
  Stream<WatchLocationFix> location() => const Stream<WatchLocationFix>.empty();

  @override
  Future<WatchSensorPermission> activeEnergyPermission() async =>
      WatchSensorPermission.granted;

  @override
  Stream<double> activeEnergy() => const Stream<double>.empty();
}

// ---------------------------------------------------------------------------
// The logging surface, from `test/wear_logging_layout_test.dart`'s
// `_pumpWorstHeader`, adapted to a set-kind session so the weight and reps
// rows exist; the arrange awaits all happen before the first `pumpWidget`.
// ---------------------------------------------------------------------------

/// The logging screen alone over one set-kind slot. [weightDetents] steps the
/// load through the state's own API before the first frame.
Future<WatchLoggingState> _pumpLogging(
  WidgetTester tester, {
  required double width,
  required double height,
  WatchUnitPreferences units = const WatchUnitPreferences(),
  int weightDetents = 0,
  int repsDetents = 0,
}) async {
  _setView(tester, width, height);
  final clock = _Clock(DateTime.utc(2026, 7, 13, 17));
  final engine = WatchSessionEngine(
    InMemoryWatchSessionStore(),
    clock: clock.call,
  );
  await engine.createSession(
    modality: 'resistance_lifting',
    exercises: <Map<String, Object?>>[
      <String, Object?>{
        'sessionExerciseId': 'sx-a',
        'exerciseId': 'ex-a',
        'name': 'Slot set',
        'capabilities': <String>['reps', 'sets', 'load'],
        'effortKind': 'set',
      },
    ],
  );
  final state = WatchLoggingState(
    engine: engine,
    clock: clock.call,
    units: units,
  );
  // The screen's dial only calls `setState` for its own taps; a state built
  // with the values already dialled is what the first frame shows.
  if (weightDetents != 0) {
    state.adjust(WatchMetricKey.weight, weightDetents.toDouble());
  }
  if (repsDetents != 0) {
    state.adjust(WatchMetricKey.reps, repsDetents.toDouble());
  }
  await tester.pumpWidget(MaterialApp(home: WatchLoggingScreen(state: state)));
  await tester.pump();
  return state;
}

/// The logging screen with [exercises] slots, the [current]th selected, in the
/// shell's roomy window — the fixture the page count is read on.
Future<WatchLoggingState> _pumpPager(
  WidgetTester tester, {
  required int exercises,
  required String? pageLabel,
  int current = 0,
}) async {
  _setView(tester, 800, 600);
  final clock = _Clock(DateTime.utc(2026, 7, 13, 17));
  final engine = WatchSessionEngine(
    InMemoryWatchSessionStore(),
    clock: clock.call,
  );
  await engine.createSession(
    modality: 'resistance_lifting',
    exercises: <Map<String, Object?>>[
      for (var i = 0; i < exercises; i++)
        <String, Object?>{
          'sessionExerciseId': 'sx-$i',
          'exerciseId': 'ex-$i',
          'name': 'Slot $i',
          'capabilities': <String>['reps', 'sets', 'load'],
          'effortKind': 'set',
        },
    ],
  );
  if (current > 0) {
    await engine.selectExercise('sx-$current');
  }
  final state = WatchLoggingState(engine: engine, clock: clock.call);
  await tester.pumpWidget(
    MaterialApp(
      home: WatchLoggingScreen(state: state, pageLabel: pageLabel),
    ),
  );
  await tester.pump();
  return state;
}

// ---------------------------------------------------------------------------
// The rest surface, from `test/wear_rest_labels_screen_test.dart`, with the
// clock handed in so a test can move it.
// ---------------------------------------------------------------------------

/// The Alpha / Bravo ladder the fixture names: Alpha plans 3 sets, Bravo 2.
List<Map<String, Object?>> _ladder() => [
  {
    'sessionExerciseId': 'sx-a',
    'exerciseId': 'ex-a',
    'name': 'Single-Leg Glute Bridge Hold',
    'capabilities': <String>['reps', 'sets', 'load'],
    'plannedSets': [
      for (var i = 0; i < 3; i++) {'reps': 8, 'loadKg': 40.0},
    ],
  },
  {
    'sessionExerciseId': 'sx-b',
    'exerciseId': 'ex-b',
    'name': 'Bravo Row',
    'capabilities': <String>['reps', 'sets', 'load'],
    'plannedSets': [
      for (var i = 0; i < 2; i++) {'reps': 8, 'loadKg': 40.0},
    ],
  },
];

/// A resting surface over the ladder with [loggedSets] sets logged through
/// `log()` itself (each log ends the previous rest and starts a new one); the
/// clock is moved a few seconds between logs and not after the last, so the
/// open rest reads `0:00`.
Future<WatchLoggingState> _restSurface({
  required _Clock clock,
  required int loggedSets,
  WatchSensorRecorder? sensors,
}) async {
  final engine = WatchSessionEngine(
    InMemoryWatchSessionStore(),
    clock: clock.call,
  );
  await engine.createSession(
    modality: 'resistance_lifting',
    exercises: _ladder(),
  );
  final surface = WatchLoggingState(
    engine: engine,
    clock: clock.call,
    sensors: sensors,
  );
  for (var i = 0; i < loggedSets; i++) {
    if (i > 0) clock.advance(const Duration(seconds: 5));
    await surface.log();
  }
  return surface;
}

/// The screen's own default advance: it never moves, so a bare screen still
/// ends its rest (the production `_stay`, spelled locally).
Future<bool> _stay(String slotId) async => false;

/// Builds the bare rest screen the way `test/wear_rest_labels_screen_test.dart`
/// does, with the clock handed in: every await is done before the first
/// `pumpWidget`.
Future<WatchLoggingState> _pumpRestScreen(
  WidgetTester tester, {
  required _Clock clock,
  required double width,
  required double height,
  required int loggedSets,
  WatchSensorRecorder? sensors,
  Future<bool> Function(String slotId)? advance,
  VoidCallback? onNext,
}) async {
  _setView(tester, width, height);
  final surface = await _restSurface(
    clock: clock,
    loggedSets: loggedSets,
    sensors: sensors,
  );
  await tester.pumpWidget(
    MaterialApp(
      home: WatchRestScreen(
        state: surface,
        advance: advance ?? _stay,
        onNext: onNext ?? () {},
      ),
    ),
  );
  await tester.pump();
  return surface;
}

// ---------------------------------------------------------------------------
// The food surface, from `test/watch_nutrition_quick_log_test.dart`.
// ---------------------------------------------------------------------------

Map<String, Object?> _asObject(Object? value) =>
    (value as Map).cast<String, Object?>();

Map<String, Object?> _readJson(String relativePath) => _asObject(
  jsonDecode(
    File('${Directory.current.path}/$relativePath').readAsStringSync(),
  ),
);

/// Every schema document, keyed the way `$ref` addresses it.
SyncProtocolValidator _validator() {
  final root = Directory(
    '${Directory.current.path}/watch/sync_protocol/schemas',
  );
  return SyncProtocolValidator({
    for (final file in root.listSync(recursive: true).whereType<File>())
      if (file.path.endsWith('.json'))
        file.path.substring(root.path.length + 1).replaceAll(r'\', '/'): jsonDecode(
          file.readAsStringSync(),
        ),
  });
}

/// The message the phone would send: the valid `foods_down` fixture.
Map<String, Object?> _foodsDown() =>
    _readJson('watch/sync_protocol/fixtures/valid/foods_down.json');

/// The fixture with one extra food at exactly one kilocalorie, in the record
/// shape the `foods_down` schema requires (S-32309). The shared fixture file is
/// not touched; the phone could send this list.
Map<String, Object?> _foodsDownWithOneKcalFood() {
  final envelope = _foodsDown();
  final payload = envelope['payload']! as Map<String, Object?>;
  return {
    ...envelope,
    'payload': {
      ...payload,
      'foods': [
        ...(payload['foods']! as List<Object?>),
        <String, Object?>{
          'foodId': 'food-celery',
          'name': 'Celery',
          'categoryId': null,
          'referenceAmount': 1,
          'referenceLabel': 'stalk',
          'caloriesPerServing': 1,
          'defaultServings': 1,
        },
      ],
    },
  };
}

class _NutritionRig {
  _NutritionRig()
    : clock = _Clock(DateTime.utc(2026, 7, 13, 12)),
      store = InMemoryWatchSessionStore();

  final _Clock clock;
  final InMemoryWatchSessionStore store;
  final List<Map<String, Object?>> emitted = [];

  int _ids = 0;

  /// A fresh engine over the same storage — a relaunch, not a hand-over.
  WatchSessionEngine engine() => WatchSessionEngine(
    store,
    onEmit: emitted.add,
    validator: _validator(),
    clock: clock.call,
    idFactory: () => 'rec-${++_ids}',
  );

  /// An engine that has already restored, i.e. one that is running.
  Future<WatchSessionEngine> runningEngine() async {
    final live = engine();
    await live.restore();
    return live;
  }

  /// A nutrition state that has already restored its catalog.
  Future<WatchNutritionState> nutritionState(WatchSessionEngine engine) async {
    final state = WatchNutritionState(
      engine: engine,
      store: store,
      validator: _validator(),
      clock: clock.call,
    );
    await state.restore();
    return state;
  }

  /// The state a user sees once the phone has synced the food list.
  Future<WatchNutritionState> syncedNutritionState(
    WatchSessionEngine engine, {
    Map<String, Object?>? envelope,
  }) async {
    final state = await nutritionState(engine);
    await state.applyFoodsDown(envelope ?? _foodsDown());
    return state;
  }
}

// ---------------------------------------------------------------------------
// The menu/rating shell, from `test/wear_effort_rating_screen_test.dart`.
// ---------------------------------------------------------------------------

const String _t1 = '2026-09-25T09:00:00Z';

/// A `preferences_down` envelope, the helper from
/// `test/wear_phone_settings_test.dart`.
Map<String, Object?> _envelope({
  String messageId = 'msg-prefs',
  required bool effortRatingPrompt,
}) => {
  'protocolVersion': 1,
  'messageId': messageId,
  'type': 'preferences_down',
  'origin': 'phone',
  'sentAt': _t1,
  'payload': {
    'generatedAt': _t1,
    'effortRatingPrompt': effortRatingPrompt,
    'restPingSeconds': 90,
  },
};

/// The shell's graph, built the way `wear_main.dart` builds it but over an
/// in-memory store and a fake radio.
class _Harness {
  _Harness()
    : store = InMemoryWatchSessionStore(),
      transport = WearWatchTransport(link: WatchLink()) {
    engine = WatchSessionEngine(store, onEmit: transport.send);
    paths = WatchSessionStartPaths(engine: engine, store: store);
    nutrition = WatchNutritionState(engine: engine, store: store);
    preferences = WatchPhonePreferences(store: store);
    rating = WatchEffortRatingState(
      engine: engine,
      store: store,
      preferences: preferences,
    );
    orchestrator = WatchSyncOrchestrator(
      transport: transport,
      paths: paths,
      engine: engine,
      nutrition: nutrition,
      preferences: preferences,
    );
  }

  final InMemoryWatchSessionStore store;
  final WearWatchTransport transport;
  late final WatchSessionEngine engine;
  late final WatchSessionStartPaths paths;
  late final WatchNutritionState nutrition;
  late final WatchPhonePreferences preferences;
  late final WatchEffortRatingState rating;
  late final WatchSyncOrchestrator orchestrator;

  Widget app() => WearApp(
    engine: engine,
    paths: paths,
    nutrition: nutrition,
    orchestrator: orchestrator,
    transport: transport,
    preferences: preferences,
    rating: rating,
  );
}

Future<void> _openShell(WidgetTester tester, _Harness harness) async {
  await tester.pumpWidget(harness.app());
  // Restore, the status read and the first frame: all microtasks, no clock.
  for (var i = 0; i < 8; i++) {
    await tester.pump();
  }
}

Future<void> _kindSession(
  _Harness harness,
  String kind,
  List<String> capabilities,
) async {
  await harness.engine.createSession(
    modality: 'resistance_lifting',
    exercises: <Map<String, Object?>>[
      <String, Object?>{
        'sessionExerciseId': 'sx-$kind',
        'exerciseId': 'ex-$kind',
        'name': 'Slot $kind',
        'capabilities': capabilities,
        'effortKind': kind,
      },
    ],
  );
}

/// A session with one logged set on the slot the session starts with.
Future<void> _loggedSetSession(_Harness harness) async {
  await _kindSession(harness, 'set', ['reps', 'sets', 'load']);
  await harness.engine.appendObservation(_wristSet('entry-rating-1', 'sx-set'));
}

/// Applies the phone's `preferences_down` carrying [asks].
Future<void> _applySettings(_Harness harness, {required bool asks}) async {
  expect(
    await harness.preferences.applyPreferencesDown(
      _envelope(effortRatingPrompt: asks),
    ),
    isTrue,
    reason: 'the preferences copy applies',
  );
}

/// The common fixture: 227x227 view, the setting as [asks], a running session
/// with one logged set, the shell open.
Future<_Harness> _promptSetup(WidgetTester tester, {bool asks = true}) async {
  _setView(tester, 227, 227);
  final harness = _Harness();
  await _loggedSetSession(harness);
  await _applySettings(harness, asks: asks);
  await _openShell(tester, harness);
  return harness;
}

/// The instant the logged entries carry: fixed, never `DateTime.now()`.
final DateTime _entryClock = DateTime.utc(2026, 11, 21, 12);

/// A set the wrist logged on a slot, the shape the logging surface hands the
/// engine (`test/wear_menu_screen_test.dart` `_wristSet`).
Map<String, Object?> _wristSet(String entryId, String slotId) => {
  'entryId': entryId,
  'eventId': entryId,
  'kind': WatchObservationKind.set,
  'loggedAt': utcIso(_entryClock),
  'sessionExerciseId': slotId,
  'exerciseId': 'ex-$slotId',
  'reps': 8,
  'loadKg': 40,
};

/// The menu's End, through its Finish question, as the copied `_endFromMenu`
/// drives it, then the route settled and one more frame for the rating
/// listener's rebuild.
Future<void> _endFromMenu(WidgetTester tester) async {
  await tester.tap(find.text(WearApp.menuLabel));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.tap(find.text(WatchMenuCopy.finishLabel));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.scrollUntilVisible(
    find.text(WatchMenuCopy.confirmFinish),
    100,
    scrollable: find.ancestor(
      of: find.text(WatchMenuCopy.confirmTitle),
      matching: find.byType(Scrollable),
    ),
  );
  await tester.pump();
  await tester.tap(find.text(WatchMenuCopy.confirmFinish));
  await _settle(tester);
  await tester.pump();
}

/// The menu's question, open but unconfirmed: the two taps that bring it up,
/// stopped before the confirm action, as S-32308 reads the title's flag.
Future<void> _openFinishQuestion(WidgetTester tester) async {
  await tester.tap(find.text(WearApp.menuLabel));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.tap(find.text(WatchMenuCopy.finishLabel));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

/// Lets a popped route retire, exactly as
/// `test/wear_effort_rating_screen_test.dart`'s `_settle`.
Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  for (var i = 0; i < 6; i++) {
    if (find.byType(WatchMenuScreen).evaluate().isEmpty) break;
    await tester.pump(const Duration(milliseconds: 120));
  }
  await tester.pump();
}

// ---------------------------------------------------------------------------
// The Start screen, from `test/wear_start_screen_compact_test.dart`.
// ---------------------------------------------------------------------------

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

Future<_Taps> _openStart(
  WidgetTester tester,
  double side, {
  int routines = 4,
  bool everything = true,
}) async {
  _setView(tester, side, side);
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
      ),
    ),
  );
  await tester.pump();
  return taps;
}

Finder _startButton(String label) => find.ancestor(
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

/// Scrolls [target] into the list's viewport and then fully on screen, with
/// explicit pumps in place of the source file's `pumpAndSettle`: a small drag's
/// ballistic scroll is over within the pumped time.
Future<void> _reveal(WidgetTester tester, Finder target) async {
  for (var i = 0; i < 30 && !_onScreen(tester, target); i++) {
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -60));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }
  for (var i = 0; i < 30 && !_onScreen(tester, target); i++) {
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 60));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }
  if (!_onScreen(tester, target)) {
    await tester.ensureVisible(target);
    await tester.pump(const Duration(milliseconds: 400));
  }
}

// ---------------------------------------------------------------------------
// The tests.
// ---------------------------------------------------------------------------

void main() {
  setUp(_mockRadio);
  tearDown(() {
    _messenger.setMockMethodCallHandler(_methods, null);
    _messenger.setMockStreamHandler(_events, null);
  });

  group("S-32301 the Start screen's food button reads Nutrition", () {
    for (final (String name, double side) in const [
      ('at 300x300', 300.0),
      ('at 192x192', 192.0),
    ]) {
      testWidgets('S-32301 the food button reads Nutrition $name', (
        tester,
      ) async {
        final taps = await _openStart(tester, side);
        await _reveal(tester, _startButton(WatchStartScreen.logFoodLabel));

        expect(find.text('Nutrition'), findsOneWidget);
        expect(find.text('Log food'), findsNothing);
        // The literal, so the constant cannot drift with the test.
        expect(WatchStartScreen.logFoodLabel, 'Nutrition');
        await tester.tap(_startButton(WatchStartScreen.logFoodLabel));
        await tester.pump();
        expect(taps.nutrition, 1);

        expect(tester.takeException(), isNull);
      });
    }
  });

  group('S-32304 the logging rows speak one phrase', () {
    for (final (String name, double width, double height) in const [
      ('at 390x844', 390.0, 844.0),
      ('at 192x192', 192.0, 192.0),
    ]) {
      testWidgets('S-32304 the value rows speak one phrase $name', (
        tester,
      ) async {
        final handle = tester.ensureSemantics();
        // The state's own API dialled the values: 24 detents of the 2.5 kg
        // load step from the 0 kg default is 60 kg, and two detents down from
        // the 10 reps default is 8.
        final state = await _pumpLogging(
          tester,
          width: width,
          height: height,
          weightDetents: 24,
          repsDetents: -2,
        );
        expect(
          state.fields.map((field) => field.displayValue),
          contains('60.0'),
        );

        final weight = find.bySemanticsLabel('Load 60.0 kg');
        expect(weight, findsOneWidget);
        expect(tester.getSemantics(weight).label, 'Load 60.0 kg');
        final reps = find.bySemanticsLabel('Reps 8');
        expect(reps, findsOneWidget);
        final repsLabel = tester.getSemantics(reps).label;
        expect(repsLabel, 'Reps 8');
        expect(repsLabel.endsWith(' '), isFalse, reason: 'no trailing space');
        // The number and the unit are no nodes of their own (children
        // excluded).
        expect(find.bySemanticsLabel('60'), findsNothing);
        expect(find.bySemanticsLabel('60.0'), findsNothing);
        // The step buttons keep their names and still move the numeral: the
        // name is the step button's tooltip, as S-28205 finds it.
        expect(find.byTooltip('Less Load'), findsOneWidget);
        final more = find.byTooltip('More Load');
        expect(more, findsOneWidget);
        await tester.tap(more);
        await tester.pump();
        expect(find.text('62.5'), findsOneWidget);
        expect(find.bySemanticsLabel('Load 62.5 kg'), findsOneWidget);

        handle.dispose();
        await tester.pumpWidget(const SizedBox());
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('S-32304 the rows speak the phone\'s pounds unit', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      // The state's units come from the phone's preferences; 24 detents of
      // the 5 lb plate from the 0 default is 120 lb, printed `120.0`.
      await _pumpLogging(
        tester,
        width: 390,
        height: 844,
        units: const WatchUnitPreferences(weightUnit: 'lbs'),
        weightDetents: 24,
      );

      final weight = find.bySemanticsLabel('Load 120.0 lbs');
      expect(weight, findsOneWidget);
      expect(tester.getSemantics(weight).label, 'Load 120.0 lbs');

      handle.dispose();
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    });
  });

  group('S-32305 the page count is spoken', () {
    testWidgets('S-32305 the page count reads Exercise 2 of 3', (tester) async {
      final handle = tester.ensureSemantics();
      await _pumpPager(tester, exercises: 3, current: 1, pageLabel: '2/3');

      expect(find.text('2/3'), findsOneWidget);
      expect(find.bySemanticsLabel('Exercise 2 of 3'), findsOneWidget);

      handle.dispose();
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    });

    testWidgets('S-32305 one exercise shows no page node and no 1/1', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await _pumpPager(tester, exercises: 1, pageLabel: null);

      expect(find.bySemanticsLabel(RegExp(r'^Exercise')), findsNothing);
      expect(find.text('1/1'), findsNothing);

      handle.dispose();
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    });
  });

  group('S-32306 the rest clock speaks', () {
    testWidgets('S-32306 the rest clock is named and speaks its duration', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final clock = _Clock(DateTime.utc(2026, 11, 23, 10));
      await _pumpRestScreen(
        tester,
        clock: clock,
        width: 800,
        height: 600,
        loggedSets: 1,
      );
      SemanticsData node() => tester
          .getSemantics(find.bySemanticsLabel('Rest time'))
          .getSemanticsData();

      expect(node().label, 'Rest time');
      expect(node().value, '0 seconds', reason: 'the rest just opened');

      clock.advance(const Duration(seconds: 65));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('1:05'), findsOneWidget);
      expect(node().value, '1 minute 5 seconds');
      expect(node().flagsCollection.isLiveRegion, isFalse);

      clock.advance(const Duration(seconds: 60));
      await tester.pump(const Duration(seconds: 1));
      expect(node().value, '2 minutes 5 seconds');

      handle.dispose();
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    });

    testWidgets('S-32306 the calories node is separate and not a live region', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      _setView(tester, 800, 600);
      final clock = _Clock(DateTime.utc(2026, 11, 23, 10));
      final engine = WatchSessionEngine(
        InMemoryWatchSessionStore(),
        clock: clock.call,
      );
      await engine.createSession(
        modality: 'resistance_lifting',
        exercises: _ladder(),
      );
      final state = WatchLoggingState(
        engine: engine,
        clock: clock.call,
        sensors: WatchSensorRecorder(
          engine: engine,
          source: _FakeSensorSource(),
          clock: clock.call,
        ),
      );
      await state.log();
      // The reading the recorder derives its total from: one stored count.
      await engine.appendSensorSample(
        kind: WatchSensorKind.activeEnergy,
        value: 96,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: WatchRestScreen(state: state, onNext: () {}),
        ),
      );
      await tester.pump();

      expect(find.text('96 kcal burned'), findsOneWidget);
      final calories = tester
          .getSemantics(find.bySemanticsLabel('Calories burned'))
          .getSemanticsData();
      expect(calories.value, '96 kilocalories burned');
      expect(calories.flagsCollection.isLiveRegion, isFalse);
      final clockNode = tester
          .getSemantics(find.bySemanticsLabel('Rest time'))
          .getSemanticsData();
      expect(clockNode.label, 'Rest time');
      expect(clockNode.flagsCollection.isLiveRegion, isFalse);

      handle.dispose();
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    });
  });

  group('S-32307 the rating speaks', () {
    testWidgets('S-32307 the numbers, the pick and the Confirm hint', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await _promptSetup(tester);
      await _endFromMenu(tester);

      for (final value in const [
        'Rating 1 of 5',
        'Rating 2 of 5',
        'Rating 3 of 5',
        'Rating 4 of 5',
        'Rating 5 of 5',
      ]) {
        expect(find.bySemanticsLabel(value), findsOneWidget, reason: value);
      }

      await tester.tap(find.text('4'));
      await tester.pump();
      final picked = tester
          .getSemantics(find.bySemanticsLabel('Rating 4 of 5'))
          .getSemanticsData();
      final unpicked = tester
          .getSemantics(find.bySemanticsLabel('Rating 5 of 5'))
          .getSemanticsData();
      expect(picked.flagsCollection.isSelected, Tristate.isTrue);
      expect(unpicked.flagsCollection.isSelected, Tristate.isFalse);

      // The hint rides on the `Semantics` that wraps the button, as the Next
      // button's hint is read in `test/wear_rest_labels_screen_test.dart`.
      final confirm = find.widgetWithText(FilledButton, 'Confirm');
      expect(
        tester
            .getSemantics(
              find
                  .ancestor(of: confirm, matching: find.byType(Semantics))
                  .first,
            )
            .hint,
        'Saves your rating',
      );

      handle.dispose();
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    });
  });

  group('S-32308 the question titles are headings', () {
    testWidgets('S-32308 the Finish question title is a heading', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await _promptSetup(tester);
      await _openFinishQuestion(tester);

      expect(find.text(WatchMenuCopy.confirmTitle), findsOneWidget);
      expect(
        tester
            .getSemantics(find.bySemanticsLabel(WatchMenuCopy.confirmTitle))
            .flagsCollection
            .isHeader,
        isTrue,
      );

      handle.dispose();
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    });

    testWidgets('S-32308 the Discard question title is a heading', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      // Nothing logged: the End asks the discard question (S-28502b's
      // arrangement).
      _setView(tester, 227, 227);
      final harness = _Harness();
      await _kindSession(harness, 'set', ['reps', 'sets', 'load']);
      await _applySettings(harness, asks: true);
      await _openShell(tester, harness);
      await _openFinishQuestion(tester);

      expect(find.text(WatchMenuCopy.discardConfirmTitle), findsOneWidget);
      expect(
        tester
            .getSemantics(
              find.bySemanticsLabel(WatchMenuCopy.discardConfirmTitle),
            )
            .flagsCollection
            .isHeader,
        isTrue,
      );

      handle.dispose();
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    });
  });

  group('S-32309 the food rows speak', () {
    testWidgets('S-32309 the chosen row is a selected, named button', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final rig = _NutritionRig();
      final engine = await rig.runningEngine();
      final state = await rig.syncedNutritionState(
        engine,
        envelope: _foodsDownWithOneKcalFood(),
      );
      state.select('food-oatmeal');
      await tester.pumpWidget(
        MaterialApp(home: WatchNutritionScreen(state: state)),
      );
      await tester.pump();

      // The chosen row: selected, named with the calories at the chosen
      // portion (190 kcal a serving at the 1.5 the phone pre-fills).
      final chosen = tester
          .getSemantics(find.bySemanticsLabel('Oatmeal, 285 kilocalories'))
          .getSemanticsData();
      expect(chosen.flagsCollection.isSelected, Tristate.isTrue);
      // The unchosen row is not selected (78 kcal an egg at 2 servings).
      final other = tester
          .getSemantics(find.bySemanticsLabel('Egg, 156 kilocalories'))
          .getSemanticsData();
      expect(other.flagsCollection.isSelected, Tristate.isFalse);
      // The singular, for the food at exactly one kilocalorie.
      expect(find.bySemanticsLabel('Celery, 1 kilocalorie'), findsOneWidget);

      // The row's own texts are excluded from the node's subtree, so the
      // food's name is spoken by exactly one node, not twice.
      expect(find.bySemanticsLabel(RegExp('Oatmeal')), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('Egg')), findsOneWidget);

      // A screen reader's double-tap fires the node's own tap action, not a
      // geometry tap: the unchosen row chooses it, the flags flip, not the
      // labels.
      tester.semantics.tap(
        find.semantics.byPredicate(
          (node) => node.label == 'Egg, 156 kilocalories',
        ),
      );
      await tester.pump();
      expect(
        tester
            .getSemantics(find.bySemanticsLabel('Egg, 156 kilocalories'))
            .flagsCollection
            .isSelected,
        Tristate.isTrue,
      );
      expect(
        tester
            .getSemantics(find.bySemanticsLabel('Oatmeal, 285 kilocalories'))
            .flagsCollection
            .isSelected,
        Tristate.isFalse,
      );

      // A geometry tap on the other food flips the flags back the same way.
      await tester.tap(find.bySemanticsLabel('Oatmeal, 285 kilocalories'));
      await tester.pump();
      expect(
        tester
            .getSemantics(find.bySemanticsLabel('Egg, 156 kilocalories'))
            .flagsCollection
            .isSelected,
        Tristate.isFalse,
      );
      expect(
        tester
            .getSemantics(find.bySemanticsLabel('Oatmeal, 285 kilocalories'))
            .flagsCollection
            .isSelected,
        Tristate.isTrue,
      );

      handle.dispose();
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    });
  });

  test('S-32306 guard: the rest screen carries no liveRegion', () {
    final source = File(
      '${Directory.current.path}/lib/watch/logging/watch_rest_screen.dart',
    ).readAsStringSync();
    expect(source.contains('liveRegion'), isFalse);
  });
}
