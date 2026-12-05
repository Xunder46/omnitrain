/// The modality grid the wrist's Start screen wears: four cells, in the phone's
/// home-tile order, with the phone's short labels and the phone's own modality
/// colours (plan 314, D-31401).
///
/// The rows are constants as on the Apple wrist — no phone widget import into
/// `lib/watch` — and the same four rows the contract
/// `watch/contract/watch_modality_start_contract.json` carries; a test holds
/// them to that file.
library;

import 'package:flutter/material.dart' show Color;

/// One cell: the modality a tap starts, the word it shows, and its colour.
class WatchModalityCell {
  const WatchModalityCell({
    required this.key,
    required this.label,
    required this.color,
  });

  /// The modality key the started session carries.
  final String key;

  /// The short label on the cell and in its accessibility sentence.
  final String label;

  /// The phone's own accent for this modality, as a `#RRGGBB` constant.
  final Color color;
}

/// The Start screen's modality grid: what it offers, in what order, and what it
/// says about each cell.
abstract final class WatchModalityStart {
  /// The four cells, in the contract's order (D-31401): Cardio, Resistance,
  /// Sports, Isometric. Held to `watch/contract/watch_modality_start_contract.json`
  /// by a test.
  static const List<WatchModalityCell> cells = [
    WatchModalityCell(
      key: 'cardio_endurance',
      label: 'Cardio',
      color: Color(0xFF43A047),
    ),
    WatchModalityCell(
      key: 'resistance_lifting',
      label: 'Resistance',
      color: Color(0xFF5B9BD5),
    ),
    WatchModalityCell(key: 'sports', label: 'Sports', color: Color(0xFFE63946)),
    WatchModalityCell(
      key: 'isometric_stretching',
      label: 'Isometric',
      color: Color(0xFFFFA726),
    ),
  ];

  /// What the screen's accessibility label reads for a cell: "Start Cardio
  /// workout" and its siblings.
  static String startSentence(String label) => 'Start $label workout';
}
