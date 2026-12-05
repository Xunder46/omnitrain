// A hold the wrist stopped or moved away from leaves no trace on the phone's
// session screen (investigation of the 2026-11-23 holds routine).
//
// The wrist's hold timer is adopted into the phone's interval and the open
// screen starts a ticker for it (`_adoptRunningTimerState`). When the wire stops
// naming the timer (a stop frame), `WatchTimerAdoption` gives the interval back
// (`releaseRemoteWorkTimer`, plan 244): the interval returns to "not started".
// The screen only dropped the state of intervals that FINISHED, so a released
// one kept its frozen digits and stayed in the in-progress lock:
//   - the exercise showed a stray elapsed time next to a Start button, and
//   - starting the next hold on the phone said "Another set is still in
//     progress" with nothing visibly running.
//
//   S-R1 the released hold's screen state is cleared                   → this file
//   S-R2 the phone can start the next hold right after a release       → this file
//
// Mock-first, no real clock inside FakeAsync.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/core/constants/capability.dart';
import 'package:omnitrain/core/services/session_summary_service.dart';
import 'package:omnitrain/core/sync_protocol/message_validator.dart';
import 'package:omnitrain/data/models/models.dart';
import 'package:omnitrain/data/repositories/mock_workout_repository.dart';
import 'package:omnitrain/features/session/workout_session_screen.dart';
import 'package:omnitrain/state/food_library_state.dart';
import 'package:omnitrain/state/nutrition_state.dart';
import 'package:omnitrain/state/routine/routine_state.dart';
import 'package:omnitrain/state/settings/settings_state.dart';
import 'package:omnitrain/state/watch/live_session_mirror_state.dart';
import 'package:omnitrain/state/watch/watch_incoming_router.dart';
import 'package:omnitrain/state/watch/watch_nutrition_log_bridge.dart';
import 'package:omnitrain/state/watch/watch_session_adoption_bridge.dart';
import 'package:omnitrain/state/watch/watch_session_inbox.dart';
import 'package:omnitrain/state/watch/watch_sync_wiring.dart';
import 'package:omnitrain/state/watch/watch_timer_adoption.dart';
import 'package:omnitrain/state/workout/workout_state.dart';
import 'package:omnitrain/watch/session/watch_records.dart';

import 'helpers/fake_preferences_service.dart';
import 'helpers/fake_rest_notification_service.dart';
import 'helpers/fake_timer_alert_service.dart';
import 'helpers/sync_protocol_harness.dart';
import 'helpers/watch_capture_import_harness.dart'
    show CaptureTransport, seedExercise;

final SyncProtocolValidator _validator = loadProtocolValidator();

/// The phone's clock when nothing in the scenario moves it.
final DateTime _phoneNow = DateTime.utc(2026, 10, 5, 11);

/// The phone every scenario is measured at: a tall 390 x 844.
const Size _phoneSurface = Size(390, 844);

/// A clock a scenario can hold still.
class _Clock {
  DateTime now = _phoneNow;
}

/// One phone: the repository, the graph that carries the wrist's messages into
/// it, the timer adoption, and the session state the screen is handed.
class _Phone {
  _Phone({
    required this.repository,
    required this.transport,
    required this.router,
    required this.state,
    required this.bridge,
    required this.settings,
    required this.routine,
    required this.summary,
    required this.adoption,
    required this.failures,
  });

  final MockWorkoutRepository repository;
  final CaptureTransport transport;
  final WatchIncomingRouter router;
  final WorkoutState state;
  final WatchSessionAdoptionBridge bridge;
  final SettingsState settings;
  final RoutineState routine;
  final SessionSummaryService summary;

  /// Applies the wrist's `timer_state` frames to the phone's intervals.
  final WatchTimerAdoption adoption;

  /// What the graph reported as a failure: nothing, in these scenarios.
  final List<Object> failures;
}

Future<_Phone> _phone() async {
  final repository = MockWorkoutRepository();
  await repository.initialize();
  // Pre-seed the coach mark flags so no overlay opens over the tree.
  await repository.setPreferenceBool('hint_seen_exercise_info', true);
  await repository.setPreferenceBool('hint_seen_exercise_notes', true);
  await _seed(repository);

  final settings = SettingsState(repository, fakePreferencesService());
  await settings.initialize();

  final failures = <Object>[];
  final clock = _Clock();
  final transport = CaptureTransport();
  final bridge = WatchSessionAdoptionBridge(
    repository: repository,
    clock: () => clock.now,
    onFailure: (error, stack) => failures.add(error),
  );
  final inbox = WatchSessionInbox(
    repository: repository,
    transport: transport,
    validator: _validator,
    clock: () => clock.now,
    onHistoryChanged: () async {},
    onFailure: (error, stack) => fail('the watch session inbox failed: $error'),
    phoneOwnsSession: bridge.holdsSession,
    onSessionRowsChanged: bridge.refreshHeldEfforts,
  );
  final mirror = LiveSessionMirrorState(
    transport: WatchInboxStagingTransport(inner: transport, inbox: inbox),
    snapshot: watchSessionPlaceholder,
    validator: _validator,
    projection: bridge.projectSession,
  );
  final state = WorkoutState(repository);
  bridge.bindWorkoutState(state);

  final adoption = WatchTimerAdoption(
    mirror: mirror,
    onFailure: (error, stack) => failures.add(error),
  );
  adoption.bindWorkoutState(state);
  addTearDown(adoption.dispose);

  return _Phone(
    repository: repository,
    transport: transport,
    state: state,
    bridge: bridge,
    settings: settings,
    routine: RoutineState(repository),
    summary: SessionSummaryService(repository),
    adoption: adoption,
    failures: failures,
    router: WatchIncomingRouter(
      inbox: inbox,
      mirror: mirror,
      nutrition: WatchNutritionLogBridge(
        nutrition: NutritionState(repository),
        library: FoodLibraryState(repository),
        validator: _validator,
        transport: transport,
      ),
      adoption: bridge,
    ),
  );
}

/// The phone's session screen, wired as `lib/main.dart` wires it.
Widget _screen(
  _Phone phone, {
  String? initialFocusId,
  FakeRestNotificationService? restNotifications,
}) => MaterialApp(
  home: WorkoutSessionScreen(
    workoutState: phone.state,
    routineState: phone.routine,
    sessionSummaryService: phone.summary,
    settingsState: phone.settings,
    timerAlertService: FakeTimerAlertService(),
    restNotificationService: restNotifications ?? FakeRestNotificationService(),
    initialFocusId: initialFocusId,
  ),
);

/// The frame that mounts the screen, then the frames that run its deferred
/// first load (D-150).
Future<void> _mount(WidgetTester tester, Widget screen) async {
  await tester.binding.setSurfaceSize(_phoneSurface);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(screen);
  await tester.pump();
  await tester.pump();
}

// ─── The wrist's messages ───────────────────────────────────────────────────

/// One ladder slot as the wrist sends it.
Map<String, Object?> _slot(
  String sessionExerciseId,
  String exerciseId,
  String name,
  List<String> capabilities,
) => {
  'sessionExerciseId': sessionExerciseId,
  'exerciseId': exerciseId,
  'name': name,
  'capabilities': capabilities,
};

const List<String> _timedCapabilities = [
  ExerciseCapability.time,
  ExerciseCapability.distance,
];

/// `rounds` precedes `time` in the adoption bridge's kind precedence, so a slot
/// with these capabilities logs rounds.
const List<String> _roundCapabilities = [
  ExerciseCapability.time,
  ExerciseCapability.rounds,
];

/// One `session_snapshot` from the wrist, adopting `s-w1` onto the phone.
Map<String, Object?> _snapshot({
  String messageId = 'msg-snapshot',
  List<Map<String, Object?>>? exercises,
}) => {
  'protocolVersion': SyncProtocolValidator.protocolVersion,
  'messageId': messageId,
  'sessionId': 's-w1',
  'type': 'session_snapshot',
  'origin': 'watch',
  'sentAt': '2026-10-05T10:00:00Z',
  'payload': {
    'sessionId': 's-w1',
    'revision': 3,
    'status': WatchSessionStatus.active,
    'currentExerciseIndex': 0,
    'exercises':
        exercises ??
        [_slot('sl-run', 'ex-run', 'Trail Run', _timedCapabilities)],
    'entries': <Object?>[],
    'timers': <String, Object?>{},
  },
};

/// One `timer_state` from the wrist: a single running timer for [slot].
Map<String, Object?> _timerFrame({
  required String kind,
  required String slot,
  required String startedAt,
  int? plannedDurationMs,
  String messageId = 'msg-timer-1',
}) => {
  'protocolVersion': SyncProtocolValidator.protocolVersion,
  'messageId': messageId,
  'sessionId': 's-w1',
  'type': 'timer_state',
  'origin': 'watch',
  'sentAt': startedAt,
  'payload': {
    'timers': {
      kind: {
        'kind': kind,
        'state': 'running',
        'startedAt': startedAt,
        'accumulatedPauseMs': 0,
        'plannedDurationMs': ?plannedDurationMs,
        'sessionExerciseId': slot,
      },
    },
  },
};

/// An instant [seconds] before now, in the protocol's own spelling.
String _startedAgo(int seconds) =>
    isoUtc(DateTime.now().toUtc().subtract(Duration(seconds: seconds)));

Future<void> _seed(MockWorkoutRepository repository) async {
  await seedExercise(
    repository,
    id: 'ex-run',
    name: 'Trail Run',
    capabilities: _timedCapabilities,
  );
  await seedExercise(
    repository,
    id: 'ex-round',
    name: 'Heavy Bag',
    capabilities: _roundCapabilities,
  );
  await seedExercise(
    repository,
    id: 'ex-walk',
    name: 'Treadmill Walk',
    capabilities: _timedCapabilities,
  );
}

const List<String> _holdCapabilities = [
  ExerciseCapability.hold,
  ExerciseCapability.time,
];

/// One `timer_state` from the wrist that STOPS the hold of [slot].
Map<String, Object?> _stopFrame({
  required String slot,
  required String startedAt,
  required String stoppedAt,
  String messageId = 'msg-timer-stop',
}) => {
  'protocolVersion': SyncProtocolValidator.protocolVersion,
  'messageId': messageId,
  'sessionId': 's-w1',
  'type': 'timer_state',
  'origin': 'watch',
  'sentAt': stoppedAt,
  'payload': {
    'timers': {
      'hold': {
        'kind': 'hold',
        'state': 'stopped',
        'startedAt': startedAt,
        'stoppedAt': stoppedAt,
        'accumulatedPauseMs': 0,
        'sessionExerciseId': slot,
      },
    },
  },
};

/// The phone with two hold slots, `sl-hold` (the exercise before) and
/// `sl-next` (the one the user is on, open on screen). The wrist's hold timer
/// names `sl-hold`, as on 2026-11-23, and has run for forty seconds, adopted.
Future<_Phone> _phoneWithAdoptedHold(
  WidgetTester tester, {
  String focus = 'sl-hold',
}) async {
  final phone = await _phone();
  await seedExercise(
    phone.repository,
    id: 'ex-hold',
    name: 'Cossack Squat Hold',
    capabilities: _holdCapabilities,
  );
  await phone.router.receive(
    _snapshot(
      exercises: [
        _slot('sl-hold', 'ex-hold', 'Cossack Squat Hold', _holdCapabilities),
        _slot('sl-next', 'ex-hold', 'Cossack Squat Hold', _holdCapabilities),
      ],
    ),
  );
  await phone.state.addEntry('sl-hold');
  await phone.state.addEntry('sl-hold');
  await _mount(tester, _screen(phone, initialFocusId: focus));
  expect(find.widgetWithText(FilledButton, 'Start'), findsOneWidget);

  await phone.router.receive(
    _timerFrame(kind: 'hold', slot: 'sl-hold', startedAt: _startedAgo(40)),
  );
  await phone.adoption.flush();
  await tester.pump();
  await tester.pump();
  expect(
    phone.state.getTimedInstancesForEffort('sl-hold')[0].state,
    TimedState.active,
    reason: 'precondition: the wrist\'s hold is running on the phone',
  );
  if (focus == 'sl-hold') {
    expect(
      find.widgetWithText(FilledButton, 'Log Hold'),
      findsOneWidget,
      reason: 'precondition: the screen shows the adopted hold running',
    );
  }
  return phone;
}

/// The wrist stops the hold; the phone gives the interval back.
Future<void> _wristStopsTheHold(WidgetTester tester, _Phone phone) async {
  await phone.router.receive(
    _stopFrame(
      slot: 'sl-hold',
      startedAt: _startedAgo(40),
      stoppedAt: _startedAgo(0),
    ),
  );
  await phone.adoption.flush();
  await tester.pump();
  await tester.pump();
  expect(
    phone.state.getTimedInstancesForEffort('sl-hold')[0].state,
    TimedState.notStarted,
    reason: 'precondition: the phone gave the interval back (not started)',
  );
}

void main() {
  testWidgets('S-R1 a released hold shows no stray elapsed time', (
    WidgetTester tester,
  ) async {
    final phone = await _phoneWithAdoptedHold(tester);
    await _wristStopsTheHold(tester, phone);

    expect(
      find.widgetWithText(FilledButton, 'Start'),
      findsOneWidget,
      reason: 'S-R1 the given-back interval offers Start again',
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('count-up-digits')),
        matching: find.textContaining(RegExp(r'00:[1-9]\d')),
      ),
      findsNothing,
      reason:
          'S-R1 a hold that is not started shows 00:00, not the frozen digits '
          'it had when the wrist let go of it',
    );
    expect(phone.failures, isEmpty);
  });

  testWidgets('S-R2 the phone can start a hold right after the wrist let go', (
    WidgetTester tester,
  ) async {
    // The user is on the next exercise; the wrist's timer named the previous.
    final phone = await _phoneWithAdoptedHold(tester, focus: 'sl-next');
    await _wristStopsTheHold(tester, phone);

    await tester.tap(find.widgetWithText(FilledButton, 'Start'));
    await tester.pump();
    await tester.pump();

    expect(
      find.text(
        'Another set is still in progress. Pause or finish it before starting '
        'a new timer.',
      ),
      findsNothing,
      reason:
          'S-R2 nothing is running, so nothing may block the phone\'s own '
          'Start',
    );
    expect(
      phone.state.getTimedInstancesForEffort('sl-next')[0].state,
      TimedState.active,
      reason: 'S-R2 the phone\'s Start took effect',
    );
    expect(phone.failures, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });
}
