import 'package:flutter/material.dart';

import '../constants/modality_display.dart';
import '../models/session_summary.dart';
import 'summary_exercise_rows.dart';
import 'summary_text.dart';

/// One stat tile of the share card: a label (`TIME`) and its value (`1h 2m`).
class ShareCardTile {
  final String label;
  final String value;
  const ShareCardTile(this.label, this.value);
}

/// One exercise line of the share card: the name and its logged work.
class ShareCardRow {
  final String name;
  final String items;
  const ShareCardRow(this.name, this.items);
}

/// Everything the share card draws, as plain text (plan 351a D-35104..D-35107).
class ShareCardContent {
  final String title;
  final String dateLine;
  final List<ShareCardTile> tiles;

  /// At most four rows.
  final List<ShareCardRow> rows;

  /// `+3 more` when more than four exercises were logged, else null.
  final String? moreLine;
  final String footer;
  final bool hasLoggedWork;

  const ShareCardContent({
    required this.title,
    required this.dateLine,
    required this.tiles,
    required this.rows,
    required this.moreLine,
    required this.footer,
    required this.hasLoggedWork,
  });
}

/// Builds the share card's content from values only: no state, no settings
/// object — the formatters are passed in, as [buildSummaryExerciseRows] does.
/// Takes no record: no card text claims one (D-35115).
ShareCardContent buildShareCardContent({
  required String? title,
  required String? modality,
  required DateTime startedAt,
  required MaterialLocalizations localizations,
  required bool alwaysUse24HourFormat,
  required bool isRolling,
  required int totalDurationMs,
  required Map<String, SessionGroupMetrics> groupMetrics,
  required List<SummaryExerciseRow> exerciseRows,
  required String Function(double kg) formatWeight,
  required double distanceMetres,
  required bool distanceEstimated,
  required double metresPerUnit,
  required String distanceUnitLabel,
  required ({int kcal, bool measured})? energy,
  required ({int avgBpm, int maxBpm})? heartRate,
}) {
  final resolvedTitle = title == null || title.trim().isEmpty
      ? ModalityDisplay.getName(modality)
      : title;

  final tiles = <ShareCardTile>[];
  if (!isRolling) {
    tiles.add(ShareCardTile('TIME', formatSummaryDuration(totalDurationMs)));
  }

  final group = _preferredGroup(modality, groupMetrics);
  if (group != null) {
    final metrics = groupMetrics[group]!;
    final countLabel = metrics.primaryLabel.toUpperCase();
    switch (group) {
      case 'strength':
        tiles.add(ShareCardTile(countLabel, '${metrics.primaryCount}'));
        tiles.add(ShareCardTile('VOLUME', formatWeight(metrics.totalVolumeKg)));
      case 'cardio':
        tiles.add(ShareCardTile(countLabel, '${metrics.primaryCount}'));
        if (distanceMetres > 0) {
          var distance =
              '${(distanceMetres / metresPerUnit).toStringAsFixed(2)} '
              '$distanceUnitLabel';
          if (distanceEstimated) distance += ' est.';
          tiles.add(ShareCardTile('DISTANCE', distance));
        }
      case 'rounds':
        tiles.add(ShareCardTile(countLabel, '${metrics.primaryCount}'));
      case 'isometric':
        tiles.add(ShareCardTile(countLabel, '${metrics.primaryCount}'));
        tiles.add(
          ShareCardTile(
            'HOLD TIME',
            formatSummaryDuration(metrics.effortDurationMs),
          ),
        );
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

  const maxRows = 4;
  final cardRows = <ShareCardRow>[
    for (final row in exerciseRows.take(maxRows))
      ShareCardRow(row.name, row.items.join('  ')),
  ];
  final moreLine = exerciseRows.length > maxRows
      ? '+${exerciseRows.length - maxRows} more'
      : null;

  return ShareCardContent(
    title: resolvedTitle,
    dateLine: formatSummaryDateTime(
      startedAt,
      localizations,
      alwaysUse24HourFormat: alwaysUse24HourFormat,
    ),
    tiles: tiles,
    rows: cardRows,
    moreLine: moreLine,
    footer: 'OmniTrain',
    hasLoggedWork: exerciseRows.isNotEmpty,
  );
}

/// The group the modality prefers, or — when the modality has none or its
/// group has no logged work — the first group present in the summary's own
/// order (D-35104). Null when no group is present.
String? _preferredGroup(
  String? modality,
  Map<String, SessionGroupMetrics> groupMetrics,
) {
  const order = ['strength', 'cardio', 'rounds', 'isometric'];
  final String? preferred = switch (modality) {
    'resistance_lifting' => 'strength',
    'cardio_endurance' => 'cardio',
    'sports' => 'rounds',
    'isometric_stretching' => 'isometric',
    _ => null,
  };
  if (preferred != null && groupMetrics.containsKey(preferred)) {
    return preferred;
  }
  for (final key in order) {
    if (groupMetrics.containsKey(key)) return key;
  }
  return null;
}
