// Plan 351a Phase 3B-2 — the Summary's Share button and the preview sheet.
//
// Scenarios S-35140..S-35149 of
// `docs/plans/2026-11-29-351a-share-card-readout-plan/2026-11-29-351a-share-card-readout-plan.md`.
//
// Mock repository only — every seeded value lands before the first pump and
// no tap in a widget test persists through the real store (a store write
// inside `testWidgets` never settles). The capture's `toImage` is real async
// work, so the taps that share wait inside `tester.runAsync`, as
// `test/avatar_crop_capture_pixels_test.dart` does.

import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/core/constants/metric_ids.dart';
import 'package:omnitrain/core/constants/modality.dart';
import 'package:omnitrain/core/constants/omni_theme.dart';
import 'package:omnitrain/core/services/session_summary_service.dart';
import 'package:omnitrain/core/services/share_image_gateway.dart';
import 'package:omnitrain/core/utils/unit_formatter.dart';
import 'package:omnitrain/data/models/models.dart';
import 'package:omnitrain/data/repositories/mock_workout_repository.dart';
import 'package:omnitrain/features/session/session_summary_screen.dart';
import 'package:omnitrain/state/routine/routine_state.dart';
import 'package:omnitrain/state/settings/settings_state.dart';
import 'package:omnitrain/state/workout/workout_state.dart';
import 'package:omnitrain/widgets/share/session_share_card.dart';
import 'package:omnitrain/widgets/share/session_share_sheet.dart';

import 'helpers/fake_preferences_service.dart';
import 'helpers/fake_timer_alert_service.dart';

// ─── Fixture (copied from test/summary_exercise_list_screen_test.dart) ──────

const _benchPress = 'Bench Press';
const _plank = 'Plank';
const _run = 'Run';
const _shareKey = Key('session_summary_share_button');
const _shareImageKey = Key('share_sheet_share_image');

/// 09:00 on the day [daysAgo] days ago — a past day, so the Summary opens as a
/// historical one.
DateTime _seededDay(int daysAgo) {
  final now = DateTime.now();
  final day = DateTime(
    now.year,
    now.month,
    now.day,
  ).subtract(Duration(days: daysAgo));
  return DateTime(day.year, day.month, day.day, 9);
}

int _dayStartMs(int daysAgo) => _seededDay(daysAgo).millisecondsSinceEpoch;

Future<MockWorkoutRepository> _freshRepo() async {
  final repo = MockWorkoutRepository();
  await repo.initialize();
  return repo;
}

/// A `SettingsState` with the feeling prompt off, so the summary screen never
/// opens a sheet over the button under test.
Future<SettingsState> _settings(
  MockWorkoutRepository repo, {
  String weightUnit = 'kg',
}) async {
  final settings = SettingsState(repo, fakePreferencesService());
  await settings.setShowFeelingSurvey(false);
  await settings.setPreferredWeightUnit(weightUnit);
  return settings;
}

/// One completed session with the strength fixture: `Bench Press` (`set`) —
/// by default 10 reps at 60 kg then 8 reps at 60 kg; passing [benchReps] (with
/// [benchWeightKg]) replaces that with the single set the S-35126 sessions
/// need — and `Plank` (`timed`) with one hold finished at 60 s.
Future<String> _seedStrength(
  MockWorkoutRepository repo, {
  required String sessionId,
  required int daysAgo,
  String? modality,
  String? title,
  int? benchReps,
  double? benchWeightKg,
  bool isRolling = false,
}) async {
  final start = _dayStartMs(daysAgo);
  final end = start + 3600000;
  await repo.createSession(
    TrainingSession(
      id: sessionId,
      ownerUserId: 'user-1',
      startedAtMs: start,
      endedAtMs: end,
      modality: modality,
      isRolling: isRolling,
      title: title ?? 'Strength',
      createdAtMs: start,
      updatedAtMs: end,
    ),
  );
  final segmentId = 'seg-$sessionId';
  await repo.createSegment(
    SessionSegment(
      id: segmentId,
      sessionId: sessionId,
      orderIndex: 0,
      segmentType: 'workout',
      name: 'Main Workout',
      createdAtMs: start,
      updatedAtMs: start,
    ),
  );

  final setEffortId = 'e-$sessionId-0';
  await repo.createEffort(
    SegmentEffort(
      id: setEffortId,
      segmentId: segmentId,
      orderIndex: 0,
      topLevelOrderIndex: 0,
      effortKind: 'set',
      exerciseId: 'ex-0',
      createdAtMs: start,
      updatedAtMs: start,
    ),
  );
  await repo.createExercise(
    Exercise(
      id: 'ex-0',
      name: _benchPress,
      capabilities: const ['load'],
      createdAtMs: start,
      updatedAtMs: start,
    ),
  );
  if (benchReps == null) {
    await repo.createObservation(_repsRow(setEffortId, 0, 10, start));
    await repo.createObservation(_weightRow(setEffortId, 0, 60.0, start));
    await repo.createObservation(_repsRow(setEffortId, 1, 8, start));
    await repo.createObservation(_weightRow(setEffortId, 1, 60.0, start));
  } else {
    await repo.createObservation(_repsRow(setEffortId, 0, benchReps, start));
    await repo.createObservation(
      _weightRow(setEffortId, 0, benchWeightKg ?? 60.0, start),
    );
  }

  final timedEffortId = 'e-$sessionId-1';
  await repo.createEffort(
    SegmentEffort(
      id: timedEffortId,
      segmentId: segmentId,
      orderIndex: 1,
      topLevelOrderIndex: 1,
      effortKind: 'timed',
      exerciseId: 'ex-1',
      createdAtMs: start,
      updatedAtMs: start,
    ),
  );
  await repo.createExercise(
    Exercise(id: 'ex-1', name: _plank, createdAtMs: start, updatedAtMs: start),
  );
  await repo.createTimedInstance(
    TimedInstance(
      id: 'ti-$timedEffortId-0',
      effortId: timedEffortId,
      entryIndex: 0,
      targetDurationSecs: 60,
      actualDurationSecs: 60,
      startedAtMs: start,
      finishedAtMs: start + 60000,
      state: TimedState.finished,
      createdAtMs: start,
      updatedAtMs: start,
    ),
  );
  return sessionId;
}

/// A session whose one exercise exists but holds no logged work (S-35142's
/// first fixture): `Bench Press` (`set`) with one skipped set and one set at
/// zero reps. A skipped set is a reps row whose `valueBool` marks the skip —
/// what `markSetSkipped` writes; a zero-rep set is a reps row whose value is 0.
Future<String> _seedNoLoggedWork(
  MockWorkoutRepository repo, {
  required String sessionId,
  required int daysAgo,
}) async {
  final start = _dayStartMs(daysAgo);
  final end = start + 3600000;
  await repo.createSession(
    TrainingSession(
      id: sessionId,
      ownerUserId: 'user-1',
      startedAtMs: start,
      endedAtMs: end,
      modality: Modality.resistanceLifting,
      title: 'Strength',
      createdAtMs: start,
      updatedAtMs: end,
    ),
  );
  final segmentId = 'seg-$sessionId';
  await repo.createSegment(
    SessionSegment(
      id: segmentId,
      sessionId: sessionId,
      orderIndex: 0,
      segmentType: 'workout',
      name: 'Main Workout',
      createdAtMs: start,
      updatedAtMs: start,
    ),
  );

  final setEffortId = 'e-$sessionId-0';
  await repo.createEffort(
    SegmentEffort(
      id: setEffortId,
      segmentId: segmentId,
      orderIndex: 0,
      topLevelOrderIndex: 0,
      effortKind: 'set',
      exerciseId: 'ex-0',
      createdAtMs: start,
      updatedAtMs: start,
    ),
  );
  await repo.createExercise(
    Exercise(
      id: 'ex-0',
      name: _benchPress,
      capabilities: const ['load'],
      createdAtMs: start,
      updatedAtMs: start,
    ),
  );
  await repo.createObservation(
    EffortObservation(
      id: 'obs-$setEffortId-0-reps',
      effortId: setEffortId,
      metricId: MetricIds.reps,
      unitId: MetricIds.unitReps,
      valueInt: 0,
      valueBool: true,
      createdAtMs: start,
      updatedAtMs: start,
    ),
  );
  await repo.createObservation(
    EffortObservation(
      id: 'obs-$setEffortId-1-reps',
      effortId: setEffortId,
      metricId: MetricIds.reps,
      unitId: MetricIds.unitReps,
      valueInt: 0,
      valueBool: false,
      createdAtMs: start,
      updatedAtMs: start,
    ),
  );
  return sessionId;
}

/// A cardio session: `Run` as one `timed` effort holding two 900 s runs
/// (S-35148's neighbours), modality `cardio_endurance`, no energy row.
Future<String> _seedCardio(
  MockWorkoutRepository repo, {
  required String sessionId,
  required int daysAgo,
}) async {
  final start = _dayStartMs(daysAgo);
  final end = start + 1800000;
  await repo.createSession(
    TrainingSession(
      id: sessionId,
      ownerUserId: 'user-1',
      startedAtMs: start,
      endedAtMs: end,
      modality: Modality.cardioEndurance,
      title: 'Strength',
      createdAtMs: start,
      updatedAtMs: end,
    ),
  );
  final segmentId = 'seg-$sessionId';
  await repo.createSegment(
    SessionSegment(
      id: segmentId,
      sessionId: sessionId,
      orderIndex: 0,
      segmentType: 'workout',
      name: 'Main Workout',
      createdAtMs: start,
      updatedAtMs: start,
    ),
  );

  final timedEffortId = 'e-$sessionId-0';
  await repo.createEffort(
    SegmentEffort(
      id: timedEffortId,
      segmentId: segmentId,
      orderIndex: 0,
      topLevelOrderIndex: 0,
      effortKind: 'timed',
      exerciseId: 'ex-0',
      createdAtMs: start,
      updatedAtMs: start,
    ),
  );
  await repo.createExercise(
    Exercise(
      id: 'ex-0',
      name: _run,
      capabilities: const ['time'],
      createdAtMs: start,
      updatedAtMs: start,
    ),
  );
  for (final entry in {0, 1}) {
    await repo.createTimedInstance(
      TimedInstance(
        id: 'ti-$timedEffortId-$entry',
        effortId: timedEffortId,
        entryIndex: entry,
        targetDurationSecs: 900,
        actualDurationSecs: 900,
        startedAtMs: start + entry * 900000,
        finishedAtMs: start + entry * 900000 + 900000,
        state: TimedState.finished,
        createdAtMs: start,
        updatedAtMs: start,
      ),
    );
  }
  return sessionId;
}

/// A session-scope heart-rate summary on [sessionId] (copied from
/// `test/session_summary_heart_rate_test.dart`).
Future<void> _seedHeartRate(
  MockWorkoutRepository repo,
  String sessionId, {
  required double avg,
  required double max,
}) async {
  final now = DateTime.now().millisecondsSinceEpoch;
  await repo.createSensorSummary(
    SensorSummary(
      sessionId: sessionId,
      scope: SensorSummary.scopeSession,
      targetId: sessionId,
      windowStartMs: now - 3600000,
      windowEndMs: now,
      avgHeartRateBpm: avg,
      maxHeartRateBpm: max,
      createdAtMs: now,
    ),
  );
}

EffortObservation _repsRow(String effortId, int number, int reps, int atMs) =>
    EffortObservation(
      id: 'obs-$effortId-$number-reps',
      effortId: effortId,
      metricId: MetricIds.reps,
      unitId: MetricIds.unitReps,
      valueInt: reps,
      valueBool: false,
      createdAtMs: atMs,
      updatedAtMs: atMs,
    );

EffortObservation _weightRow(
  String effortId,
  int number,
  double kg,
  int atMs,
) => EffortObservation(
  id: 'obs-$effortId-$number-weight',
  effortId: effortId,
  metricId: MetricIds.weight,
  unitId: MetricIds.unitKg,
  valueReal: kg,
  createdAtMs: atMs,
  updatedAtMs: atMs,
);

/// A distance row on a timed entry (copied from
/// `test/session_summary_distance_test.dart`).
EffortObservation _distanceRow(
  String effortId,
  int entryIndex,
  double metres,
  String? source,
  int atMs,
) => EffortObservation(
  id: 'obs-$effortId-$entryIndex-distance',
  effortId: effortId,
  metricId: MetricIds.distance,
  unitId: MetricIds.unitMeters,
  valueReal: metres,
  valueSource: source,
  createdAtMs: atMs,
  updatedAtMs: atMs,
);

// ─── Harness ────────────────────────────────────────────────────────────────

/// Pumps the Summary over the seeded session. [pushed] pushes the screen over
/// a home route instead of making it the home, so Done can pop it.
Future<WorkoutState> _pumpSummary(
  WidgetTester tester,
  MockWorkoutRepository repo, {
  required String sessionId,
  SettingsState? settings,
  bool openedFromCalendar = false,
  ShareImageGateway? gateway,
  Size? surface = const Size(400, 2400),
  bool pushed = false,
}) async {
  if (surface != null) {
    await tester.binding.setSurfaceSize(surface);
    addTearDown(() => tester.binding.setSurfaceSize(null));
  }
  final resolvedSettings = settings ?? await _settings(repo);
  final state = WorkoutState(repo);
  await state.loadHistoricalSession(sessionId);

  final screen = SessionSummaryScreen(
    workoutState: state,
    routineState: RoutineState(repo),
    sessionSummaryService: SessionSummaryService(repo),
    settingsState: resolvedSettings,
    timerAlertService: FakeTimerAlertService(),
    openedFromCalendar: openedFromCalendar,
    shareImageGateway: gateway,
  );

  if (pushed) {
    await tester.pumpWidget(_pusherHome(screen));
    await tester.pumpAndSettle();
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  } else {
    await tester.pumpWidget(MaterialApp(home: screen));
    await tester.pumpAndSettle();
  }
  return state;
}

/// A plain home whose `open` button pushes [route] over it, so the summary
/// can be closed with Done's own pop (no transition, as
/// `test/summary_note_survives_quick_done_test.dart` builds it).
Widget _pusherHome(Widget route) {
  return MaterialApp(
    home: Scaffold(
      body: Center(
        child: Builder(
          builder: (context) => ElevatedButton(
            onPressed: () {
              Navigator.of(context).push(
                PageRouteBuilder<void>(
                  transitionDuration: Duration.zero,
                  reverseTransitionDuration: Duration.zero,
                  pageBuilder: (_, _, _) => route,
                ),
              );
            },
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
}

/// The file name the summary hands to the gateway: the session's local start
/// date, never typed by hand.
String _expectedFileName(int daysAgo) {
  final start = _seededDay(daysAgo);
  String two(int n) => n.toString().padLeft(2, '0');
  return 'omnitrain-workout-${start.year}-${two(start.month)}-'
      '${two(start.day)}.png';
}

// ─── Fakes ──────────────────────────────────────────────────────────────────

class _FakeShareGateway implements ShareImageGateway {
  final calls = <({String fileName, Uint8List bytes, Rect? origin})>[];
  bool result = true;

  /// When set, `sharePng` awaits it: the share stays pending until the test
  /// completes the gate.
  Completer<bool>? gate;

  @override
  Future<bool> sharePng({
    required String fileName,
    required Uint8List bytes,
    Rect? origin,
  }) async {
    calls.add((fileName: fileName, bytes: bytes, origin: origin));
    final gate = this.gate;
    if (gate != null) return gate.future;
    return result;
  }
}

/// The energy read the summary's load awaits last: held until the test
/// completes [energyGate], so the button's disabled-while-loading state is
/// observable (S-35141).
class _GatedRepo extends MockWorkoutRepository {
  Completer<void>? energyGate;

  @override
  Future<SessionEnergy?> getSessionEnergy(String sessionId) async {
    final gate = energyGate;
    if (gate != null) await gate.future;
    return super.getSessionEnergy(sessionId);
  }
}

// ─── Capture decoding (the avatar-capture precedent) ────────────────────────

Future<({int width, int height, List<int> pixel55, List<int> pixelBody})>
_decodePngPixel(Uint8List pngBytes) async {
  final codec = await ui.instantiateImageCodec(pngBytes);
  final frame = await codec.getNextFrame();
  final image = frame.image;
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  final offset = (5 * image.width + 5) * 4;
  // A point in the card's left padding, clear of the centred text: always
  // the surface colour (the accent bar covers the top rows).
  final bodyOffset = (600 * image.width + 30) * 4;
  final result = (
    width: image.width,
    height: image.height,
    pixel55: <int>[
      data!.getUint8(offset),
      data.getUint8(offset + 1),
      data.getUint8(offset + 2),
      data.getUint8(offset + 3),
    ],
    pixelBody: <int>[
      data.getUint8(bodyOffset),
      data.getUint8(bodyOffset + 1),
      data.getUint8(bodyOffset + 2),
      data.getUint8(bodyOffset + 3),
    ],
  );
  image.dispose();
  codec.dispose();
  return result;
}

/// Taps the Share image button and lets its real `toImage` work finish, the
/// way the avatar capture test drives the sheet.
Future<void> _tapShareImageAndWait(WidgetTester tester) async {
  await tester.tap(find.byKey(_shareImageKey));
  await tester.runAsync(() async {
    await Future<void>.delayed(const Duration(milliseconds: 1500));
  });
  await tester.pumpAndSettle();
}

void _expectPixel(List<int> pixel, Color color, String reason) {
  int channel(double component) => (component * 255.0).round();
  expect(pixel[0], closeTo(channel(color.r), 1), reason: reason);
  expect(pixel[1], closeTo(channel(color.g), 1), reason: reason);
  expect(pixel[2], closeTo(channel(color.b), 1), reason: reason);
  expect(pixel[3], closeTo(channel(color.a), 1), reason: reason);
}

void main() {
  // ══════════════════════════════════════════════════════════════════════════
  // S-35140 — the button on both entry points
  // ══════════════════════════════════════════════════════════════════════════

  testWidgets(
    'S-35140 the Share button sits right of Done and is enabled on both '
    'entry points',
    (tester) async {
      Future<void> pumpAndAssert(bool openedFromCalendar) async {
        final repo = await _freshRepo();
        await _seedStrength(
          repo,
          sessionId: 's-strength',
          daysAgo: 3,
          modality: Modality.resistanceLifting,
          title: 'Push Day',
        );

        await _pumpSummary(
          tester,
          repo,
          sessionId: 's-strength',
          openedFromCalendar: openedFromCalendar,
        );

        final shareFinder = find.byKey(_shareKey);
        expect(shareFinder, findsOneWidget);
        expect(
          tester.widget<OutlinedButton>(shareFinder).onPressed,
          isNotNull,
          reason: 'logged work + ready figures: the Share button is enabled',
        );
        expect(find.byTooltip('Share workout'), findsOneWidget);

        final shareRect = tester.getRect(shareFinder);
        final doneRect = tester.getRect(
          find.ancestor(
            of: find.text('Done'),
            matching: find.byType(FilledButton),
          ),
        );
        expect(
          shareRect.left,
          greaterThanOrEqualTo(doneRect.right),
          reason: 'Share sits right of Done',
        );
        expect(
          shareRect.center.dy,
          closeTo(doneRect.center.dy, 0.5),
          reason: 'Share and Done share a row',
        );
        expect(
          shareRect.height,
          OmniTheme.buttonPrimaryHeight,
          reason: 'Share is Done-height',
        );
      }

      await pumpAndAssert(false);
      await pumpAndAssert(true);
    },
  );

  // ══════════════════════════════════════════════════════════════════════════
  // S-35141 — disabled while loading
  // ══════════════════════════════════════════════════════════════════════════

  testWidgets('S-35141 the Share button is disabled while the figures load', (
    tester,
  ) async {
    final repo = _GatedRepo();
    await repo.initialize();
    final gate = Completer<void>();
    repo.energyGate = gate;
    await _seedStrength(
      repo,
      sessionId: 's-strength',
      daysAgo: 3,
      modality: Modality.resistanceLifting,
      title: 'Push Day',
    );

    // No pumpAndSettle: the energy read is parked on the gate.
    await tester.binding.setSurfaceSize(const Size(400, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final state = WorkoutState(repo);
    await state.loadHistoricalSession('s-strength');
    await tester.pumpWidget(
      MaterialApp(
        home: SessionSummaryScreen(
          workoutState: state,
          routineState: RoutineState(repo),
          sessionSummaryService: SessionSummaryService(repo),
          settingsState: await _settings(repo),
          timerAlertService: FakeTimerAlertService(),
          shareImageGateway: _FakeShareGateway(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(
      tester.widget<OutlinedButton>(find.byKey(_shareKey)).onPressed,
      isNull,
      reason: 'the figures are still loading',
    );

    gate.complete();
    await tester.pumpAndSettle();

    expect(
      tester.widget<OutlinedButton>(find.byKey(_shareKey)).onPressed,
      isNotNull,
      reason: 'once the figures are ready the Share button is enabled',
    );
  });

  // ══════════════════════════════════════════════════════════════════════════
  // S-35142 — nothing to share
  // ══════════════════════════════════════════════════════════════════════════

  testWidgets('S-35142 a session with no logged work disables Share and says '
      'so', (tester) async {
    final repo = await _freshRepo();
    final start = _dayStartMs(2);
    await repo.createSession(
      TrainingSession(
        id: 's-empty',
        ownerUserId: 'user-1',
        startedAtMs: start,
        endedAtMs: start + 3600000,
        createdAtMs: start,
        updatedAtMs: start + 3600000,
      ),
    );
    await repo.createSegment(
      SessionSegment(
        id: 'seg-s-empty',
        sessionId: 's-empty',
        orderIndex: 0,
        segmentType: 'workout',
        name: 'Main Workout',
        createdAtMs: start,
        updatedAtMs: start,
      ),
    );

    await _pumpSummary(tester, repo, sessionId: 's-empty');

    expect(
      tester.widget<OutlinedButton>(find.byKey(_shareKey)).onPressed,
      isNull,
    );
    expect(find.byTooltip('Nothing to share yet'), findsOneWidget);
  });

  testWidgets('S-35142 an exercise with only a skipped set and a zero-reps '
      'set is not logged work', (tester) async {
    final repo = await _freshRepo();
    await _seedNoLoggedWork(repo, sessionId: 's-nolog', daysAgo: 2);

    await _pumpSummary(tester, repo, sessionId: 's-nolog');

    expect(
      tester.widget<OutlinedButton>(find.byKey(_shareKey)).onPressed,
      isNull,
    );
    expect(find.byTooltip('Nothing to share yet'), findsOneWidget);
  });

  // ══════════════════════════════════════════════════════════════════════════
  // S-35143 — share leaves the session alone
  // ══════════════════════════════════════════════════════════════════════════

  testWidgets('S-35143 sharing opens the sheet and leaves the session alone', (
    tester,
  ) async {
    final gateway = _FakeShareGateway();
    final repo = await _freshRepo();
    await _seedStrength(
      repo,
      sessionId: 's-strength',
      daysAgo: 3,
      modality: Modality.resistanceLifting,
      title: 'Push Day',
    );

    final state = await _pumpSummary(
      tester,
      repo,
      sessionId: 's-strength',
      openedFromCalendar: true,
      gateway: gateway,
      pushed: true,
    );

    final before = state.currentSession!;
    final idBefore = before.id;
    final endedBefore = before.endedAtMs;
    final noteBefore = before.note;

    await tester.tap(find.byKey(_shareKey));
    await tester.pumpAndSettle();

    expect(find.byType(SessionShareSheet), findsOneWidget);
    expect(find.text('Share image'), findsOneWidget);
    // The summary behind the sheet shows the same title.
    final inSheet = find.descendant(
      of: find.byType(SessionShareSheet),
      matching: find.text('Push Day'),
    );
    expect(inSheet, findsOneWidget);
    expect(find.text('OmniTrain'), findsOneWidget);

    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    expect(find.byType(SessionShareSheet), findsNothing);
    expect(find.text('Done'), findsOneWidget);
    expect(state.currentSession!.id, idBefore);
    expect(state.currentSession!.endedAtMs, endedBefore);
    expect(state.currentSession!.note, noteBefore);
    expect(gateway.calls, isEmpty);
    expect(find.text('Workout session saved successfully'), findsNothing);

    // Done on a calendar-opened summary only pops the screen.
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();

    expect(find.byType(SessionSummaryScreen), findsNothing);
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('S-35143 post-workout: Done after Share still saves and leaves, '
      'and dismissing the sheet does not leave', (tester) async {
    final gateway = _FakeShareGateway();
    final repo = await _freshRepo();
    await _seedStrength(
      repo,
      sessionId: 's-strength',
      daysAgo: 3,
      modality: Modality.resistanceLifting,
      title: 'Push Day',
    );

    final state = await _pumpSummary(
      tester,
      repo,
      sessionId: 's-strength',
      openedFromCalendar: false,
      gateway: gateway,
      pushed: true,
    );

    final before = state.currentSession!;
    final idBefore = before.id;
    final endedBefore = before.endedAtMs;
    final noteBefore = before.note;

    await tester.tap(find.byKey(_shareKey));
    await tester.pumpAndSettle();

    expect(find.byType(SessionShareSheet), findsOneWidget);
    expect(find.text('Share image'), findsOneWidget);

    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    expect(find.byType(SessionShareSheet), findsNothing);
    expect(find.byType(SessionSummaryScreen), findsOneWidget);
    expect(find.byKey(_shareKey), findsOneWidget);
    expect(state.currentSession!.id, idBefore);
    expect(state.currentSession!.endedAtMs, endedBefore);
    expect(state.currentSession!.note, noteBefore);
    expect(gateway.calls, isEmpty);
    expect(find.text('Workout session saved successfully'), findsNothing);

    // Done on a post-workout summary still runs the Done flow: back to the
    // first route, with the saved message.
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();

    expect(find.byType(SessionSummaryScreen), findsNothing);
    expect(find.text('open'), findsOneWidget);
    expect(find.text('Workout session saved successfully'), findsOneWidget);
  });

  // ══════════════════════════════════════════════════════════════════════════
  // S-35144 — the image is the active theme at 1080 x 1350
  // ══════════════════════════════════════════════════════════════════════════

  testWidgets('S-35144 the captured image is the active theme at 1080 x 1350', (
    tester,
  ) async {
    addTearDown(() => OmniTheme.activeTheme = AppTheme.abyssalNeon);

    final repo = await _freshRepo();
    await _seedStrength(
      repo,
      sessionId: 's-strength',
      daysAgo: 3,
      modality: Modality.resistanceLifting,
      title: 'Push Day',
    );

    final samples = <AppTheme, List<int>>{};
    for (final theme in [AppTheme.abyssalNeon, AppTheme.crimsonDojo]) {
      OmniTheme.activeTheme = theme;
      final gateway = _FakeShareGateway();
      final state = await _pumpSummary(
        tester,
        repo,
        sessionId: 's-strength',
        openedFromCalendar: true,
        gateway: gateway,
      );

      await tester.tap(find.byKey(_shareKey));
      await tester.pumpAndSettle();
      await _tapShareImageAndWait(tester);

      expect(gateway.calls, hasLength(1));
      expect(gateway.calls.single.fileName, _expectedFileName(3));
      expect(gateway.calls.single.origin, isNotNull);
      expect(find.byType(SessionShareSheet), findsNothing);

      late ({int width, int height, List<int> pixel55, List<int> pixelBody})
      decoded;
      await tester.runAsync(() async {
        decoded = await _decodePngPixel(gateway.calls.single.bytes);
      });
      expect(decoded.width, 1080);
      expect(decoded.height, 1350);
      final colors = OmniTheme.colorsForTheme(theme);
      // The top rows are the card's accent bar; the padding below is surface.
      _expectPixel(decoded.pixel55, colors.primary, '${theme.name} accent bar');
      _expectPixel(decoded.pixelBody, colors.surface, '${theme.name} surface');

      samples[theme] = decoded.pixel55;
      expect(state.currentSession!.id, 's-strength');
    }
    final neon = samples[AppTheme.abyssalNeon]!;
    final crimson = samples[AppTheme.crimsonDojo]!;
    expect(
      neon[0] != crimson[0] ||
          neon[1] != crimson[1] ||
          neon[2] != crimson[2] ||
          neon[3] != crimson[3],
      isTrue,
      reason: 'the two themes must capture differently',
    );
  });

  // ══════════════════════════════════════════════════════════════════════════
  // S-35145 — share failure
  // ══════════════════════════════════════════════════════════════════════════

  testWidgets('S-35145 a failed share shows the retry message and keeps the '
      'sheet open', (tester) async {
    final gateway = _FakeShareGateway()..result = false;
    final repo = await _freshRepo();
    await _seedStrength(
      repo,
      sessionId: 's-strength',
      daysAgo: 3,
      modality: Modality.resistanceLifting,
      title: 'Push Day',
    );

    await _pumpSummary(
      tester,
      repo,
      sessionId: 's-strength',
      openedFromCalendar: true,
      gateway: gateway,
    );

    await tester.tap(find.byKey(_shareKey));
    await tester.pumpAndSettle();
    await _tapShareImageAndWait(tester);

    expect(find.text('Could not share the card. Try again.'), findsOneWidget);
    expect(find.byType(SessionShareSheet), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byKey(_shareImageKey)).onPressed,
      isNotNull,
      reason: 'Share image is enabled again after the failure',
    );
  });

  // ══════════════════════════════════════════════════════════════════════════
  // S-35146 — double tap
  // ══════════════════════════════════════════════════════════════════════════

  testWidgets('S-35146 a double tap shares once', (tester) async {
    final gate = Completer<bool>();
    final gateway = _FakeShareGateway()..gate = gate;
    final repo = await _freshRepo();
    await _seedStrength(
      repo,
      sessionId: 's-strength',
      daysAgo: 3,
      modality: Modality.resistanceLifting,
      title: 'Push Day',
    );

    await _pumpSummary(
      tester,
      repo,
      sessionId: 's-strength',
      openedFromCalendar: true,
      gateway: gateway,
    );

    await tester.tap(find.byKey(_shareKey));
    await tester.pumpAndSettle();

    // First tap: the capture is real async work, then the gateway parks on
    // the gate — the share stays pending.
    await tester.tap(find.byKey(_shareImageKey));
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 1500));
    });
    await tester.pumpAndSettle();

    expect(
      tester.widget<FilledButton>(find.byKey(_shareImageKey)).onPressed,
      isNull,
      reason: 'the share is pending',
    );

    // The second tap hits a disabled button: nothing happens.
    await tester.tap(find.byKey(_shareImageKey));
    await tester.pumpAndSettle();
    expect(gateway.calls, hasLength(1));

    gate.complete(true);
    await tester.pumpAndSettle();

    expect(gateway.calls, hasLength(1), reason: 'still exactly one call');
    expect(find.byType(SessionShareSheet), findsNothing);
  });

  // ══════════════════════════════════════════════════════════════════════════
  // S-35147 — narrow screen
  // ══════════════════════════════════════════════════════════════════════════

  testWidgets('S-35147 the sheet fits 280 x 653 with large text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(280, 653);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final repo = await _freshRepo();
    await _seedStrength(
      repo,
      sessionId: 's-strength',
      daysAgo: 3,
      modality: Modality.resistanceLifting,
      title: 'Push Day',
    );

    // _pumpSummary with no surface size: the view above sets the screen.
    final state = WorkoutState(repo);
    await state.loadHistoricalSession('s-strength');
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
        child: MaterialApp(
          home: SessionSummaryScreen(
            workoutState: state,
            routineState: RoutineState(repo),
            sessionSummaryService: SessionSummaryService(repo),
            settingsState: await _settings(repo),
            timerAlertService: FakeTimerAlertService(),
            openedFromCalendar: true,
            shareImageGateway: _FakeShareGateway(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester.takeException(),
      isNull,
      reason: 'the summary fits 280 x 653',
    );

    await tester.tap(find.byKey(_shareKey));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull, reason: 'the sheet fits 280 x 653');

    final cardRect = tester.getRect(find.byType(SessionShareCard));
    final sheetRect = tester.getRect(find.byType(SessionShareSheet));
    expect(
      cardRect.width,
      lessThanOrEqualTo(sheetRect.width),
      reason: 'the preview card never renders wider than the sheet',
    );

    final shareRect = tester.getRect(find.byKey(_shareImageKey));
    expect(shareRect.left, greaterThanOrEqualTo(0));
    expect(shareRect.top, greaterThanOrEqualTo(0));
    expect(shareRect.right, lessThanOrEqualTo(280));
    expect(shareRect.bottom, lessThanOrEqualTo(653));
  });

  // ══════════════════════════════════════════════════════════════════════════
  // S-35148 — heart rate on a past session
  // ══════════════════════════════════════════════════════════════════════════

  testWidgets('S-35148 the card shows a past session\'s avg heart rate', (
    tester,
  ) async {
    final gateway = _FakeShareGateway();
    final repo = await _freshRepo();
    await _seedCardio(repo, sessionId: 's-cardio', daysAgo: 2);
    await _seedHeartRate(repo, 's-cardio', avg: 141, max: 168);

    await _pumpSummary(
      tester,
      repo,
      sessionId: 's-cardio',
      openedFromCalendar: true,
      gateway: gateway,
    );

    await tester.tap(find.byKey(_shareKey));
    await tester.pumpAndSettle();

    // The summary behind the sheet shows the same heart-rate row.
    final inSheet = find.descendant(
      of: find.byType(SessionShareSheet),
      matching: find.text('AVG HEART RATE'),
    );
    expect(inSheet, findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(SessionShareSheet),
        matching: find.text('141 bpm'),
      ),
      findsOneWidget,
    );
  });

  // ══════════════════════════════════════════════════════════════════════════
  // S-35156 — the preview card has an outline outside the captured card
  // ══════════════════════════════════════════════════════════════════════════

  testWidgets('S-35156 the preview outlines the card outside the capture', (
    tester,
  ) async {
    final repo = await _freshRepo();
    await _seedCardio(repo, sessionId: 's-cardio', daysAgo: 2);

    await _pumpSummary(
      tester,
      repo,
      sessionId: 's-cardio',
      openedFromCalendar: true,
      gateway: _FakeShareGateway(),
    );

    await tester.tap(find.byKey(_shareKey));
    await tester.pumpAndSettle();

    // A foreground border wraps the card, so the card's own RepaintBoundary
    // (and the shared PNG) stay without it.
    final outline = find.ancestor(
      of: find.byType(SessionShareCard),
      matching: find.byWidgetPredicate(
        (w) =>
            w is DecoratedBox &&
            w.position == DecorationPosition.foreground &&
            (w.decoration as BoxDecoration).border != null,
      ),
    );
    expect(outline, findsOneWidget);
    final border =
        ((tester.widget(outline) as DecoratedBox).decoration as BoxDecoration)
                .border!
            as Border;
    expect(border.top.color, OmniTheme.colors.divider);
    expect(border.top.width, greaterThan(0));
  });

  // ══════════════════════════════════════════════════════════════════════════
  // S-35149a — the calendar card claims no record (351b: post-workout half
  // moved to test/session_summary_share_new_best_test.dart)
  // ══════════════════════════════════════════════════════════════════════════

  testWidgets('S-35149a the calendar card claims no record and has no switch', (
    tester,
  ) async {
    final repo = await _freshRepo();
    await _seedStrength(
      repo,
      sessionId: 's-100kg',
      daysAgo: 10,
      modality: Modality.resistanceLifting,
      title: 'Push Day',
      benchReps: 5,
      benchWeightKg: 100.0,
    );
    await _seedStrength(
      repo,
      sessionId: 's-110kg',
      daysAgo: 3,
      modality: Modality.resistanceLifting,
      title: 'Push Day',
      benchReps: 5,
      benchWeightKg: 110.0,
    );

    Future<void> run(bool openedFromCalendar, String sessionId) async {
      final gateway = _FakeShareGateway();
      await _pumpSummary(
        tester,
        repo,
        sessionId: sessionId,
        openedFromCalendar: openedFromCalendar,
        gateway: gateway,
      );

      await tester.tap(find.byKey(_shareKey));
      await tester.pumpAndSettle();

      expect(find.byType(SessionShareCard), findsOneWidget);
      expect(find.textContaining('New best'), findsNothing);
      expect(find.textContaining('est. 1RM'), findsNothing);
      expect(find.textContaining('record'), findsNothing);
      expect(find.byWidgetPredicate((w) => w is SegmentedButton), findsNothing);
      expect(find.byWidgetPredicate((w) => w is ToggleButtons), findsNothing);
      expect(find.byWidgetPredicate((w) => w is ChoiceChip), findsNothing);

      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(find.byType(SessionShareSheet), findsNothing);
    }

    await run(true, 's-100kg');
  });

  // ══════════════════════════════════════════════════════════════════════════
  // S-35150 — the DISTANCE tile sums the entries, in the display unit
  // ══════════════════════════════════════════════════════════════════════════

  testWidgets('S-35150 the DISTANCE tile sums the entries in the display unit', (
    tester,
  ) async {
    Future<void> run(String unit, {required bool estimated}) async {
      final repo = await _freshRepo();
      await _seedCardio(repo, sessionId: 's-cardio', daysAgo: 2);
      final atMs = _dayStartMs(2);
      await repo.createObservation(
        _distanceRow(
          'e-s-cardio-0',
          0,
          2500.0,
          EffortObservation.sourceEntered,
          atMs,
        ),
      );
      await repo.createObservation(
        _distanceRow(
          'e-s-cardio-0',
          1,
          2600.0,
          estimated ? EffortObservation.sourceEstimated : null,
          atMs,
        ),
      );

      final settings = await _settings(repo);
      await settings.setPreferredDistanceUnit(unit);
      await _pumpSummary(
        tester,
        repo,
        sessionId: 's-cardio',
        openedFromCalendar: true,
        settings: settings,
      );

      await tester.tap(find.byKey(_shareKey));
      await tester.pumpAndSettle();

      // The expected text derives from the unit's own metres-per-unit — the
      // same call the screen makes — never a typed constant.
      final expected =
          '${(5100.0 / UnitFormatter.metresPerUnit(unit)).toStringAsFixed(2)} '
          '$unit${estimated ? ' est.' : ''}';
      final card = find.byType(SessionShareCard);
      expect(
        find.descendant(of: card, matching: find.text('DISTANCE')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: card, matching: find.text(expected)),
        findsOneWidget,
      );

      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(find.byType(SessionShareSheet), findsNothing);

      // Tear the screen down before the next run: the figures load once in
      // initState, so a screen state reused across pumpWidget calls would
      // carry this run's figures into the next one.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    }

    // 5100 m is 3.17 mi (5100 / metresPerUnit('mi')), an estimate; the same
    // entries in km read 5.10 km with no estimate mark.
    await run('mi', estimated: true);
    await run('km', estimated: false);
  });

  // ══════════════════════════════════════════════════════════════════════════
  // S-35151 — a rolling session's card has no TIME tile
  // ══════════════════════════════════════════════════════════════════════════

  testWidgets("S-35151 a rolling session's card has no TIME tile", (
    tester,
  ) async {
    final repo = await _freshRepo();
    await _seedStrength(
      repo,
      sessionId: 's-rolling',
      daysAgo: 1,
      modality: Modality.resistanceLifting,
      title: 'Push Day',
      isRolling: true,
    );

    await _pumpSummary(
      tester,
      repo,
      sessionId: 's-rolling',
      openedFromCalendar: true,
      gateway: _FakeShareGateway(),
    );

    await tester.tap(find.byKey(_shareKey));
    await tester.pumpAndSettle();

    final card = find.byType(SessionShareCard);
    expect(
      find.descendant(of: card, matching: find.text('TIME')),
      findsNothing,
      reason: 'a rolling session shows no total time',
    );
    expect(
      find.descendant(of: card, matching: find.text('SETS')),
      findsOneWidget,
    );
  });

  // ══════════════════════════════════════════════════════════════════════════
  // S-35152 — an energy row fills the CALORIES tile
  // ══════════════════════════════════════════════════════════════════════════

  testWidgets('S-35152 an energy row fills the CALORIES tile', (tester) async {
    Future<void> run(bool measured) async {
      final repo = await _freshRepo();
      await _seedCardio(repo, sessionId: 's-cardio', daysAgo: 2);
      // Copied from test/session_summary_calories_test.dart's
      // _seedEstimatedEnergy: a measured row carries no body weight, an
      // estimated one stores the weight its estimate used.
      await repo.putSessionEnergy(
        SessionEnergy(
          sessionId: 's-cardio',
          activeKcal: 250,
          source: measured
              ? SessionEnergy.sourceMeasured
              : SessionEnergy.sourceEstimated,
          bodyWeightKg: measured ? null : 80.0,
          updatedAtMs: 1,
        ),
      );

      await _pumpSummary(
        tester,
        repo,
        sessionId: 's-cardio',
        openedFromCalendar: true,
        gateway: _FakeShareGateway(),
      );

      await tester.tap(find.byKey(_shareKey));
      await tester.pumpAndSettle();

      final card = find.byType(SessionShareCard);
      for (final label in ['TIME', 'ROUNDS', 'CALORIES']) {
        expect(
          find.descendant(of: card, matching: find.text(label)),
          findsOneWidget,
        );
      }
      expect(
        find.descendant(
          of: card,
          matching: find.text(measured ? '250 kcal' : '~250 kcal'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: card, matching: find.text('~250 kcal')),
        measured ? findsNothing : findsOneWidget,
      );

      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(find.byType(SessionShareSheet), findsNothing);

      // Tear the screen down before the next run: the figures load once in
      // initState, so a screen state reused across pumpWidget calls would
      // carry this run's energy row into the next one.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    }

    await run(true);
    await run(false);
  });

  // ══════════════════════════════════════════════════════════════════════════
  // S-35153 — the card formats weight in the chosen unit
  // ══════════════════════════════════════════════════════════════════════════

  testWidgets('S-35153 the card formats weight in the chosen unit', (
    tester,
  ) async {
    final repo = await _freshRepo();
    await _seedStrength(
      repo,
      sessionId: 's-strength',
      daysAgo: 3,
      modality: Modality.resistanceLifting,
      title: 'Push Day',
    );

    final settings = await _settings(repo, weightUnit: 'lbs');
    await _pumpSummary(
      tester,
      repo,
      sessionId: 's-strength',
      openedFromCalendar: true,
      settings: settings,
    );

    await tester.tap(find.byKey(_shareKey));
    await tester.pumpAndSettle();

    final card = find.byType(SessionShareCard);
    // The VOLUME tile is the session's 1080 kg through the lbs formatter —
    // derived from the same call the screen makes, then pinned.
    final expectedVolume = UnitFormatter.formatWeight(1080, settings);
    expect(expectedVolume, '2381.0 lbs');
    expect(
      find.descendant(of: card, matching: find.text(expectedVolume)),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: card,
        matching: find.text('10×132.3 lbs  8×132.3 lbs'),
      ),
      findsOneWidget,
    );
  });
}
