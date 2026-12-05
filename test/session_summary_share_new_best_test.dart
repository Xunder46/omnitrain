// Plan 351b Phase 3b — the share sheet's "New best" card and the switch.
//
// Scenarios S-35230..S-35241 of
// `docs/plans/2026-11-29-351b-share-card-new-best-plan/2026-11-29-351b-share-card-new-best-plan.md`.
//
// Mock repository only — every seeded value lands before the first pump and
// no tap in a widget test persists through the real store (a store write
// inside `testWidgets` never settles). The capture's `toImage` is real async
// work, so the taps that share wait inside `tester.runAsync`, as
// `test/session_summary_share_test.dart` (the copied harness's file) does.

import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/core/constants/metric_ids.dart';
import 'package:omnitrain/core/constants/modality.dart';
import 'package:omnitrain/core/constants/omni_theme.dart';
import 'package:omnitrain/core/services/session_summary_service.dart';
import 'package:omnitrain/core/services/share_image_gateway.dart';
import 'package:omnitrain/data/models/models.dart';
import 'package:omnitrain/data/repositories/mock_workout_repository.dart';
import 'package:omnitrain/features/session/session_summary_screen.dart';
import 'package:omnitrain/state/routine/routine_state.dart';
import 'package:omnitrain/state/settings/settings_state.dart';
import 'package:omnitrain/state/workout/workout_state.dart';
import 'package:omnitrain/widgets/share/session_new_best_card.dart';
import 'package:omnitrain/widgets/share/session_share_card.dart';
import 'package:omnitrain/widgets/share/session_share_sheet.dart';

import 'helpers/fake_preferences_service.dart';
import 'helpers/fake_timer_alert_service.dart';

// ─── Fixture (copied from test/session_summary_share_test.dart) ─────────────

const _benchPress = 'Bench Press';
const _plank = 'Plank';
const _shareKey = Key('session_summary_share_button');
const _shareImageKey = Key('share_sheet_share_image');
const _switchKey = Key('share_sheet_card_switch');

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
/// with [benchReps] and [benchWeightKg] a single set, the sessions the
/// S-35230 family needs — and `Plank` (`timed`) with one hold finished at
/// 60 s. [title] and [modality] pass through as given, so a null title stays
/// null (S-35241 needs a session without one).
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
      title: title,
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
  await repo.createObservation(_repsRow(setEffortId, 0, benchReps ?? 6, start));
  await repo.createObservation(
    _weightRow(setEffortId, 0, benchWeightKg ?? 60.0, start),
  );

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

/// One completed session with a bodyweight exercise: `Push-Up` (`set`), one
/// effort holding [sets] — each set a reps row with no weight row (weight 0
/// is what turns a set into a bodyweight one) and, when `extraKg > 0`, the
/// set's own `metric-extra-weight` row. Same scaffolding as [_seedStrength].
Future<String> _seedPushUp(
  MockWorkoutRepository repo, {
  required String sessionId,
  required int daysAgo,
  required List<({int reps, double extraKg})> sets,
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
      title: 'Push Day',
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
      exerciseId: 'ex-pushup',
      createdAtMs: start,
      updatedAtMs: start,
    ),
  );
  await repo.createExercise(
    Exercise(
      id: 'ex-pushup',
      name: 'Push-Up',
      capabilities: const ['reps'],
      createdAtMs: start,
      updatedAtMs: start,
    ),
  );
  for (final (index, set) in sets.indexed) {
    await repo.createObservation(_repsRow(setEffortId, index, set.reps, start));
    if (set.extraKg > 0) {
      await repo.createObservation(
        _extraWeightRow(setEffortId, index, set.extraKg, start),
      );
    }
  }
  return sessionId;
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

EffortObservation _extraWeightRow(
  String effortId,
  int number,
  double kg,
  int atMs,
) => EffortObservation(
  id: 'obs-$effortId-$number-extra-weight',
  effortId: effortId,
  metricId: MetricIds.extraWeight,
  unitId: MetricIds.unitKg,
  valueReal: kg,
  createdAtMs: atMs,
  updatedAtMs: atMs,
);

// ─── Harness ────────────────────────────────────────────────────────────────

/// Pumps the Summary over the seeded session as the home route.
Future<WorkoutState> _pumpSummary(
  WidgetTester tester,
  MockWorkoutRepository repo, {
  required String sessionId,
  SettingsState? settings,
  bool openedFromCalendar = false,
  ShareImageGateway? gateway,
  Size? surface = const Size(400, 2400),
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

  await tester.pumpWidget(MaterialApp(home: screen));
  await tester.pumpAndSettle();
  return state;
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

/// Which side of the `share_sheet_card_switch` is selected (plan 351b
/// D-35211): true = `New best`, false = `Workout`.
bool _bSelected(WidgetTester t) =>
    t.widget<SegmentedButton<bool>>(find.byKey(_switchKey)).selected.single;

/// The switch's segment label texts, scoped so the B card's own badge text
/// (also `New best`) never matches.
Finder _segment(String label) =>
    find.descendant(of: find.byKey(_switchKey), matching: find.text(label));

Finder _inBestCard(String label) => find.descendant(
  of: find.byType(SessionNewBestCard),
  matching: find.text(label),
);

/// The S-35230 fixture: a Bench record — 100 kg × 6 ten days ago, 110 kg × 6
/// three days ago — plus a finished 60 s Plank hold in each session.
Future<MockWorkoutRepository> _seedBenchRecord({
  String prevSessionId = 's-prev',
  String curSessionId = 's-cur',
  int prevDaysAgo = 10,
  int curDaysAgo = 3,
  double prevWeightKg = 100,
  double curWeightKg = 110,
  String? modality = Modality.resistanceLifting,
  String? title = 'Push Day',
  bool curIsRolling = false,
}) async {
  final repo = await _freshRepo();
  await _seedStrength(
    repo,
    sessionId: prevSessionId,
    daysAgo: prevDaysAgo,
    modality: modality,
    title: title,
    benchReps: 6,
    benchWeightKg: prevWeightKg,
  );
  await _seedStrength(
    repo,
    sessionId: curSessionId,
    daysAgo: curDaysAgo,
    modality: modality,
    title: title,
    benchReps: 6,
    benchWeightKg: curWeightKg,
    isRolling: curIsRolling,
  );
  return repo;
}

/// A session-scope heart-rate summary on [sessionId] (copied from
/// `test/session_summary_share_test.dart`).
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

void main() {
  // ══════════════════════════════════════════════════════════════════════════
  // S-35230 — post-workout record opens on B
  // ══════════════════════════════════════════════════════════════════════════

  testWidgets('S-35230 post-workout record opens on B', (tester) async {
    final repo = await _seedBenchRecord();

    await _pumpSummary(tester, repo, sessionId: 's-cur');

    await tester.tap(find.byKey(_shareKey));
    await tester.pumpAndSettle();

    expect(find.byKey(_switchKey), findsOneWidget);
    expect(_bSelected(tester), isTrue, reason: 'the sheet opens on New best');
    expect(_segment('New best'), findsOneWidget);
    expect(_segment('Workout'), findsOneWidget);
    expect(find.byType(SessionNewBestCard), findsOneWidget);
    expect(find.byType(SessionShareCard), findsNothing);

    for (final text in [
      'New best',
      'Bench Press',
      '132 kg',
      'est. 1RM',
      'was 120 kg',
    ]) {
      expect(
        _inBestCard(text),
        findsOneWidget,
        reason: 'the B card shows "$text"',
      );
    }
  });

  // ══════════════════════════════════════════════════════════════════════════
  // S-35242 — the B card's TIME tile is the session's duration
  // ══════════════════════════════════════════════════════════════════════════

  testWidgets('S-35242 the New best card shows the session duration', (
    tester,
  ) async {
    final repo = await _seedBenchRecord();

    await _pumpSummary(tester, repo, sessionId: 's-cur');

    await tester.tap(find.byKey(_shareKey));
    await tester.pumpAndSettle();

    expect(find.byType(SessionNewBestCard), findsOneWidget);
    // The seeded session spans 3,600,000 ms: the same figure
    // formatSummaryDuration gives the summary's own Duration pill
    // (endedAtMs - startedAtMs, D-35107), pinned '1h 0m'.
    expect(_inBestCard('TIME'), findsOneWidget);
    expect(_inBestCard('1h 0m'), findsOneWidget);
    expect(
      find.text('1h 0m'),
      findsWidgets,
      reason: "the summary's own header shows the same duration",
    );
  });

  // ══════════════════════════════════════════════════════════════════════════
  // S-35243 — a rolling session's B card has no TIME tile
  // ══════════════════════════════════════════════════════════════════════════

  testWidgets("S-35243 a rolling session's New best card has no TIME tile", (
    tester,
  ) async {
    final repo = await _seedBenchRecord(curIsRolling: true);

    await _pumpSummary(tester, repo, sessionId: 's-cur');

    await tester.tap(find.byKey(_shareKey));
    await tester.pumpAndSettle();

    expect(find.byType(SessionNewBestCard), findsOneWidget);
    expect(
      _inBestCard('TIME'),
      findsNothing,
      reason: 'a rolling session shows no total time',
    );
    expect(_inBestCard('SETS'), findsOneWidget);
    expect(_inBestCard('VOLUME'), findsOneWidget);
  });

  // ══════════════════════════════════════════════════════════════════════════
  // S-35244 — an energy row fills the B card's CALORIES tile
  // ══════════════════════════════════════════════════════════════════════════

  testWidgets(
    'S-35244 an energy row fills the New best card\'s CALORIES tile',
    (tester) async {
      final repo = await _seedBenchRecord(curIsRolling: true);
      // A measured row carries no body weight (the S-35152 seeding).
      await repo.putSessionEnergy(
        SessionEnergy(
          sessionId: 's-cur',
          activeKcal: 312,
          source: SessionEnergy.sourceMeasured,
          bodyWeightKg: null,
          updatedAtMs: 1,
        ),
      );

      await _pumpSummary(tester, repo, sessionId: 's-cur');

      await tester.tap(find.byKey(_shareKey));
      await tester.pumpAndSettle();

      expect(find.byType(SessionNewBestCard), findsOneWidget);
      for (final label in ['SETS', 'VOLUME', 'CALORIES']) {
        expect(_inBestCard(label), findsOneWidget);
      }
      expect(_inBestCard('312 kcal'), findsOneWidget);
      expect(_inBestCard('~312 kcal'), findsNothing);
    },
  );

  // ══════════════════════════════════════════════════════════════════════════
  // S-35245 — a heart-rate row fills the B card's AVG HEART RATE tile
  // ══════════════════════════════════════════════════════════════════════════

  testWidgets(
    'S-35245 a heart-rate row fills the New best card\'s AVG HEART RATE tile',
    (tester) async {
      final repo = await _seedBenchRecord(curIsRolling: true);
      await _seedHeartRate(repo, 's-cur', avg: 141, max: 168);

      await _pumpSummary(tester, repo, sessionId: 's-cur');

      await tester.tap(find.byKey(_shareKey));
      await tester.pumpAndSettle();

      expect(find.byType(SessionNewBestCard), findsOneWidget);
      for (final label in ['SETS', 'VOLUME', 'AVG HEART RATE']) {
        expect(_inBestCard(label), findsOneWidget);
      }
      expect(_inBestCard('141 bpm'), findsOneWidget);
    },
  );

  // ══════════════════════════════════════════════════════════════════════════
  // S-35231 — switching
  // ══════════════════════════════════════════════════════════════════════════

  testWidgets(
    'S-35231 the switch flips cards and reopening opens on New best',
    (tester) async {
      final repo = await _seedBenchRecord();

      await _pumpSummary(tester, repo, sessionId: 's-cur');

      await tester.tap(find.byKey(_shareKey));
      await tester.pumpAndSettle();

      await tester.tap(_segment('Workout'));
      await tester.pumpAndSettle();

      expect(find.byType(SessionShareCard), findsOneWidget);
      expect(find.byType(SessionNewBestCard), findsNothing);
      expect(_bSelected(tester), isFalse);

      await tester.tap(_segment('New best'));
      await tester.pumpAndSettle();

      expect(find.byType(SessionNewBestCard), findsOneWidget);
      expect(find.byType(SessionShareCard), findsNothing);
      expect(_bSelected(tester), isTrue);

      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(find.byType(SessionShareSheet), findsNothing);

      await tester.tap(find.byKey(_shareKey));
      await tester.pumpAndSettle();

      expect(find.byType(SessionShareSheet), findsOneWidget);
      expect(
        _bSelected(tester),
        isTrue,
        reason: 'the sheet always opens on New best',
      );
      expect(find.byType(SessionNewBestCard), findsOneWidget);
    },
  );

  // ══════════════════════════════════════════════════════════════════════════
  // S-35232 — Share image shares the card on show
  // ══════════════════════════════════════════════════════════════════════════

  testWidgets('S-35232 Share image shares the card on show', (tester) async {
    addTearDown(() => OmniTheme.activeTheme = AppTheme.abyssalNeon);

    final gateway = _FakeShareGateway();
    final repo = await _seedBenchRecord();

    final state = await _pumpSummary(
      tester,
      repo,
      sessionId: 's-cur',
      gateway: gateway,
    );
    final idBefore = state.currentSession!.id;
    final endedBefore = state.currentSession!.endedAtMs;
    final noteBefore = state.currentSession!.note;

    // First share: the card on show is B.
    await tester.tap(find.byKey(_shareKey));
    await tester.pumpAndSettle();
    expect(find.byType(SessionNewBestCard), findsOneWidget);
    await _tapShareImageAndWait(tester);

    expect(gateway.calls, hasLength(1));
    expect(find.byType(SessionShareSheet), findsNothing);

    // Second share: reopened on B, switched to Workout, card A on show.
    await tester.tap(find.byKey(_shareKey));
    await tester.pumpAndSettle();
    await tester.tap(_segment('Workout'));
    await tester.pumpAndSettle();
    expect(find.byType(SessionShareCard), findsOneWidget);
    await _tapShareImageAndWait(tester);

    expect(gateway.calls, hasLength(2));
    expect(gateway.calls[0].fileName, _expectedFileName(3));
    expect(gateway.calls[1].fileName, _expectedFileName(3));
    expect(
      listEquals(gateway.calls[0].bytes, gateway.calls[1].bytes),
      isFalse,
      reason: 'B and A must capture differently',
    );

    late ({int width, int height, List<int> pixel55, List<int> pixelBody})
    decodedB;
    late ({int width, int height, List<int> pixel55, List<int> pixelBody})
    decodedA;
    await tester.runAsync(() async {
      decodedB = await _decodePngPixel(gateway.calls[0].bytes);
      decodedA = await _decodePngPixel(gateway.calls[1].bytes);
    });
    expect(decodedB.width, 1080);
    expect(decodedB.height, 1350);
    expect(decodedA.width, 1080);
    expect(decodedA.height, 1350);
    final colors = OmniTheme.colorsForTheme(OmniTheme.activeTheme);
    // Both cards top with the accent bar (plan 351d) and are surface below.
    _expectPixel(decodedB.pixel55, colors.primary, 'B accent bar');
    _expectPixel(decodedB.pixelBody, colors.surface, 'B surface');
    // Card A tops with its accent bar (plan 351c); its padding is surface.
    _expectPixel(decodedA.pixel55, colors.primary, 'A accent bar');
    _expectPixel(decodedA.pixelBody, colors.surface, 'A surface');

    expect(state.currentSession!.id, idBefore);
    expect(state.currentSession!.endedAtMs, endedBefore);
    expect(state.currentSession!.note, noteBefore);
  });

  // ══════════════════════════════════════════════════════════════════════════
  // S-35233 — calendar-opened record session
  // ══════════════════════════════════════════════════════════════════════════

  testWidgets('S-35233 calendar-opened record session shows card A only', (
    tester,
  ) async {
    final repo = await _seedBenchRecord();

    await _pumpSummary(
      tester,
      repo,
      sessionId: 's-cur',
      openedFromCalendar: true,
    );

    await tester.tap(find.byKey(_shareKey));
    await tester.pumpAndSettle();

    expect(find.byType(SessionShareCard), findsOneWidget);
    expect(find.byKey(_switchKey), findsNothing);
    // The summary behind the sheet legitimately prints its own PR line ("New
    // best est. 1RM …") — the sheet itself carries no New best text.
    expect(
      find.descendant(
        of: find.byType(SessionShareSheet),
        matching: find.textContaining('New best'),
      ),
      findsNothing,
    );
  });

  // ══════════════════════════════════════════════════════════════════════════
  // S-35234 — stale record on a post-workout summary
  // ══════════════════════════════════════════════════════════════════════════

  testWidgets('S-35234 a session behind a later one shows card A', (
    tester,
  ) async {
    final repo = await _seedBenchRecord(
      prevSessionId: 's-old',
      curSessionId: 's-later',
    );

    await _pumpSummary(tester, repo, sessionId: 's-old');

    await tester.tap(find.byKey(_shareKey));
    await tester.pumpAndSettle();

    expect(find.byType(SessionShareCard), findsOneWidget);
    expect(find.byKey(_switchKey), findsNothing);
    expect(find.byType(SessionNewBestCard), findsNothing);
  });

  // ══════════════════════════════════════════════════════════════════════════
  // S-35235 — first-ever exercise
  // ══════════════════════════════════════════════════════════════════════════

  testWidgets('S-35235 a first-ever exercise is no record', (tester) async {
    final repo = await _freshRepo();
    await _seedStrength(
      repo,
      sessionId: 's-cur',
      daysAgo: 3,
      modality: Modality.resistanceLifting,
      title: 'Push Day',
      benchReps: 6,
      benchWeightKg: 110,
    );

    await _pumpSummary(tester, repo, sessionId: 's-cur');

    await tester.tap(find.byKey(_shareKey));
    await tester.pumpAndSettle();

    expect(find.byType(SessionShareCard), findsOneWidget);
    expect(find.byKey(_switchKey), findsNothing);
    expect(find.byType(SessionNewBestCard), findsNothing);
  });

  // ══════════════════════════════════════════════════════════════════════════
  // S-35236 — tie with the previous best
  // ══════════════════════════════════════════════════════════════════════════

  testWidgets('S-35236 a tie with the previous best is no record', (
    tester,
  ) async {
    final repo = await _seedBenchRecord(prevWeightKg: 100, curWeightKg: 100);

    await _pumpSummary(tester, repo, sessionId: 's-cur');

    await tester.tap(find.byKey(_shareKey));
    await tester.pumpAndSettle();

    expect(find.byType(SessionShareCard), findsOneWidget);
    expect(find.byKey(_switchKey), findsNothing);
    expect(find.byType(SessionNewBestCard), findsNothing);
  });

  // ══════════════════════════════════════════════════════════════════════════
  // S-35237 — bodyweight with added weight
  // ══════════════════════════════════════════════════════════════════════════

  testWidgets('S-35237 bodyweight with added weight shares a reps record', (
    tester,
  ) async {
    final repo = await _freshRepo();
    await _seedPushUp(
      repo,
      sessionId: 's-prev',
      daysAgo: 10,
      sets: const [(reps: 12, extraKg: 0)],
    );
    await _seedPushUp(
      repo,
      sessionId: 's-cur',
      daysAgo: 3,
      sets: const [(reps: 12, extraKg: 10), (reps: 15, extraKg: 0)],
    );

    await _pumpSummary(tester, repo, sessionId: 's-cur');

    await tester.tap(find.byKey(_shareKey));
    await tester.pumpAndSettle();

    expect(find.byKey(_switchKey), findsOneWidget);
    expect(find.byType(SessionNewBestCard), findsOneWidget);
    expect(_inBestCard('15'), findsOneWidget);
    expect(_inBestCard('reps'), findsOneWidget);
    expect(_inBestCard('was 12 reps'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(SessionNewBestCard),
        matching: find.textContaining('15 kg'),
      ),
      findsNothing,
      reason: 'a reps hero never shows a weight',
    );
    expect(
      find.descendant(
        of: find.byType(SessionNewBestCard),
        matching: find.textContaining('kg'),
      ),
      findsNothing,
      reason: 'the hero block carries no weight text at all',
    );
  });

  // ══════════════════════════════════════════════════════════════════════════
  // S-35238 — switch locked while sharing
  // ══════════════════════════════════════════════════════════════════════════

  testWidgets('S-35238 the switch is locked while a share runs', (
    tester,
  ) async {
    final gate = Completer<bool>();
    final gateway = _FakeShareGateway()..gate = gate;
    final repo = await _seedBenchRecord();

    await _pumpSummary(tester, repo, sessionId: 's-cur', gateway: gateway);

    await tester.tap(find.byKey(_shareKey));
    await tester.pumpAndSettle();

    // The capture is real async work, then the gateway parks on the gate —
    // the share stays pending. pump(), not pumpAndSettle: the sheet is still
    // busy.
    await tester.tap(find.byKey(_shareImageKey));
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 1500));
    });
    await tester.pump();

    expect(gateway.calls, hasLength(1));
    expect(find.byType(SessionShareSheet), findsOneWidget);

    // The switch is disabled while the share runs: the tap does nothing.
    await tester.tap(_segment('Workout'));
    await tester.pump();

    expect(_bSelected(tester), isTrue, reason: 'the switch is locked');
    expect(find.byType(SessionNewBestCard), findsOneWidget);
    expect(gateway.calls, hasLength(1), reason: 'still exactly one call');

    gate.complete(true);
    await tester.pumpAndSettle();

    expect(find.byType(SessionShareSheet), findsNothing);
  });

  // ══════════════════════════════════════════════════════════════════════════
  // S-35239 — narrow screen with the switch
  // ══════════════════════════════════════════════════════════════════════════

  testWidgets(
    'S-35239 the sheet with the switch fits 280 x 653 with large text',
    (tester) async {
      tester.view.physicalSize = const Size(280, 653);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final repo = await _seedBenchRecord();

      final state = WorkoutState(repo);
      await state.loadHistoricalSession('s-cur');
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
              openedFromCalendar: false,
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

      expect(
        tester.takeException(),
        isNull,
        reason: 'the sheet fits 280 x 653',
      );
      expect(find.byKey(_switchKey), findsOneWidget);
      expect(find.byKey(_shareImageKey), findsOneWidget);

      final shareRect = tester.getRect(find.byKey(_shareImageKey));
      expect(shareRect.left, greaterThanOrEqualTo(0));
      expect(shareRect.top, greaterThanOrEqualTo(0));
      expect(shareRect.right, lessThanOrEqualTo(280));
      expect(shareRect.bottom, lessThanOrEqualTo(653));

      final cardRect = tester.getRect(find.byType(SessionNewBestCard));
      final sheetRect = tester.getRect(find.byType(SessionShareSheet));
      expect(
        cardRect.width,
        lessThanOrEqualTo(sheetRect.width),
        reason: 'the B card never renders wider than the sheet',
      );
    },
  );

  // ══════════════════════════════════════════════════════════════════════════
  // S-35240 — lbs on the real screen
  // ══════════════════════════════════════════════════════════════════════════

  testWidgets('S-35240 lbs on the real screen', (tester) async {
    final repo = await _seedBenchRecord();

    final settings = await _settings(repo, weightUnit: 'lbs');
    await _pumpSummary(tester, repo, sessionId: 's-cur', settings: settings);

    expect(
      find.textContaining('291.0 lbs'),
      findsWidgets,
      reason: "the summary's own record line shows the record in lbs",
    );

    await tester.tap(find.byKey(_shareKey));
    await tester.pumpAndSettle();

    expect(find.byType(SessionNewBestCard), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(SessionNewBestCard),
        matching: find.textContaining('291.0 lbs'),
      ),
      findsOneWidget,
      reason: 'the B hero shows the same figure as the record line',
    );
    expect(_inBestCard('was 264.6 lbs'), findsOneWidget);
  });

  // ══════════════════════════════════════════════════════════════════════════
  // S-35241 — a record on the first load only reads the latest list
  // ══════════════════════════════════════════════════════════════════════════

  testWidgets(
    'S-35241 the record reads the last load; no title reads Free Training',
    (tester) async {
      final repo = await _seedBenchRecord(modality: null, title: null);

      await _pumpSummary(tester, repo, sessionId: 's-cur');

      await tester.tap(find.byKey(_shareKey));
      await tester.pumpAndSettle();

      expect(find.byKey(_switchKey), findsOneWidget);
      expect(find.byType(SessionNewBestCard), findsOneWidget);
      expect(
        _inBestCard('Free Training'),
        findsOneWidget,
        reason: 'no title and no modality fall back to Free Training',
      );
      expect(_inBestCard('132 kg'), findsOneWidget);
    },
  );
}
