// Plan 351a Phase 2: the pure share-card content builder (D-35104..D-35107,
// D-35110). One test per builder scenario S-35110..S-35125 and S-35128,
// fixtures as written in the plan
// (docs/plans/2026-11-29-351a-share-card-readout-plan/...). Plain test()
// against the builder, given the inputs the screen passes.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/core/models/session_summary.dart';
import 'package:omnitrain/core/utils/share_card_content.dart';
import 'package:omnitrain/core/utils/summary_exercise_rows.dart';
import 'package:omnitrain/core/utils/unit_formatter.dart';
import 'package:omnitrain/data/repositories/mock_workout_repository.dart';
import 'package:omnitrain/state/settings/settings_state.dart';

import 'helpers/fake_preferences_service.dart';

/// Exercise map in the shape of `WorkoutState.getExercisesWithEntries()`
/// rows, copied from test/summary_exercise_rows_test.dart.
Map<String, dynamic> _exercise(
  String id,
  String name,
  String kind,
  List<Map<String, dynamic>> entries,
) => {'id': id, 'name': name, 'effortKind': kind, 'entries': entries};

/// The real formatters, from a SettingsState over a Mock repository the way
/// test/summary_polish_test.dart builds one. [weightUnit] is 'kg' or 'lbs'.
Future<SettingsState> _settings(String weightUnit) async {
  final repo = MockWorkoutRepository();
  await repo.initialize();
  final settings = SettingsState(repo, fakePreferencesService());
  await settings.setPreferredWeightUnit(weightUnit);
  return settings;
}

List<SummaryExerciseRow> _rows(
  List<Map<String, dynamic>> maps,
  SettingsState settings,
) => buildSummaryExerciseRows(
  maps,
  weightUnitLabel: UnitFormatter.weightLabel(settings),
  formatWeight: (kg) => UnitFormatter.formatWeightValue(kg, settings),
);

ShareCardContent _content({
  required String? title,
  required String? modality,
  DateTime? startedAt,
  bool alwaysUse24HourFormat = false,
  bool isRolling = false,
  required int totalDurationMs,
  Map<String, SessionGroupMetrics> groupMetrics = const {},
  List<SummaryExerciseRow> exerciseRows = const [],
  required String Function(double kg) formatWeight,
  double distanceMetres = 0,
  bool distanceEstimated = false,
  required SettingsState settings,
  ({int kcal, bool measured})? energy,
  ({int avgBpm, int maxBpm})? heartRate,
}) => buildShareCardContent(
  title: title,
  modality: modality,
  startedAt: startedAt ?? DateTime(2026, 11, 29, 18, 5),
  localizations: DefaultMaterialLocalizations(),
  alwaysUse24HourFormat: alwaysUse24HourFormat,
  isRolling: isRolling,
  totalDurationMs: totalDurationMs,
  groupMetrics: groupMetrics,
  exerciseRows: exerciseRows,
  formatWeight: formatWeight,
  distanceMetres: distanceMetres,
  distanceEstimated: distanceEstimated,
  metresPerUnit: UnitFormatter.metresPerUnit(settings.preferredDistanceUnit),
  distanceUnitLabel: UnitFormatter.distanceLabelForUnit(
    settings.preferredDistanceUnit,
  ),
  energy: energy,
  heartRate: heartRate,
);

void _expectTiles(ShareCardContent content, List<(String, String)> expected) {
  expect([for (final t in content.tiles) (t.label, t.value)], expected);
}

void _expectRows(ShareCardContent content, List<(String, String)> expected) {
  expect([for (final r in content.rows) (r.name, r.items)], expected);
}

SessionGroupMetrics _group(
  String key, {
  required String primaryLabel,
  required int primaryCount,
  int effortDurationMs = 0,
  double totalVolumeKg = 0,
}) => SessionGroupMetrics(
  groupKey: key,
  primaryLabel: primaryLabel,
  primaryCount: primaryCount,
  effortDurationMs: effortDurationMs,
  totalVolumeKg: totalVolumeKg,
);

void main() {
  group('Share card content (plan 351a)', () {
    test('S-35110 lifting readout', () async {
      final settings = await _settings('kg');
      final rows = _rows([
        _exercise('e1', 'Bench Press', 'set', [
          {'reps': 10, 'weight': 60.0},
          {'reps': 8, 'weight': 60.0},
        ]),
        _exercise('e2', 'Plank', 'timed', [
          {'elapsedSecs': 60},
        ]),
      ], settings);
      final content = _content(
        title: 'Push Day',
        modality: 'resistance_lifting',
        totalDurationMs: 3723000,
        groupMetrics: {
          'strength': _group(
            'strength',
            primaryLabel: 'Sets',
            primaryCount: 2,
            totalVolumeKg: 1080,
          ),
        },
        exerciseRows: rows,
        formatWeight: (kg) => UnitFormatter.formatWeight(kg, settings),
        settings: settings,
      );
      expect(content.title, 'Push Day');
      _expectTiles(content, [
        ('TIME', '1h 2m'),
        ('SETS', '2'),
        ('VOLUME', '1080 kg'),
      ]);
      _expectRows(content, [
        ('Bench Press', '10×60 kg  8×60 kg'),
        ('Plank', '01:00'),
      ]);
      expect(content.moreLine, isNull);
      expect(content.footer, 'OmniTrain');
      expect(content.hasLoggedWork, isTrue);
    });

    test('S-35111 lifting in lbs', () async {
      final settings = await _settings('lbs');
      final rows = _rows([
        _exercise('e1', 'Bench Press', 'set', [
          {'reps': 10, 'weight': 60.0},
          {'reps': 8, 'weight': 60.0},
        ]),
      ], settings);
      final content = _content(
        title: 'Push Day',
        modality: 'resistance_lifting',
        totalDurationMs: 3723000,
        groupMetrics: {
          'strength': _group(
            'strength',
            primaryLabel: 'Sets',
            primaryCount: 2,
            totalVolumeKg: 1080,
          ),
        },
        exerciseRows: rows,
        formatWeight: (kg) => UnitFormatter.formatWeight(kg, settings),
        settings: settings,
      );
      _expectTiles(content, [
        ('TIME', '1h 2m'),
        ('SETS', '2'),
        ('VOLUME', '2381.0 lbs'),
      ]);
      _expectRows(content, [('Bench Press', '10×132.3 lbs  8×132.3 lbs')]);
    });

    test('S-35112 cardio with distance', () async {
      final settings = await _settings('kg');
      final rows = _rows([
        _exercise('e1', 'Run', 'timed', [
          {'elapsedSecs': 900},
          {'elapsedSecs': 900},
        ]),
      ], settings);
      final content = _content(
        title: null,
        modality: 'cardio_endurance',
        totalDurationMs: 1800000,
        groupMetrics: {
          'cardio': _group(
            'cardio',
            primaryLabel: 'Rounds',
            primaryCount: 2,
            effortDurationMs: 1800000,
          ),
        },
        exerciseRows: rows,
        formatWeight: (kg) => UnitFormatter.formatWeight(kg, settings),
        distanceMetres: 5100,
        distanceEstimated: true,
        settings: settings,
      );
      _expectTiles(content, [
        ('TIME', '30m 0s'),
        ('ROUNDS', '2'),
        ('DISTANCE', '5.10 km est.'),
      ]);
    });

    test('S-35113 cardio, no distance, calories measured', () async {
      final settings = await _settings('kg');
      final rows = _rows([
        _exercise('e1', 'Run', 'timed', [
          {'elapsedSecs': 900},
          {'elapsedSecs': 900},
        ]),
      ], settings);
      final content = _content(
        title: null,
        modality: 'cardio_endurance',
        totalDurationMs: 1800000,
        groupMetrics: {
          'cardio': _group(
            'cardio',
            primaryLabel: 'Rounds',
            primaryCount: 2,
            effortDurationMs: 1800000,
          ),
        },
        exerciseRows: rows,
        formatWeight: (kg) => UnitFormatter.formatWeight(kg, settings),
        energy: (kcal: 312, measured: true),
        settings: settings,
      );
      _expectTiles(content, [
        ('TIME', '30m 0s'),
        ('ROUNDS', '2'),
        ('CALORIES', '312 kcal'),
      ]);
    });

    test('S-35114 estimated calories', () async {
      final settings = await _settings('kg');
      final content = _content(
        title: null,
        modality: 'cardio_endurance',
        totalDurationMs: 1800000,
        groupMetrics: {
          'cardio': _group(
            'cardio',
            primaryLabel: 'Rounds',
            primaryCount: 2,
            effortDurationMs: 1800000,
          ),
        },
        // 287.6 kcal estimated, as getSessionEnergy rounds them.
        energy: (kcal: 288, measured: false),
        settings: settings,
        formatWeight: (kg) => UnitFormatter.formatWeight(kg, settings),
      );
      _expectTiles(content, [
        ('TIME', '30m 0s'),
        ('ROUNDS', '2'),
        ('CALORIES', '~288 kcal'),
      ]);
    });

    test('S-35115 heart rate fills the slot', () async {
      final settings = await _settings('kg');
      final content = _content(
        title: null,
        modality: 'cardio_endurance',
        totalDurationMs: 1800000,
        groupMetrics: {
          'cardio': _group(
            'cardio',
            primaryLabel: 'Rounds',
            primaryCount: 2,
            effortDurationMs: 1800000,
          ),
        },
        formatWeight: (kg) => UnitFormatter.formatWeight(kg, settings),
        heartRate: (avgBpm: 141, maxBpm: 168),
        settings: settings,
      );
      _expectTiles(content, [
        ('TIME', '30m 0s'),
        ('ROUNDS', '2'),
        ('AVG HEART RATE', '141 bpm'),
      ]);
    });

    test('S-35116 nothing for the spare slot', () async {
      final settings = await _settings('kg');
      final content = _content(
        title: null,
        modality: 'cardio_endurance',
        totalDurationMs: 1800000,
        groupMetrics: {
          'cardio': _group(
            'cardio',
            primaryLabel: 'Rounds',
            primaryCount: 2,
            effortDurationMs: 1800000,
          ),
        },
        formatWeight: (kg) => UnitFormatter.formatWeight(kg, settings),
        settings: settings,
      );
      _expectTiles(content, [('TIME', '30m 0s'), ('ROUNDS', '2')]);
      expect(content.tiles, hasLength(2));
    });

    test('S-35117 sports', () async {
      final settings = await _settings('kg');
      final rows = _rows([
        _exercise('e1', 'Match', 'round', [
          {'actualDuration': 600},
          {'actualDuration': 600},
          {'actualDuration': 600},
          {'actualDuration': 600},
        ]),
      ], settings);
      final content = _content(
        title: null,
        modality: 'sports',
        totalDurationMs: 2400000,
        groupMetrics: {
          'rounds': _group(
            'rounds',
            primaryLabel: 'Periods',
            primaryCount: 4,
            effortDurationMs: 2400000,
          ),
        },
        exerciseRows: rows,
        formatWeight: (kg) => UnitFormatter.formatWeight(kg, settings),
        energy: (kcal: 500, measured: true),
        heartRate: (avgBpm: 150, maxBpm: 0),
        settings: settings,
      );
      _expectTiles(content, [
        ('TIME', '40m 0s'),
        ('PERIODS', '4'),
        ('CALORIES', '500 kcal'),
      ]);
    });

    test('S-35118 holds', () async {
      final settings = await _settings('kg');
      final rows = _rows([
        _exercise('e1', 'Plank', 'drill', [
          {'elapsedSecs': 60},
          {'elapsedSecs': 45},
          {'elapsedSecs': 30},
        ]),
      ], settings);
      final content = _content(
        title: null,
        modality: 'isometric_stretching',
        totalDurationMs: 900000,
        groupMetrics: {
          'isometric': _group(
            'isometric',
            primaryLabel: 'Holds',
            primaryCount: 3,
            effortDurationMs: 135000,
          ),
        },
        exerciseRows: rows,
        formatWeight: (kg) => UnitFormatter.formatWeight(kg, settings),
        settings: settings,
      );
      _expectTiles(content, [
        ('TIME', '15m 0s'),
        ('HOLDS', '3'),
        ('HOLD TIME', '2m 15s'),
      ]);
    });

    test('S-35119 free training, sets plus timed', () async {
      final settings = await _settings('kg');
      final rows = _rows([
        _exercise('e1', 'Bench Press', 'set', [
          {'reps': 10, 'weight': 50.0},
          {'reps': 10, 'weight': 50.0},
          {'reps': 10, 'weight': 50.0},
        ]),
        _exercise('e2', 'Rower', 'timed', [
          {'elapsedSecs': 600},
        ]),
      ], settings);
      final content = _content(
        title: null,
        modality: null,
        totalDurationMs: 1500000,
        groupMetrics: {
          'strength': _group(
            'strength',
            primaryLabel: 'Sets',
            primaryCount: 3,
            totalVolumeKg: 1500,
          ),
          'cardio': _group(
            'cardio',
            primaryLabel: 'Rounds',
            primaryCount: 1,
            effortDurationMs: 600000,
          ),
        },
        exerciseRows: rows,
        formatWeight: (kg) => UnitFormatter.formatWeight(kg, settings),
        settings: settings,
      );
      _expectTiles(content, [
        ('TIME', '25m 0s'),
        ('SETS', '3'),
        ('VOLUME', '1500 kg'),
      ]);
      _expectRows(content, [
        ('Bench Press', '10×50 kg  10×50 kg  10×50 kg'),
        ('Rower', '10:00'),
      ]);
    });

    test('S-35120 free training, timed only', () async {
      final settings = await _settings('kg');
      final content = _content(
        title: null,
        modality: null,
        totalDurationMs: 1500000,
        groupMetrics: {
          'cardio': _group(
            'cardio',
            primaryLabel: 'Rounds',
            primaryCount: 1,
            effortDurationMs: 600000,
          ),
        },
        formatWeight: (kg) => UnitFormatter.formatWeight(kg, settings),
        settings: settings,
      );
      _expectTiles(content, [('TIME', '25m 0s'), ('ROUNDS', '1')]);
      expect(content.tiles, hasLength(2));
    });

    test('S-35121 lifting modality, only holds logged', () async {
      final settings = await _settings('kg');
      final rows = _rows([
        _exercise('e1', 'Plank', 'drill', [
          {'elapsedSecs': 30},
          {'elapsedSecs': 30},
        ]),
      ], settings);
      final content = _content(
        title: null,
        modality: 'resistance_lifting',
        totalDurationMs: 900000,
        groupMetrics: {
          'isometric': _group(
            'isometric',
            primaryLabel: 'Holds',
            primaryCount: 2,
            effortDurationMs: 60000,
          ),
        },
        exerciseRows: rows,
        formatWeight: (kg) => UnitFormatter.formatWeight(kg, settings),
        settings: settings,
      );
      _expectTiles(content, [
        ('TIME', '15m 0s'),
        ('HOLDS', '2'),
        ('HOLD TIME', '1m 0s'),
      ]);
    });

    test('S-35122 rolling session', () async {
      final settings = await _settings('kg');
      final rows = _rows([
        _exercise('e1', 'Bench Press', 'set', [
          {'reps': 10, 'weight': 60.0},
          {'reps': 8, 'weight': 60.0},
        ]),
      ], settings);
      final content = _content(
        title: 'Push Day',
        modality: 'resistance_lifting',
        isRolling: true,
        totalDurationMs: 3723000,
        groupMetrics: {
          'strength': _group(
            'strength',
            primaryLabel: 'Sets',
            primaryCount: 2,
            totalVolumeKg: 1080,
          ),
        },
        exerciseRows: rows,
        formatWeight: (kg) => UnitFormatter.formatWeight(kg, settings),
        heartRate: (avgBpm: 120, maxBpm: 0),
        settings: settings,
      );
      _expectTiles(content, [
        ('SETS', '2'),
        ('VOLUME', '1080 kg'),
        ('AVG HEART RATE', '120 bpm'),
      ]);
    });

    test('S-35123 nothing logged', () async {
      final settings = await _settings('kg');
      // (a) a skipped set and a set with reps 0 give no row.
      final skipped = _rows([
        _exercise('e1', 'Bench Press', 'set', [
          {'reps': 8, 'weight': 60.0, 'skipped': true},
          {'reps': 0, 'weight': 60.0, 'skipped': false},
        ]),
      ], settings);
      expect(skipped, isEmpty);
      // (b) a session with zero exercises gives no row.
      final none = _rows([], settings);
      expect(none, isEmpty);

      final contentA = _content(
        title: null,
        modality: 'resistance_lifting',
        totalDurationMs: 1800000,
        exerciseRows: skipped,
        formatWeight: (kg) => UnitFormatter.formatWeight(kg, settings),
        settings: settings,
      );
      final contentB = _content(
        title: null,
        modality: 'resistance_lifting',
        totalDurationMs: 1800000,
        exerciseRows: none,
        formatWeight: (kg) => UnitFormatter.formatWeight(kg, settings),
        settings: settings,
      );
      expect(contentA.rows, isEmpty);
      expect(contentA.hasLoggedWork, isFalse);
      expect(contentB.rows, isEmpty);
      expect(contentB.hasLoggedWork, isFalse);
      expect(contentA.footer, 'OmniTrain');
      expect(contentB.footer, 'OmniTrain');
    });

    test('S-35124 many exercises', () async {
      final settings = await _settings('kg');
      List<Map<String, dynamic>> exercises(int count) => [
        for (var i = 1; i <= count; i++)
          _exercise('e$i', 'E$i', 'set', [
            {'reps': 5, 'weight': 20.0},
          ]),
      ];

      final seven = _content(
        title: 'Push Day',
        modality: 'resistance_lifting',
        totalDurationMs: 3723000,
        exerciseRows: _rows(exercises(7), settings),
        formatWeight: (kg) => UnitFormatter.formatWeight(kg, settings),
        settings: settings,
      );
      _expectRows(seven, [
        ('E1', '5×20 kg'),
        ('E2', '5×20 kg'),
        ('E3', '5×20 kg'),
        ('E4', '5×20 kg'),
      ]);
      expect(seven.moreLine, '+3 more');

      final five = _content(
        title: 'Push Day',
        modality: 'resistance_lifting',
        totalDurationMs: 3723000,
        exerciseRows: _rows(exercises(5), settings),
        formatWeight: (kg) => UnitFormatter.formatWeight(kg, settings),
        settings: settings,
      );
      expect(five.moreLine, '+1 more');

      final four = _content(
        title: 'Push Day',
        modality: 'resistance_lifting',
        totalDurationMs: 3723000,
        exerciseRows: _rows(exercises(4), settings),
        formatWeight: (kg) => UnitFormatter.formatWeight(kg, settings),
        settings: settings,
      );
      expect(four.moreLine, isNull);
    });

    test('S-35125 bodyweight with added weight', () async {
      final settings = await _settings('kg');
      final rows = _rows([
        _exercise('e1', 'Push-Up', 'set', [
          {'reps': 12, 'weight': 0.0, 'extra-weight': 10.0},
          {'reps': 15, 'weight': 0.0},
        ]),
      ], settings);
      final content = _content(
        title: 'Push Day',
        modality: 'resistance_lifting',
        totalDurationMs: 3723000,
        groupMetrics: {
          'strength': _group(
            'strength',
            primaryLabel: 'Sets',
            primaryCount: 2,
            totalVolumeKg: 0,
          ),
        },
        exerciseRows: rows,
        formatWeight: (kg) => UnitFormatter.formatWeight(kg, settings),
        settings: settings,
      );
      _expectRows(content, [('Push-Up', '12 reps +10 kg  15 reps')]);
      _expectTiles(content, [
        ('TIME', '1h 2m'),
        ('SETS', '2'),
        // Parity with the summary, not a literal: the VOLUME tile is the
        // summary's total volume through the same formatter.
        ('VOLUME', UnitFormatter.formatWeight(0.0, settings)),
      ]);
      expect(content.hasLoggedWork, isTrue);
    });

    test('S-35128 header text', () async {
      final settings = await _settings('kg');
      final content = _content(
        title: 'Push Day',
        modality: 'resistance_lifting',
        startedAt: DateTime(2026, 11, 29, 18, 5),
        totalDurationMs: 3723000,
        formatWeight: (kg) => UnitFormatter.formatWeight(kg, settings),
        settings: settings,
      );
      expect(content.title, 'Push Day');
      expect(content.dateLine, 'Nov 29 at 6:05 PM');

      final content24 = _content(
        title: 'Push Day',
        modality: 'resistance_lifting',
        startedAt: DateTime(2026, 11, 29, 18, 5),
        alwaysUse24HourFormat: true,
        totalDurationMs: 3723000,
        formatWeight: (kg) => UnitFormatter.formatWeight(kg, settings),
        settings: settings,
      );
      expect(content24.dateLine, 'Nov 29 at 18:05');

      final free = _content(
        title: null,
        modality: null,
        startedAt: DateTime(2026, 11, 29, 18, 5),
        totalDurationMs: 3723000,
        formatWeight: (kg) => UnitFormatter.formatWeight(kg, settings),
        settings: settings,
      );
      expect(free.title, 'Free Training');
    });

    test('S-35154 a full card drops the spare slots', () async {
      final settings = await _settings('kg');
      final rows = _rows([
        _exercise('e1', 'Bench Press', 'set', [
          {'reps': 10, 'weight': 60.0},
          {'reps': 8, 'weight': 60.0},
        ]),
        _exercise('e2', 'Plank', 'timed', [
          {'elapsedSecs': 60},
        ]),
      ], settings);
      final content = _content(
        title: 'Push Day',
        modality: 'resistance_lifting',
        totalDurationMs: 3723000,
        groupMetrics: {
          'strength': _group(
            'strength',
            primaryLabel: 'Sets',
            primaryCount: 2,
            totalVolumeKg: 1080,
          ),
        },
        exerciseRows: rows,
        formatWeight: (kg) => UnitFormatter.formatWeight(kg, settings),
        energy: (kcal: 312, measured: true),
        heartRate: (avgBpm: 141, maxBpm: 168),
        settings: settings,
      );
      // TIME, SETS and VOLUME fill all three tiles: the energy row and the
      // heart rate find no spare slot and are dropped, never drawn.
      _expectTiles(content, [
        ('TIME', '1h 2m'),
        ('SETS', '2'),
        ('VOLUME', '1080 kg'),
      ]);
      expect(content.tiles, hasLength(3));
    });
  });
}
