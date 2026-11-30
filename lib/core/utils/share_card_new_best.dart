import 'package:flutter/material.dart';

import '../constants/modality_display.dart';
import '../models/session_summary.dart';
import 'share_card_content.dart';
import 'summary_text.dart';

/// Everything the "New best" share card draws, as plain text (plan 351b
/// D-35204..D-35208): same shape of values as [buildShareCardContent], no
/// record text beyond the record's own figures.
class NewBestContent {
  final String title;
  final String dateLine;

  /// Exactly `'New best'`.
  final String badge;
  final String exerciseName;
  final String heroValue;
  final String heroLabel;

  /// `was 120 kg` or `was 10 reps`.
  final String wasLine;

  /// `Also new bests: Bench Press, Squat`, or null when the hero is the only
  /// record.
  final String? alsoLine;

  /// At most three tiles.
  final List<ShareCardTile> tiles;
  final String footer;

  const NewBestContent({
    required this.title,
    required this.dateLine,
    required this.badge,
    required this.exerciseName,
    required this.heroValue,
    required this.heroLabel,
    required this.wasLine,
    required this.alsoLine,
    required this.tiles,
    required this.footer,
  });
}

/// The record the "New best" card features, or null when none qualifies
/// (plan 351b D-35203): the largest relative gain among the entries with a
/// positive previous best; ties go to `e1RM` over `reps`, then to the
/// earlier list index.
PRAchievement? pickNewBestHero(List<PRAchievement> records) {
  final index = _pickNewBestHeroIndex(records);
  return index == null ? null : records[index];
}

/// The index of [pickNewBestHero]'s pick in [records], or null.
int? _pickNewBestHeroIndex(List<PRAchievement> records) {
  int? heroIndex;
  double heroGain = 0;
  for (var i = 0; i < records.length; i++) {
    final r = records[i];
    if (r.previousBest <= 0) continue;
    final gain = (r.newBest - r.previousBest) / r.previousBest;
    // Later entries lose an exact tie: the earlier index wins unless the
    // candidate is the e1RM of an e1RM/reps tie (D-35203).
    final candidateBeatsHero =
        heroIndex == null ||
        gain > heroGain ||
        (gain == heroGain &&
            r.metricLabel == 'e1RM' &&
            records[heroIndex].metricLabel != 'e1RM');
    if (candidateBeatsHero) {
      heroIndex = i;
      heroGain = gain;
    }
  }
  return heroIndex;
}

/// Builds the "New best" card's content from values only: no state, no
/// settings object — the formatters are passed in, as
/// [buildShareCardContent] does. Takes no widget, no sheet. Returns null
/// when no record qualifies (D-35203), so no B card is offered.
NewBestContent? buildNewBestContent({
  required List<PRAchievement> records,
  required String? title,
  required String? modality,
  required DateTime startedAt,
  required MaterialLocalizations localizations,
  required bool alwaysUse24HourFormat,
  required bool isRolling,
  required int totalDurationMs,
  required Map<String, SessionGroupMetrics> groupMetrics,
  required String Function(double kg) formatWeight,
  required ({int kcal, bool measured})? energy,
  required ({int avgBpm, int maxBpm})? heartRate,
}) {
  final heroIndex = _pickNewBestHeroIndex(records);
  if (heroIndex == null) return null;
  final hero = records[heroIndex];

  // Same title rule as card A (D-35208).
  final resolvedTitle = title == null || title.trim().isEmpty
      ? ModalityDisplay.getName(modality)
      : title;

  // A reps hero never shows a weight, even with added weight (D-35204).
  final isE1RM = hero.metricLabel == 'e1RM';
  final heroValue = isE1RM
      ? formatWeight(hero.newBest)
      : '${hero.newBest.toInt()}';
  final heroLabel = isE1RM ? 'est. 1RM' : 'reps';
  final wasLine = isE1RM
      ? 'was ${formatWeight(hero.previousBest)}'
      : 'was ${hero.previousBest.toInt()} reps';

  // Also-line: the other records in D-35201 order, hero removed by index,
  // skipped first-ever entries still skipped (D-35206).
  final otherNames = <String>[
    for (var i = 0; i < records.length; i++)
      if (i != heroIndex && records[i].previousBest > 0)
        records[i].exerciseName,
  ];
  final alsoLine = otherNames.isEmpty
      ? null
      : 'Also new bests: ${otherNames.join(', ')}';

  // Tiles (D-35207): B ignores the modality's preferred group — a cardio
  // session with a bench record still shows Time / Sets / Volume.
  final tiles = <ShareCardTile>[];
  if (!isRolling) {
    tiles.add(ShareCardTile('TIME', formatSummaryDuration(totalDurationMs)));
  }

  final strength = groupMetrics['strength'];
  if (strength != null) {
    tiles.add(
      ShareCardTile(
        strength.primaryLabel.toUpperCase(),
        '${strength.primaryCount}',
      ),
    );
    if (strength.totalVolumeKg != 0) {
      tiles.add(ShareCardTile('VOLUME', formatWeight(strength.totalVolumeKg)));
    }
  }

  // Spare slots: calories first, then avg heart rate; anything absent is
  // dropped, never drawn blank. Never more than three tiles.
  if (energy != null && tiles.length < 3) {
    final kcal = energy.measured
        ? '${energy.kcal} kcal'
        : '~${energy.kcal} kcal';
    tiles.add(ShareCardTile('CALORIES', kcal));
  }
  if (heartRate != null && tiles.length < 3) {
    tiles.add(ShareCardTile('AVG HEART RATE', '${heartRate.avgBpm} bpm'));
  }

  return NewBestContent(
    title: resolvedTitle,
    dateLine: formatSummaryDateTime(
      startedAt,
      localizations,
      alwaysUse24HourFormat: alwaysUse24HourFormat,
    ),
    badge: 'New best',
    exerciseName: hero.exerciseName,
    heroValue: heroValue,
    heroLabel: heroLabel,
    wasLine: wasLine,
    alsoLine: alsoLine,
    tiles: tiles,
    footer: 'OmniTrain',
  );
}
