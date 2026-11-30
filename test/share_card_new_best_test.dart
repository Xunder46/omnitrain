// Plan 351b Phase 1: the hero pick and the "New best" card content builder
// (D-35203..D-35208). One test per builder scenario S-35201..S-35214 plus
// S-35214a, fixtures and expected texts as written in the plan
// (docs/plans/2026-11-29-351b-share-card-new-best-plan/...). Plain test()
// against the picker and the builder, given the inputs the screen passes.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/core/models/session_summary.dart';
import 'package:omnitrain/core/utils/share_card_new_best.dart';
import 'package:omnitrain/core/utils/unit_formatter.dart';
import 'package:omnitrain/data/repositories/mock_workout_repository.dart';
import 'package:omnitrain/state/settings/settings_state.dart';

import 'helpers/fake_preferences_service.dart';

/// The real formatters, from a SettingsState over a Mock repository the way
/// test/share_card_content_test.dart builds one. [weightUnit] is 'kg' or
/// 'lbs'.
Future<SettingsState> _settings(String weightUnit) async {
  final repo = MockWorkoutRepository();
  await repo.initialize();
  final settings = SettingsState(repo, fakePreferencesService());
  await settings.setPreferredWeightUnit(weightUnit);
  return settings;
}

PRAchievement _pr(String name, String metric, double previous, double next) =>
    PRAchievement(
      exerciseName: name,
      metricLabel: metric,
      previousBest: previous,
      newBest: next,
    );

SessionGroupMetrics _group(
  String key, {
  required String primaryLabel,
  required int primaryCount,
  double totalVolumeKg = 0,
}) => SessionGroupMetrics(
  groupKey: key,
  primaryLabel: primaryLabel,
  primaryCount: primaryCount,
  totalVolumeKg: totalVolumeKg,
);

/// The inputs of S-35207 as defaults; tests override per scenario.
NewBestContent? _content({
  required List<PRAchievement> records,
  String? title = 'Push Day',
  String? modality = 'resistance_lifting',
  bool alwaysUse24HourFormat = false,
  bool isRolling = false,
  int totalDurationMs = 3723000,
  Map<String, SessionGroupMetrics> groupMetrics = const {},
  required SettingsState settings,
  ({int kcal, bool measured})? energy,
  ({int avgBpm, int maxBpm})? heartRate,
}) => buildNewBestContent(
  records: records,
  title: title,
  modality: modality,
  startedAt: DateTime(2026, 11, 30, 18, 5),
  localizations: DefaultMaterialLocalizations(),
  alwaysUse24HourFormat: alwaysUse24HourFormat,
  isRolling: isRolling,
  totalDurationMs: totalDurationMs,
  groupMetrics: groupMetrics,
  formatWeight: (kg) => UnitFormatter.formatWeight(kg, settings),
  energy: energy,
  heartRate: heartRate,
);

void _expectTiles(NewBestContent content, List<(String, String)> expected) {
  expect([for (final t in content.tiles) (t.label, t.value)], expected);
}

void main() {
  group('New best card content (plan 351b Phase 1)', () {
    test('S-35201 one record is the hero', () {
      final hero = pickNewBestHero([_pr('Bench Press', 'e1RM', 120, 132)]);
      expect(hero, isNotNull);
      expect(hero!.exerciseName, 'Bench Press');
    });

    test('S-35202 largest relative gain wins', () {
      final hero = pickNewBestHero([
        _pr('Bench Press', 'e1RM', 120, 132),
        _pr('Squat', 'e1RM', 120, 126),
        _pr('Pull-Up', 'reps', 10, 12),
      ]);
      expect(hero, isNotNull);
      expect(hero!.exerciseName, 'Pull-Up');
    });

    test('S-35203 tie, est. 1RM beats reps', () {
      // The reps record is listed FIRST so list order cannot decide.
      final hero = pickNewBestHero([
        _pr('Pull-Up', 'reps', 10, 11),
        _pr('Bench Press', 'e1RM', 120, 132),
      ]);
      expect(hero, isNotNull);
      expect(hero!.exerciseName, 'Bench Press');
    });

    test('S-35204 tie, earlier entry wins', () {
      final hero = pickNewBestHero([
        _pr('Bench Press', 'e1RM', 120, 132),
        _pr('Squat', 'e1RM', 100, 110),
      ]);
      expect(hero, isNotNull);
      expect(hero!.exerciseName, 'Bench Press');

      final reversed = pickNewBestHero([
        _pr('Squat', 'e1RM', 100, 110),
        _pr('Bench Press', 'e1RM', 120, 132),
      ]);
      expect(reversed, isNotNull);
      expect(reversed!.exerciseName, 'Squat');
    });

    test('S-35205 nothing to pick', () {
      expect(pickNewBestHero([]), isNull);
      expect(pickNewBestHero([_pr('Bench Press', 'e1RM', 0, 132)]), isNull);
    });

    test('S-35206 relative, not absolute', () {
      final hero = pickNewBestHero([
        _pr('Deadlift', 'e1RM', 200, 210),
        _pr('Curl', 'e1RM', 20, 24),
      ]);
      expect(hero, isNotNull);
      expect(hero!.exerciseName, 'Curl');
    });

    test('S-35207 loaded hero in kg', () async {
      final settings = await _settings('kg');
      final content = _content(
        records: [_pr('Bench Press', 'e1RM', 120, 132)],
        groupMetrics: {
          'strength': _group(
            'strength',
            primaryLabel: 'Sets',
            primaryCount: 2,
            totalVolumeKg: 1080,
          ),
        },
        settings: settings,
      );
      expect(content, isNotNull);
      expect(content!.title, 'Push Day');
      expect(content.dateLine, 'Nov 30 at 6:05 PM');
      expect(content.badge, 'New best');
      expect(content.exerciseName, 'Bench Press');
      expect(content.heroValue, '132 kg');
      expect(content.heroLabel, 'est. 1RM');
      expect(content.wasLine, 'was 120 kg');
      expect(content.alsoLine, isNull);
      _expectTiles(content, [
        ('TIME', '1h 2m'),
        ('SETS', '2'),
        ('VOLUME', '1080 kg'),
      ]);
      expect(content.footer, 'OmniTrain');
    });

    test('S-35208 loaded hero in lbs', () async {
      final settings = await _settings('lbs');
      final content = _content(
        records: [_pr('Bench Press', 'e1RM', 120, 132)],
        groupMetrics: {
          'strength': _group(
            'strength',
            primaryLabel: 'Sets',
            primaryCount: 2,
            totalVolumeKg: 1080,
          ),
        },
        settings: settings,
      );
      expect(content, isNotNull);
      expect(content!.heroValue, '291.0 lbs');
      expect(content.heroLabel, 'est. 1RM');
      expect(content.wasLine, 'was 264.6 lbs');
      expect(content.alsoLine, isNull);
      _expectTiles(content, [
        ('TIME', '1h 2m'),
        ('SETS', '2'),
        ('VOLUME', '2381.0 lbs'),
      ]);
    });

    test('S-35209 bodyweight hero', () async {
      final settings = await _settings('kg');
      final content = _content(
        records: [_pr('Pull-Up', 'reps', 10, 12)],
        groupMetrics: {
          'strength': _group(
            'strength',
            primaryLabel: 'Sets',
            primaryCount: 2,
            totalVolumeKg: 1080,
          ),
        },
        settings: settings,
      );
      expect(content, isNotNull);
      expect(content!.heroValue, '12');
      expect(content.heroLabel, 'reps');
      expect(content.wasLine, 'was 10 reps');
      expect(content.heroValue.contains('kg'), isFalse);
      expect(content.heroLabel.contains('kg'), isFalse);
      expect(content.wasLine.contains('kg'), isFalse);
      _expectTiles(content, [
        ('TIME', '1h 2m'),
        ('SETS', '2'),
        ('VOLUME', '1080 kg'),
      ]);
    });

    test('S-35210 several records, also-line', () async {
      final settings = await _settings('kg');
      final content = _content(
        records: [
          _pr('Bench Press', 'e1RM', 120, 132),
          _pr('Squat', 'e1RM', 120, 126),
          _pr('Pull-Up', 'reps', 10, 12),
        ],
        groupMetrics: {
          'strength': _group(
            'strength',
            primaryLabel: 'Sets',
            primaryCount: 2,
            totalVolumeKg: 1080,
          ),
        },
        settings: settings,
      );
      expect(content, isNotNull);
      expect(content!.exerciseName, 'Pull-Up');
      expect(content.heroValue, '12');
      expect(content.heroLabel, 'reps');
      expect(content.wasLine, 'was 10 reps');
      expect(content.alsoLine, 'Also new bests: Bench Press, Squat');
      _expectTiles(content, [
        ('TIME', '1h 2m'),
        ('SETS', '2'),
        ('VOLUME', '1080 kg'),
      ]);
    });

    test('S-35215 an entry with no previous best is not listed as another new best', () async {
      final settings = await _settings('kg');
      final strength = {
        'strength': _group(
          'strength',
          primaryLabel: 'Sets',
          primaryCount: 2,
          totalVolumeKg: 1080,
        ),
      };

      // A first-ever Squat (previousBest 0) is skipped by the also-line
      // loop, and by the hero pick: the hero is Bench alone.
      final heroBench = _content(
        records: [
          _pr('Bench Press', 'e1RM', 120, 132),
          _pr('Squat', 'e1RM', 0, 110),
        ],
        groupMetrics: strength,
        settings: settings,
      );
      expect(heroBench, isNotNull);
      expect(heroBench!.exerciseName, 'Bench Press');
      expect(heroBench.alsoLine, isNull);

      // With a real second record the also-line lists only it: no Squat.
      final heroPullUp = _content(
        records: [
          _pr('Bench Press', 'e1RM', 120, 132),
          _pr('Squat', 'e1RM', 0, 110),
          _pr('Pull-Up', 'reps', 10, 12),
        ],
        groupMetrics: strength,
        settings: settings,
      );
      expect(heroPullUp, isNotNull);
      expect(heroPullUp!.exerciseName, 'Pull-Up');
      expect(heroPullUp.heroValue, '12');
      expect(heroPullUp.alsoLine, 'Also new bests: Bench Press');
    });

    test('S-35211 rolling session', () async {
      final settings = await _settings('kg');
      final content = _content(
        records: [_pr('Bench Press', 'e1RM', 120, 132)],
        isRolling: true,
        groupMetrics: {
          'strength': _group(
            'strength',
            primaryLabel: 'Sets',
            primaryCount: 2,
            totalVolumeKg: 1080,
          ),
        },
        settings: settings,
        energy: (kcal: 312, measured: true),
      );
      expect(content, isNotNull);
      _expectTiles(content!, [
        ('SETS', '2'),
        ('VOLUME', '1080 kg'),
        ('CALORIES', '312 kcal'),
      ]);
    });

    test('S-35212 bodyweight-only volume', () async {
      final settings = await _settings('kg');
      final content = _content(
        records: [_pr('Pull-Up', 'reps', 10, 12)],
        groupMetrics: {
          'strength': _group(
            'strength',
            primaryLabel: 'Sets',
            primaryCount: 3,
            totalVolumeKg: 0,
          ),
        },
        settings: settings,
        heartRate: (avgBpm: 130, maxBpm: 150),
      );
      expect(content, isNotNull);
      expect(content!.heroValue, '12');
      expect(content.heroLabel, 'reps');
      expect(content.wasLine, 'was 10 reps');
      _expectTiles(content, [
        ('TIME', '1h 2m'),
        ('SETS', '3'),
        ('AVG HEART RATE', '130 bpm'),
      ]);
    });

    test('S-35213 record in a cardio session', () async {
      final settings = await _settings('kg');
      final content = _content(
        records: [_pr('Bench Press', 'e1RM', 120, 132)],
        modality: 'cardio_endurance',
        groupMetrics: {
          'strength': _group(
            'strength',
            primaryLabel: 'Sets',
            primaryCount: 2,
            totalVolumeKg: 1080,
          ),
          'cardio': _group('cardio', primaryLabel: 'Rounds', primaryCount: 1),
        },
        settings: settings,
      );
      expect(content, isNotNull);
      // B ignores the modality's preferred group: the 5000 m distance has no
      // builder parameter, and no ROUNDS or DISTANCE tile is drawn.
      _expectTiles(content!, [
        ('TIME', '1h 2m'),
        ('SETS', '2'),
        ('VOLUME', '1080 kg'),
      ]);
    });

    test('S-35214 no record, no B', () async {
      final settings = await _settings('kg');
      final content = _content(
        records: [],
        groupMetrics: {
          'strength': _group(
            'strength',
            primaryLabel: 'Sets',
            primaryCount: 2,
            totalVolumeKg: 1080,
          ),
        },
        settings: settings,
      );
      expect(content, isNull);
    });

    test(
      'S-35214a an unmeasured estimate shows a tilde and the spare slots stop at three tiles',
      () async {
        final settings = await _settings('kg');
        final strength = {
          'strength': _group(
            'strength',
            primaryLabel: 'Sets',
            primaryCount: 2,
            totalVolumeKg: 1080,
          ),
        };
        final records = [_pr('Bench Press', 'e1RM', 120, 132)];

        // TIME + SETS + VOLUME already fill three tiles: no CALORIES, no
        // AVG HEART RATE tile, even with both present.
        final full = _content(
          records: records,
          groupMetrics: strength,
          settings: settings,
          energy: (kcal: 288, measured: false),
          heartRate: (avgBpm: 130, maxBpm: 150),
        );
        expect(full, isNotNull);
        _expectTiles(full!, [
          ('TIME', '1h 2m'),
          ('SETS', '2'),
          ('VOLUME', '1080 kg'),
        ]);

        // Rolling, volume 0: two spare slots take the estimate and the
        // heart rate.
        final spare = _content(
          records: records,
          isRolling: true,
          groupMetrics: {
            'strength': _group(
              'strength',
              primaryLabel: 'Sets',
              primaryCount: 3,
              totalVolumeKg: 0,
            ),
          },
          settings: settings,
          energy: (kcal: 288, measured: false),
          heartRate: (avgBpm: 130, maxBpm: 150),
        );
        expect(spare, isNotNull);
        _expectTiles(spare!, [
          ('SETS', '3'),
          ('CALORIES', '~288 kcal'),
          ('AVG HEART RATE', '130 bpm'),
        ]);
      },
    );
  });
}
